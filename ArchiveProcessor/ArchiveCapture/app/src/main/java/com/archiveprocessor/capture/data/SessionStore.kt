package com.archiveprocessor.capture.data

import android.content.Context
import com.archiveprocessor.capture.capture.CapturedItem
import com.archiveprocessor.capture.capture.GroupType
import com.archiveprocessor.capture.capture.UploadState
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption
import java.util.UUID

/** Crash-durable capture session. Persists every captured item + metadata + upload state so a
 *  phone crash/kill never loses photos or their grouping/tags. Rewritten (temp→rename) on change. */
class SessionStore internal constructor(
    private val dir: File,
    /** How an unreadable manifest is moved aside as evidence: true when moved or already gone. Injectable so
     *  a test can refuse the move while the folder still accepts other writes. */
    private val setAside: (File, File) -> Boolean = ::moveAside,
    /** How a finished snapshot reaches disk. Injectable so a test can fail a publish the way a full or
     *  read-only filesystem does, without needing one. Last, so a trailing lambda still means this. */
    private val publish: (File, ByteArray) -> Boolean = { f, bytes -> ManifestFileWriter.replace(f, bytes) }
) {
    constructor(context: Context) : this(context.filesDir)

    private val file = File(dir, "session.json")

    /** W23.m8 — the publish-in-progress flag. Created BEFORE a snapshot is written and removed only once
     *  that write is confirmed on disk, so finding it at launch means exactly one thing: the manifest we
     *  are about to restore is OLDER than the state the app last held. That matters because the recovery
     *  path re-adopts capture files the manifest doesn't mention, and against a stale manifest those files
     *  are not "untracked" at all — they are pages whose box/folder and tags went down with the write.
     *  Set-before-write rather than set-on-failure deliberately: a kill *during* the publish leaves the
     *  same older manifest behind, and must read the same way. (Durable against process death — the stated
     *  failure — not against power loss, which no unfsynced directory entry survives.) */
    private val staleMarker = File(dir, "session.stale")

    // Set at startup before the view model hands the store to its serial writer.
    private var unreadableManifest = false

    /** A document segment the operator has ended whose segment-complete signal the Mac hasn't acked yet.
     *  Persisted so an app-kill between End segment and the ack can't strand the document. */
    data class EndedSeg(val group: String, val quality: String?, val year: Int?, val month: Int?,
                        val seqs: String? = null)

    data class Restored(val items: List<CapturedItem>, val seq: Int, val nextId: Long, val groupId: String?,
                        val pendingTagGroupId: String?, val endedSegments: List<EndedSeg>,
                        /** Listed but their image file is gone: nothing to send, so left out of [items]. */
                        val missing: List<CapturedItem> = emptyList(),
                        /** S-266: cleared JPEGs that could not be removed yet; retried and excluded from orphan adoption. */
                        val clearedFiles: List<String> = emptyList())

    internal data class Loaded(val snapshot: Restored?, val unreadable: Boolean = false)

    /** Publish a snapshot of the live session.
     *
     *  @return true only when THIS snapshot is durably on disk. False means the manifest still holds an
     *  older state — the caller is the only one that can see the difference, so it must treat what it holds
     *  in memory as un-persisted and say so. (Returning Unit here is what let a failed publish look
     *  identical to a successful one all the way up to the view model.) Never throws: a persistence hiccup
     *  must not take down the capture flow — but it must not be mistaken for success either. */
    fun save(items: List<CapturedItem>, seq: Int, nextId: Long, currentGroupId: String, pendingTagGroupId: String?,
             endedSegments: List<EndedSeg>, clearedFiles: List<String> = emptyList()): Boolean {
        if (!markPublishInProgress() || !preserveUnreadableManifest()) return false
        val published = try {
            val arr = JSONArray()
            for (it in items) {
                arr.put(JSONObject().apply {
                    put("id", it.id)
                    put("path", it.file.path)
                    put("groupId", it.groupId)
                    put("seq", it.seq)
                    put("type", it.type.name)
                    put("state", it.state.name)
                    it.quality?.let { v -> put("quality", v) }
                    it.year?.let { v -> put("year", v) }
                    it.month?.let { v -> put("month", v) }
                    it.replacesGroupId?.let { v -> put("replacesGroupId", v) }
                    if (it.needsResend) put("needsResend", true)
                    if (it.savedToPhone) put("savedToPhone", true)
                    // The hold on a page recovered without reliable metadata outlives the process that
                    // imposed it — otherwise the next kill releases it to the Mac unclassified.
                    if (it.needsReview) put("needsReview", true)
                })
            }
            val ended = JSONArray()
            for (e in endedSegments) {
                ended.put(JSONObject().apply {
                    put("group", e.group)
                    e.quality?.let { v -> put("quality", v) }
                    e.year?.let { v -> put("year", v) }
                    e.month?.let { v -> put("month", v) }
                    e.seqs?.let { v -> put("seqs", v) }
                })
            }
            val root = JSONObject().apply {
                put("items", arr)
                put("seq", seq)
                put("nextId", nextId)
                put("group", currentGroupId)
                if (pendingTagGroupId != null) put("pendingTag", pendingTagGroupId)
                if (ended.length() > 0) put("ended", ended)
                if (clearedFiles.isNotEmpty()) put("clearedFiles", JSONArray(clearedFiles))
            }
            publish(file, root.toString().toByteArray(Charsets.UTF_8))
        } catch (e: Exception) {
            // Never crash the capture flow because of a persistence hiccup — and never call it saved.
            false
        }
        if (published) clearPublishInProgress()
        return published
    }

    /** True when the manifest on disk is known to be older than the state the app last held (a publish
     *  failed, or the process died inside one). Read it BEFORE anything can persist — the first successful
     *  save of the new process clears it. */
    fun manifestIsStale(): Boolean = staleMarker.exists()

    private fun markPublishInProgress(): Boolean =
        runCatching {
            dir.mkdirs()
            staleMarker.exists() || staleMarker.createNewFile()
        }.getOrDefault(false)

    private fun clearPublishInProgress() {
        runCatching { staleMarker.delete() }
    }

    fun load(): Restored? = loadSession().snapshot

    internal fun loadSession(): Loaded {
        val result = try {
            val json = JSONTokener(Files.newBufferedReader(file.toPath()).use { it.readText() })
            val root = json.nextValue() as JSONObject
            // JSONObject(String) also accepts a valid prefix followed by damaged data.
            while (json.more()) require(json.next() in " \t\r\n")
            val arr = root.getJSONArray("items")
            val items = ArrayList<CapturedItem>(arr.length())
            val missing = ArrayList<CapturedItem>()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val f = File(o.getString("path"))
                // Image file gone: nothing to send, but reported so its seq can leave an ended segment's roster.
                (if (f.exists()) items else missing).add(
                    CapturedItem(
                        id = o.getLong("id"),
                        file = f,
                        groupId = o.getString("groupId"),
                        seq = o.getInt("seq"),
                        type = GroupType.valueOf(o.getString("type")),
                        quality = if (o.has("quality")) o.getString("quality") else null,
                        year = if (o.has("year")) o.getInt("year") else null,
                        month = if (o.has("month")) o.getInt("month") else null,
                        state = UploadState.valueOf(o.getString("state")),
                        replacesGroupId = if (o.has("replacesGroupId")) o.getString("replacesGroupId") else null,
                        needsResend = o.optBoolean("needsResend", false),
                        savedToPhone = o.optBoolean("savedToPhone", false),
                        needsReview = o.optBoolean("needsReview", false)
                    )
                )
            }
            val nextId = root.optLong("nextId", (items.maxOfOrNull { it.id } ?: 0L) + 1L)
            val ended = ArrayList<EndedSeg>()
            if (root.has("ended")) {
                val ea = root.getJSONArray("ended")
                for (i in 0 until ea.length()) {
                    val o = ea.getJSONObject(i)
                    ended.add(EndedSeg(
                        group = o.getString("group"),
                        quality = if (o.has("quality")) o.getString("quality") else null,
                        year = if (o.has("year")) o.getInt("year") else null,
                        month = if (o.has("month")) o.getInt("month") else null,
                        seqs = if (o.has("seqs")) o.getString("seqs") else null))
                }
            }
            val clearedFiles = ArrayList<String>()
            if (root.has("clearedFiles")) {
                val ca = root.getJSONArray("clearedFiles")
                for (i in 0 until ca.length()) clearedFiles.add(ca.getString(i))
            }
            Loaded(Restored(items, root.optInt("seq", items.size), nextId,
                if (root.has("group")) root.getString("group") else null,
                if (root.has("pendingTag")) root.getString("pendingTag") else null,
                ended, missing, clearedFiles))
        } catch (_: NoSuchFileException) {
            Loaded(null)
        } catch (_: Exception) {
            Loaded(null, unreadable = true)
        }
        unreadableManifest = result.unreadable
        return result
    }

    /** Called only with the stale marker in place. If the app stops after the move but before the new
     *  snapshot lands, the marker still tells the next launch to hold the photos. If the move fails,
     *  leave the original in place and let the caller report the failed save. */
    private fun preserveUnreadableManifest(): Boolean {
        if (!unreadableManifest) return true
        val evidence = File(dir, "session.unreadable-${UUID.randomUUID()}.json")
        if (!setAside(file, evidence)) return false
        unreadableManifest = false
        return true
    }

    /** Discard the session. The operator chose Clear, and Clear deletes the photos the session lists, so an
     *  unreadable manifest is set aside if it can be and deleted if it can't (S-224: returning early used to
     *  leave every later save failing on the same move, with Clear unable to recover).
     *
     *  @return true when no session file is left; false means the folder refused the delete and the caller
     *  must keep saying the session is not saved. */
    fun clear(): Boolean {
        if (unreadableManifest && markPublishInProgress()) preserveUnreadableManifest()
        unreadableManifest = false
        val gone = file.delete() || !file.exists()
        // A session that no longer exists has nothing to be stale about; leaving the flag would make the
        // next launch quarantine a fresh session's own photos. Kept while a manifest is still there.
        if (gone) staleMarker.delete()
        return gone
    }

    private companion object {
        fun moveAside(from: File, to: File): Boolean = try {
            Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE)
            true
        } catch (_: NoSuchFileException) {
            true   // The active manifest is already gone.
        } catch (_: Exception) {
            false
        }
    }
}
