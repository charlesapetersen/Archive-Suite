package com.archiveprocessor.capture.net

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbAccessory
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.system.Os
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

internal class UsbAccessoryTransport private constructor(private val mac: MacClient) : SegmentTransport by mac {
    constructor(endpoint: MacEndpoint, owner: UsbAccessoryConnection) : this(
        MacClient(endpoint) { request, timeout ->
            owner.exchange(endpoint.token, request, timeout)
        },
    )
    fun reachability() = mac.reachability()
}

/** Activity/VM-scoped USB owner. Framework callbacks are wakeups; permission and attachment are
 * always obtained from UsbManager before opening. The descriptor has exactly one close owner. */
internal class UsbAccessoryConnection(
    private val app: Context,
    private val scope: CoroutineScope,
    private val testBulk: (() -> AoaBulkIo?)?,
    private val onStatus: (String, Boolean) -> Unit,
) {
    private data class Active(val token: String, val link: AoaPhoneLink, val worker: Job)
    private val manager by lazy { app.getSystemService(UsbManager::class.java) }
    private val permissionAction = "${app.packageName}.USB_ACCESSORY_PERMISSION"
    private var permission: PendingIntent? = null
    private var permissionUri: Uri? = null
    private var requestedAt = 0L
    private var requested = false
    private var denied = false
    private var candidate: UsbAccessory? = null
    private var foreground = false
    private var selected = false
    private var token: String? = null
    private var loop: Job? = null
    private var active: Active? = null
    private var retired: Active? = null
    private var opening: Job? = null
    private var generation = 0L
    private var retryAt = 0L
    private var failures = 0
    private var openedAt = 0L
    private var lastFailure: String? = null
    @Volatile private var usable: Active? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                permissionAction -> {
                    if (intent.data != permissionUri) return
                    permission?.cancel()
                    permission = null
                    permissionUri = null
                    denied = candidate?.let { manager.hasPermission(it).not() } ?: false
                }
                UsbManager.ACTION_USB_ACCESSORY_DETACHED -> {
                    // Re-enumerate: never accept a descriptor or permission claim from the intent.
                    if (findAccessory() != candidate) resetAttachment()
                }
            }
            reconcile()
        }
    }

    fun setForeground(value: Boolean) {
        if (value == foreground) return
        foreground = value
        if (value) {
            if (testBulk == null) {
                val filter = IntentFilter(permissionAction).apply {
                    addDataScheme("archivecapture")
                }
                ContextCompat.registerReceiver(app, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
                ContextCompat.registerReceiver(app, receiver, IntentFilter(UsbManager.ACTION_USB_ACCESSORY_DETACHED),
                    ContextCompat.RECEIVER_NOT_EXPORTED)
            }
            loop = scope.launch {
                while (true) {
                    reconcile()
                    delay(300)
                }
            }
        } else {
            loop?.cancel()
            loop = null
            if (testBulk == null) app.unregisterReceiver(receiver)
            invalidate()
        }
    }

    fun configure(selected: Boolean, token: String?) {
        if (this.selected == selected && this.token == token) return
        if (this.token != token || !selected) invalidate()
        if (!this.selected || !selected) resetPermission()
        this.selected = selected
        this.token = token
        retryAt = 0
        lastFailure = null
        reconcile()
    }

    fun retryPermission() {
        resetPermission()
        retryAt = 0
        lastFailure = null
        reconcile()
    }

    fun reconcile() {
        if (!foreground || !selected) return
        val current = if (testBulk == null) findAccessory() else null
        if (candidate != current) {
            resetAttachment()
            candidate = current
        }
        if (testBulk == null) {
            if (!app.packageManager.hasSystemFeature("android.hardware.usb.accessory")) {
                onStatus("This phone does not advertise USB accessory support.", false)
                return
            }
            if (current == null) {
                onStatus("Waiting for a USB data connection. Start Live Capture on the Mac and check the cable.", false)
                return
            }
            if (!manager.hasPermission(current)) {
                if (!requested) requestPermission(current)
                if (permission != null && elapsed() - requestedAt > 90_000) {
                    permission?.cancel()
                    permission = null
                    permissionUri = null
                    denied = true
                }
                onStatus(if (denied) "USB access was denied. Tap Allow USB to retry."
                    else "Allow Archive Capture to use USB when Android asks.", false)
                return
            }
        }

        val expected = token ?: run {
            onStatus("Scan the current Live Capture QR on the Mac.", false)
            return
        }
        val running = active
        if (running != null) {
            if (running.worker.isCompleted || running.link.writeStalled() ||
                (!running.link.ready.isDone && elapsed() - openedAt >= 5_500)) {
                lastFailure = running.link.failure ?: "The USB link was interrupted. Replug if it does not reconnect."
                invalidate()
                failures = (failures + 1).coerceAtMost(4)
                retryAt = elapsed() + (1000L shl (failures - 1))
            } else {
                return
            }
        }
        retired?.let {
            if (!it.worker.isCompleted || !it.link.readerExited) {
                onStatus("Waiting for the USB connection to close. Replug the cable if needed.", false)
                return
            }
            retired = null
        }
        if (opening?.isCompleted == false || elapsed() < retryAt) {
            onStatus(lastFailure ?: "Opening the USB connection…", false)
            return
        }
        val attempt = generation
        opening = scope.launch {
            // Keep completion on a main-owned job so an invalidated generation can dispose of a
            // descriptor even if openAccessory finishes after detach or foreground loss.
            val acquired = AtomicReference<AoaBulkIo?>()
            try {
                withContext(Dispatchers.IO) {
                    acquired.set(runCatching {
                        if (testBulk != null) testBulk.invoke()
                        else manager.openAccessory(checkNotNull(current))?.let(::DescriptorBulk)
                    }.getOrNull())
                }
                if (attempt != generation) return@launch
                val bulk = acquired.getAndSet(null)
                if (bulk == null) {
                    lastFailure = "The USB interface is unavailable. Replug the cable or choose another connection."
                    retryAt = elapsed() + 2000
                    return@launch
                }
                val link = AoaPhoneLink(expected, bulk, onReady = {
                    scope.launch {
                        val source = active
                        if (attempt == generation && source != null && source.token == expected) {
                            failures = 0
                            lastFailure = null
                            usable = source
                            onStatus("USB connected", true)
                        }
                    }
                })
                val worker = scope.launch(Dispatchers.IO, start = kotlinx.coroutines.CoroutineStart.LAZY) { link.run() }
                active = Active(expected, link, worker)
                openedAt = elapsed()
                worker.start()
            } finally {
                acquired.get()?.let { stray ->
                    withContext(NonCancellable + Dispatchers.IO) { runCatching { stray.close() } }
                }
            }
        }
        onStatus("Opening the USB connection…", false)
    }

    fun exchange(token: String, request: okhttp3.Request, timeout: Long): Int {
        val source = usable?.takeIf { it.token == token } ?: throw IOException("USB is offline")
        val result = source.link.exchange(request, timeout)
        if (usable !== source) throw IOException("USB attachment changed")
        return result
    }

    private fun elapsed() = TimeUnit.NANOSECONDS.toMillis(System.nanoTime())

    private fun findAccessory() = manager.accessoryList?.singleOrNull {
        it.manufacturer == "Archive Suite" && it.model == "Archive Capture"
    }

    private fun requestPermission(accessory: UsbAccessory) {
        requested = true
        requestedAt = elapsed()
        val uri = Uri.parse("archivecapture://usb/${UUID.randomUUID()}")
        val intent = Intent(permissionAction, uri).setPackage(app.packageName)
        val request = PendingIntent.getBroadcast(app, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT)
        permissionUri = uri
        permission = request
        try {
            manager.requestPermission(accessory, request)
        } catch (_: SecurityException) {
            request.cancel()
            permission = null
            permissionUri = null
            denied = true
        }
    }

    private fun resetPermission() {
        permission?.cancel()
        permission = null
        permissionUri = null
        requested = false
        denied = false
    }

    private fun resetAttachment() {
        candidate = null
        failures = 0
        retryAt = 0
        resetPermission()
        invalidate()
    }

    fun disconnect(endpoint: MacEndpoint) {
        invalidate { previous ->
            if (previous.token == endpoint.token && previous.link.ready.isDone) {
                MacClient(endpoint) { request, _ -> previous.link.exchange(request, 1000) }.sessionDisconnect()
            }
        }
    }

    private fun invalidate(notify: ((Active) -> Unit)? = null) {
        generation++
        usable = null
        active?.let { previous ->
            retired = previous
            // Lifecycle cancellation can already have cancelled the VM scope.
            CoroutineScope(Dispatchers.IO).launch {
                try {
                    notify?.invoke(previous)
                } finally {
                    previous.link.stop()
                }
            }
        }
        active = null
        onStatus("USB disconnected. Photos will wait on this phone.", false)
    }

    private class DescriptorBulk(private val descriptor: ParcelFileDescriptor) : AoaBulkIo {
        override fun read(buffer: ByteArray): Int = Os.read(descriptor.fileDescriptor, buffer, 0, buffer.size)
        override fun write(record: ByteArray) {
            if (Os.write(descriptor.fileDescriptor, record, 0, record.size) != record.size) {
                throw IOException("Short USB write")
            }
        }
        override fun close() = descriptor.close()
    }
}
