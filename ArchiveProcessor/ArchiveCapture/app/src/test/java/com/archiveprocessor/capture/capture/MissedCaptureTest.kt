package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.net.DriveClient
import com.archiveprocessor.capture.net.DriveRelayTransportTest
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.RelayObjectFormat
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.File
import java.time.Duration

/** S-225 — a camera shot that failed while another page was uploading. The failure must survive that upload
 *  settling until the operator dismisses it, as iOS's "Photo not captured" alert does. Scratch app storage,
 *  in-process Drive; the receipt the Mac would write is injected so the upload settles. */
@RunWith(RobolectricTestRunner::class)
class MissedCaptureTest {
    private val app = RuntimeEnvironment.getApplication()
    private val token = "TESTTK"
    private val models = mutableListOf<CaptureViewModel>()

    @After fun tearDown() {
        models.forEach { it.viewModelScope.cancel() }
        CaptureViewModel.driveClientForTest = null
    }

    private fun waitUntil(what: String, cond: () -> Boolean) {
        val deadline = System.nanoTime() + 20_000_000_000L
        do {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            if (cond()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what")
    }

    @Test fun aMissedShotOutlivesTheNextSettledUploadUntilDismissed() {
        val drive = DriveRelayTransportTest.MockDrive().apply {
            injectFolder(token)
            injectFile(RelayObjectFormat.EPOCH_MARKER_NAME, token,
                RelayObjectFormat.canonicalJson(mapOf("kind" to "epoch", "token" to token, "epoch" to "EP1")))
        }
        CaptureViewModel.driveClientForTest = DriveClient(drive) { "fake" }
        val vm = CaptureViewModel(app).also { models.add(it) }
        var paired = false
        vm.connectCloud(MacEndpoint("", 0, token, "Mac", mode = "cloud")) { paired = it }
        waitUntil("cloud pairing") { paired }

        // Page 1 is shot and starts uploading.
        val first = vm.beginCapture(GroupType.DOCUMENT)!!
        first.file.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1))
        vm.completeCapture(first)
        val page = vm.items.single()
        val sidecar = RelayObjectFormat.sidecarName(page.groupId, page.seq)
        waitUntil("page 1 to reach the relay") { drive.hasName(sidecar) }

        // The operator presses the shutter for page 2 and CameraX fails it while page 1 is still unconfirmed.
        val missed = "The camera didn't take a photo (camera error)."
        vm.completeCapture(vm.beginCapture(GroupType.DOCUMENT)!!, missed)
        assertEquals(missed, vm.captureError)

        // The Mac confirms page 1; its upload settles and rewrites the status line.
        val fp = org.json.JSONObject(drive.media(sidecar).single().toString(Charsets.UTF_8)).getString("fp")
        synchronized(drive) {
            drive.injectFile(RelayObjectFormat.receiptName(page.groupId, page.seq), token,
                RelayObjectFormat.canonicalJson(mapOf("kind" to "receipt", "token" to token, "epoch" to "EP1",
                    "group" to page.groupId, "seq" to page.seq.toString(), "received" to "true", "fp" to fp)))
        }
        waitUntil("page 1 to settle") { vm.items.none { it.id == page.id && it.state != UploadState.UPLOADED } }
        assertTrue("the status line moved on", vm.statusMessage != missed)
        assertEquals("the missed shot is still in front of the operator", missed, vm.captureError)

        vm.dismissCaptureError()
        assertEquals(null, vm.captureError)

        // A good shot afterwards takes the ordinary path and raises nothing.
        val next = vm.beginCapture(GroupType.DOCUMENT)!!
        next.file.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 2))
        vm.completeCapture(next)
        assertEquals(null, vm.captureError)
        assertTrue(vm.statusMessage.startsWith("Document ·"))
    }
}
