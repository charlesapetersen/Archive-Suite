package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.SessionStore
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.File

/** S-253 and S-254: a relaunch whose saved session lists a page that is gone from the phone. Scratch app storage. */
@RunWith(RobolectricTestRunner::class)
class CaptureRestoreMissingTest {
    private val app = RuntimeEnvironment.getApplication()
    private val store = SessionStore(app)
    private val models = mutableListOf<CaptureViewModel>()
    private val dir = File(app.filesDir, "capture").apply { mkdirs() }

    @After fun tearDown() { models.forEach { it.viewModelScope.cancel() } }

    private fun waitUntil(what: String, cond: () -> Boolean) {
        val deadline = System.nanoTime() + 10_000_000_000L
        do {
            shadowOf(Looper.getMainLooper()).idle()
            if (cond()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what")
    }

    private fun page(
        seq: Int,
        group: String,
        state: UploadState,
        onDisk: Boolean,
        needsResend: Boolean = false,
        quality: String? = null
    ) = CapturedItem(
        seq.toLong(), File(dir, "img_$seq.jpg").apply { if (onDisk) writeBytes(byteArrayOf(1, 2, 3)) },
        group, seq, GroupType.DOCUMENT, quality = quality, state = state, needsResend = needsResend
    )

    /** Ended segment "gdoc" lost unsent page 2; the tag sheet was open on "gheld", whose page is still here. */
    private fun relaunch(lost: List<CapturedItem>): CaptureViewModel {
        val held = page(9, "gheld", UploadState.PENDING, onDisk = true)
        assertTrue(store.save(lost + held, seq = 9, nextId = 10, currentGroupId = "gnext",
            pendingTagGroupId = "gheld",
            endedSegments = listOf(SessionStore.EndedSeg("gdoc", "Q2", 1968, 3, "1,2,3"))))
        return CaptureViewModel(app).also { models.add(it) }
    }

    @Test fun lostPageIsNamedToTheOperator() {
        val vm = relaunch(listOf(page(2, "gdoc", UploadState.PENDING, onDisk = false)))
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1,3" }
        assertEquals("1 photo from the last session is no longer on this phone and never reached the Mac. " +
            "Retake it if the document is still at hand.", vm.restoreWarning)
        vm.dismissRestoreWarning()
        assertNull(vm.restoreWarning)
    }

    @Test fun lostPagesAreCountedInThePlural() {
        val vm = relaunch(listOf(page(2, "gdoc", UploadState.PENDING, onDisk = false),
            page(3, "gdoc", UploadState.PENDING, onDisk = false)))
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1" }
        assertEquals("2 photos from the last session are no longer on this phone and never reached the Mac. " +
            "Retake them if the document is still at hand.", vm.restoreWarning)
    }

    @Test fun s286_uploadedMetadataResendDoesNotAskForRetake() {
        val vm = relaunch(listOf(
            page(2, "gdoc", UploadState.UPLOADED, onDisk = false, needsResend = true, quality = "Q3")
        ))
        waitUntil("restored") { vm.items.isNotEmpty() }
        assertEquals(
            "1 photo from the last session already reached the Mac, but its local file is gone so its updated metadata could not be resent. " +
                "Review its tags on the Mac; no retake is needed.",
            vm.restoreWarning
        )
        // S-226 control: confirmed Mac copy stays in the ended segment roster.
        assertEquals("1,2,3", store.load()?.endedSegments?.singleOrNull()?.seqs)
    }

    @Test fun s286_lostAcknowledgmentReportsUnconfirmedReceipt() {
        val vmFailed = relaunch(listOf(page(2, "gdoc", UploadState.FAILED, onDisk = false)))
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1,3" }
        assertEquals(
            "1 photo from the last session is no longer on this phone, and receipt on the Mac could not be confirmed. " +
                "Check the Mac before retaking it.",
            vmFailed.restoreWarning
        )

        val vmUploading = relaunch(listOf(
            page(2, "gdoc", UploadState.UPLOADING, onDisk = false),
            page(3, "gdoc", UploadState.FAILED, onDisk = false)
        ))
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1" }
        assertEquals(
            "2 photos from the last session are no longer on this phone, and receipt on the Mac could not be confirmed. " +
                "Check the Mac before retaking them.",
            vmUploading.restoreWarning
        )
    }

    @Test fun s286_mixedMissingCategoriesAreDistinguished() {
        val vm = relaunch(listOf(
            page(1, "gdoc", UploadState.PENDING, onDisk = false),
            page(2, "gdoc", UploadState.FAILED, onDisk = false),
            page(3, "gdoc", UploadState.UPLOADED, onDisk = false, needsResend = true, quality = "Q3"),
            page(4, "gdoc", UploadState.UPLOADED, onDisk = false, needsResend = false)
        ))
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "3" }
        assertEquals(
            "1 photo from the last session is no longer on this phone and never reached the Mac. " +
                "Retake it if the document is still at hand.\n\n" +
                "1 photo from the last session is no longer on this phone, and receipt on the Mac could not be confirmed. " +
                "Check the Mac before retaking it.\n\n" +
                "1 photo from the last session already reached the Mac, but its local file is gone so its updated metadata could not be resent. " +
                "Review its tags on the Mac; no retake is needed.",
            vm.restoreWarning
        )
    }

    @Test fun nothingMissingRaisesNoWarning() {
        val vm = relaunch(emptyList())
        waitUntil("restored") { vm.items.isNotEmpty() }
        assertNull(vm.restoreWarning)
    }

    @Test fun rosterSaveAtRelaunchKeepsTheTagSheetGroup() {
        val vm = relaunch(listOf(page(2, "gdoc", UploadState.PENDING, onDisk = false)))
        assertEquals("gheld", vm.pendingTagGroupId)
        // The save that carries the amended roster is the only one queued during init.
        waitUntil("amended roster saved") { store.load()?.endedSegments?.singleOrNull()?.seqs == "1,3" }
        assertEquals("gheld", store.load()?.pendingTagGroupId)
    }
}
