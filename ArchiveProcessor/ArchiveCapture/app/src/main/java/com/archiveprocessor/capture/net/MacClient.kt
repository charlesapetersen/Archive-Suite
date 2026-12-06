package com.archiveprocessor.capture.net

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.MediaType
import okhttp3.RequestBody
import okio.BufferedSink
import java.util.concurrent.TimeUnit

/** Why a pairing attempt failed — so the UI can name the cause + the fix instead of a bare "couldn't
 *  reach". UNREACHABLE = timeout / no route (the client-isolation case); REFUSED = reached the network
 *  but nothing listening (server not started / wrong port); UNAUTHORIZED = reached the Mac, bad token. */
enum class Reachability { OK, UNAUTHORIZED, REFUSED, UNREACHABLE }

/** Protocol v2 client for the Archive Processor Live Capture receiver (raw JPEG body + X-* headers).
 *  The default [SegmentTransport]: direct HTTP to the Mac's `CaptureServer`. */
class MacClient internal constructor(
    private val endpoint: MacEndpoint,
    private val wiredExchange: ((Request, Long) -> Int)?,
) : SegmentTransport {
    constructor(endpoint: MacEndpoint) : this(endpoint, null)

    private val client = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .callTimeout(30, TimeUnit.SECONDS)
        .build()
    // Short-timeout client for the pre-pairing reachability probe only (fast, honest failure); the
    // 30s upload timeout above is untouched so large photo POSTs still have time.
    private val preflight = OkHttpClient.Builder()
        .connectTimeout(3, TimeUnit.SECONDS)
        .callTimeout(4, TimeUnit.SECONDS)
        .build()

    private val baseUrl get() = if (wiredExchange == null) endpoint.baseUrl else "http://localhost"
    private fun execute(request: Request, pairing: Boolean = false): Int =
        wiredExchange?.invoke(request, if (pairing) 4000 else 30_000)
            ?: (if (pairing) preflight else client).newCall(request).execute().use { it.code }

    private fun auth() = "Bearer ${endpoint.token}"

    fun ping(): Boolean = try {
        val req = Request.Builder().url("$baseUrl/ping")
            .header("Authorization", auth()).get().build()
        execute(req) in 200..299
    } catch (e: Exception) {
        false
    }

    /** Classify reachability of the Mac for a clear pairing diagnostic (short timeout). */
    fun reachability(): Reachability = try {
        val req = Request.Builder().url("$baseUrl/ping")
            .header("Authorization", auth()).get().build()
        when (execute(req, pairing = true)) {
            in 200..299 -> Reachability.OK
            401 -> Reachability.UNAUTHORIZED
            else -> Reachability.REFUSED
        }
    } catch (e: java.net.SocketTimeoutException) {
        Reachability.UNREACHABLE               // black-holed SYN — the AP-isolation signature
    } catch (e: java.net.ConnectException) {
        Reachability.REFUSED                   // RST — reachable host, nothing listening
    } catch (e: Exception) {
        Reachability.UNREACHABLE               // no route / unknown host → treat as unreachable
    }

    /** POST one JPEG (raw body) with grouping + minimal-tag headers. Returns true on 2xx.
     *  (Default for `replaces` lives on the [SegmentTransport] interface — an override can't restate it.) */
    override fun postPhoto(
        jpeg: ByteArray, group: String, seq: Int, type: String,
        quality: String?, year: Int?, month: Int?, device: String,
        replaces: String?
    ): Boolean = try {
        val body = CaptureBody(jpeg, "image/jpeg".toMediaType())
        val b = Request.Builder().url("$baseUrl/photo")
            .header("Authorization", auth())
            .header("X-Group", group)
            .header("X-Seq", seq.toString())
            .header("X-Type", type)
            .header("X-Device", device)
        if (!quality.isNullOrBlank()) b.header("X-Quality", quality)
        if (year != null) b.header("X-Year", year.toString())
        if (month != null) b.header("X-Month", month.toString())
        // The old group this photo replaces (reclassify) — the Mac drops the orphaned old copy.
        if (!replaces.isNullOrBlank()) b.header("X-Replaces", replaces)
        execute(b.post(body).build()) in 200..299
    } catch (e: Exception) {
        false
    }

    override fun sessionComplete(): Boolean = try {
        val req = Request.Builder().url("$baseUrl/session/complete")
            .header("Authorization", auth())
            .post(CaptureBody(ByteArray(0), null)).build()
        execute(req) in 200..299
    } catch (e: Exception) {
        false
    }

    /** End of a document segment: pages already streamed in via postPhoto; this tells the Mac the group
     *  is complete (so its tag card can appear) and carries the segment's tags. No image bytes. */
    override fun segmentComplete(group: String, quality: String?, year: Int?, month: Int?, seqs: String?): Boolean = try {
        val b = Request.Builder().url("$baseUrl/segment/complete")
            .header("Authorization", auth())
            .header("X-Group", group)
        if (!quality.isNullOrBlank()) b.header("X-Quality", quality)
        if (year != null) b.header("X-Year", year.toString())
        if (month != null) b.header("X-Month", month.toString())
        if (!seqs.isNullOrEmpty()) b.header("X-Seqs", seqs)
        execute(b.post(CaptureBody(ByteArray(0), null)).build()) in 200..299
    } catch (e: Exception) {
        false
    }

    /** Heartbeat: how many photos are still un-sent on the phone, so the Mac can surface "phone still has
     *  N photos to send" (and hold Finish until they arrive). No body; best-effort. */
    override fun reportStatus(status: PhoneQueueStatus): Boolean = try {
        val req = Request.Builder().url("$baseUrl/phone/status")
            .header("Authorization", auth())
            .header("X-Pending", status.pending.toString())
            .header("X-Phone-Sender", status.sender)
            .header("X-Phone-Status-Revision", status.revision.toString())
            .post(CaptureBody(ByteArray(0), null)).build()
        execute(req) in 200..299
    } catch (e: Exception) {
        false
    }

    /** Best-effort notice that the phone is re-pairing, so the Mac re-shows the pairing QR instead of
     *  sitting on a stale "paired" state. Fire-and-forget (may not reach the Mac if the link is already down). */
    override fun sessionDisconnect(): Boolean = try {
        val req = Request.Builder().url("$baseUrl/session/disconnect")
            .header("Authorization", auth())
            .post(CaptureBody(ByteArray(0), null)).build()
        execute(req) in 200..299
    } catch (e: Exception) {
        false
    }
}

internal class CaptureBody(val bytes: ByteArray, private val type: MediaType?) : RequestBody() {
    override fun contentLength(): Long = bytes.size.toLong()
    override fun contentType(): MediaType? = type
    override fun writeTo(sink: BufferedSink) { sink.write(bytes) }
}
