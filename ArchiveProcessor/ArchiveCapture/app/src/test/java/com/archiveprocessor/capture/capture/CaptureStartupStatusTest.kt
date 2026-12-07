package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.Prefs
import com.archiveprocessor.capture.data.SessionStore
import com.archiveprocessor.capture.net.DriveClient
import com.archiveprocessor.capture.net.DriveRelayTransport
import com.archiveprocessor.capture.net.DriveRelayTransportTest
import com.archiveprocessor.capture.net.HttpExecuting
import com.archiveprocessor.capture.net.MacClient
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.PhoneQueueStatus
import com.archiveprocessor.capture.net.RelayObjectFormat
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.cancel
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.LooperMode
import java.io.BufferedInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketException
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import kotlin.coroutines.CoroutineContext

/** Scratch restart regressions through the real companion queue and transport. */
@RunWith(RobolectricTestRunner::class)
@LooperMode(LooperMode.Mode.PAUSED)
class CaptureStartupStatusTest {
    private enum class DiskQueue { ORPHAN, HELD_ORPHAN, EMPTY }

    private val app = RuntimeEnvironment.getApplication()
    private val prefs = Prefs(app)
    private val store = SessionStore(app)
    private val token = "TESTTK"
    private var model: CaptureViewModel? = null

    @After fun tearDown() {
        model?.viewModelScope?.cancel()
        CaptureViewModel.driveClientForTest = null
    }

    @Test fun wifiCountsAndResumesAnOrphanOnStartup() = verifyWifi(DiskQueue.ORPHAN)
    @Test fun wifiCountsAHeldOrphanOnStartup() = verifyWifi(DiskQueue.HELD_ORPHAN)
    @Test fun wifiReportsZeroForATrulyEmptyQueue() = verifyWifi(DiskQueue.EMPTY)
    @Test fun cloudCountsAndResumesAnOrphanOnStartup() = verifyCloud(DiskQueue.ORPHAN)
    @Test fun cloudCountsAHeldOrphanOnStartup() = verifyCloud(DiskQueue.HELD_ORPHAN)
    @Test fun cloudReportsZeroForATrulyEmptyQueue() = verifyCloud(DiskQueue.EMPTY)

    private fun prepareRestart(queue: DiskQueue, endpoint: MacEndpoint): PhoneQueueStatus {
        prefs.saveEndpoint(endpoint)
        assertTrue(store.save(emptyList(), 0, 1, "gSaved", null, emptyList()))
        if (queue != DiskQueue.EMPTY) {
            val dir = File(app.filesDir, "capture").apply { mkdirs() }
            // A synthetic 1×1 grayscale JPEG.
            val orphan = File(dir, "img_0001.jpg").apply { writeBytes(scratchJpeg()) }
            if (queue == DiskQueue.HELD_ORPHAN) {
                val interruptedStore = SessionStore(app.filesDir) { _, _ -> false }
                val page = CapturedItem(1, orphan, "gSaved", 1, GroupType.DOCUMENT)
                assertFalse(interruptedStore.save(listOf(page), 1, 2, "gSaved", null, emptyList()))
                assertTrue(store.manifestIsStale())
            }
        }
        assertTrue(requireNotNull(store.load()).items.isEmpty())
        return requireNotNull(prefs.nextPhoneStatus(1))
    }

    private fun verifyWifi(queue: DiskQueue) {
        val statuses = ConcurrentLinkedQueue<PhoneQueueStatus>()
        val uploads = AtomicInteger()
        withWifiReceiver({ path, headers, _ ->
            when (path) {
                "/phone/status" -> {
                    statuses.add(PhoneQueueStatus(headers.getValue("x-phone-sender"),
                        headers.getValue("x-phone-status-revision").toLong(), headers.getValue("x-pending").toInt()))
                    "204 No Content"
                }
                "/photo" -> {
                    uploads.incrementAndGet()
                    "503 Service Unavailable" // Keep the photo unacknowledged during inspection.
                }
                else -> "404 Not Found"
            }
        }) { endpoint ->
            val prior = prepareRestart(queue, endpoint)
            assertTrue(MacClient(endpoint).reportStatus(prior))
            assertEquals(prior, statuses.remove())
            verifyFirstStatus(queue, prior, statuses)
            if (queue == DiskQueue.ORPHAN) waitUntil("startup Wi-Fi upload") { uploads.get() > 0 }
            else assertEquals(0, uploads.get())
        }
    }

