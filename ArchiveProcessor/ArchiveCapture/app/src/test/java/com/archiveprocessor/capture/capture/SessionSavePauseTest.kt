package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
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
import java.time.Duration

/** S-224 — save-before-send holds every page while the session file cannot be written. The phone must say
 *  that uploads are paused (not only "keep the app open"), keep retrying, and send every held page once a
 *  save lands. Scratch app storage made read-only, in-process Drive; nothing outside the test's files. */
@RunWith(RobolectricTestRunner::class)
class SessionSavePauseTest {
    private val app = RuntimeEnvironment.getApplication()
    private val token = "TESTTK"
    private val models = mutableListOf<CaptureViewModel>()

    @After fun tearDown() {
        app.filesDir.setWritable(true)
        models.forEach { it.viewModelScope.cancel() }
        CaptureViewModel.driveClientForTest = null
    }

    private fun waitUntil(what: String, seconds: Long = 10, cond: () -> Boolean) {
        val deadline = System.nanoTime() + seconds * 1_000_000_000L
        do {
            // The 8-second retry runs on the main looper's clock, so advance it as well as real time.
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            if (cond()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what")
    }

    private fun idleFor(millis: Long) {
        val end = System.nanoTime() + millis * 1_000_000L
        while (System.nanoTime() < end) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100)); Thread.sleep(10) }
    }

    @Test fun aFailingSaveHoldsUploadsSaysSoAndAHealedSaveSendsThem() {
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

        // The photo folder stays writable (CameraX's file lands); the session file's folder refuses writes.
        assertTrue(app.filesDir.setWritable(false))
        val shot = vm.newCaptureFile().apply { writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1)) }
        vm.addDocumentPhoto(shot)
        val page = vm.items.single()
        val sidecar = RelayObjectFormat.sidecarName(page.groupId, page.seq)

        waitUntil("the failed save to be reported") { vm.sessionNotSaved }
        idleFor(1_500)   // ~15 s of retry clock, so the 8-second retry fails at least once
        assertFalse("nothing may send before its save lands", drive.hasName(sidecar))
        assertEquals(UploadState.PENDING, vm.items.single().state)
        assertTrue("the phone must say uploads are paused", vm.sessionNotSaved)

        // Storage heals: the 8-second retry saves, and the held page goes out without any operator action.
        assertTrue(app.filesDir.setWritable(true))
        waitUntil("the held page to send after a healed save", seconds = 20) { drive.hasName(sidecar) }
        waitUntil("the banner to clear") { !vm.sessionNotSaved }
    }

    @Test fun aClearWhoseFileCannotBeRemovedKeepsTheWarningUntilASaveLands() {
        val vm = CaptureViewModel(app).also { models.add(it) }
        vm.addDocumentPhoto(vm.newCaptureFile().apply { writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1)) })
        val manifest = File(app.filesDir, "session.json")
        waitUntil("the first save") { manifest.exists() && !vm.sessionNotSaved }

        assertTrue(app.filesDir.setWritable(false))
        vm.clearSession()
        waitUntil("Clear to finish") { vm.statusMessage.isEmpty() && vm.items.isEmpty() }
        assertTrue("the old session file is still there", manifest.exists())
        assertTrue("Clear must not hide a session file it could not remove", vm.sessionNotSaved)

        assertTrue(app.filesDir.setWritable(true))
        waitUntil("the retry to save the cleared session", seconds = 20) { !vm.sessionNotSaved }
        assertEquals(0, JSONObject(manifest.readText()).getJSONArray("items").length())
    }
}
