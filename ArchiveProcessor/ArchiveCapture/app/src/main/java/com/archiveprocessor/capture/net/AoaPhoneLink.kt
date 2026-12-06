package com.archiveprocessor.capture.net

import okhttp3.Request
import okio.Buffer
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.security.SecureRandom
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal interface AoaBulkIo {
    fun read(buffer: ByteArray): Int
    fun write(record: ByteArray)
    fun close()
}

internal class AoaPhoneLink(
    private val token: String,
    private val io: AoaBulkIo,
    private val onReady: () -> Unit = {},
    private val challenge: ByteArray = ByteArray(32).apply { SecureRandom().nextBytes(this) },
) {
    private class Exchange(val request: Request, val deadline: Long) {
        val result = CompletableFuture<Int>()
        val response = AoaResponse()
        var header: ByteArray = byteArrayOf()
        var body: ByteArray = byteArrayOf()
        var headerOffset = 0
        var bodyOffset = 0
        var sentFin = false
        var earlyReply = false
        var credits = AOA_CREDITS
        var received = 0
    }

    private val ended = AtomicBoolean()
    internal val ready = CompletableFuture<Unit>()
    private val inputs = ArrayBlockingQueue<ByteArray>(2)
    private val pending = ArrayBlockingQueue<Exchange>(2)
    private val photo = Semaphore(1, true)
    private val control = Semaphore(1, true)
    private val streams = linkedMapOf<Long, Exchange>()
    private val decoder = AoaDecoder()
    private var keys: AoaKeys? = null
    private var newestId = -1L
    @Volatile private var reader: Thread? = null
    @Volatile private var writeStarted = 0L
    @Volatile var failure: String? = null
        private set
    @Volatile var readerExited = false
        private set

    fun exchange(request: Request, timeoutMillis: Long): Int {
        val deadline = now() + TimeUnit.MILLISECONDS.toNanos(timeoutMillis)
        val slot = if (request.url.encodedPath == "/photo") photo else control
        if (!slot.tryAcquire(timeoutMillis, TimeUnit.MILLISECONDS)) throw IOException("USB request timed out")
        try {
            if (ended.get()) throw IOException("USB disconnected")
            val exchange = Exchange(request, deadline)
            requireWire(pending.offer(exchange))
            try {
                // Wake periodically so Stop can invalidate a waiting request even if a native call stalls.
                while (!ended.get() && now() < deadline) {
                    try {
                        val status = exchange.result.get(40, TimeUnit.MILLISECONDS)
                        if (!ended.get()) return status
                        break
                    } catch (_: java.util.concurrent.TimeoutException) {}
                }
                throw IOException("USB exchange interrupted")
            } catch (e: Exception) {
                stop()
                throw e
            }
        } finally {
            slot.release()
        }
    }

    fun stop() {
        if (ended.compareAndSet(false, true)) {
            ready.completeExceptionally(IOException("USB disconnected"))
            reader?.interrupt()
            runCatching { io.close() }
        }
    }

    fun run() {
        if (ended.get()) {
            readerExited = true
            return
        }
        val input = Thread({
            val buffer = ByteArray(AOA_TRANSFER)
            try {
                while (!ended.get()) {
                    val count = io.read(buffer)
                    requireWire(count in 0..buffer.size)
                    if (count > 0) inputs.put(buffer.copyOf(count)) else Thread.sleep(2)
                }
            } catch (_: Exception) {
                stop()
            } finally {
                readerExited = true
            }
        }, "Archive Capture USB reader").apply { isDaemon = true }
        reader = input
        input.start()
        try {
            val handshakeDeadline = now() + TimeUnit.SECONDS.toNanos(5)
            write(AoaFrame(AoaKind.CLIENT_HELLO, body = challenge).encode())
            var partialDeadline: Long? = null
            while (!ended.get()) {
                requireWire(ready.isDone || now() < handshakeDeadline)
                requireWire(partialDeadline?.let { now() < it } ?: true)
                var decoded = false
                val inputBytes = if (hasOutgoingData()) inputs.poll() else inputs.poll(10, TimeUnit.MILLISECONDS)
                requireWire(ready.isDone || now() < handshakeDeadline)
                requireWire(partialDeadline?.let { now() < it } ?: true)
                if (inputBytes != null) {
                    decoder.append(inputBytes)
                    while (true) {
                        val frame = decoder.next(keys?.macToPhone) ?: break
                        receive(frame)
                        decoded = true
                    }
                    streams.forEach { (id, ex) ->
                        repeat(ex.received) { send(AoaFrame(AoaKind.CREDIT, id, byteArrayOf(1))) }
                        ex.received = 0
                    }
                }
                if (!decoder.partial) partialDeadline = null
                else if (partialDeadline == null || decoded) partialDeadline = now() + TimeUnit.SECONDS.toNanos(5)
                if (ready.isDone && !ended.get()) {
                    while (true) open(pending.poll() ?: break)
                    // A control request can run even when the photo stream has no DATA credits.
                    streams.entries.sortedBy { it.value.request.url.encodedPath == "/photo" }.forEach { (id, ex) ->
                        requireWire(now() < ex.deadline)
                        sendProgress(id, ex)
                    }
                }
            }
        } catch (_: Exception) {
            if (!ended.get() && failure == null) {
                failure = if (!ready.isDone) "The USB link could not be verified. Replug and try again."
                else "USB disconnected. Photos will wait on this phone."
            }
        } finally {
            stop()
            keys = null
            streams.clear()
            pending.clear()
            input.join(250)
        }
    }

    private fun hasOutgoingData(): Boolean = pending.isNotEmpty() && ready.isDone ||
        streams.values.any { !it.sentFin && (it.earlyReply || it.credits > 0) }

    private fun receive(frame: AoaFrame) {
        val crypto = keys
        if (crypto == null) {
            requireWire(frame.kind == AoaKind.SERVER_HELLO)
            val next = AoaKeys(token, challenge, frame.body.copyOfRange(0, 32))
            if (!next.verify(frame.body.copyOfRange(32, 64), mac = true)) {
                failure = "The QR does not match this Mac. Scan its current Live Capture QR."
                throw IOException("Invalid Mac proof")
            }
            write(AoaFrame(AoaKind.CLIENT_PROOF, body = next.proof(mac = false)).encode())
            keys = next
            return
        }
        if (!ready.isDone) {
            requireWire(frame.kind == AoaKind.READY)
            ready.complete(Unit)
            onReady()
            return
        }
        val ex = streams[frame.stream]
        if (ex == null) {
            requireWire(frame.kind == AoaKind.CREDIT && frame.stream <= newestId)
            return
        }
        when (frame.kind) {
            AoaKind.DATA -> {
                requireWire(ex.received < AOA_CREDITS)
                ex.received++
                ex.earlyReply = true
                ex.response.append(frame.body)
            }
            AoaKind.CREDIT -> {
                requireWire(ex.credits < AOA_CREDITS)
                ex.credits++
            }
            AoaKind.FIN -> {
                val status = ex.response.finish()
                requireWire(status !in 200..299 || ex.headerOffset == ex.header.size && ex.bodyOffset == ex.body.size)
                if (!ex.sentFin) finishRequest(frame.stream, ex)
                streams.remove(frame.stream)
                ex.result.complete(status)
            }
            else -> throw IOException("Unexpected USB frame")
        }
    }

    private fun open(exchange: Exchange) {
        requireWire(now() < exchange.deadline && streams.size < 2 && newestId < 0xffffffffL)
        val request = exchange.request
        val body = request.body
        requireWire(body == null || body.contentLength() in 0..(64L * 1024 * 1024))
        exchange.body = when (body) {
            null -> byteArrayOf()
            is CaptureBody -> body.bytes
            else -> Buffer().apply { body.writeTo(this) }.readByteArray()
        }
        requireWire(body == null || exchange.body.size.toLong() == body.contentLength())
        exchange.header = buildString {
            append("${request.method} ${request.url.encodedPath} HTTP/1.1\r\nHost: localhost\r\n")
            request.headers.forEach { (name, value) -> append("$name: $value\r\n") }
            if (body != null) {
                append("Content-Length: ${exchange.body.size}\r\n")
                body.contentType()?.let { append("Content-Type: $it\r\n") }
            }
            append("Connection: close\r\n\r\n")
        }.toByteArray(Charsets.UTF_8)
        newestId += 2
        streams[newestId] = exchange
        send(AoaFrame(AoaKind.OPEN, newestId))
    }

    private fun sendProgress(id: Long, ex: Exchange) {
        if (ex.sentFin) return
        if (ex.earlyReply || (ex.headerOffset == ex.header.size && ex.bodyOffset == ex.body.size)) {
            finishRequest(id, ex)
            return
        }
        if (ex.credits == 0) return
        val header = ex.headerOffset < ex.header.size
        val buffer = if (header) ex.header else ex.body
        val offset = if (header) ex.headerOffset else ex.bodyOffset
        val next = minOf(buffer.size, offset + AOA_CHUNK)
        send(AoaFrame(AoaKind.DATA, id, buffer.copyOfRange(offset, next)))
        ex.credits--
        if (header) ex.headerOffset = next else ex.bodyOffset = next
    }

    private fun finishRequest(id: Long, ex: Exchange) {
        send(AoaFrame(AoaKind.FIN, id))
        ex.sentFin = true
    }

    private fun send(frame: AoaFrame) {
        requireWire(!ended.get())
        write(frame.encode(checkNotNull(keys).phoneToMac))
    }

    fun writeStalled(): Boolean {
        val started = writeStarted
        return started != 0L && now() - started >= TimeUnit.SECONDS.toNanos(5)
    }

    private fun write(record: ByteArray) {
        requireWire(!ended.get())
        writeStarted = now()
        try {
            io.write(record)
        } finally {
            writeStarted = 0L
        }
    }

    private fun now() = System.nanoTime()
}