    @Test fun interruptedWriterKeepsAcknowledgedPageIdentityAndBytesAcrossRestart() {
        val received = ConcurrentHashMap<Pair<String, Int>, ByteArray>()
        val ends = ConcurrentLinkedQueue<Map<String, String>>()
        val pendingCounts = ConcurrentLinkedQueue<Int>()
        withWifiReceiver({ path, headers, body ->
            when (path) {
                "/photo" -> received[headers.getValue("x-group") to headers.getValue("x-seq").toInt()] = body
                "/segment/complete" -> ends.add(headers)
                "/phone/status" -> pendingCounts.add(headers.getValue("x-pending").toInt())
            }
            "204 No Content"
        }) { endpoint ->
            prepareRestart(DiskQueue.EMPTY, endpoint)
            // Stopping this dispatcher leaves the last snapshot intact and never enters SessionStore.save.
            val writes = ConcurrentLinkedQueue<Runnable>()
            val writer = object : CoroutineDispatcher() {
                override fun dispatch(context: CoroutineContext, block: Runnable) { writes.add(block) }
            }
            var before = CaptureViewModel(app, writer).also { model = it }
            val original = scratchJpeg()
            val file = before.newCaptureFile().apply { writeBytes(original) }
            before.addDocumentPhoto(file)
            val page = before.items.single()
            val key = page.groupId to page.seq

            val sentWhileHeld = spinUntil(400) { before.sentCount == 1 }
            if (!sentWhileHeld) writes.remove().run()
            waitUntil("original Wi-Fi acknowledgement") { before.items.single().state == UploadState.UPLOADED }
            assertArrayEquals(original, received[key])
            if (!sentWhileHeld) {
                // The acknowledged state still waits for storage. A real reopen replays the page
                // from the earlier snapshot under the same wire identity.
                assertEquals(UploadState.PENDING, store.load()?.items?.single()?.state)
                waitUntil("original zero pending report") { pendingCounts.lastOrNull() == 0 }
                before.viewModelScope.cancel()
                writes.clear()
                pendingCounts.clear()
                before = CaptureViewModel(app, writer).also { model = it }
                waitUntil("replayed Wi-Fi acknowledgement") { before.sentCount == 1 }
                waitUntil("zero pending photos before End segment") { pendingCounts.lastOrNull() == 0 }
            } else {
                assertTrue(MacClient(endpoint).postPhoto(original, page.groupId, page.seq, "document",
                    null, null, null, "Scratch", null))
            }
            assertEquals(1, received.size)
            assertArrayEquals(original, received[key])

            before.finishDocumentSegment()
            before.applyTagsAndContinue("Q2", 1968, 3)
            val retiredWhileHeld = !file.exists()
            if (!retiredWhileHeld) {
                waitUntil("Finish hold while the End segment snapshot waits") { pendingCounts.lastOrNull() == 1 }
                assertTrue("End segment was signalled before it was saved", ends.isEmpty())
                check(spinUntil(10000) {
                    writes.poll()?.run()
                    !file.exists()
                }) { "Timed out waiting for checkpointed retirement" }
            }
            waitUntil("original segment acknowledgement") { ends.any { it["x-group"] == page.groupId } }
            if (!retiredWhileHeld) waitUntil("Finish hold released after End segment") { pendingCounts.lastOrNull() == 0 }
            assertEquals("Q2", ends.first()["x-quality"])
            assertEquals(page.seq.toString(), ends.first()["x-seqs"])
            assertFalse(store.manifestIsStale())
            // Interrupt before the writer drains any further state, with the old JPEG gone from the phone.
            before.viewModelScope.cancel()
            val after = CaptureViewModel(app).also { model = it }
            val fresh = scratchJpeg(comment = 1)
            after.addDocumentPhoto(after.newCaptureFile().apply { writeBytes(fresh) })
            val newPage = after.items.single { it.file.exists() }
            val newKey = newPage.groupId to newPage.seq
            waitUntil("fresh Wi-Fi acknowledgement") { after.sentCount == 1 }
            assertTrue("reused $key after relaunch; original JPEG retained: " +
                "${received[key]?.contentEquals(original)}", key != newKey)
            assertArrayEquals(original, received[key])
            assertArrayEquals(fresh, received[newKey])
            assertFalse("upload ran before the first snapshot entered the writer", sentWhileHeld)
            assertFalse("End retired the file while its snapshot was still waiting", retiredWhileHeld)
            assertTrue("End opened a new document after relaunch", newPage.groupId != page.groupId)
        }
    }

    private fun scratchJpeg(comment: Byte? = null): ByteArray {
        val jpeg = Base64.getDecoder().decode(
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwg" +
                "JC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAA" +
                "AAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z"
        )
        // Insert a valid JPEG COM segment so the second image has different bytes.
        return if (comment == null) jpeg else
            jpeg.copyOfRange(0, 2) + byteArrayOf(-1, -2, 0, 3, comment) + jpeg.copyOfRange(2, jpeg.size)
    }

