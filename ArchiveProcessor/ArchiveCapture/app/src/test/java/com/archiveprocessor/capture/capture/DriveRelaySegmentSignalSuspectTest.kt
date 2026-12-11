package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.SessionStore
import com.archiveprocessor.capture.net.DriveClient
import com.archiveprocessor.capture.net.DriveRelayTransportTest
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.RelayObjectFormat
import kotlinx.coroutines.cancel
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.File

/** S-021 and S-190 regressions for Cloud completion writes and saved rosters.
 *  Uses scratch app storage and in-process Drive. */
@RunWith(RobolectricTestRunner::class)
class DriveRelaySegmentSignalSuspectTest {
    private val app = RuntimeEnvironment.getApplication()
    private val token = "TESTTK"
    private val name = "gdoc.segment.json"
    private val store = SessionStore(app)
    private val models = mutableListOf<CaptureViewModel>()

    @After fun tearDown() {
        models.forEach { it.viewModelScope.cancel() }
        CaptureViewModel.driveClientForTest = null
    }

    private fun pair(vm: CaptureViewModel) {
        var paired = false
        vm.connectCloud(MacEndpoint("", 0, token, "Mac", mode = "cloud")) { paired = it }
        waitUntil("cloud pairing") { paired }
    }

    private fun waitUntil(what: String, cond: () -> Boolean) {
        val deadline = System.nanoTime() + 10_000_000_000L
        do {
            shadowOf(Looper.getMainLooper()).idle()
            if (cond()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what")
    }

    /** S-226: an unconfirmed page whose photo is gone at relaunch can never reach the Mac, so it leaves the
     *  roster as a delete would. A received page with a resend pending stays: the Mac holds it. */
    @Test fun pageMissingAtRelaunchLeavesTheSavedCloudSegmentRoster() {
        val drive = DriveRelayTransportTest.MockDrive().apply {
            injectFolder(token)
            injectFile(RelayObjectFormat.EPOCH_MARKER_NAME, token,
                RelayObjectFormat.canonicalJson(mapOf("kind" to "epoch", "token" to token, "epoch" to "EP1")))
        }
        CaptureViewModel.driveClientForTest = DriveClient(drive) { "fake" }
        val dir = File(app.filesDir, "capture").apply { mkdirs() }
        fun page(seq: Int, state: UploadState, needsResend: Boolean = false) = CapturedItem(
            seq.toLong(), File(dir, "img_$seq.jpg"), "gdoc", seq, GroupType.DOCUMENT, quality = "Q2", year = 1968,
            month = 3, state = state, needsResend = needsResend
        )
        // Page 1 was received and pruned; pages 2 (never sent) and 3 (received, resend pending) lost their JPEGs.
        assertTrue(store.save(listOf(page(2, UploadState.PENDING), page(3, UploadState.UPLOADED, needsResend = true)),
            seq = 3, nextId = 4, currentGroupId = "gnext", pendingTagGroupId = null,
            endedSegments = listOf(SessionStore.EndedSeg("gdoc", "Q2", 1968, 3, "1,2,3"))))

        val restored = CaptureViewModel(app).also { models.add(it) }
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1,3" }
        pair(restored)
        waitUntil("Cloud completion marker") { drive.hasName(name) }
        assertEquals("1,3", JSONObject(drive.media(name).single().toString(Charsets.UTF_8)).getString("seqs"))
    }

    @Test fun segmentWhosePagesAreAllMissingAtRelaunchIsDropped() {
        val dir = File(app.filesDir, "capture").apply { mkdirs() }
        val lost = CapturedItem(1L, File(dir, "img_1.jpg"), "gdoc", 1, GroupType.DOCUMENT, state = UploadState.FAILED)
        assertTrue(store.save(listOf(lost), seq = 1, nextId = 2, currentGroupId = "gnext", pendingTagGroupId = null,
            endedSegments = listOf(SessionStore.EndedSeg("gdoc", "Q1", null, null, "1"))))
        CaptureViewModel(app).also { models.add(it) }
        waitUntil("the empty segment leaves the saved session") { store.load()?.endedSegments?.isEmpty() == true }
    }

    @Test fun deletedPageLeavesTheSavedCloudSegmentRoster() = checkEditedRoster(reclassify = false)

    @Test fun reassignedPageLeavesTheSavedCloudSegmentRoster() = checkEditedRoster(reclassify = true)

    private fun checkEditedRoster(reclassify: Boolean) {
        val drive = DriveRelayTransportTest.MockDrive().apply {
            injectFolder(token)
            injectFile(RelayObjectFormat.EPOCH_MARKER_NAME, token,
                RelayObjectFormat.canonicalJson(mapOf("kind" to "epoch", "token" to token, "epoch" to "EP1")))
        }
        CaptureViewModel.driveClientForTest = DriveClient(drive) { "fake" }
        val dir = File(app.filesDir, "capture").apply { mkdirs() }
        fun page(seq: Int, state: UploadState) = CapturedItem(
            seq.toLong(), File(dir, "img_$seq.jpg").apply { writeBytes(byteArrayOf(1, 2, 3)) },
            "gdoc", seq, GroupType.DOCUMENT, state = state
        )
        val retained = page(1, UploadState.UPLOADED)
        val pending = page(2, UploadState.PENDING)
        assertTrue(store.save(listOf(retained, pending), seq = 2, nextId = 3, currentGroupId = "gdoc",
            pendingTagGroupId = null, endedSegments = emptyList()))

        val vm = CaptureViewModel(app).also { models.add(it) }
        vm.finishDocumentSegment()
        vm.applyTagsAndContinue("Q2", 1968, 3)
        waitUntil("ended segment saved and retained page pruned") {
            store.load()?.endedSegments?.singleOrNull()?.seqs == "1,2" && vm.items.none { it.id == retained.id }
        }
        if (reclassify) {
            vm.tapItem(pending.id)
            vm.reclassifySelected(GroupType.BOX)
        } else {
            vm.deleteItem(pending.id)
            vm.confirmDelete(retireToGallery = false)
        }
        waitUntil("page no longer belongs to the old segment on disk") {
            // SessionStore.load skips missing JPEGs, so it can hide a deleted page before the save lands.
            val saved = JSONObject(File(app.filesDir, "session.json").readText()).getJSONArray("items")
            (0 until saved.length()).none { saved.getJSONObject(it).getString("groupId") == "gdoc" }
        }
        vm.viewModelScope.cancel()
        val restored = CaptureViewModel(app).also { models.add(it) }
        pair(restored)
        if (reclassify) {
            val moved = restored.items.single()
            val sidecar = RelayObjectFormat.sidecarName(moved.groupId, moved.seq)
            waitUntil("replacement sidecar") { drive.hasName(sidecar) }
            assertFalse("the Mac must receive the replacement before completing the old group", drive.hasName(name))
            val fp = JSONObject(drive.media(sidecar).single().toString(Charsets.UTF_8)).getString("fp")
            synchronized(drive) {
                drive.injectFile(RelayObjectFormat.receiptName(moved.groupId, moved.seq), token,
                    RelayObjectFormat.canonicalJson(mapOf("kind" to "receipt", "token" to token, "epoch" to "EP1",
                        "group" to moved.groupId, "seq" to moved.seq.toString(), "received" to "true", "fp" to fp)))
            }
        }
        waitUntil("Cloud completion marker") { drive.hasName(name) }
        val meta = JSONObject(drive.media(name).single().toString(Charsets.UTF_8))
        assertEquals("1", meta.getString("seqs"))
        assertEquals("Q2", meta.getString("quality"))
        assertEquals("1968", meta.getString("year"))
        assertEquals("3", meta.getString("month"))
    }

    @Test fun refusedCompletionRetainsTagsAcrossPairingAndRestoresFromDisk() {
        val drive = DriveRelayTransportTest.MockDrive().apply {
            injectFolder(token)
            injectFile(RelayObjectFormat.EPOCH_MARKER_NAME, token,
                RelayObjectFormat.canonicalJson(mapOf("kind" to "epoch", "token" to token, "epoch" to "EP1")))
            failCreate.add(name)
        }
        CaptureViewModel.driveClientForTest = DriveClient(drive) { "fake" }

        // Restore an open document whose page was already confirmed on the Mac.
        val dir = File(app.filesDir, "capture").apply { mkdirs() }
        val page = File(dir, "img_0001.jpg").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        assertTrue(store.save(listOf(CapturedItem(1, page, "gdoc", 1, GroupType.DOCUMENT, state = UploadState.UPLOADED)),
            seq = 1, nextId = 2, currentGroupId = "gdoc", pendingTagGroupId = null, endedSegments = emptyList()))
        val pending = listOf(SessionStore.EndedSeg("gdoc", "Q2", 1968, 3, "1"))
        val vm = CaptureViewModel(app).also { models.add(it) }
        pair(vm)
        vm.finishDocumentSegment()
        assertEquals("gdoc", vm.pendingTagGroupId)
        vm.applyTagsAndContinue("Q2", 1968, 3)
        waitUntil("three refused attempts and a saved pending completion") {
            drive.refusedCreates.size == 3 && store.load()?.endedSegments == pending
        }
        assertFalse(drive.hasName(name))

        vm.disconnect()
        pair(vm)
        waitUntil("another round of refused writes after re-pair") {
            // The first retry tick can run while the old pairing's send is unwinding.
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(1))
            drive.refusedCreates.size >= 6
        }
        assertEquals(pending, store.load()?.endedSegments)
        assertFalse(drive.hasName(name))

        vm.disconnect()
        vm.viewModelScope.cancel()
        drive.failCreate.remove(name)
        pair(CaptureViewModel(app).also { models.add(it) })
        waitUntil("published completion and cleared pending record") {
            drive.hasName(name) && store.load()?.endedSegments?.isEmpty() == true
        }
        val meta = JSONObject(drive.media(name).single().toString(Charsets.UTF_8))
        assertEquals("gdoc", meta.getString("group"))
        assertEquals("1", meta.getString("seqs"))
        assertEquals("Q2", meta.getString("quality"))
        assertEquals("1968", meta.getString("year"))
        assertEquals("3", meta.getString("month"))
    }
}
