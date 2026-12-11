package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.SessionStore
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
class CaptureTagSheetRestoreTest {
    private val app = RuntimeEnvironment.getApplication()
    private val store = SessionStore(app)
    private val models = mutableListOf<CaptureViewModel>()
    private lateinit var active: CapturedItem
    private lateinit var held: CapturedItem

    @After fun tearDown() {
        models.forEach { it.viewModelScope.cancel() }
    }

    @Test fun cancelRestoredRecoveryReviewKeepsShootingIntoOpenDocument() {
        val reopened = reopenWithSheet("recovered", CaptureViewModel::reviewRecoveredPhotos)

        reopened.cancelTagSheet()

        assertNull(reopened.pendingTagGroupId)
        assertEquals(held, reopened.items.single { it.id == held.id })
        assertEquals(active.groupId, shoot(reopened).groupId)
    }

    @Test fun applyRestoredRecoveryReviewKeepsShootingIntoOpenDocument() {
        val reopened = reopenWithSheet("recovered", CaptureViewModel::reviewRecoveredPhotos)

        reopened.applyTagsAndContinue("Q2", 1971, 4)

        assertNull(reopened.pendingTagGroupId)
        assertEquals(held.copy(quality = "Q2", year = 1971, month = 4, needsReview = false),
            reopened.items.single { it.id == held.id })
        assertEquals(active, reopened.items.single { it.id == active.id })
        assertEquals(active.groupId, shoot(reopened).groupId)
    }

    @Test fun cancelRestoredOrdinaryTagSheetKeepsShootingIntoOpenDocument() {
        val reopened = reopenWithSheet("active", CaptureViewModel::finishDocumentSegment)

        reopened.cancelTagSheet()

        assertNull(reopened.pendingTagGroupId)
        assertEquals(active.groupId, shoot(reopened).groupId)
        assertEquals(held, reopened.items.single { it.id == held.id })
    }

    @Test fun applyRestoredOrdinaryTagSheetEndsOpenDocumentAndStartsAnother() {
        val reopened = reopenWithSheet("active", CaptureViewModel::finishDocumentSegment)

        reopened.applyTagsAndContinue("Q2", 1971, 4)

        assertNull(reopened.pendingTagGroupId)
        assertEquals(active.copy(quality = "Q2", year = 1971, month = 4),
            reopened.items.single { it.id == active.id })
        assertEquals(held, reopened.items.single { it.id == held.id })
        val nextShot = shoot(reopened)
        assertEquals(reopened.currentGroupId, nextShot.groupId)
        assertNotEquals(active.groupId, nextShot.groupId)
        assertNotEquals(held.groupId, nextShot.groupId)
    }

    @Test fun endSegmentWaitsForDelayedDocumentShutter() {
        val model = newModel()
        val first = shoot(model)
        val request = checkNotNull(model.beginCapture(GroupType.DOCUMENT))

        // Try End and Apply before CameraX has returned the second page.
        model.finishDocumentSegment()
        model.applyTagsAndContinue("Q2", 1971, 4)
        request.file.writeText("delayed shot")
        model.completeCapture(request)

        val latePage = model.items.single { it.file == request.file }
        assertEquals("The delayed page belongs to the segment that took it", first.groupId, latePage.groupId)
        assertEquals(first.groupId, model.currentGroupId)
        assertNull(model.pendingTagGroupId)

        model.finishDocumentSegment()
        assertNull(model.beginCapture(GroupType.DOCUMENT))
        model.applyTagsAndContinue("Q2", 1971, 4)
        assertNotEquals(first.groupId, model.currentGroupId)
        assertEquals(listOf("Q2", "Q2"), model.items.map { it.quality })
        val snapshot = awaitSnapshot { it.endedSegments.isNotEmpty() }
        assertEquals(SessionStore.EndedSeg(first.groupId, "Q2", 1971, 4, "1,2"), snapshot.endedSegments.single())
        assertEquals(model.currentGroupId, shoot(model).groupId)
    }

    @Test fun endWaitsForAllPendingDocumentShotsIncludingAFailure() {
        val model = newModel()
        val group = model.currentGroupId
        val failed = checkNotNull(model.beginCapture(GroupType.DOCUMENT))
        val successful = checkNotNull(model.beginCapture(GroupType.DOCUMENT))

        model.finishDocumentSegment()
        assertEquals(group, model.currentGroupId)
        failed.file.writeText("partial capture")
        model.completeCapture(failed, "Capture failed — please retake.")
        assertFalse(failed.file.exists())
        assertEquals("Capture failed — please retake.", model.captureError)   // S-225: a blocking dialog
        assertFalse(model.canEndDocumentSegment)

        successful.file.writeText("first page")
        model.completeCapture(successful)
        assertTrue(model.canEndDocumentSegment)
        model.finishDocumentSegment()
        assertEquals(group, model.pendingTagGroupId)
    }