private class AoaResponse {
    private val bytes = ByteArrayOutputStream()
    private val limit = 65_536

    fun append(chunk: ByteArray) {
        requireWire(bytes.size() + chunk.size <= limit)
        bytes.write(chunk)
    }

    fun finish(): Int {
        val raw = bytes.toByteArray()
        val text = raw.toString(Charsets.ISO_8859_1)
        val headerEnd = text.indexOf("\r\n\r\n")
        requireWire(headerEnd in 0..16_384)
        val lines = text.substring(0, headerEnd).split("\r\n")
        val code = Regex("^HTTP/1\\.1 ([1-5][0-9]{2})(?: [^\\r\\n]*)?$").matchEntire(lines.first())
            ?.groupValues?.get(1)?.toInt() ?: throw IOException("Invalid USB HTTP status")
        val headers = linkedMapOf<String, String>()
        lines.drop(1).forEach { line ->
            val colon = line.indexOf(':')
            requireWire(colon > 0)
            val name = line.substring(0, colon)
            requireWire(name.matches(Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]+")))
            val value = line.substring(colon + 1).trim(' ', '\t')
            requireWire(value.none { it < ' ' && it != '\t' } && headers.put(name.lowercase(), value) == null)
        }
        val encoding = headers["transfer-encoding"]
        requireWire(encoding == null || encoding.equals("identity", ignoreCase = true))
        val length = headers["content-length"]
        requireWire(length != null && length.matches(Regex("[0-9]+")) &&
            length.toIntOrNull() == raw.size - headerEnd - 4)
        return code
    }
}
