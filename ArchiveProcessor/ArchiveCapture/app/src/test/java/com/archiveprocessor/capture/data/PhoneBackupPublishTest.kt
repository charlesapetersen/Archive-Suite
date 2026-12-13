package com.archiveprocessor.capture.data

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Looper
import android.provider.MediaStore
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.capture.CaptureViewModel
import com.archiveprocessor.capture.capture.CapturedItem
import com.archiveprocessor.capture.capture.GroupType
import com.archiveprocessor.capture.capture.UploadState
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowContentResolver
import java.io.ByteArrayOutputStream
import java.util.concurrent.TimeUnit

/** S-265 — on API 29+, PhoneBackup.saveJpegToGallery inserts a MediaStore row with IS_PENDING=1,
 *  writes the JPEG bytes, and publishes it by updating IS_PENDING=0. If update() returns 0 rows,
 *  the photo was not published: the helper must roll back the pending row and return false so
 *  "Save to gallery & delete" keeps the sole local copy and "Save to phone" does not count it. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29])
class PhoneBackupPublishTest {
    private val app = RuntimeEnvironment.getApplication()
    private val main = shadowOf(Looper.getMainLooper())
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0x42, 0xFF.toByte(), 0xD9.toByte())
    private lateinit var vm: CaptureViewModel

    @Before fun setUp() {
        assertTrue("test must run on API 29+", Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
        vm = CaptureViewModel(app)
    }

    @After fun tearDown() {
        vm.viewModelScope.cancel()
    }

    private enum class UpdateBehavior { RETURN_ONE, RETURN_ZERO, THROW }

    private class FakeMediaStoreProvider(
        private val updateBehavior: UpdateBehavior,
        private val onInsert: (Uri) -> Unit
    ) : ContentProvider() {
        data class Row(val uri: Uri, var isPending: Int, var deleted: Boolean = false)

        val rows = mutableMapOf<Uri, Row>()
        private var nextId = 1

        val visibleRows: List<Row>
            get() = rows.values.filter { !it.deleted && it.isPending == 0 }

        val survivingRows: List<Row>
            get() = rows.values.filter { !it.deleted }

        override fun onCreate() = true

        override fun insert(uri: Uri, values: ContentValues?): Uri {
            val rowUri = Uri.withAppendedPath(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, (nextId++).toString())
            val pending = values?.getAsInteger(MediaStore.Images.Media.IS_PENDING) ?: 0
            rows[rowUri] = Row(rowUri, isPending = pending)
            onInsert(rowUri)
            return rowUri
        }

        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int {
            return when (updateBehavior) {
                UpdateBehavior.RETURN_ONE -> {
                    val row = rows[uri] ?: return 0
                    values?.getAsInteger(MediaStore.Images.Media.IS_PENDING)?.let { row.isPending = it }
                    1
                }
                UpdateBehavior.RETURN_ZERO -> 0
                UpdateBehavior.THROW -> throw SecurityException("simulated MediaStore publication failure")
            }
        }

        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
            val row = rows[uri] ?: return 0
            if (row.deleted) return 0
            row.deleted = true
            return 1
        }

        override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                           selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
        override fun getType(uri: Uri) = "image/jpeg"
    }

    private fun installProvider(behavior: UpdateBehavior): Pair<FakeMediaStoreProvider, MutableMap<Uri, ByteArrayOutputStream>> {
        val streams = mutableMapOf<Uri, ByteArrayOutputStream>()
        val provider = FakeMediaStoreProvider(behavior) { uri ->
            val out = ByteArrayOutputStream()
            streams[uri] = out
            shadowOf(app.contentResolver).registerOutputStream(uri, out)
        }
        ShadowContentResolver.registerProviderInternal(MediaStore.AUTHORITY, provider)
        return provider to streams
    }

    private fun queueUnsentPhoto(): CapturedItem {
        val file = vm.newCaptureFile().apply { writeBytes(jpeg) }
        vm.addDocumentPhoto(file)
        return vm.items.single()
    }

    private fun waitFor(what: String, done: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        do {
            main.idle()
            if (done()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error("Timed out waiting for $what (statusMessage='${vm.statusMessage}', items=${vm.items.size})")
    }

    @Test fun zeroRowUpdateKeepsUnsentPhotoRollsBackPendingRowAndReportsFailure() {
        val (provider, streams) = installProvider(UpdateBehavior.RETURN_ZERO)
        val page = queueUnsentPhoto()

        vm.deleteItem(page.id)
        assertEquals(page.id, vm.pendingDeleteId)
        vm.confirmDelete(retireToGallery = true)

        waitFor("failed gallery delete to finish") {
            vm.statusMessage.contains("Couldn't save a copy to your gallery")
        }

        assertEquals(1, streams.size)
        assertArrayEquals("provider received the JPEG bytes", jpeg, streams.values.single().toByteArray())
        assertTrue("sole local JPEG must be kept when update() affects 0 rows", page.file.exists())
        assertArrayEquals(jpeg, page.file.readBytes())
        assertEquals("unsent item must remain in queue", listOf(page.id), vm.items.map { it.id })
        assertEquals(UploadState.PENDING, vm.items.single().state)
        assertTrue("no published gallery row should exist", provider.visibleRows.isEmpty())
        assertTrue("pending row must be rolled back on 0-row update", provider.survivingRows.isEmpty())
        assertEquals(
            "Couldn't save a copy to your gallery — the photo was kept. Try \"Save to phone\", then delete again.",
            vm.statusMessage
        )
    }

    @Test fun oneRowUpdatePublishesGalleryCopyAndRetiresUnsentPhoto() {
        val (provider, streams) = installProvider(UpdateBehavior.RETURN_ONE)
        val page = queueUnsentPhoto()

        vm.deleteItem(page.id)
        vm.confirmDelete(retireToGallery = true)

        waitFor("successful gallery delete to finish") { vm.items.isEmpty() }

        assertFalse("local JPEG should be removed after published gallery copy", page.file.exists())
        assertEquals(1, provider.visibleRows.size)
        assertArrayEquals(jpeg, streams.values.single().toByteArray())
        assertEquals("Copied to your gallery (Pictures/Archive Capture) and removed", vm.statusMessage)
    }

    @Test fun thrownUpdateFailureKeepsUnsentPhotoAndRollsBackPendingRow() {
        val (provider, _) = installProvider(UpdateBehavior.THROW)
        val page = queueUnsentPhoto()

        vm.deleteItem(page.id)
        vm.confirmDelete(retireToGallery = true)

        waitFor("thrown gallery delete to finish") {
            vm.statusMessage.contains("Couldn't save a copy to your gallery")
        }

        assertTrue(page.file.exists())
        assertEquals(listOf(page.id), vm.items.map { it.id })
        assertTrue(provider.visibleRows.isEmpty())
        assertTrue(provider.survivingRows.isEmpty())
        assertEquals(
            "Couldn't save a copy to your gallery — the photo was kept. Try \"Save to phone\", then delete again.",
            vm.statusMessage
        )
    }

    @Test fun saveToPhoneDoesNotCountZeroRowPublicationAndCountsOneRowPublication() {
        val (zeroProvider, _) = installProvider(UpdateBehavior.RETURN_ZERO)
        val page = queueUnsentPhoto()

        vm.saveToPhone()
        waitFor("Save to phone with 0-row update to finish") {
            vm.statusMessage.startsWith("Saved ")
        }
        assertEquals("Saved 0 of 1 — some couldn't be written to the gallery", vm.statusMessage)
        assertFalse("item must not be marked savedToPhone when publication returned 0", vm.items.single().savedToPhone)
        assertTrue("pending row must be rolled back", zeroProvider.survivingRows.isEmpty())
        assertTrue(page.file.exists())

        val (oneProvider, _) = installProvider(UpdateBehavior.RETURN_ONE)
        vm.saveToPhone()
        waitFor("Save to phone with 1-row update to finish") {
            vm.statusMessage == "Saved 1 photo(s) to your gallery (Pictures/Archive Capture)"
        }
        assertTrue(vm.items.single().savedToPhone)
        assertEquals(1, oneProvider.visibleRows.size)
    }
}