    @Test fun clearDiscardsOldDocumentAndMarkerCallbacksWithoutReleasingFreshShutter() {
        val model = newModel()
        val old = shoot(model)
        val document = checkNotNull(model.beginCapture(GroupType.DOCUMENT))
        val marker = checkNotNull(model.beginCapture(GroupType.BOX))

        model.clearSession()
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (model.isClearing && System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }
        assertFalse(model.isClearing)
        val fresh = checkNotNull(model.beginCapture(GroupType.DOCUMENT))
        for (request in listOf(document, marker)) {
            request.file.writeText("old callback")
            model.completeCapture(request)
            assertFalse(request.file.exists())
        }
        assertTrue(model.items.isEmpty())
        assertFalse(model.canEndDocumentSegment)

        fresh.file.writeText("first fresh page")
        model.completeCapture(fresh)
        val page = model.items.single()
        assertEquals(1, page.seq)
        assertNotEquals(old.groupId, page.groupId)
        assertTrue(model.canEndDocumentSegment)
    }

    @Test fun recoveredReviewWaitsWhenTheHeldGroupIsAlsoTheActiveGroup() {
        val file = app.filesDir.resolve("capture").apply { mkdirs() }
            .resolve("img_held.jpg").apply { writeText("recovered") }
        val page = CapturedItem(1, file, "gheld", 1, GroupType.DOCUMENT, needsReview = true)
        assertTrue(store.save(listOf(page), 1, 2, page.groupId, null, emptyList()))
        val model = newModel()
        val request = checkNotNull(model.beginCapture(GroupType.DOCUMENT))

        assertFalse(model.canReviewRecoveredPhotos)
        model.reviewRecoveredPhotos()
        model.applyTagsAndContinue("Q2", 1971, 4)
        assertEquals(page.groupId, model.currentGroupId)
        assertNull(model.pendingTagGroupId)

        request.file.writeText("delayed shot")
        model.completeCapture(request)
        assertTrue(model.canReviewRecoveredPhotos)
        model.reviewRecoveredPhotos()
        model.applyTagsAndContinue("Q2", 1971, 4)
        assertEquals(listOf("Q2", "Q2"), model.items.map { it.quality })
        assertNotEquals(page.groupId, model.currentGroupId)
    }

    private fun awaitSnapshot(predicate: (SessionStore.Restored) -> Boolean): SessionStore.Restored {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (System.nanoTime() < deadline) {
            // The writer reports a published snapshot on main before draining the next one.
            shadowOf(Looper.getMainLooper()).idle()
            val snapshot = store.load()
            if (snapshot != null && predicate(snapshot) && !store.manifestIsStale()) return snapshot
            Thread.sleep(10)
        }
        error("Timed out waiting for the session snapshot")
    }

    private fun reopenWithSheet(group: String, openSheet: (CaptureViewModel) -> Unit): CaptureViewModel {
        val sessionDir = app.filesDir.resolve("capture").apply { mkdirs() }
        active = CapturedItem(1, sessionDir.resolve("img_active.jpg").apply { writeText("active") },
            "active", 1, GroupType.DOCUMENT)
        held = CapturedItem(2, sessionDir.resolve("img_recovered.jpg").apply { writeText("recovered") },
            "recovered", 2, GroupType.DOCUMENT, needsReview = true)
        assertTrue(store.save(listOf(active, held), 2, 3, active.groupId, null, emptyList()))

        val original = newModel()
        openSheet(original)
        val snapshot = awaitSnapshot { it.pendingTagGroupId == group }
        assertEquals(active.groupId, snapshot.groupId)
        original.viewModelScope.cancel()
        return newModel().also { assertEquals(group, it.pendingTagGroupId) }
    }

    private fun newModel() = CaptureViewModel(app).also(models::add)

    private fun shoot(model: CaptureViewModel): CapturedItem {
        val request = checkNotNull(model.beginCapture(GroupType.DOCUMENT))
        request.file.writeText("next shot")
        model.completeCapture(request)
        return model.items.single { it.file == request.file }
    }
}
