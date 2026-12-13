package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.cancel
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.time.Duration
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread

/** S-266 — if Clear cannot remove a JPEG in the photo subdirectory while the parent manifest directory
 *  is writable, Clear must not silently drop the session and let a paired relaunch adopt and resend the
 *  cleared photo automatically. Compares surviving-JPEG Clear, clean Clear, and failed manifest removal (S-224). */
@RunWith(RobolectricTestRunner::class)
class ClearSurvivingJpegTest {
    private val app = RuntimeEnvironment.getApplication()
    private val token = "TESTTK"
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0x2A, 0xFF.toByte(), 0xD9.toByte())
    private val models = mutableListOf<CaptureViewModel>()
    private val photoDir: File get() = File(app.filesDir, "capture")
    private val manifestFile: File get() = File(app.filesDir, "session.json")

    @Volatile private var rejectPhotos = false
    @Volatile private var serverRunning = false
    private val uploadedPhotos = CopyOnWriteArrayList<String>()
    private val heartbeats = CopyOnWriteArrayList<Int>()
    private lateinit var server: ServerSocket

    @Before fun setUp() {
        app.filesDir.setWritable(true)
        photoDir.setWritable(true)
        rejectPhotos = false
        uploadedPhotos.clear()
        heartbeats.clear()
        server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        serverRunning = true
        thread(isDaemon = true, name = "s266-loopback-http") {
            while (serverRunning) {
                val sock = try { server.accept() } catch (_: Exception) { break }
                thread(isDaemon = true) { handleClient(sock) }
            }
        }
    }

    private fun handleClient(sock: Socket) {
        sock.use { s ->
            val input = BufferedInputStream(s.getInputStream())
            val headerBytes = ByteArrayOutputStream()
            var prev3 = 0; var prev2 = 0; var prev1 = 0
            while (true) {
                val b = input.read()
                if (b == -1) return
                headerBytes.write(b)
                if (prev3 == '\r'.code && prev2 == '\n'.code && prev1 == '\r'.code && b == '\n'.code) break
                prev3 = prev2; prev2 = prev1; prev1 = b
            }
            val lines = headerBytes.toString(Charsets.ISO_8859_1).split("\r\n")
            val requestLine = lines.firstOrNull() ?: return
            val path = requestLine.split(" ").getOrNull(1)?.substringBefore("?") ?: return
            val headers = lines.drop(1).mapNotNull { line ->
                val idx = line.indexOf(':')
                if (idx > 0) line.substring(0, idx).trim().lowercase() to line.substring(idx + 1).trim() else null
            }.toMap()
            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
            val body = ByteArray(contentLength)
            var read = 0
            while (read < contentLength) {
                val n = input.read(body, read, contentLength - read)
                if (n <= 0) break
                read += n
            }

            val code = when (path) {
                "/ping", "/segment/complete", "/session/disconnect" -> 200
                "/phone/status" -> {
                    headers["x-pending"]?.toIntOrNull()?.let { heartbeats.add(it) }
                    200
                }
                "/photo" -> {
                    if (rejectPhotos) 500 else {
                        uploadedPhotos.add("${headers["x-group"].orEmpty()}#${headers["x-seq"].orEmpty()}")
                        200
                    }
                }
                else -> 404
            }
            val statusText = if (code == 200) "OK" else "Error"
            val resp = "HTTP/1.1 $code $statusText\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            s.getOutputStream().write(resp.toByteArray(Charsets.ISO_8859_1))
            s.getOutputStream().flush()
        }
    }

    @After fun tearDown() {
        serverRunning = false
        runCatching { server.close() }
        photoDir.setWritable(true)
        app.filesDir.setWritable(true)
        models.forEach { it.viewModelScope.cancel() }
    }

    private fun waitUntil(what: String, seconds: Long = 10, cond: () -> Boolean) {
        val deadline = System.nanoTime() + seconds * 1_000_000_000L
        do {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            if (cond()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what (heartbeats=$heartbeats, uploaded=$uploadedPhotos)")
    }

    private fun idleFor(millis: Long) {
        val end = System.nanoTime() + millis * 1_000_000L
        while (System.nanoTime() < end) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            Thread.sleep(10)
        }
    }

    private fun pair(vm: CaptureViewModel) {
        var paired = false
        vm.connect("127.0.0.1", server.localPort, token, "Scratch Mac") { paired = it }
        waitUntil("loopback pairing") { paired }
    }

    @Test fun clearedPhotoWhoseJpegCannotBeRemovedIsNotAutomaticallyResentAfterRestart() {
        rejectPhotos = true
        val vm = CaptureViewModel(app).also { models.add(it) }
        pair(vm)

        val shot = vm.newCaptureFile().apply { writeBytes(jpeg) }
        vm.addDocumentPhoto(shot)
        waitUntil("initial save and failed upload attempt") {
            manifestFile.exists() && !vm.sessionNotSaved && vm.items.singleOrNull()?.state == UploadState.FAILED
        }
        assertTrue(uploadedPhotos.isEmpty())

        // Refuse JPEG removal in the photo subdirectory while keeping the manifest directory writable.
        assertTrue(photoDir.setWritable(false))
        vm.clearSession()
        waitUntil("Clear to finish and report zero pending") {
            !vm.isClearing && vm.items.isEmpty() && heartbeats.lastOrNull() == 0
        }
        assertTrue("the JPEG survived because its directory refused removal", shot.exists())
        assertTrue("Clear must not pretend disk cleanup succeeded while a cleared JPEG remains", vm.sessionNotSaved)

        // Restore normal access without touching the surviving JPEG, enable uploads, and restart.
        assertTrue(photoDir.setWritable(true))
        vm.viewModelScope.cancel()
        rejectPhotos = false

        val restarted = CaptureViewModel(app).also { models.add(it) }
        idleFor(800)

        assertTrue(
            "cleared photo must NOT be sent automatically after restart, got $uploadedPhotos",
            uploadedPhotos.isEmpty()
        )
        assertTrue("cleared photo should not reappear as an active item", restarted.items.isEmpty())
        assertFalse("restoring access and restarting should finish removing the cleared JPEG", shot.exists())
    }

    @Test fun cleanClearRemovesJpegAndManifestAndRestartIsEmpty() {
        rejectPhotos = true
        val vm = CaptureViewModel(app).also { models.add(it) }
        pair(vm)

        val shot = vm.newCaptureFile().apply { writeBytes(jpeg) }
        vm.addDocumentPhoto(shot)
        waitUntil("initial save and failed upload") {
            manifestFile.exists() && !vm.sessionNotSaved && vm.items.singleOrNull()?.state == UploadState.FAILED
        }

        vm.clearSession()
        waitUntil("clean Clear to finish") {
            !vm.isClearing && vm.items.isEmpty() && heartbeats.lastOrNull() == 0
        }
        assertFalse(shot.exists())
        assertFalse(manifestFile.exists())
        assertFalse(vm.sessionNotSaved)

        vm.viewModelScope.cancel()
        rejectPhotos = false

        val restarted = CaptureViewModel(app).also { models.add(it) }
        idleFor(500)
        assertTrue(restarted.items.isEmpty())
        assertTrue(uploadedPhotos.isEmpty())
    }

    @Test fun failedManifestRemovalControlStillKeepsWarningUntilWritable() {
        rejectPhotos = true
        val vm = CaptureViewModel(app).also { models.add(it) }
        pair(vm)

        val shot = vm.newCaptureFile().apply { writeBytes(jpeg) }
        vm.addDocumentPhoto(shot)
        waitUntil("initial save and failed upload") {
            manifestFile.exists() && !vm.sessionNotSaved && vm.items.singleOrNull()?.state == UploadState.FAILED
        }

        // S-224 control: manifest dir read-only while photo dir remains writable.
        assertTrue(app.filesDir.setWritable(false))
        vm.clearSession()
        waitUntil("Clear to finish with failed manifest removal") {
            !vm.isClearing && vm.items.isEmpty() && heartbeats.lastOrNull() == 0
        }
        assertFalse("JPEG was removed because photo dir was writable", shot.exists())
        assertTrue("manifest stayed because parent dir was read-only", manifestFile.exists())
        assertTrue("S-224 warning must remain active", vm.sessionNotSaved)

        assertTrue(app.filesDir.setWritable(true))
        waitUntil("auto-retry to save cleared session", seconds = 20) { !vm.sessionNotSaved }
        assertEquals(0, JSONObject(manifestFile.readText()).getJSONArray("items").length())
    }
}
