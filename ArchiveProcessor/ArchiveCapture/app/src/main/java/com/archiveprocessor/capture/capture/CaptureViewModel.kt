package com.archiveprocessor.capture.capture

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.PhoneBackup
import com.archiveprocessor.capture.data.Prefs
import com.archiveprocessor.capture.data.SessionStore
import com.archiveprocessor.capture.net.DriveAuth
import com.archiveprocessor.capture.net.DriveClient
import com.archiveprocessor.capture.net.DriveRelayTransport
import com.archiveprocessor.capture.net.MacClient
import com.archiveprocessor.capture.net.SegmentTransport
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.AoaBulkIo
import com.archiveprocessor.capture.net.Reachability
import com.archiveprocessor.capture.net.UsbAccessoryConnection
import com.archiveprocessor.capture.net.UsbAccessoryTransport
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

/** Owns the capture session: the paired endpoint, the current group, captured items, on-phone
 *  minimal tagging (quality + date), and the durable-ish upload of each item. */
class CaptureViewModel internal constructor(
    app: Application,
    sessionWriterDispatcher: CoroutineDispatcher
) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, Dispatchers.IO)
    private val prefs = Prefs(app)
    private val sessionDir: File = File(app.filesDir, "capture").apply { mkdirs() }

    /** On-device Google sign-in for the cloud relay; the UI launches its consent flow during pairing. */
    val driveAuth = DriveAuth(app)

    val deviceName: String = android.os.Build.MODEL ?: "Android"

    var endpoint by mutableStateOf(prefs.loadEndpoint())
        private set
    var usbStatus by mutableStateOf("")
        private set
    var usbConnected by mutableStateOf(false)
        private set
    private var usbDrainReady = false
    private var usbAttachment = 0L
    private var usbPairJob: Job? = null
    private var usbSelected = false
    private val usb = UsbAccessoryConnection(app, viewModelScope, aoaBulkForTest) { message, connected ->
        usbStatus = message
        val changed = usbConnected != connected
        usbConnected = connected
        if (changed) usbAttachment++
        if (!connected) usbDrainReady = false
        if (changed && connected && endpoint?.isAoa == true) {
            sendStatusReport()
            resendEndedSegments()
        }
    }
    private var client: SegmentTransport? = endpoint?.let { transportFor(it) }

    val items = mutableStateListOf<CapturedItem>()
    var currentGroupId by mutableStateOf(newGroupId())
        private set
    var statusMessage by mutableStateOf("")
        private set
    var isClearing by mutableStateOf(false)
        private set

    /** The segment shown in the tag sheet, either the current document or a held recovery group. */
    var pendingTagGroupId by mutableStateOf<String?>(null)
        private set

    /** W23.m8 — true while the newest session snapshot is known NOT to have reached disk. Surfaced, because
     *  the phone is the only place that knows: a lost snapshot costs the operator the classification of
     *  whatever they shoot next if the app dies before a later save lands. Cleared by the next save that
     *  does land. */
    var sessionNotSaved by mutableStateOf(false)
        private set

    /** S-225 — a shot the camera failed to take. Held until the operator dismisses it: the status line is
     *  rewritten by the next settled upload within seconds, and a missed archival page must not slip past
     *  unseen. The screen shows it as a blocking "Photo not captured" dialog, as iOS does. */
    var captureError by mutableStateOf<String?>(null)
        private set

    fun dismissCaptureError() { captureError = null }

    /** S-253 — photos the restored session lists that are gone from the phone and never reached the Mac. Shown
     *  as a "Photos missing" dialog with iOS's wording, so the operator can retake while the document is at hand. */
    var restoreWarning by mutableStateOf<String?>(null)
        private set

    fun dismissRestoreWarning() { restoreWarning = null }

    /** Thumbnail selection for the tap → X → delete flow (one item at a time). */
    var selectedItemId by mutableStateOf<Long?>(null)
        private set
    var armed by mutableStateOf(false)   // second tap: delete-armed (shows an X)
        private set

    /** The capture whose delete is waiting on the operator's confirmation (null = no dialog). A photo the
     *  Mac hasn't confirmed exists ONLY on this phone and an archival page can't be re-taken, so the third
     *  tap asks instead of destroying it. Mirrors the iOS guard (ArchiveProcessor/KNOWN_ISSUES.md,
     *  2026-07-09); Android had no equivalent until W23.h4. */
    var pendingDeleteId by mutableStateOf<Long?>(null)
        private set

    /** Running count of photos confirmed received by the Mac this session (they then leave the phone). */
    var sentCount by mutableStateOf(0)
        private set
    /** Transient "just sent a segment/marker to the Mac" banner (auto-clears); drives transfer feedback. */
    var transferFlash by mutableStateOf<String?>(null)
        private set
    private var flashJob: kotlinx.coroutines.Job? = null

    private var seqCounter = 0
    private var nextId = 1L
    private var sessionGeneration = 0L

    /** Which Mac owns the queue right now (W23.m1). Rotated by every pair/unpair, and stamped onto each
     *  send, so an acknowledgement can be attributed to an endpoint rather than taken on faith: a page is
     *  recorded as uploaded — and so becomes one the phone may delete — only if the Mac that answered is
     *  still the Mac we are paired with. */
    private val pairing = PairingGeneration()

    private var pendingDocumentCaptures by mutableStateOf(0)
    val canEndDocumentSegment: Boolean
        get() = pendingDocumentCaptures == 0 && !isClearing && pendingTagGroupId == null

    /** Document segments the operator has ended (End segment → Apply/Skip) whose segment-complete signal
     *  the Mac hasn't acked yet, with the tags to send. PERSISTED so an app-kill between End segment and
     *  the ack can't strand the document (the Mac's own "Finish session" is a further backstop — it
     *  force-completes any still-open group). A group's signal is emitted only once ALL its pages are
     *  confirmed uploaded (see [trySendSegmentComplete]) so the Mac can never complete a partial segment,
     *  and is retried until acked. Insertion-ordered so completions send in the order segments ended. */
    private data class SegTags(val quality: String?, val year: Int?, val month: Int?, val seqs: String? = null)
    private val endedSegments = LinkedHashMap<String, SegTags>()
    /** Group ids whose completion signal is being sent right now, so the auto-retry loop, the
     *  upload-success hook, and resume can't fire the same one concurrently. */
    private val inFlightSegments = OutstandingSends<String>()
    private val segmentJobs = mutableMapOf<String, Job>()

    /** Prevents auto-retry and manual Retry from sending the same item concurrently. Each claim carries
     * the pairing generation so an upload from a previous pairing cannot release the current claim.
     * Restoring a paired queue calls enqueueUpload from init, so both registries must already exist. */
    private val inFlightUploads = OutstandingSends<Long>()
    // Only IDs wait for admission. JPEGs are read by the active jobs, after they get a slot.
    private val waitingUploadIds = linkedSetOf<Long>()
    private val uploadJobs = mutableMapOf<Long, Job>()
    /** A retiring capture owns its JPEG until the upload has joined and any gallery copy has finished. */
    private val deletingItems = mutableSetOf<Long>()

    private fun newGroupId() = "g" + UUID.randomUUID().toString().take(8)

    private val store = SessionStore(app)

    /** Off-main, write-latest-wins session persistence: snapshot on the (cheap) main thread, then
     *  serialize + write on IO so the UI never blocks on disk during capture/upload bursts. */
    private data class SaveSnapshot(val items: List<CapturedItem>, val seq: Int, val nextId: Long, val group: String,
                                    val pendingTag: String?, val ended: List<SessionStore.EndedSeg>,
                                    val clearedFiles: List<File> = emptyList())
    /** S-266: cleared JPEGs that could not be removed from disk yet. Retried on save/clear/restore and
     *  excluded from orphan adoption so a relaunch never resends a photo the operator deliberately cleared. */
    private val pendingClearedFiles = linkedSetOf<File>()
    private class SavedSession(snapshot: SaveSnapshot) {
        val group = snapshot.group
        val pages = snapshot.items.associateBy { it.id }
        val ended = snapshot.ended.associateBy { it.group }

        fun containsPhoto(item: CapturedItem): Boolean =
            pages[item.id]?.copy(state = item.state, savedToPhone = item.savedToPhone,
                needsResend = item.needsResend) == item

        fun allowsRetirement(item: CapturedItem): Boolean {
            val saved = pages[item.id] ?: return false
            return saved.state == UploadState.UPLOADED && !saved.needsResend && containsPhoto(item) &&
                (item.type != GroupType.DOCUMENT || item.groupId != group)
        }
    }
    // A queued snapshot does not protect its identities yet. Only a publication confirmed by the
    // serial writer can release a photo send, segment signal, or acknowledged JPEG retirement.
    private var savedSession: SavedSession? = null
    private val segmentsWaitingForSave = linkedSetOf<String>()
    private val retirementsWaitingForSave = linkedSetOf<Long>()

    private sealed interface StoreOperation {
        data class Save(val snapshot: SaveSnapshot) : StoreOperation
        data class Clear(val files: List<File>, val sessionJobs: List<Job>, val emptySnapshot: SaveSnapshot) : StoreOperation
    }
    private val storeChannel = Channel<StoreOperation>(Channel.CONFLATED)
    /** One ordered heartbeat writer. Independent launch-per-report coroutines could reach the Mac out of
     *  order, allowing an older zero to overwrite a newer nonzero. Conflation keeps the newest queued state. */
    private data class StatusSnapshot(val client: SegmentTransport, val pending: Int, val attachment: Long)
    private val statusChannel = Channel<StatusSnapshot>(Channel.CONFLATED)

    init {
        // W23.m8 — read this BEFORE anything can persist. [resumeUploads] below reaches setState → persist(),
        // and the first successful save of this process clears the flag; reading it any later is a race whose
        // loser re-adopts recovered pages as if their classification were known.
        val manifestWasStale = store.manifestIsStale()
        val loaded = store.loadSession()
        // Start the off-main session writer first, so any persist() during restore is handled off the UI thread.
        viewModelScope.launch(sessionWriterDispatcher) {
            for (operation in storeChannel) {
                when (operation) {
                    is StoreOperation.Save -> operation.snapshot.let { snap ->
                        // W23.m8 — the writer is the only place that can tell a published snapshot from a
                        // lost one, so it is the only place that can say so. Conflation makes this
                        // self-correcting: a later snapshot that lands clears a flag an earlier one raised.
                        val remainingCleared = deleteRemainingFiles(snap.clearedFiles)
                        val durable = store.save(
                            snap.items, snap.seq, snap.nextId, snap.group, snap.pendingTag, snap.ended,
                            remainingCleared.map { it.path }
                        )
                        val saved = if (durable) SavedSession(snap) else null
                        withContext(Dispatchers.Main) {
                            if (!isClearing) {
                                val remainingSet = remainingCleared.toSet()
                                snap.clearedFiles.forEach { if (it !in remainingSet) pendingClearedFiles.remove(it) }
                                sessionNotSaved = !durable || pendingClearedFiles.isNotEmpty()
                                if (saved != null) resumeSavedWork(saved)
                            }
                        }
                    }
                    is StoreOperation.Clear -> {
                        // Clear is ordered after any save already in progress. Wait for every cancelled
                        // upload before deleting its source, then remove the manifest. Captures/persists stay
                        // gated until this barrier completes, so no older save can resurrect the session.
                        operation.sessionJobs.forEach { it.cancelAndJoin() }
                        val surviving = deleteRemainingFiles(operation.files)
                        // S-266: only drop the manifest once every cleared JPEG is actually gone. If a JPEG
                        // survived removal, persist it in clearedFiles so a relaunch finishes removing it and
                        // never adopts it as an untracked orphan; keep sessionNotSaved true until it is gone.
                        val cleared = if (surviving.isEmpty()) {
                            // Drops the staleness flag with the manifest (W23.m8). False only when the folder
                            // refused the delete; the warning then stays and the retry saves over it (S-224).
                            store.clear()
                        } else {
                            val snap = operation.emptySnapshot
                            store.save(
                                snap.items, snap.seq, snap.nextId, snap.group, snap.pendingTag, snap.ended,
                                surviving.map { it.path }
                            )
                            false
                        }
                        withContext(Dispatchers.Main) {
                            inFlightUploads.clear()
                            uploadJobs.clear()
                            segmentJobs.clear()
                            pendingClearedFiles.clear()
                            pendingClearedFiles.addAll(surviving)
                            isClearing = false
                            statusMessage = ""
                            // Nothing is left to have failed to save — a warning about the cleared session
                            // would only be about state that no longer exists, unless its file or a cleared
                            // JPEG is still on disk.
                            sessionNotSaved = !cleared
                            sendStatusReport()   // ordered zero after any pre-Clear heartbeat
                        }
                    }
                }
            }
        }
        viewModelScope.launch(Dispatchers.IO) {
            for (snap in statusChannel) {
                val status = prefs.nextPhoneStatus(snap.pending) ?: continue
                val delivered = runCatching { snap.client.reportStatus(status) }.getOrDefault(false)
                if (delivered && snap.client is UsbAccessoryTransport) {
                    withContext(Dispatchers.Main) {
                        if (snap.client === client && snap.attachment == usbAttachment && usbConnected && !usbDrainReady) {
                            usbDrainReady = true
                            resumeUploads()
                        }
                    }
                }
            }
        }
        // Crash resilience: restore any prior session before resuming uploads.
        loaded.snapshot?.let { r ->
            // Put interrupted sends back in the pending queue before cable drain starts. Preserve deferred
            // resends before pruning too: the last save can still say UPLOADED while corrected metadata is due.
            items.addAll(r.items.map { it.normalizeForRestore() })
            // A stale file's counter can lag seqs already sent to the group it restores as current; skip
            // past them before anything is adopted or shot (W40.fix-android-stale-seq).
            seqCounter = seqAfterRestore(r.seq, manifestWasStale)
            nextId = r.nextId
            r.groupId?.let { currentGroupId = it }
            savedSession = SavedSession(SaveSnapshot(r.items, r.seq, r.nextId, currentGroupId,
                r.pendingTagGroupId, r.endedSegments))
            // Restore segments ended-but-not-yet-acked so their completion signal is re-sent below (each
            // still gated on all its pages being uploaded), even across an app kill.
            r.endedSegments.forEach { endedSegments[it.group] = SegTags(it.quality, it.year, it.month, it.seqs) }
            // S-226: a page the Mac never received whose photo is gone can never arrive, so it leaves its roster
            // as a delete would; otherwise the Mac waits for it until Finish forces the group closed. The send
            // waits for the amended roster to be saved, like any other roster edit (saved after the prune below).
            val rosters = endedSegments.toMap()
            r.missing.filter { it.state != UploadState.UPLOADED }.forEach(::withdrawFromEndedSegment)
            val rosterWithdrawn = endedSegments != rosters
            // Items confirmed on the Mac before a crash are durably safe there — drop them so the phone
            // shows only what still needs sending. EXCEPT document pages still in the current (un-ended)
            // segment: those streamed as shot but aren't tagged yet (tags apply at End segment), so keep
            // them so the operator can finish + tag the recovered segment.
            items.filter { it.state == UploadState.UPLOADED && !it.needsResend &&
                !(it.type == GroupType.DOCUMENT && it.groupId == currentGroupId) }.toList().forEach { i ->
                runCatching { i.file.delete() }; items.remove(i)
            }
            if (items.isNotEmpty()) statusMessage = "Restored ${items.size} photo(s) from last session"
            // S-253: name what is gone, with iOS's count and wording (CaptureQueue.restore's `missing`).
            val lost = r.missing.count { it.state != UploadState.UPLOADED || it.needsResend }
            if (lost > 0) {
                restoreWarning = "$lost photo${if (lost == 1) "" else "s"} from the last session " +
                    "${if (lost == 1) "is" else "are"} no longer on this phone and never reached the Mac. " +
                    "Retake ${if (lost == 1) "it" else "them"} if the document is still at hand."
            }
            // Restore the sheet target independently of the active capture group. Review can open the
            // sheet for a held recovery group while the current document is still open for new shots.
            val tagGroup = r.pendingTagGroupId
            if (tagGroup != null && items.any { it.groupId == tagGroup && it.type == GroupType.DOCUMENT }) {
                pendingTagGroupId = tagGroup
            }
            // S-266: finish removing any cleared JPEGs that survived a previous Clear, and keep any that
            // still cannot be removed out of orphan adoption below.
            var clearedChanged = false
            if (r.clearedFiles.isNotEmpty()) {
                val survivingCleared = deleteRemainingFiles(r.clearedFiles.map(::File))
                pendingClearedFiles.addAll(survivingCleared)
                clearedChanged = survivingCleared.size != r.clearedFiles.size
                if (survivingCleared.isNotEmpty()) sessionNotSaved = true
            }
            // S-254: save after the sheet target is restored (iOS's order), or the amended roster's save drops it.
            if (rosterWithdrawn || clearedChanged) persist()
        }
        // Self-heal orphans: capture files on disk not tracked by the restored session (session.json can
        // lag/corrupt across a crash) would otherwise never be shown, uploaded, or cleaned up. Re-adopt
        // them into a dedicated recovery segment so an un-retakeable image is never silently lost.
        val onDisk = sessionDir.listFiles { f -> f.isFile && f.name.startsWith("img_") }
            ?.sortedBy { it.name } ?: emptyList()
        // A stale or unreadable manifest can leave previously classified photos untracked. Hold them
        // until the operator confirms their type, since the default Document group is only a placeholder.
        val needsReview = manifestWasStale || loaded.unreadable
        val knownPaths = (items.map { it.file.path } + pendingClearedFiles.map { it.path }).toHashSet()
        val adopted = adoptOrphans(onDisk, knownPaths,
            firstId = nextId, firstSeq = seqCounter + 1, groupId = newGroupId(), needsReview = needsReview)
        if (adopted.isNotEmpty()) {
            items.addAll(adopted)
            nextId += adopted.size
            seqCounter += adopted.size
            statusMessage = when {
                loaded.unreadable -> "Couldn't read the previous session. Review the recovered photos before sending."
                manifestWasStale -> "Recovered ${adopted.size} photo(s) whose box/folder wasn't saved — tap Review to tag and send."
                else -> "Recovered ${adopted.size} untracked photo(s)"
            }
            persist()
        }
        // The first queue report must include every recovered photo, including pages held for review.
        resumeUploads()
        startAutoRetry()
    }

    private fun persist() {
        if (isClearing) return
        // The channel keeps the newest waiting snapshot. The writer confirms which state reached
        // disk before the corresponding sends or retirements can proceed.
        val ended = endedSegments.map { (g, t) -> SessionStore.EndedSeg(g, t.quality, t.year, t.month, t.seqs) }
        storeChannel.trySend(StoreOperation.Save(
            SaveSnapshot(items.toList(), seqCounter, nextId, currentGroupId, pendingTagGroupId, ended,
                pendingClearedFiles.toList())))
    }

    private fun deleteRemainingFiles(files: List<File>): List<File> =
        files.filter { file ->
            runCatching { file.delete() }
            file.exists()
        }

    private fun resumeSavedWork(saved: SavedSession) {
        savedSession = saved
        // Each operation rechecks the live queue and can wait again if this write predated an edit.
        pumpUploads()
        val retirements = retirementsWaitingForSave.toSet()
        retirementsWaitingForSave.clear()
        items.filter { it.id in retirements }.forEach(::removeConfirmed)
        val segments = segmentsWaitingForSave.toSet()
        segmentsWaitingForSave.clear()
        // Walk the ended order, not the order they began waiting (S-229): the Mac shows tag cards in arrival order.
        endedSegments.keys.filter { it in segments }.forEach(::trySendSegmentComplete)
    }

    /** Re-enqueue anything not confirmed uploaded. Idempotent on the Mac (same group+seq → replace).
     *  A page whose send from the PREVIOUS pairing is still unwinding is deliberately skipped here (its
     *  guard is still claimed, so only one coroutine ever holds the file — see [OutstandingSends]); that
     *  send returns it to the queue as it finishes. */
    private fun resumeUploads() {
        if (client == null) return
        // Schedule anything not confirmed on the Mac, including pages waiting for a photo slot.
        items.filter { it.state != UploadState.UPLOADED || it.needsResend }.forEach { enqueueUpload(it) }
        // Re-drive any ended segment whose completion signal hasn't been acked (each still gated on all
        // its pages being uploaded), so a reconnect flushes them.
        resendEndedSegments()
        sendStatusReport()   // let the Mac know the current un-sent count as soon as we (re)connect
    }

    /** Background self-heal: periodically re-send failed uploads so an unplug/replug (or any brief
     *  network blip) recovers automatically — no manual Retry needed. Capture keeps working offline;
     *  photos just sit FAILED and flush once the link is back. Cancelled when the VM is cleared. */
    private fun startAutoRetry() {
        viewModelScope.launch {
            while (true) {
                delay(8_000)
                if (sessionNotSaved) persist()
                // Flush anything not confirmed on the Mac — failed uploads and any still-PENDING page
                // (document pages now stream as shot, so a PENDING doc just hasn't reached the Mac yet).
                val needsSend = items.filter {
                    it.state == UploadState.FAILED || it.state == UploadState.PENDING || it.needsResend
                }
                if (client != null) {
                    if (needsSend.isNotEmpty()) needsSend.forEach { enqueueUpload(it) }
                    // Retry any ended segment whose completion signal hasn't been acked (gated on all its
                    // pages being uploaded), so a transient drop at End segment self-heals.
                    resendEndedSegments()
                    // Heartbeat the un-sent count (incl. 0 when drained) so the Mac's "phone still has N to
                    // send" stays fresh even while the phone is idle.
                    sendStatusReport()
                }
            }
        }
    }

    // ---- Pairing ----

    /** Build the transport for an endpoint: HTTP for LAN/USB, the Google Drive relay for cloud. The
     *  cloud transport pulls a fresh Google access token per call via [DriveAuth]. */
    private fun transportFor(ep: MacEndpoint): SegmentTransport =
        when {
            ep.isCloud -> DriveRelayTransport(driveClientForTest ?: DriveClient(token = { driveAuth.accessTokenBlocking() }), ep.token)
            ep.isAoa -> UsbAccessoryTransport(ep, usb)
            else -> MacClient(ep)
        }

    companion object {
        /** Test-only (W49.relay-suspects): the cloud relay's [DriveClient], so a JVM test can run the real view
         *  model and [DriveRelayTransport] against a mock Drive with no Google sign-in. Never set in the app. */
        internal var driveClientForTest: DriveClient? = null
        internal var aoaBulkForTest: (() -> AoaBulkIo?)? = null
    }

    fun setUsbForeground(value: Boolean) {
        val saved = endpoint?.takeIf { it.isAoa }
        if (saved != null) usb.configure(true, saved.token)
        usb.setForeground(value)
    }

    fun usbAttachmentChanged() = usb.reconcile()

    fun selectUsb(value: Boolean) {
        usbSelected = value
        if (!value) {
            usbPairJob?.cancel()
            usbPairJob = null
        }
        val saved = endpoint?.takeIf { it.isAoa }
        usb.configure(value || saved != null, saved?.token)
    }

    fun cancelPairingAttempt() {
        usbPairJob?.cancel()
        usbPairJob = null
    }

    fun retryUsbPermission() = usb.retryPermission()

    private fun connectUsb(ep: MacEndpoint, onResult: (Boolean) -> Unit) {
        if (!usbSelected || ep.isCloud) { onResult(false); return }
        val wired = MacEndpoint("", 0, ep.token, ep.name, "aoa")
        usbPairJob?.cancel()
        usb.configure(true, wired.token)
        val transport = UsbAccessoryTransport(wired, usb)
        usbPairJob = viewModelScope.launch {
            repeat(90) {
                if (usbConnected) {
                    val result = withContext(Dispatchers.IO) { transport.reachability() }
                    if (result == Reachability.OK) {
                        retirePreviousPairing()
                        endpoint = wired
                        client = transport
                        prefs.saveEndpoint(wired)
                        sendStatusReport()
                        resendEndedSegments()
                        onResult(true)
                        return@launch
                    }
                    statusMessage = "Live Capture did not answer. Check the Mac and scan its current QR."
                    onResult(false)
                    return@launch
                }
                if (usbStatus.startsWith("The QR does not match") || usbStatus.startsWith("USB access was denied")) {
                    onResult(false)
                    return@launch
                }
                delay(100)
            }
            onResult(false)
        }
    }

    fun connect(host: String, port: Int, token: String, name: String = "Mac", onResult: (Boolean) -> Unit) {
        val ep = MacEndpoint(host, port, token, name)
        cancelPairingAttempt()
        usbPairJob = viewModelScope.launch {
            val r = withContext(Dispatchers.IO) { MacClient(ep).reachability() }
            if (r == com.archiveprocessor.capture.net.Reachability.OK) {
                retirePreviousPairing()   // W23.m1: the Mac we were paired with owns nothing from here on
                endpoint = ep
                client = transportFor(ep)
                prefs.saveEndpoint(ep)
                statusMessage = ""   // connection status is owned by the endpoint-bound header; don't duplicate it here (re-pair showed two lines)
                resumeUploads()
            } else {
                // Name the cause + the fix, so the operator isn't left staring at a dead scanner.
                statusMessage = when (r) {
                    com.archiveprocessor.capture.net.Reachability.UNREACHABLE ->
                        "Can't reach the Mac at $host:$port. This Wi-Fi may block device-to-device connections (common on public / guest / hotel Wi-Fi). Try a personal hotspot (join both devices to it), a USB cable, or check Live Capture is running on the Mac."
                    com.archiveprocessor.capture.net.Reachability.REFUSED ->
                        "Reached the network but nothing is listening at $host:$port — is Live Capture started on the Mac?"
                    com.archiveprocessor.capture.net.Reachability.UNAUTHORIZED ->
                        "Reached the Mac but the pairing code was rejected — re-scan the QR (it may be stale)."
                    else -> "Could not reach $host:$port"
                }
            }
            onResult(r == com.archiveprocessor.capture.net.Reachability.OK)
        }
    }

    fun connectFromQr(payload: String, wired: Boolean, onResult: (Boolean) -> Unit) =
        connectFromQr(payload, debugging = wired, accessory = false, onResult = onResult)

    fun connectFromQr(payload: String, debugging: Boolean, accessory: Boolean, onResult: (Boolean) -> Unit) {
        val ep = MacEndpoint.fromQrPayload(payload)
        if (ep == null) { onResult(false); return }
        if (accessory) { connectUsb(ep, onResult); return }
        if (!debugging && !ep.hasHost) {
            statusMessage = "This Mac has no network address, so Wi-Fi can't reach it. Use Wired (USB cable) or Cloud."
            onResult(false); return
        }
        // Wired: reach the Mac at 127.0.0.1 over the adb-reverse tunnel; keep the QR's port + token.
        val host = if (debugging) "127.0.0.1" else ep.host
        connect(host, ep.port, ep.token, ep.name, onResult)
    }

    /** Finish cloud pairing after a successful Google sign-in (the UI drives sign-in, since it needs an
     *  Activity). No HTTP reachability probe: the first postPhoto resolves the Mac's Drive folder + epoch,
     *  and if the Mac's cloud session isn't up yet the upload simply stays FAILED and auto-retries — the
     *  never-lose contract holds, so nothing is ever dropped waiting for the Mac. */
    fun connectCloud(ep: MacEndpoint, onResult: (Boolean) -> Unit) {
        cancelPairingAttempt()
        usbPairJob = viewModelScope.launch {
            retirePreviousPairing()   // W23.m1: the Mac we were paired with owns nothing from here on
            endpoint = ep
            client = transportFor(ep)
            prefs.saveEndpoint(ep)
            statusMessage = "Cloud relay ready — uploading to Google Drive"
            resumeUploads()
            onResult(true)
        }
    }

    fun disconnect() {
        // Best-effort: tell the Mac we're re-pairing so it re-shows the QR (there's no persistent
        // connection for it to notice the drop). Fire before clearing the client; ignore failure.
        val old = endpoint
        if (old?.isAoa == true) usb.disconnect(old)
        else client?.let { c -> viewModelScope.launch { withContext(Dispatchers.IO) { runCatching { c.sessionDisconnect() } } } }
        retirePreviousPairing()
        prefs.clearEndpoint()
        endpoint = null
        selectUsb(false)
    }

    /** W23.m1 — hand ownership of the queue to the next endpoint. Rotating the generation invalidates every
     *  outstanding send: an acknowledgement arriving afterwards can no longer confirm a page, so it can
     *  never license deleting the phone's only copy, and each dead send returns its page to the queue as it
     *  unwinds. Cancelling stops those sends from uploading to a Mac that is no longer the destination —
     *  best-effort, since a blocking POST already on the wire runs to completion (which is exactly why the
     *  generation check, not the cancel, is what makes this safe). The reads and the cancels share one
     *  main-thread turn, so a send started by the new endpoint can't be caught by them. */
    private fun retirePreviousPairing() {
        pairing.rotate()
        client = null
        waitingUploadIds.clear()
        (uploadJobs.values + segmentJobs.values).distinct().forEach { it.cancel() }
    }

    // ---- Capture ----

    class CaptureRequest internal constructor(internal val generation: Long, internal val type: GroupType, val file: File)

    /** Reserve the current document until CameraX delivers its result on the main thread. */
    fun beginCapture(type: GroupType): CaptureRequest? {
        val generation = captureStartToken(sessionGeneration, isClearing)
        if (generation == null) {
            statusMessage = "Still clearing the previous session — try the photo again."
            return null
        }
        if (pendingTagGroupId != null) return null
        if (type == GroupType.DOCUMENT) pendingDocumentCaptures++
        return CaptureRequest(generation, type, newCaptureFile())
    }

    fun completeCapture(request: CaptureRequest, error: String? = null) {
        val file = request.file
        if (!captureTokenIsCurrent(request.generation, sessionGeneration, isClearing)) {
            // CameraX may have written this file after Clear gathered the files it knew about.
            runCatching { file.delete() }
            return
        }
        if (request.type == GroupType.DOCUMENT) pendingDocumentCaptures--
        if (error != null) {
            runCatching { file.delete() }
            captureError = error
        } else if (request.type == GroupType.DOCUMENT) {
            addDocumentPhoto(file)
        } else {
            captureMarker(file, request.type)
        }
    }

    // UUID (not just a millisecond timestamp): two captures in the same millisecond must not resolve to
    // the same path, or CameraX would overwrite the first image and one archival page would be lost.
    fun newCaptureFile(): File = File(sessionDir, "img_${System.currentTimeMillis()}_${UUID.randomUUID()}.jpg")

    /** Main shutter: add a page to the current document segment and stream it to the Mac immediately. */
    fun addDocumentPhoto(file: File) {
        if (isClearing) {
            runCatching { file.delete() }
            statusMessage = "Still clearing the previous session — try the photo again."
            return
        }
        clearSelection()
        seqCounter += 1
        val item = CapturedItem(id = nextId++, file = file, groupId = currentGroupId, seq = seqCounter, type = GroupType.DOCUMENT)
        items.add(item)
        val n = items.count { it.groupId == currentGroupId && it.type == GroupType.DOCUMENT }
        statusMessage = "Document · $n page${if (n == 1) "" else "s"}"
        persist()
        // Stream the page to the Mac immediately (DATA SAFETY: a segment can be hundreds of photos, so no
        // page waits for "End segment" — a crash/drop before then must never lose an already-shot page).
        // The icon stays in the strip until End segment (removeConfirmed keeps current-group docs) so the
        // operator watches the segment grow; End segment then sends the segment-complete signal + tags.
        enqueueUpload(item)
    }

    /** Box/Folder: a single-image marker (never a multi-page segment) — its own group; uploads now. */
    private fun captureMarker(file: File, type: GroupType) {
        if (isClearing) {
            runCatching { file.delete() }
            statusMessage = "Still clearing the previous session — try the photo again."
            return
        }
        clearSelection()
        seqCounter += 1
        val item = CapturedItem(id = nextId++, file = file, groupId = newGroupId(), seq = seqCounter, type = type)
        items.add(item)
        statusMessage = if (type == GroupType.BOX) "Box captured" else "Folder captured"
        persist()
        enqueueUpload(item)
        flash(if (type == GroupType.BOX) "Box → Mac" else "Folder → Mac")
    }

    fun reportCaptureError(message: String) {
        statusMessage = message
    }

    /** Long-press a page thumbnail to toggle a per-page Q3 override. */
    fun toggleQ3(itemId: Long) {
        val i = items.indexOfFirst { it.id == itemId }
        if (i < 0) return
        val it = items[i]
        // Persist the page as pending even if the connection or a busy cable prevents an immediate resend.
        val state = if (it.state == UploadState.UPLOADED) UploadState.PENDING else it.state
        val updated = it.copy(quality = if (it.quality == "Q3") null else "Q3", state = state)
        items[i] = updated
        persist()
        // The page may already be on the Mac (pages stream as shot) — re-send it so the Q3 override lands
        // (idempotent group+seq replace). The segment-complete signal carries only the group's quality,
        // so a per-page Q3 must ride the photo itself. If it's still UPLOADING, defer via needsResend so
        // the toggle isn't dropped (the completion handler re-sends with the current value).
        resendOrEnqueue(updated)
    }

    /** Re-send a just-changed item. Defer while an upload is settling or a delete still owns the JPEG.
     *  If the delete keeps the photo, its requeue sends the current metadata. */
    private fun resendOrEnqueue(item: CapturedItem) {
        if (item.id in deletingItems || inFlightUploads.contains(item.id)) {
            markNeedsResend(item.id)
        } else {
            enqueueUpload(item)
        }
    }

    /** Return a page to the queue after a send that the pairing outlived (W23.m1): PENDING with no stale
     *  resend marker, which is the state both [resumeUploads] and the auto-retry loop act on. Not a bare
     *  state flip — [prepareDeferredResend] also clears a marker set while that dead send was in flight,
     *  so the page is re-sent once, carrying its CURRENT fields, to the endpoint paired now. */
    private fun markSendableAgain(id: Long) {
        val i = items.indexOfFirst { it.id == id }
        if (i < 0) return
        if (items[i].state == UploadState.PENDING && !items[i].needsResend) return
        items[i] = items[i].prepareDeferredResend()
        persist()
        sendStatusReport()   // the newly paired Mac must count this page again — it still has to receive it
    }

    private fun markNeedsResend(id: Long) {
        val i = items.indexOfFirst { it.id == id }
        if (i >= 0 && !items[i].needsResend) { items[i] = items[i].copy(needsResend = true); persist() }
    }

    /** Also drops any waiting delete confirmation: whatever cleared the selection (a new capture, a
     *  reclassify, a Clear, the page leaving for the Mac) has invalidated the dialog's subject. */
    private fun clearSelection() { selectedItemId = null; armed = false; pendingDeleteId = null }

    /** Show a brief transfer banner (auto-clears after a couple of seconds). */
    private fun flash(message: String) {
        transferFlash = message
        flashJob?.cancel()
        flashJob = viewModelScope.launch { delay(2500); transferFlash = null }
    }

    /** Tap cycle on a thumbnail: select → arm (show X) → delete. */
    fun tapItem(id: Long) {
        when {
            selectedItemId != id -> { selectedItemId = id; armed = false }
            !armed -> armed = true
            else -> deleteItem(id)
        }
    }

    /** Third tap on an armed thumbnail. A page the Mac has already confirmed still goes immediately — its
     *  bytes are durably on the Mac. Anything else exists ONLY here, so it stops for a confirmation. */
    fun deleteItem(id: Long) {
        val i = items.indexOfFirst { it.id == id }
        if (i < 0) { clearSelection(); return }
        if (requiresDeleteConfirmation(items[i])) { pendingDeleteId = id; return }
        performDelete(id, retireToGallery = false)
    }

    /** Confirmation dismissed / Cancel — nothing is destroyed and the thumbnail stays armed. */
    fun cancelPendingDelete() { pendingDeleteId = null }

    /** Confirmation dialog action. [retireToGallery] copies the photo into the phone's shared gallery
     *  (Pictures/Archive Capture) first and removes it only once that copy is written; false is the
     *  operator explicitly choosing "Delete permanently". */
    fun confirmDelete(retireToGallery: Boolean) {
        val id = pendingDeleteId ?: return
        pendingDeleteId = null
        performDelete(id, retireToGallery)
    }

    /** Destroy one capture, safely. The item's upload is cancelled AND JOINED before the bytes go away
     *  (see [retireCapture]): the upload coroutine opens the file itself, so a delete that wins that race
     *  is the one way this app can lose a page with no copy anywhere — not on the phone, not on the Mac.
     *  Runs off the main thread because the gallery copy is real file I/O. */
    private fun performDelete(id: Long, retireToGallery: Boolean) {
        val i = items.indexOfFirst { it.id == id }
        if (i < 0) { clearSelection(); return }
        if (!deletingItems.add(id)) return   // a delete for this page is already running
        val target = items[i]
        val job = uploadJobs[id]
        val app = getApplication<Application>()
        clearSelection()                     // un-arm now: the X must not stay tappable during the join
        if (retireToGallery) statusMessage = "Saving a copy to your gallery…"
        else if (job != null) statusMessage = "Stopping the transfer…"
        viewModelScope.launch {
            val outcome = try {
                retireCapture(job, target.file,
                    retire = if (retireToGallery) { f -> PhoneBackup.saveJpegToGallery(app, f) } else null)
            } finally {
                // Releasing and handling the outcome share one main-thread turn. A kept photo can enqueue again.
                deletingItems.remove(id)
            }
            if (isClearing) return@launch   // Clear took the whole session while we were joining
            when (outcome) {
                DeleteOutcome.KEPT_RETIRE_FAILED -> {
                    if (requeueAfterKeptDelete(id)) {
                        statusMessage = "Couldn't save a copy to your gallery — the photo was kept. " +
                            "Try \"Save to phone\", then delete again."
                    } else {
                        // S-228: the upload landed before the cancel did, so the page leaves the phone as any
                        // confirmed page does (iOS performDelete).
                        val kept = items.firstOrNull { it.id == id }
                        kept?.let(::removeConfirmed)
                        statusMessage = "Couldn't save a copy to your gallery. The Mac already has this photo." +
                            if (kept?.type == GroupType.DOCUMENT && kept.groupId == currentGroupId)
                                " It leaves the phone when you end the segment." else ""
                    }
                }
                DeleteOutcome.RETIRED_TO_GALLERY -> {
                    removeDeleted(id, target.file)
                    statusMessage = "Copied to your gallery (Pictures/Archive Capture) and removed"
                }
                DeleteOutcome.DELETED -> {
                    removeDeleted(id, target.file)
                    statusMessage = uploadSummary()
                }
            }
        }
    }

    /** Drop a just-deleted capture from the model. Guarded by identity (id AND file) like
     *  [removeConfirmed], so a delete that raced a Clear can never evict a different, newer photo. */
    private fun removeDeleted(id: Long, file: File) {
        val i = items.indexOfFirst { it.id == id && it.file == file }
        if (i >= 0) {
            val removed = items.removeAt(i)
            // Deleting a confirmed copy from the phone leaves its received page in the segment.
            if (removed.state != UploadState.UPLOADED) withdrawFromEndedSegment(removed)
        }
        if (selectedItemId == id) clearSelection()
        persist()
        resendEndedSegments()
        sendStatusReport()   // the Mac's "phone still has N to send" must not keep counting this page
    }

    /** A delete that ended up KEEPING the photo still cancelled its upload to get there — put it back in
     *  the queue, or the page would sit in UPLOADING forever (auto-retry only re-sends PENDING/FAILED).
     *  [prepareDeferredResend] rather than a bare state flip, so a page carrying a stale metadata marker
     *  re-sends its CURRENT fields exactly once instead of twice. False when the page is gone or the Mac
     *  already confirmed it, so there is nothing to re-send. */
    private fun requeueAfterKeptDelete(id: Long): Boolean {
        val i = items.indexOfFirst { it.id == id }
        if (i < 0) return false
        // If the upload actually landed before the cancel did, the Mac already has it — don't re-send.
        if (!requiresDeleteConfirmation(items[i])) return false
        val restored = items[i].prepareDeferredResend()
        items[i] = restored
        persist()
        enqueueUpload(restored)
        return true
    }

    /** A photo confirmed received by the Mac is durably safe there, so remove it from the phone
     *  (frees storage; keeps the strip showing only in-flight/queued pages, never a growing pile). */
    private fun removeConfirmed(item: CapturedItem) {
        if (item.id in deletingItems) return
        // Guard by identity + state so a stale delayed-removal can never delete a different/newer photo
        // that reused this id (e.g. after Clear resets the id counter) — only the same, still-UPLOADED file.
        val i = items.indexOfFirst { it.id == item.id && it.file == item.file }
        if (i < 0) return
        val current = items[i]
        if (current.state != UploadState.UPLOADED || current.needsResend) return
        // Document pages stream to the Mac as shot, but their icons stay in the strip until "End segment"
        // (while they're still in the current, un-ended group) so the operator sees the segment growing.
        // Markers (complete 1-photo segments) leave as soon as they're confirmed.
        if (current.type == GroupType.DOCUMENT && current.groupId == currentGroupId) return
        if (savedSession?.allowsRetirement(current) != true) {
            retirementsWaitingForSave.add(current.id)
            return
        }
        runCatching { current.file.delete() }
        items.removeAt(i)
        if (selectedItemId == item.id) clearSelection()
        persist()
    }

    /** Reclassify the selected photo as a single-image box/folder marker (own group) and upload it. */
    fun reclassifySelected(type: GroupType) {
        val id = selectedItemId ?: return
        val i = items.indexOfFirst { it.id == id }
        if (i >= 0) {
            val original = items[i]
            val oldGroupId = original.groupId
            // Build the full reclassify chain (SPEC A3): G→H→I carries "G,H" so the Mac tombstones
            // every prior group, not just the immediate predecessor. Append the old group to any
            // existing chain. Persisted on the item so retry/resume/autoRetry keep sending it.
            val chain = original.replacesGroupId?.let { "$it,$oldGroupId" } ?: oldGroupId
            // Choosing Box or Folder supplies the classification this recovered photo was waiting for.
            val updated = original.copy(type = type, groupId = newGroupId(), quality = null,
                state = UploadState.PENDING, replacesGroupId = chain,
                needsReview = original.needsReview && type == GroupType.DOCUMENT)
            withdrawFromEndedSegment(original)
            items[i] = updated
            clearSelection()
            persist()
            // Parity with capturing a fresh Box/Folder marker (captureMarker flashes both): the reclassify
            // path was the silent one, so a re-tagged Box gave no confirmation. Display-only banner; the
            // upload/queue/protocol below is unchanged.
            flash(if (type == GroupType.BOX) "Box → Mac" else "Folder → Mac")
            // Tell the Mac to drop the old (oldGroupId, seq) copy if it already has it (idempotent no-op
            // otherwise). If the page's original upload is still in flight, defer via needsResend — the
            // in-flight guard would otherwise swallow this re-enqueue and the reclassify would never send.
            resendOrEnqueue(updated)
        }
    }

    // ---- Grouping / finalize ----

    /** Amend the saved roster on an explicit edit or a photo lost before a relaunch. Received pages pruned
     *  from [items] still belong to it. */
    private fun withdrawFromEndedSegment(page: CapturedItem) {
        val tags = endedSegments[page.groupId] ?: return
        val seqs = tags.seqs?.split(',') ?: return
        val withdrawnSeq = page.seq.toString()
        val remaining = seqs.filterNot { it == withdrawnSeq }
        if (remaining.size == seqs.size) return
        if (remaining.isEmpty()) endedSegments.remove(page.groupId)
        else endedSegments[page.groupId] = tags.copy(seqs = remaining.joinToString(","))
    }

    /** Finish the current document segment → show its tag sheet, then start a fresh document segment. */
    fun finishDocumentSegment() {
        if (!canEndDocumentSegment) return
        // Any doc page in the current group means there's a segment to tag — regardless of upload state.
        // (Pages stream as shot, so by End segment they're usually already UPLOADED; checking == PENDING
        // here would suppress the tag sheet once uploads finish and skip the segment-complete signal.)
        val hasDocs = items.any { it.groupId == currentGroupId && it.type == GroupType.DOCUMENT }
        if (hasDocs) { pendingTagGroupId = currentGroupId; persist() }
        else {
            // Feedback: tapping End segment with nothing captured yet was silent (looked broken). Tell the
            // operator instead of quietly rotating an empty group.
            statusMessage = "No pages in this segment yet — capture a page first."
            startNewGroup()
        }
    }

    /** Tag sheet → "Apply & continue" or "Skip" (Skip passes nulls): apply the optional pre-fill tags
     *  and end the current document segment. */
    fun applyTagsAndContinue(quality: String?, year: Int?, month: Int?) = finalizeSegment(quality, year, month)

    /** W23.m8 — how many recovered pages are still held awaiting classification, and which segment they are
     *  in. Derived from the items rather than stored, so the hold survives a further kill exactly as the
     *  per-item flag does; two successive stale launches leave two held segments, reviewed one at a time. */
    val heldForReviewCount: Int get() = items.count { it.needsReview }
    private val heldReviewGroupId: String? get() = items.firstOrNull { it.needsReview }?.groupId
    val canReviewRecoveredPhotos: Boolean get() = heldReviewGroupId?.let(::canTagGroup) == true

    private fun canTagGroup(group: String): Boolean =
        group != currentGroupId || pendingDocumentCaptures == 0

    /** W23.m8 — "Review": open the ordinary tag sheet on the held recovery segment, so the operator supplies
     *  the classification the failed save lost. Applying (or deliberately skipping) tags is what releases
     *  those pages to the Mac — see [finalizeSegment]. There is no path that releases them silently. */
    fun reviewRecoveredPhotos() {
        val group = heldReviewGroupId?.takeIf(::canTagGroup) ?: return
        pendingTagGroupId = group
        persist()
    }

    /** Tag sheet → "Cancel — keep shooting": the operator tapped End segment by mistake. Close the sheet
     *  WITHOUT ending the segment, so the current group stays open and further pages keep accumulating in
     *  the same document (nothing is sent, nothing is stranded). Gesture-dismiss of the sheet is disabled
     *  (see CaptureScreen), so this is only reached by the explicit Cancel button. */
    fun cancelTagSheet() {
        pendingTagGroupId = null
        persist()
    }

    /** End the current document segment. Its pages are queued as they are taken; stamp the optional
     *  pre-fill tags (so any not-yet-uploaded page carries them), open the next segment, and record the
     *  segment as "ended, awaiting Mac ack". The completion signal — which is what makes the Mac present
     *  this segment's tag card — is then emitted once ALL its pages are confirmed uploaded (never for a
     *  partial segment), and retried until acked. */
    private fun finalizeSegment(quality: String?, year: Int?, month: Int?) {
        val gid = pendingTagGroupId?.takeIf(::canTagGroup) ?: return
        pendingTagGroupId = null            // FIRST (mirrors iOS, where the sheet's dismiss-binding re-fires on nil)
        year?.let { prefs.noteYear(it) }
        val pages = items.count { it.groupId == gid && it.type == GroupType.DOCUMENT }
        val toUpload = mutableListOf<CapturedItem>()
        for (i in items.indices) {
            val it = items[i]
            if (it.groupId == gid && it.type == GroupType.DOCUMENT) {
                // Stamp the segment's tags so any page still waiting to upload carries them
                // when it uploads; already-uploaded pages get the tags via the segment-complete signal.
                // W23.m8: applying the sheet confirms these recovered photos are document pages.
                val stamped = it.copy(quality = it.quality ?: quality, year = year, month = month,
                    needsReview = false)
                items[i] = stamped
                if (stamped.state != UploadState.UPLOADED) toUpload.add(stamped)
            }
        }
        // Rotate only when the segment just finalized IS the open one. Every pre-existing caller finalizes
        // the current group, so this is unchanged for them — but a held recovery segment (W23.m8) is
        // reviewed while a restored in-progress segment is still open, and rotating there would abandon the
        // segment the operator is still shooting into.
        // Publish the group rotation and ended roster together.
        if (gid == currentGroupId) currentGroupId = newGroupId()
        // SPEC A5: snapshot page seqs at End-segment so the Mac can verify all pages arrived.
        val seqs = items.filter { it.groupId == gid && it.type == GroupType.DOCUMENT }
            .joinToString(",") { it.seq.toString() }.ifEmpty { null }
        endedSegments[gid] = SegTags(quality, year, month, seqs)
        persist()
        toUpload.forEach(::enqueueUpload)
        // Already-uploaded pages are done (bytes on the Mac; tags via the signal) → they leave the strip now.
        items.filter { it.groupId == gid && it.type == GroupType.DOCUMENT && it.state == UploadState.UPLOADED }
            .toList().forEach { removeConfirmed(it) }
        sendStatusReport()                  // keep Finish waiting while End segment is saved and sent
        trySendSegmentComplete(gid)         // sends now iff all pages already uploaded; else deferred to upload/retry
        // Feedback (display only): a persistent status line + the transient banner so ending a segment is
        // never silent. This changes NOTHING about what End segment sends to the Mac (the completion signal
        // + tags above are untouched).
        statusMessage = "Segment ended · $pages page${if (pages == 1) "" else "s"}"
        if (pages > 0) flash("Segment → Mac · $pages page${if (pages == 1) "" else "s"}")
    }

    /** Emit a group's segment-complete signal — but ONLY once every page of that group is confirmed
     *  uploaded, so the Mac never completes a partial segment (a late page would otherwise be dropped from
     *  the segment's live output). If pages are still in flight this is a no-op; the upload-success path
     *  and the auto-retry loop call it again. Dropped from [endedSegments] only on a true ack. */
    private fun trySendSegmentComplete(group: String) {
        val tags = endedSegments[group] ?: return
        val c = client ?: return
        if (c is UsbAccessoryTransport && (!usbConnected || segmentJobs.isNotEmpty())) return
        // A moved page may have an old copy on the Mac. Wait for the replacement receipt so the
        // previous segment cannot be completed while that copy still belongs to it.
        if (items.any { it.state != UploadState.UPLOADED &&
                (it.groupId == group || it.replacesGroupId?.split(',')?.contains(group) == true) }) return
        if (savedSession?.ended?.get(group) != SessionStore.EndedSeg(group, tags.quality, tags.year, tags.month, tags.seqs)) {
            segmentsWaitingForSave.add(group)
            return
        }
        val token = pairing.current
        if (!inFlightSegments.claim(group, token)) return   // a send for this group is already running
        val segmentJob = viewModelScope.launch {
            try {
                var ok = false; var attempt = 0
                while (!ok && attempt < 3) {
                    ok = withContext(Dispatchers.IO) { c.segmentComplete(group, tags.quality, tags.year, tags.month, tags.seqs) }
                    attempt++
                }
                // Same ownership rule as the photo upload (W23.m1), same predicate so they can't drift: an
                // ack from a Mac we have since unpaired from must NOT drop the segment — the Mac paired now
                // has never heard of it, and only [endedSegments] would still make it deliver.
                if (sendAck(ok, pairing.isCurrent(token)) == SendAck.CONFIRM) {
                    endedSegments.remove(group)
                    persist()
                    sendStatusReport()
                }
            } finally {
                inFlightSegments.release(group, token)
                segmentJobs.remove(group)
            }
        }
        segmentJobs[group] = segmentJob
    }

    /** Retry every ended-but-unacked segment (each still gated on all its pages being uploaded). */
    private fun resendEndedSegments() {
        if (client == null) return
        endedSegments.keys.toList().forEach { trySendSegmentComplete(it) }
    }

    /** Keep Finish waiting for pending photos and ended segments awaiting acknowledgement. */
    private fun sendStatusReport() {
        val c = client ?: return
        val pending = maxOf(pendingReportCount(items), if (endedSegments.isEmpty()) 0 else 1)
        statusChannel.trySend(StatusSnapshot(c, pending, usbAttachment))
    }

    private fun startNewGroup() {
        currentGroupId = newGroupId()
        persist()
    }

    fun recentYears(): List<Int> = prefs.recentYears()

    // ---- Upload ----

    private fun enqueueUpload(item: CapturedItem) {
        if (client == null || isClearing || inFlightUploads.contains(item.id) ||
            item.id in deletingItems || !isSendable(item)) return
        if (waitingUploadIds.add(item.id) && savedSession?.containsPhoto(item) != true) sendStatusReport()
        pumpUploads()
    }

    private fun pumpUploads() {
        val c = client ?: return
        if (isClearing || !viewModelScope.isActive) return
        val limit = if (c is UsbAccessoryTransport) {
            if (!usbDrainReady) return
            1
        } else 2
        while (uploadJobs.size < limit && waitingUploadIds.isNotEmpty()) {
            val id = waitingUploadIds.first()
            // Use the latest fields and respect any delete or review hold set while this ID waited.
            val item = items.firstOrNull { it.id == id }
            if (item == null || id in deletingItems || !isSendable(item) || !requiresDeleteConfirmation(item)) {
                waitingUploadIds.remove(id)
                continue
            }
            // The writer wakes this queue when it publishes the current photo metadata.
            if (savedSession?.containsPhoto(item) != true) return
            waitingUploadIds.remove(id)
            startUpload(item, c)
        }
    }

    private fun startUpload(item: CapturedItem, c: SegmentTransport) {
        // Stamp this send with the endpoint that owns it. `c` is captured for the whole send, so without
        // the stamp a re-pair mid-upload leaves a coroutine talking to the old Mac with no way to tell.
        val token = pairing.current
        if (!inFlightUploads.claim(item.id, token)) return   // already uploading this id — don't double-send
        // Durable on the item, so retry / resume / autoRetry keep sending X-Replaces until it lands.
        val replaces = item.replacesGroupId
        setState(item.id, UploadState.UPLOADING)
        sendStatusReport()   // reflect a just-captured/enqueued page on the Mac immediately (not only every 8s)
        val uploadJob = viewModelScope.launch {
            var resend = false
            try {
                val bytes = withContext(Dispatchers.IO) { runCatching { item.file.readBytes() }.getOrNull() }
                var ok = false
                if (bytes != null) {
                    var attempt = 0
                    while (!ok && attempt < 3) {
                        ok = withContext(Dispatchers.IO) {
                            c.postPhoto(bytes, item.groupId, item.seq, item.type.wire,
                                item.quality, item.year, item.month, deviceName, replaces)
                        }
                        attempt++
                    }
                }
                // W23.m1 — an acknowledgement is only the CURRENT Mac's to give. If the pairing rotated
                // while this send was in flight (disconnect / re-pair), the endpoint that answered is not
                // the destination any more: recording UPLOADED would both hide the page from the new Mac's
                // queue and license deleting the phone's only copy. Bail out unconfirmed — the `finally`
                // below returns the page to the queue for whichever Mac is paired now.
                if (sendAck(ok, pairing.isCurrent(token)) == SendAck.REQUEUE_STALE) return@launch
                setState(item.id, if (ok) UploadState.UPLOADED else UploadState.FAILED)
                if (ok) {
                    sentCount += 1
                    // A field changed while this upload was in flight (per-page Q3 / reclassify): the bytes
                    // just sent are stale. Re-send with the CURRENT fields instead of confirming — do NOT
                    // removeConfirmed (that would drop the photo having sent only the old value). The
                    // re-enqueue runs AFTER finally releases the in-flight guard so enqueueUpload can re-add
                    // the ID (previously it launched inside try, where inFlightUploads still held the old ID,
                    // causing the re-enqueue to silently no-op).
                    val cur = items.firstOrNull { it.id == item.id }
                    if (cur != null && cur.needsResend) {
                        val i = items.indexOfFirst { it.id == item.id }
                        if (i >= 0) {
                            // Clear the marker AND return to PENDING in one list replacement before the
                            // heartbeat below. There is never a visible UPLOADED/no-marker drained window.
                            val pendingResend = items[i].prepareDeferredResend()
                            items[i] = pendingResend
                            persist()
                            resend = true
                        }
                    } else {
                        // Confirmed durably on the Mac → drop it from the phone shortly after (the brief delay
                        // lets the strip animate it out), so photos transfer in segments instead of piling up.
                        viewModelScope.launch { delay(650); removeConfirmed(item) }
                        // If this was the last outstanding page of an ended segment, its completion signal was
                        // gated waiting for this upload — try it now (no-op if other pages are still in flight).
                        if (replaces != null) resendEndedSegments()
                        else trySendSegmentComplete(item.groupId)
                    }
                }
                statusMessage = uploadSummary()
                sendStatusReport()   // reflect the new un-sent count promptly (this upload just settled)
            } finally {
                // Release only OUR claim: a send belonging to a retired pairing must never free the guard
                // the current endpoint's send is holding. Both removals are in one main-thread turn (no
                // suspension between them), so no newer send can be registered in the gap.
                val wasOurs = inFlightUploads.release(item.id, token)
                uploadJobs.remove(item.id)
                // A send the pairing outlived — a stale ack, or one the re-pair cancelled — would otherwise
                // leave the page UPLOADING, which neither resumeUploads nor the auto-retry loop re-sends.
                // Put it back in the queue so it reaches the Mac that is actually paired now.
                if (wasOurs && !pairing.isCurrent(token)) {
                    markSendableAgain(item.id)
                    resend = true
                }
                if (wasOurs && resend && client != null) waitingUploadIds.add(item.id)
                // A failure yields its slot too. Retry adds that ID at the back on the next tick.
                pumpUploads()
            }
        }
        uploadJobs[item.id] = uploadJob
    }

    fun retryFailed() {
        val failed = items.filter { it.state == UploadState.FAILED }
        if (failed.any { savedSession?.containsPhoto(it) != true }) persist()
        failed.forEach(::enqueueUpload)
    }

    /** Backup: copy every photo still on the phone into the shared gallery (Pictures/Archive Capture), so
     *  the operator can retrieve the originals if they won't transfer to the Mac. Independent of the
     *  transfer queue — these copies survive Clear and a failed session. (On API ≤28 the caller must have
     *  obtained WRITE_EXTERNAL_STORAGE first; on API 29+ no permission is needed.) */
    fun saveToPhone() {
        val app = getApplication<Application>()
        val toSave = items.toList()
        if (toSave.isEmpty()) { statusMessage = "No photos to save"; return }
        statusMessage = "Saving ${toSave.size} photo(s) to your gallery…"
        viewModelScope.launch {
            // Save off-main; collect which items landed in the gallery.
            val savedIds = withContext(Dispatchers.IO) {
                toSave.filter { PhoneBackup.saveJpegToGallery(app, it.file) }.map { it.id }.toHashSet()
            }
            // DISPLAY-ONLY: flag saved thumbnails so they read as "safe on phone", not "failed". This does
            // NOT touch upload state / the queue / dedup — a saved page still uploads (or retries) exactly
            // as before; only the thumbnail's indicator changes.
            var changed = false
            savedIds.forEach { id ->
                val i = items.indexOfFirst { it.id == id }
                if (i >= 0 && !items[i].savedToPhone) { items[i] = items[i].copy(savedToPhone = true); changed = true }
            }
            if (changed) persist()
            val saved = savedIds.size
            statusMessage = if (saved == toSave.size) "Saved $saved photo(s) to your gallery (Pictures/Archive Capture)"
                            else "Saved $saved of ${toSave.size} — some couldn't be written to the gallery"
            flash("Saved $saved to gallery")
        }
    }

    /** Delete every captured photo (files + persisted session) and start a clean session. */
    fun clearSession() {
        if (isClearing) return
        sessionGeneration += 1
        isClearing = true
        pendingDocumentCaptures = 0
        waitingUploadIds.clear()
        savedSession = null
        segmentsWaitingForSave.clear()
        retirementsWaitingForSave.clear()
        val filesToDelete = (items.map { it.file } + pendingClearedFiles).distinct()
        val sessionJobsToJoin = (uploadJobs.values + segmentJobs.values).distinct()
        sessionJobsToJoin.forEach { it.cancel() }
        items.clear()
        endedSegments.clear()
        inFlightSegments.clear()
        inFlightUploads.clear()
        seqCounter = 0
        // Never reuse an id within this ViewModel lifetime: delayed removal/status callbacks from the old
        // session can then never match a new photo, even if they outlive cancellation.
        currentGroupId = newGroupId()
        pendingTagGroupId = null
        clearSelection()
        sentCount = 0
        transferFlash = null
        statusMessage = "Clearing previous session…"
        val emptySnapshot = SaveSnapshot(emptyList(), seqCounter, nextId, currentGroupId, null, emptyList())
        // The conflated writer cannot lose this barrier: persist() is gated by isClearing until Clear
        // completes, and old upload callbacks are cancelled/joined inside the same ordered operation.
        storeChannel.trySend(StoreOperation.Clear(filesToDelete, sessionJobsToJoin, emptySnapshot))
    }

    private fun setState(id: Long, state: UploadState) {
        val i = items.indexOfFirst { it.id == id }
        if (i >= 0) {
            items[i] = items[i].copy(state = state)
            persist()
        }
    }

    private fun uploadSummary(): String {
        val failed = items.count { it.state == UploadState.FAILED }
        val inflight = items.count { it.state == UploadState.PENDING || it.state == UploadState.UPLOADING }
        return buildString {
            if (inflight > 0) append("$inflight queued")
            if (failed > 0) {
                if (isNotEmpty()) append(" · ")
                append("$failed failed")
            }
        }
    }

    override fun onCleared() {
        usb.setForeground(false)
        driveAuth.dispose()   // release AppAuth's Custom Tabs service binding
        super.onCleared()
    }
}
