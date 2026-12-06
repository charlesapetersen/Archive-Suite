package com.archiveprocessor.capture.capture

import android.graphics.Bitmap
import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.Prefs
import com.archiveprocessor.capture.data.SessionStore
import com.archiveprocessor.capture.net.AOA_TEST_TOKEN
import com.archiveprocessor.capture.net.AoaBulkIo
import com.archiveprocessor.capture.net.AoaTestRequest
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.MockAoaMac
import kotlinx.coroutines.cancel
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.GraphicsMode
import java.io.ByteArrayOutputStream
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/** The real Android queue and session store, linked to a synthetic accessory and scratch app storage. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AoaCaptureRecoveryTest {
    private val app = RuntimeEnvironment.getApplication()
    private val store = SessionStore(app)
    private val models = mutableListOf<CaptureViewModel>()
    private val nextAttachment = AtomicReference<AoaBulkIo>()

    @After fun tearDown() {
        models.forEach(::retireModel)
        CaptureViewModel.aoaBulkForTest = null
        nextAttachment.getAndSet(null)?.close()
    }

    @Test fun authenticatedLinkMustAlsoPassPingBeforeSavingPairing() {
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val vm = newModel()
        val rejected = MockAoaMac(statusFor = { 401 })
        nextAttachment.set(rejected)
        vm.setUsbForeground(true)
        vm.selectUsb(true)
        assertNull(vm.endpoint)
        assertEquals(rejected, nextAttachment.get())

        val qr = JSONObject().put("host", "unused.invalid").put("port", 48627)
            .put("token", AOA_TEST_TOKEN).put("name", "Scratch Mac").toString()
        var result: Boolean? = null
        vm.connectFromQr(qr, debugging = false, accessory = true) { result = it }
        waitFor("rejected HTTP ping over a verified link") { result != null }
        assertEquals(false, result)
        assertNull(vm.endpoint)
        assertNull(Prefs(app).loadEndpoint())
        assertTrue(rejected.firstHead.get().startsWith("GET /ping HTTP/1.1"))

        vm.selectUsb(false)
        nextAttachment.set(MockAoaMac())
        vm.selectUsb(true)
        result = null
        vm.connectFromQr(qr, debugging = false, accessory = true) { result = it }
        waitFor("successful authenticated ping") { result != null }
        assertEquals(true, result)
        val pairing = MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa")
        assertEquals(pairing, vm.endpoint)
        assertEquals(pairing, Prefs(app).loadEndpoint())
    }

    @Test fun lostReceiptKeepsPhotoAndSegmentUntilAuthenticatedReplayAfterReopen() {
        val endpoint = MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa")
        Prefs(app).saveEndpoint(endpoint)
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val vm = newModel()
        assertEquals(endpoint, vm.endpoint)

        val bitmap = Bitmap.createBitmap(4, 3, Bitmap.Config.ARGB_8888)
        val jpeg = ByteArrayOutputStream().use { out ->
            check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out))
            out.toByteArray()
        }
        val file = vm.newCaptureFile().apply { writeBytes(jpeg) }
        vm.addDocumentPhoto(file)
        val page = vm.items.single()
        vm.finishDocumentSegment()
        vm.applyTagsAndContinue("Q2", 1968, 3)
        val segment = SessionStore.EndedSeg(page.groupId, "Q2", 1968, 3, page.seq.toString())
        waitFor("offline photo and ended segment on disk") {
            store.load()?.let { it.items.size == 1 && it.endedSegments == listOf(segment) } == true
        }

        val photos = ConcurrentLinkedQueue<AoaTestRequest>()
        val segments = ConcurrentLinkedQueue<AoaTestRequest>()
        val status = ConcurrentLinkedQueue<AoaTestRequest>()
        val staged = ConcurrentHashMap<Pair<String, String>, ByteArray>()
        val photoAttempts = AtomicInteger()
        fun stage(request: AoaTestRequest): Int? = when (request.route) {
            "/photo" -> {
                photos.add(request)
                staged[request.headers.getValue("x-group") to request.headers.getValue("x-seq")] = request.body
                // Simulate durable ingest followed by a detach before the phone receives any HTTP reply.
                if (photoAttempts.incrementAndGet() == 1) null else 200
            }
            "/segment/complete" -> {
                segments.add(request)
                if (segments.size == 1) 503 else 200
            }
            "/phone/status" -> { status.add(request); 200 }
            else -> 200
        }

        nextAttachment.set(MockAoaMac(statusFor = ::stage))
        vm.setUsbForeground(true)
        waitFor("lost reply and unacknowledged photo persisted") {
            val restored = store.load()
            photos.size == 1 && staged.size == 1 && restored?.items?.singleOrNull()?.state == UploadState.FAILED
        }
        assertTrue(file.exists())
        assertTrue(segments.isEmpty())
        assertEquals(listOf(segment), store.load()?.endedSegments)
        retireModel(vm)

        val recovered = newModel()
        assertEquals(endpoint, recovered.endpoint)
        assertEquals(page.seq, recovered.items.single().seq)
        nextAttachment.set(MockAoaMac(statusFor = ::stage))
        recovered.setUsbForeground(true)
        waitFor("replay, segment retry and final queue cleanup") {
            photos.size == 2 && segments.size == 2 &&
                store.load()?.endedSegments?.isEmpty() == true && recovered.items.isEmpty() &&
                status.peek()?.headers?.get("x-pending") == "1" &&
                status.lastOrNull()?.headers?.get("x-pending") == "0"
        }

        assertFalse(file.exists())
        assertEquals(1, staged.size)
        assertArrayEquals(jpeg, staged.values.single())
        for (request in photos) {
            assertEquals(page.groupId, request.headers["x-group"])
            assertEquals(page.seq.toString(), request.headers["x-seq"])
            assertEquals("document", request.headers["x-type"])
            assertEquals("Q2", request.headers["x-quality"])
            assertEquals("1968", request.headers["x-year"])
            assertEquals("3", request.headers["x-month"])
            assertArrayEquals(jpeg, request.body)
        }
        for (request in segments) {
            assertEquals(page.groupId, request.headers["x-group"])
            assertEquals(page.seq.toString(), request.headers["x-seqs"])
            assertEquals("Q2", request.headers["x-quality"])
            assertEquals("1968", request.headers["x-year"])
            assertEquals("3", request.headers["x-month"])
        }
        assertEquals(1, status.map { it.headers.getValue("x-phone-sender") }.toSet().size)
        val revisions = status.map { it.headers.getValue("x-phone-status-revision").toLong() }
        assertTrue(revisions.zipWithNext().all { (older, newer) -> older < newer })
    }

    private fun newModel() = CaptureViewModel(app).also(models::add)

    private fun retireModel(vm: CaptureViewModel) {
        vm.setUsbForeground(false)
        vm.viewModelScope.cancel()
    }

    private fun waitFor(description: String, condition: () -> Boolean) {
        val deadline = System.nanoTime() + Duration.ofSeconds(12).toNanos()
        do {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(25))
            if (condition()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $description")
    }
}
