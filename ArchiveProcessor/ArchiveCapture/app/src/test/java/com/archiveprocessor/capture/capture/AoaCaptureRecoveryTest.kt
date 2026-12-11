package com.archiveprocessor.capture.capture

import android.graphics.Bitmap
import android.graphics.Color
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
import java.io.File
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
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

        val jpeg = jpeg(Color.BLACK)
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

    @Test fun failedPageThenInterruptedUploadDrainAfterReopen() {
        val endpoint = MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa")
        val prefs = Prefs(app)
        prefs.saveEndpoint(endpoint)
        val previousStatus = checkNotNull(prefs.nextPhoneStatus(pending = 2))
        val group = "g01234567"
        val captureDir = File(app.filesDir, "capture").apply { mkdirs() }
        val jpegs = listOf(jpeg(Color.BLACK), jpeg(Color.WHITE))
        val pages = listOf(UploadState.FAILED, UploadState.UPLOADING).mapIndexed { index, state ->
            val seq = index + 7
            val file = File(captureDir, "img_$seq.jpg").apply { writeBytes(jpegs[index]) }
            CapturedItem(id = 40L + index, file = file, groupId = group, seq = seq, type = GroupType.DOCUMENT,
                quality = "Q2", year = 1968, month = 3, state = state)
        }
        val segment = SessionStore.EndedSeg(group, "Q2", 1968, 3, "7,8")
        // Seed the actual on-disk snapshot left by a kill during the second page's send.
        assertTrue(store.save(pages, seq = 8, nextId = 42, currentGroupId = "g89abcdef",
            pendingTagGroupId = null, endedSegments = listOf(segment)))

        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val recovered = newModel()
        assertEquals(endpoint, recovered.endpoint)
        assertEquals(pages.map { it.id }, recovered.items.map { it.id })
        val requests = ConcurrentLinkedQueue<AoaTestRequest>()
        nextAttachment.set(MockAoaMac(statusFor = { request -> requests.add(request); 200 }))
        recovered.setUsbForeground(true)
        waitFor("the failed page to reach the accessory") {
            requests.any { it.route == "/photo" && it.headers["x-seq"] == "7" }
        }
        waitFor("the interrupted page to reach the accessory") {
            requests.any { it.route == "/photo" && it.headers["x-seq"] == "8" }
        }
        waitFor("the ended segment, zero heartbeat and queue cleanup") {
            requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "0" } &&
                recovered.items.isEmpty() && store.load()?.endedSegments?.isEmpty() == true
        }

        val received = requests.toList()
        val photos = received.filter { it.route == "/photo" }
        val completion = received.single { it.route == "/segment/complete" }
        val heartbeats = received.filter { it.route == "/phone/status" }
        assertEquals(pages.map { it.seq.toString() }, photos.map { it.headers["x-seq"] })
        for ((index, photo) in photos.withIndex()) {
            assertEquals(group, photo.headers["x-group"])
            assertArrayEquals(jpegs[index], photo.body)
        }
        assertEquals(group, completion.headers["x-group"])
        assertEquals(segment.seqs, completion.headers["x-seqs"])
        assertEquals("Q2", completion.headers["x-quality"])
        assertEquals("1968", completion.headers["x-year"])
        assertEquals("3", completion.headers["x-month"])
        assertTrue(received.indexOf(photos.last()) < received.indexOf(completion))
        assertTrue(received.indexOf(completion) < received.indexOf(heartbeats.first { it.headers["x-pending"] == "0" }))
        assertEquals("2", heartbeats.first().headers["x-pending"])
        assertEquals("0", heartbeats.last().headers["x-pending"])
        assertEquals(setOf(previousStatus.sender), heartbeats.map { it.headers["x-phone-sender"] }.toSet())
        val revisions = listOf(previousStatus.revision) +
            heartbeats.map { it.headers.getValue("x-phone-status-revision").toLong() }
        assertTrue(revisions.zipWithNext().all { (older, newer) -> older < newer })
        assertTrue(pages.none { it.file.exists() })
    }

    /** S-229: segment B ends while saves are refused, then deleting A's last unsent page makes A's signal wait
     *  behind B's. Once a save lands, the Mac must still receive A before B, the order the segments ended in. */
    @Test fun heldSegmentSignalsSendInTheOrderTheSegmentsEnded() {
        Prefs(app).saveEndpoint(MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa"))
        val captureDir = File(app.filesDir, "capture").apply { mkdirs() }
        fun page(id: Long, group: String, seq: Int, state: UploadState) = CapturedItem(id = id,
            file = File(captureDir, "img_$seq.jpg").apply { writeBytes(jpeg(Color.BLACK)) }, groupId = group,
            seq = seq, type = GroupType.DOCUMENT, state = state)
        // A ended with page 1 received and page 2 still unsent; B is the open segment, its page already received.
        val unsent = page(2, "gA", 2, UploadState.FAILED)
        assertTrue(store.save(listOf(unsent, page(3, "gB", 3, UploadState.UPLOADED)), seq = 3, nextId = 4,
            currentGroupId = "gB", pendingTagGroupId = null,
            endedSegments = listOf(SessionStore.EndedSeg("gA", "Q1", null, null, "1,2"))))

        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val vm = newModel()
        val completions = ConcurrentLinkedQueue<String>()
        val photoAttempts = AtomicInteger()
        nextAttachment.set(MockAoaMac(statusFor = { request ->
            when (request.route) {
                "/photo" -> { photoAttempts.incrementAndGet(); 503 }   // A's page 2 never arrives
                "/segment/complete" -> { completions.add(request.headers.getValue("x-group")); 200 }
                else -> 200
            }
        }))
        vm.setUsbForeground(true)
        waitFor("A's unsent page to be refused") {
            photoAttempts.get() > 0 && vm.items.single { it.id == unsent.id }.state == UploadState.FAILED
        }

        try {
            assertTrue(app.filesDir.setWritable(false))
            vm.finishDocumentSegment()
            vm.applyTagsAndContinue("Q2", null, null)
            waitFor("the failed save of B's ending") { vm.sessionNotSaved }
            vm.deleteItem(unsent.id)
            vm.confirmDelete(retireToGallery = false)
            waitFor("A's unsent page to be deleted") { vm.items.none { it.id == unsent.id } }
            assertTrue("no signal may send before its save lands", completions.isEmpty())
        } finally {
            app.filesDir.setWritable(true)
        }

        // The 8-second retry saves, which releases both held signals.
        waitFor("both segment signals", step = Duration.ofMillis(100)) { completions.size >= 2 }
        assertEquals(listOf("gA", "gB"), completions.toList().take(2))
    }

    @Test fun q3ToggleResendsAnUploadedPageAfterTheCableBecomesIdle() {
        Prefs(app).saveEndpoint(MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa"))
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val requests = ConcurrentLinkedQueue<AoaTestRequest>()
        val releaseSecondPage = CountDownLatch(1)
        nextAttachment.set(MockAoaMac(statusFor = { request ->
            requests.add(request)
            if (request.route == "/photo" && request.headers["x-seq"] == "2") {
                check(releaseSecondPage.await(15, TimeUnit.SECONDS))
            }
            200
        }))
        val vm = newModel()
        vm.setUsbForeground(true)
        val firstJpeg = jpeg(Color.BLACK)
        vm.addDocumentPhoto(vm.newCaptureFile().apply { writeBytes(firstJpeg) })
        waitFor("the first page to be confirmed") { vm.items.single().state == UploadState.UPLOADED }
        val page = vm.items.single()
        vm.addDocumentPhoto(vm.newCaptureFile().apply { writeBytes(jpeg(Color.WHITE)) })

        try {
            waitFor("the second page to hold the cable upload slot") {
                requests.any { it.route == "/photo" && it.headers["x-seq"] == "2" }
            }
            vm.toggleQ3(page.id)
            val changed = vm.items.first { it.id == page.id }
            assertEquals("Q3", changed.quality)
            assertEquals("The heartbeat must count the changed page and the in-flight page", 2,
                pendingReportCount(vm.items))
            vm.deleteItem(page.id)
            assertEquals(page.id, vm.pendingDeleteId)
            vm.cancelPendingDelete()
            vm.finishDocumentSegment()
            vm.applyTagsAndContinue("Q2", 1968, 3)
            assertTrue("End segment must retain the Q3 page", vm.items.any { it.id == page.id })
            assertTrue(page.file.exists())
            waitFor("the undelivered Q3 change to be saved") {
                store.load()?.items?.any { it.id == page.id && it.quality == "Q3" &&
                    requiresDeleteConfirmation(it) } == true
            }
        } finally {
            releaseSecondPage.countDown()
        }

        waitFor("Q3 resend, segment completion, and queue cleanup") {
            vm.items.isEmpty() && store.load()?.endedSegments?.isEmpty() == true &&
                requests.lastOrNull { it.route == "/phone/status" }?.headers?.get("x-pending") == "0"
        }
        val received = requests.toList()
        val resend = received.single { it.route == "/photo" && it.headers["x-quality"] == "Q3" }
        val completion = received.single { it.route == "/segment/complete" }
        assertEquals(page.groupId, resend.headers["x-group"])
        assertEquals(page.seq.toString(), resend.headers["x-seq"])
        assertArrayEquals(firstJpeg, resend.body)
        assertTrue(received.indexOf(resend) < received.indexOf(completion))
        assertTrue(received.indexOf(completion) < received.indexOfLast { it.route == "/phone/status" })
        assertFalse(page.file.exists())
    }

    @Test fun corruptManifestHoldsBothPhotosUntilReviewEvenAfterAnotherRestart() {
        val endpoint = MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa")
        Prefs(app).saveEndpoint(endpoint)
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val captureDir = app.filesDir.resolve("capture").apply { mkdirs() }
        val jpegs = listOf(jpeg(Color.BLACK), jpeg(Color.WHITE))
        val files = jpegs.mapIndexed { index, bytes ->
            captureDir.resolve("img_${index + 1}.jpg").apply { writeBytes(bytes) }
        }
        val damagedBytes = "{\"items\":[{\"type\":\"BOX\"},".toByteArray()
        app.filesDir.resolve("session.json").writeBytes(damagedBytes)
        assertFalse(store.manifestIsStale())

        val vm = newModel()
        assertEquals(endpoint, vm.endpoint)
        val requests = ConcurrentLinkedQueue<AoaTestRequest>()
        fun attach(model: CaptureViewModel) {
            nextAttachment.set(MockAoaMac(statusFor = { request -> requests.add(request); 200 }))
            model.setUsbForeground(true)
        }
        attach(vm)
        waitFor("initial pending heartbeat") {
            requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "2" }
        }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(8))
        waitFor("unreviewed uploads or a retry heartbeat with both photos held") {
            requests.count { it.route == "/photo" } == 2 ||
                (vm.heldForReviewCount == 2 && requests.count { it.route == "/phone/status" } >= 2)
        }
        assertEquals("photo types sent before Review", emptyList<String>(),
            requests.filter { it.route == "/photo" }.map { it.headers.getValue("x-type") })
        assertTrue(vm.statusMessage.contains("Review"))
        waitFor("both holds saved to disk") {
            store.load()?.items?.count { it.needsReview } == 2 && !store.manifestIsStale()
        }
        val evidence = app.filesDir.listFiles().orEmpty().single { it.name.startsWith("session.unreadable-") }
        assertArrayEquals(damagedBytes, evidence.readBytes())
        retireModel(vm)

        val reopened = newModel()
        assertEquals(2, reopened.heldForReviewCount)
        assertEquals(files, reopened.items.map { it.file })
        files.zip(jpegs).forEach { (file, bytes) -> assertArrayEquals(bytes, file.readBytes()) }
        requests.clear()
        attach(reopened)
        waitFor("pending heartbeat after restart") {
            requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "2" }
        }
        reopened.reviewRecoveredPhotos()
        assertEquals(reopened.items.first().groupId, reopened.pendingTagGroupId)
        assertTrue(requests.none { it.route == "/photo" })
        reopened.applyTagsAndContinue("Q2", 1971, 4)
        waitFor("both reviewed photos delivered and the segment completed") {
            requests.count { it.route == "/photo" } == 2 &&
                requests.any { it.route == "/segment/complete" } &&
                requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "0" }
        }
        val photos = requests.filter { it.route == "/photo" }.sortedBy { it.headers.getValue("x-seq").toInt() }
        photos.zip(jpegs).forEach { (request, bytes) ->
            assertEquals("document", request.headers["x-type"])
            assertEquals("Q2", request.headers["x-quality"])
            assertEquals("1971", request.headers["x-year"])
            assertEquals("4", request.headers["x-month"])
            assertArrayEquals(bytes, request.body)
        }
        assertArrayEquals(damagedBytes, evidence.readBytes())
    }

    @Test fun absentManifestStillSendsAnOrphanWithoutReview() {
        Prefs(app).saveEndpoint(MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa"))
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val captureDir = app.filesDir.resolve("capture").apply { mkdirs() }
        val bytes = jpeg(Color.BLACK)
        captureDir.resolve("img_1.jpg").writeBytes(bytes)
        assertFalse(app.filesDir.resolve("session.json").exists())
        assertFalse(store.manifestIsStale())

        val vm = newModel()
        val requests = ConcurrentLinkedQueue<AoaTestRequest>()
        nextAttachment.set(MockAoaMac(statusFor = { request -> requests.add(request); 200 }))
        vm.setUsbForeground(true)
        waitFor("the first-launch orphan to upload") { requests.any { it.route == "/photo" } }
        assertEquals(0, vm.heldForReviewCount)
        val photo = requests.single { it.route == "/photo" }
        assertEquals("document", photo.headers["x-type"])
        assertArrayEquals(bytes, photo.body)
    }

    @Test fun classifyingRecoveredPhotoAsBoxReleasesOnlyThatPhoto() {
        checkRecoveredMarker(GroupType.BOX)
    }

    @Test fun classifyingRecoveredPhotoAsFolderReleasesOnlyThatPhoto() {
        checkRecoveredMarker(GroupType.FOLDER)
    }

    private fun checkRecoveredMarker(type: GroupType) {
        Prefs(app).saveEndpoint(MacEndpoint("", 0, AOA_TEST_TOKEN, "Scratch Mac", mode = "aoa"))
        CaptureViewModel.aoaBulkForTest = { nextAttachment.getAndSet(null) }
        val recoveryGroup = "g01234567"
        val captureDir = File(app.filesDir, "capture").apply { mkdirs() }
        val jpegs = listOf(jpeg(Color.BLACK), jpeg(Color.WHITE))
        val pages = jpegs.mapIndexed { index, bytes ->
            val seq = index + 1
            val file = File(captureDir, "img_$seq.jpg").apply { writeBytes(bytes) }
            CapturedItem(seq.toLong(), file, recoveryGroup, seq, GroupType.DOCUMENT, needsReview = true)
        }
        assertTrue(store.save(pages, seq = 2, nextId = 3, currentGroupId = "g89abcdef",
            pendingTagGroupId = null, endedSegments = emptyList()))

        val vm = newModel()
        assertEquals(2, vm.heldForReviewCount)
        vm.tapItem(pages.first().id)
        vm.reclassifySelected(type)
        waitFor("offline marker classification on disk") {
            store.load()?.items?.firstOrNull()?.type == type
        }
        retireModel(vm)

        val reopened = newModel()
        val marker = reopened.items.first()
        val requests = ConcurrentLinkedQueue<AoaTestRequest>()
        nextAttachment.set(MockAoaMac(statusFor = { request -> requests.add(request); 200 }))
        reopened.setUsbForeground(true)
        waitFor("initial pending heartbeat") {
            requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "2" }
        }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(8))
        waitFor("automatic retry heartbeat") { requests.count { it.route == "/phone/status" } >= 2 }
        val unreviewedBeforeApply = reopened.items.filter { it.needsReview }.map { it.id }
        reopened.reviewRecoveredPhotos()
        val reviewedGroup = reopened.pendingTagGroupId
        reopened.applyTagsAndContinue(null, null, null)

        assertFalse("${type.wire} stayed held after relaunch, automatic retry, and applying Review",
            reopened.items.any { it.id == marker.id && it.needsReview })
        assertEquals(listOf(pages.last().id), unreviewedBeforeApply)
        assertEquals(recoveryGroup, reviewedGroup)
        waitFor("both receipts, segment completion and drained heartbeat") {
            reopened.items.isEmpty() &&
                requests.any { it.route == "/phone/status" && it.headers["x-pending"] == "0" }
        }

        val received = requests.filter { it.route == "/photo" }
        val markerRequest = received.single { it.headers["x-seq"] == marker.seq.toString() }
        assertEquals(type.wire, markerRequest.headers["x-type"])
        assertEquals(marker.groupId, markerRequest.headers["x-group"])
        assertEquals(recoveryGroup, markerRequest.headers["x-replaces"])
        assertArrayEquals(jpegs.first(), markerRequest.body)
        val reviewedDocument = received.single { it.headers["x-seq"] == pages.last().seq.toString() }
        assertEquals(GroupType.DOCUMENT.wire, reviewedDocument.headers["x-type"])
        assertEquals(recoveryGroup, reviewedDocument.headers["x-group"])
        assertArrayEquals(jpegs.last(), reviewedDocument.body)
    }

    private fun jpeg(color: Int): ByteArray {
        val bitmap = Bitmap.createBitmap(4, 3, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
        return ByteArrayOutputStream().use { out ->
            check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out))
            out.toByteArray()
        }
    }

    private fun newModel() = CaptureViewModel(app).also(models::add)

    private fun retireModel(vm: CaptureViewModel) {
        vm.setUsbForeground(false)
        vm.viewModelScope.cancel()
    }

    /** [step] is how far each pass advances the main looper's clock, which runs the 8-second retry. */
    private fun waitFor(description: String, step: Duration = Duration.ofMillis(25), condition: () -> Boolean) {
        val deadline = System.nanoTime() + Duration.ofSeconds(12).toNanos()
        do {
            shadowOf(Looper.getMainLooper()).idleFor(step)
            if (condition()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $description")
    }
}
