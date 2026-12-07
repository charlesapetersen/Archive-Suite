package com.archiveprocessor.capture.capture

import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.SessionStore
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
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

    private fun reopenWithSheet(group: String, openSheet: (CaptureViewModel) -> Unit): CaptureViewModel {
        val sessionDir = app.filesDir.resolve("capture").apply { mkdirs() }
        active = CapturedItem(1, sessionDir.resolve("img_active.jpg").apply { writeText("active") },
            "active", 1, GroupType.DOCUMENT)
        held = CapturedItem(2, sessionDir.resolve("img_recovered.jpg").apply { writeText("recovered") },
            "recovered", 2, GroupType.DOCUMENT, needsReview = true)
        assertTrue(store.save(listOf(active, held), 2, 3, active.groupId, null, emptyList()))

        val original = newModel()
        openSheet(original)
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (System.nanoTime() < deadline) {
            val snapshot = store.load()
            if (snapshot?.pendingTagGroupId == group && !store.manifestIsStale()) {
                assertEquals(active.groupId, snapshot.groupId)
                original.viewModelScope.cancel()
                return newModel().also { assertEquals(group, it.pendingTagGroupId) }
            }
            Thread.sleep(10)
        }
        error("Timed out waiting for the tag sheet to reach disk")
    }

    private fun newModel() = CaptureViewModel(app).also(models::add)

    private fun shoot(model: CaptureViewModel): CapturedItem {
        val file = model.newCaptureFile().apply { writeText("next shot") }
        model.addDocumentPhoto(file)
        return model.items.single { it.file == file }
    }
}