    private fun withWifiReceiver(
        receive: (String, Map<String, String>, ByteArray) -> String,
        test: (MacEndpoint) -> Unit
    ) {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
            thread(isDaemon = true, name = "capture-test-mac") {
                while (!server.isClosed) {
                    val connection = try {
                        server.accept()
                    } catch (e: SocketException) {
                        if (server.isClosed) break
                        throw e
                    }
                    connection.use { socket ->
                        val input = socket.getInputStream().buffered()
                        val path = input.readHttpLine().split(' ')[1]
                        val headers = generateSequence { input.readHttpLine() }.takeWhile { it.isNotEmpty() }
                            .associate { it.substringBefore(": ").lowercase() to it.substringAfter(": ") }
                        val body = input.readNBytes(headers.getValue("content-length").toInt())
                        val response = receive(path, headers, body)
                        socket.getOutputStream().write("HTTP/1.1 $response\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                    }
                }
            }
            test(MacEndpoint("127.0.0.1", server.localPort, token, "Mac"))
        }
    }

    private fun BufferedInputStream.readHttpLine(): String = buildString {
        while (true) {
            val byte = read()
            if (byte == -1 || byte == '\n'.code) break
            if (byte != '\r'.code) append(byte.toChar())
        }
    }

    private fun verifyCloud(queue: DiskQueue) {
        val prior = prepareRestart(queue, MacEndpoint("", 0, token, "Mac", mode = "cloud"))
        val epoch = "EP1"
        val statusName = RelayObjectFormat.phoneStatusName(prior.sender)
        val drive = DriveRelayTransportTest.MockDrive().apply {
            injectFolder(token)
            injectFile(RelayObjectFormat.EPOCH_MARKER_NAME, token, RelayObjectFormat.canonicalJson(
                mapOf("kind" to "epoch", "token" to token, "epoch" to epoch)))
        }
        assertTrue(DriveRelayTransport(DriveClient(drive) { "fake" }, token).reportStatus(prior))
        val statuses = ConcurrentLinkedQueue<PhoneQueueStatus>()
        val recordingDrive = object : HttpExecuting {
            private var lastStatus = prior

            override fun execute(method: String, url: String, headers: Map<String, String>, body: ByteArray?):
                Triple<Int, ByteArray, Map<String, String>> = synchronized(drive) {
                val response = drive.execute(method, url, headers, body)
                if (method == "PATCH" || method == "POST") {
                    val json = JSONObject(drive.media(statusName).single().toString(Charsets.UTF_8))
                    val status = PhoneQueueStatus(json.getString("sender"), json.getLong("rev"), json.getInt("pending"))
                    if (status != lastStatus) statuses.add(status)
                    lastStatus = status
                }
                response
            }
        }
        CaptureViewModel.driveClientForTest = DriveClient(recordingDrive) { "fake" }
        val vm = verifyFirstStatus(queue, prior, statuses)
        val item = vm.items.singleOrNull() ?: return
        val jpegName = RelayObjectFormat.jpegName(item.groupId, item.seq)
        if (queue == DiskQueue.HELD_ORPHAN) {
            assertFalse(drive.hasName(jpegName))
            return
        }
        waitUntil("startup Cloud upload") { drive.hasName(jpegName) }
        val receipt = RelayObjectFormat.canonicalJson(mapOf(
            "kind" to "receipt", "token" to token, "epoch" to epoch, "group" to item.groupId,
            "seq" to item.seq.toString(), "fp" to RelayObjectFormat.fingerprint("document", null, null, null, null)))
        synchronized(drive) { drive.injectFile(RelayObjectFormat.receiptName(item.groupId, item.seq), token, receipt) }
        waitUntil("Cloud receipt") { vm.sentCount == 1 }
    }

    private fun verifyFirstStatus(
        queue: DiskQueue, prior: PhoneQueueStatus, statuses: ConcurrentLinkedQueue<PhoneQueueStatus>
    ): CaptureViewModel {
        val vm = CaptureViewModel(app).also { model = it }
        waitUntil("first startup report") { statuses.isNotEmpty() }
        val first = statuses.remove()
        assertEquals(prior.sender, first.sender)
        assertTrue(first.revision > prior.revision)
        val expected = if (queue == DiskQueue.EMPTY) 0 else 1
        assertEquals("first report for $queue", expected, first.pending)
        assertEquals(expected, vm.items.size)
        vm.items.singleOrNull()?.let { item ->
            assertEquals(queue == DiskQueue.HELD_ORPHAN, item.needsReview)
            if (item.needsReview) assertEquals(UploadState.PENDING, item.state)
        }
        return vm
    }

    private fun waitUntil(what: String, condition: () -> Boolean) {
        check(spinUntil(10000, condition)) { "Timed out waiting for $what" }
    }

    private fun spinUntil(milliseconds: Long, condition: () -> Boolean): Boolean {
        val deadline = System.nanoTime() + milliseconds * 1_000_000
        do {
            // Run the main-thread tasks due now while keeping the eight-second retry tick paused.
            shadowOf(Looper.getMainLooper()).idle()
            if (condition()) return true
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        return false
    }
}
