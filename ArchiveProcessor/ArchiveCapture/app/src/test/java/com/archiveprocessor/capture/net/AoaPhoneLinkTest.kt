package com.archiveprocessor.capture.net

import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

class AoaPhoneLinkTest {
    private val token = AOA_TEST_TOKEN
    private val phoneChallenge = ByteArray(32) { it.toByte() }
    private val macChallenge = ByteArray(32) { (it + 32).toByte() }

    @Test fun sharedProofAndRecordVectors() {
        val mac = AoaKeys(token, phoneChallenge, macChallenge)
        val phone = AoaKeys(token, phoneChallenge, macChallenge)
        assertArrayEquals(
            "1b1c2cbbe12be4e22fddd71ef53d65b6d0f245567cbedcaf2189e3038b3494e8".hex(),
            mac.proof(mac = true)
        )
        assertArrayEquals(
            "60db1ff5ba87266541b4ceae46998d8a2d354d4caeb838de02b22c1750c54cfd".hex(),
            phone.proof(mac = false)
        )
        val ready = AoaFrame(AoaKind.READY).encode(mac.macToPhone)
        val open = AoaFrame(AoaKind.OPEN, 1).encode(phone.phoneToMac)
        assertArrayEquals("4143414f01040000000000000000001009fb60538c30cbfec7d5ef3c46fcdb6d00".hex(), ready)
        assertArrayEquals("4143414f011000000000000100000010959b675c98867c424ff702b15ed73f1a00".hex(), open)

        val data = AoaFrame(AoaKind.DATA, 1, byteArrayOf(10, 20, 30)).encode(phone.phoneToMac)
        val decoder = AoaDecoder()
        decoder.append(open, 3)
        assertNull(decoder.next(mac.phoneToMac))
        decoder.append(open.copyOfRange(3, 15))
        assertNull(decoder.next(mac.phoneToMac))
        decoder.append(open.copyOfRange(15, open.size) + data)
        val opened = decoder.next(mac.phoneToMac)
        assertEquals(AoaKind.OPEN, opened?.kind)
        assertEquals(1L, opened?.stream)
        assertArrayEquals(byteArrayOf(10, 20, 30), decoder.next(mac.phoneToMac)?.body)
        assertNull(decoder.next(mac.phoneToMac))
    }

    @Test fun rejectsInvalidHeadersPaddingAndReplay() {
        val hello = AoaFrame(AoaKind.CLIENT_HELLO, body = phoneChallenge).encode()
        for ((offset, value) in listOf(0 to 0, 4 to 2, 6 to 1, 12 to 1, (hello.size - 1) to 1)) {
            val damaged = hello.copyOf().also { it[offset] = value.toByte() }
            val result = runCatching { AoaDecoder().apply { append(damaged) }.next() }
            assertTrue("Accepted malformed record byte at offset $offset", result.isFailure)
        }
        val sender = AoaKeys(token, phoneChallenge, macChallenge)
        val receiver = AoaKeys(token, phoneChallenge, macChallenge)
        val ready = AoaFrame(AoaKind.READY).encode(sender.macToPhone)
        val decoder = AoaDecoder()
        decoder.append(ready)
        assertEquals(AoaKind.READY, decoder.next(receiver.macToPhone)?.kind)
        decoder.append(ready)
        assertTrue(runCatching { decoder.next(receiver.macToPhone) }.isFailure)

        val newChallenge = phoneChallenge.copyOf().also { it[0] = 64 }
        val newLink = AoaKeys(token, newChallenge, macChallenge)
        assertFalse(newLink.verify(sender.proof(mac = true), mac = true))
        assertTrue(runCatching {
            AoaDecoder().apply { append(ready) }.next(newLink.macToPhone)
        }.isFailure)
    }

    @Test fun authenticatedPingUsesLocalhostAndRequiresCompleteResponse() {
        for (reply in listOf(
            AoaTestReply.Valid, AoaTestReply.Truncated, AoaTestReply.Trailing, AoaTestReply.AmbiguousLength,
            AoaTestReply.Forged, AoaTestReply.BadCredit, AoaTestReply.FloodData
        )) {
            withLink(MockAoaMac(reply)) { link, mac ->
                val result = runCatching { link.exchange(request("/ping"), 1_500) }
                assertEquals("receipt for $reply", reply == AoaTestReply.Valid, result.getOrNull() == 200)
                val head = mac.firstHead.get()
                assertNotNull(head)
                assertTrue(head.startsWith("GET /ping HTTP/1.1\r\n"))
                assertTrue(head.contains("\r\nHost: localhost\r\n", ignoreCase = true))
                assertTrue(head.contains("\r\nConnection: close\r\n", ignoreCase = true))
            }
        }
    }

    @Test fun existingMacClientRoutesHeadersAndBodiesReachAccessoryUnchanged() {
        val requests = mutableListOf<AoaTestRequest>()
        withLink(MockAoaMac(statusFor = { requests.add(it); 200 })) { link, _ ->
            val endpoint = MacEndpoint("unused.invalid", 1234, token, "Mac", mode = "aoa")
            val client = MacClient(endpoint, link::exchange)
            val jpeg = byteArrayOf(-1, -40, 10, 20, -1, -39)
            assertEquals(Reachability.OK, client.reachability())
            assertTrue(client.postPhoto(jpeg, "gnew", 1, "folder", "Q3", 1963, 4, "Phone", "gold"))
            assertTrue(client.segmentComplete("gnew", "Q3", 1963, 4, "1"))
            assertTrue(client.reportStatus(PhoneQueueStatus("f121cd6d-9723-403f-a186-d0544e56c6a2", 10, 1)))
            assertTrue(client.sessionComplete())
            assertTrue(client.sessionDisconnect())
            assertEquals(
                listOf("GET /ping", "POST /photo", "POST /segment/complete",
                    "POST /phone/status", "POST /session/complete", "POST /session/disconnect"),
                requests.map { "${it.method} ${it.route}" }
            )
            assertTrue(requests.all { it.headers["authorization"] == "Bearer $token" })
            val photo = requests[1]
            assertEquals(
                mapOf("x-group" to "gnew", "x-seq" to "1", "x-type" to "folder", "x-device" to "Phone",
                    "x-quality" to "Q3", "x-year" to "1963", "x-month" to "4", "x-replaces" to "gold"),
                photo.headers.filterKeys { it.startsWith("x-") }
            )
            assertEquals("image/jpeg", photo.headers["content-type"])
            assertArrayEquals(jpeg, photo.body)
            assertEquals(
                mapOf("x-group" to "gnew", "x-quality" to "Q3", "x-year" to "1963", "x-month" to "4", "x-seqs" to "1"),
                requests[2].headers.filterKeys { it.startsWith("x-") }
            )
            assertEquals(
                mapOf("x-pending" to "1", "x-phone-sender" to "f121cd6d-9723-403f-a186-d0544e56c6a2",
                    "x-phone-status-revision" to "10"),
                requests[3].headers.filterKeys { it.startsWith("x-") }
            )
            assertTrue(requests.filter { it.route != "/photo" }.all { it.body.isEmpty() })
        }
    }

    @Test fun wrongMacProofCannotOpenAStream() {
        val mac = MockAoaMac(AoaTestReply.WrongProof)
        val ready = CountDownLatch(1)
        val link = AoaPhoneLink(token, mac, onReady = { ready.countDown() }, challenge = phoneChallenge)
        val worker = thread(isDaemon = true) { runCatching { link.run() } }
        try {
            assertTrue(mac.hello.await(3, TimeUnit.SECONDS))
            assertFalse(runCatching { link.exchange(request("/ping"), 1_000) }.getOrNull() == 200)
            assertEquals(1L, ready.count)
            assertFalse(mac.proofReceived.get())
            assertNull(mac.firstHead.get())
        } finally {
            link.stop()
            worker.join(3_000)
            assertFalse(worker.isAlive)
        }
    }

    @Test fun early401And413StopBodyAndKeepRequestFin() {
        val jpeg = ByteArray(256 * 1024) { 0x61 }
        for ((reply, status) in listOf(AoaTestReply.Early401 to 401, AoaTestReply.Early413 to 413)) {
            withLink(MockAoaMac(reply)) { link, mac ->
                assertEquals(status, link.exchange(request("/photo", jpeg), 3_000))
                assertTrue(mac.photoFin.await(2, TimeUnit.SECONDS))
                assertTrue(mac.photoBytes < jpeg.size)
                assertEquals(200, link.exchange(request("/ping"), 1_000))
            }
        }
    }

    @Test fun prematureSuccessCannotConfirmAnUnsentPhoto() {
        withLink(MockAoaMac(AoaTestReply.EarlySuccess)) { link, _ ->
            assertFalse(runCatching {
                link.exchange(request("/photo", ByteArray(256 * 1024)), 2_000)
            }.getOrNull() == 200)
        }
    }

    @Test fun heartbeatGetsAStreamWhilePhotoWaitsForCredit() {
        val jpeg = ByteArray(64 * 1024) { 0x61 }
        withLink(MockAoaMac(AoaTestReply.BackPressure)) { link, mac ->
            val photo = AtomicReference<Result<Int>>()
            val caller = thread(isDaemon = true) {
                photo.set(runCatching { link.exchange(request("/photo", jpeg), 5_000) })
            }
            try {
                assertTrue(mac.photoBlocked.await(2, TimeUnit.SECONDS))
                assertNull("photo must wait for credit", photo.get())
                assertEquals(200, link.exchange(request("/phone/status", byteArrayOf()), 2_000))
                caller.join(3_000)
                assertEquals(200, photo.get()?.getOrThrow())
                assertTrue(mac.photoBytes >= jpeg.size)
            } finally {
                link.stop()
                caller.join(3_000)
                assertFalse(caller.isAlive)
            }
        }
    }

    @Test fun detachDuringPhotoFailsExchangeWithoutReceipt() {
        val jpeg = ByteArray(64 * 1024)
        withLink(MockAoaMac(AoaTestReply.BackPressure)) { link, mac ->
            val photo = AtomicReference<Result<Int>>()
            val caller = thread(isDaemon = true) {
                photo.set(runCatching { link.exchange(request("/photo", jpeg), 4_000) })
            }
            try {
                assertTrue(mac.photoBlocked.await(2, TimeUnit.SECONDS))
                mac.close()
                caller.join(2_000)
                assertFalse(caller.isAlive)
                assertFalse(photo.get()?.getOrNull() == 200)
            } finally {
                link.stop()
                caller.join(3_000)
                assertFalse(caller.isAlive)
            }
        }
    }

    private fun withLink(mac: MockAoaMac, test: (AoaPhoneLink, MockAoaMac) -> Unit) {
        val ready = CountDownLatch(1)
        val failure = AtomicReference<Throwable>()
        val link = AoaPhoneLink(token, mac, onReady = { ready.countDown() }, challenge = phoneChallenge)
        val worker = thread(isDaemon = true) { runCatching { link.run() }.onFailure(failure::set) }
        try {
            assertTrue("handshake failed: ${failure.get()}", ready.await(3, TimeUnit.SECONDS))
            test(link, mac)
        } finally {
            link.stop()
            worker.join(3_000)
            assertFalse(worker.isAlive)
        }
    }

    private fun request(path: String, body: ByteArray? = null): Request =
        Request.Builder().url("http://unused.invalid:1234$path").header("Authorization", "Bearer $token")
            .apply { if (body != null) post(body.toRequestBody()) }
            .build()

    private fun String.hex(): ByteArray = chunked(2).map { it.toInt(16).toByte() }.toByteArray()
}

internal val AOA_TEST_TOKEN = (0 until 32).joinToString("") { it.toString(36) }

internal data class AoaTestRequest(val method: String, val route: String, val headers: Map<String, String>, val body: ByteArray) {
    companion object {
        fun parse(bytes: ByteArray): AoaTestRequest {
            val raw = bytes.toString(Charsets.ISO_8859_1)
            val headEnd = raw.indexOf("\r\n\r\n")
            check(headEnd > 0)
            val head = raw.substring(0, headEnd).split("\r\n")
            val headers = head.drop(1).associate { line ->
                line.substringBefore(':').lowercase() to line.substringAfter(':').trim()
            }
            val body = bytes.copyOfRange(headEnd + 4, bytes.size)
            check(body.size.toString() == (headers["content-length"] ?: "0"))
            val (method, route) = head.first().split(' ')
            return AoaTestRequest(method, route, headers, body)
        }
    }
}

internal enum class AoaTestReply {
    Valid, Truncated, Trailing, AmbiguousLength, Forged, BadCredit, FloodData, WrongProof,
    Early401, Early413, EarlySuccess, BackPressure
}

/** Pretend to be a Mac on the far side of the accessory pipe. No Android stubs or IP listeners. */
internal class MockAoaMac(
    private val reply: AoaTestReply = AoaTestReply.Valid,
    private val statusFor: ((AoaTestRequest) -> Int?)? = null
) : AoaBulkIo {
    private val macChallenge = ByteArray(32) { (it + 32).toByte() }
    private val inbound = LinkedBlockingQueue<ByteArray>()
    private val decoder = AoaDecoder()
    private val closed = AtomicBoolean()
    private lateinit var keys: AoaKeys
    private var verified = false
    private val heads = mutableMapOf<Long, String>()
    private val requestBodies = mutableMapOf<Long, ByteArrayOutputStream>()
    private var photoStream = 0L
    private var pausedCredits = 0
    private var letPhotoDrain = false
    val hello = CountDownLatch(1)
    val photoBlocked = CountDownLatch(1)
    val photoFin = CountDownLatch(1)
    val proofReceived = AtomicBoolean()
    val firstHead = AtomicReference<String>()
    @Volatile var photoBytes = 0
        private set

    override fun read(buffer: ByteArray): Int {
        if (closed.get()) throw EOFException()
        val packet = inbound.poll(15, TimeUnit.MILLISECONDS) ?: return 0
        packet.copyInto(buffer)
        return packet.size
    }

    @Synchronized
    override fun write(record: ByteArray) {
        if (closed.get()) throw EOFException()
        decoder.append(record)
        val frame = checkNotNull(decoder.next(if (verified) keys.phoneToMac else null))
        check(decoder.next(if (verified) keys.phoneToMac else null) == null)
        when (frame.kind) {
            AoaKind.CLIENT_HELLO -> {
                keys = AoaKeys(AOA_TEST_TOKEN, frame.body, macChallenge)
                val proof = keys.proof(mac = true)
                if (reply == AoaTestReply.WrongProof) proof[0] = (proof[0].toInt() xor 1).toByte()
                send(AoaFrame(AoaKind.SERVER_HELLO, body = macChallenge + proof), sealed = false)
                hello.countDown()
            }
            AoaKind.CLIENT_PROOF -> {
                proofReceived.set(true)
                assertArrayEquals(keys.proof(mac = false), frame.body)
                verified = true
                send(AoaFrame(AoaKind.READY))
            }
            AoaKind.OPEN -> {
                assertTrue(verified)
                assertTrue(frame.stream > 0 && frame.stream % 2 == 1L)
            }
            AoaKind.DATA -> requestData(frame)
            AoaKind.FIN -> requestFinished(frame.stream)
            AoaKind.CREDIT -> assertArrayEquals(byteArrayOf(1), frame.body)
            else -> error("Unexpected phone frame ${frame.kind}")
        }
    }

    private fun requestData(frame: AoaFrame) {
        val stream = frame.stream
        val initial = stream !in heads
        if (initial) {
            val head = frame.body.toString(Charsets.UTF_8).substringBefore("\r\n\r\n") + "\r\n"
            heads[stream] = head
            firstHead.compareAndSet(null, head)
            if (head.startsWith("POST /photo ")) photoStream = stream
        }
        if (statusFor != null) requestBodies.getOrPut(stream) { ByteArrayOutputStream() }.write(frame.body)
        if (stream == photoStream) photoBytes += frame.body.size
        if (stream == photoStream && reply == AoaTestReply.BackPressure && !letPhotoDrain) {
            pausedCredits += 1
            check(pausedCredits <= 4)
            if (pausedCredits == 4) photoBlocked.countDown()
            return
        }
        if (initial && stream == photoStream) {
            when (reply) {
                AoaTestReply.Early401 -> respond(stream, 401, "{}", AoaTestReply.Valid)
                AoaTestReply.Early413 -> respond(stream, 413, "{}", AoaTestReply.Valid)
                AoaTestReply.EarlySuccess -> respond(stream, 200, "{}", AoaTestReply.Valid)
                else -> Unit
            }
        }
        send(AoaFrame(AoaKind.CREDIT, stream, byteArrayOf(1)))
    }

    private fun requestFinished(stream: Long) {
        if (stream == photoStream) {
            photoFin.countDown()
            if (reply in listOf(AoaTestReply.Early401, AoaTestReply.Early413, AoaTestReply.EarlySuccess)) return
            assertTrue(reply != AoaTestReply.BackPressure || letPhotoDrain)
        }
        val request = requestBodies.remove(stream)
        val status = if (request == null) 200 else statusFor?.invoke(AoaTestRequest.parse(request.toByteArray()))
        if (status == null) {
            close()
            return
        }
        respond(stream, status, if (status == 200) "{\"ok\":true}" else "{\"ok\":false}", reply)
        if (reply == AoaTestReply.BackPressure && heads[stream]?.startsWith("POST /phone/status ") == true) {
            letPhotoDrain = true
            repeat(pausedCredits) { send(AoaFrame(AoaKind.CREDIT, photoStream, byteArrayOf(1))) }
        }
    }

    private fun respond(stream: Long, code: Int, body: String, shape: AoaTestReply) {
        val length = body.length + if (shape == AoaTestReply.Truncated) 1 else 0
        val duplicate = if (shape == AoaTestReply.AmbiguousLength) "Content-Length: $length\r\n" else ""
        val reason = when (code) {
            200 -> "OK"
            401 -> "Unauthorized"
            413 -> "Payload Too Large"
            else -> "Service Unavailable"
        }
        val raw = ("HTTP/1.1 $code $reason\r\nContent-Length: $length\r\n" +
            "${duplicate}Connection: close\r\n\r\n$body" + if (shape == AoaTestReply.Trailing) "!" else "")
            .encodeToByteArray()
        if (shape == AoaTestReply.BadCredit) {
            // A syntactically valid CREDIT in excess of the slots spent by the sender.
            send(AoaFrame(AoaKind.CREDIT, stream, byteArrayOf(1)))
        }
        if (shape == AoaTestReply.FloodData) {
            // Coalesce five DATA records before the reader can return even one of four credits.
            val burst = ByteArrayOutputStream()
            repeat(5) { index ->
                val part = raw.copyOfRange(raw.size * index / 5, raw.size * (index + 1) / 5)
                burst.write(AoaFrame(AoaKind.DATA, stream, part).encode(keys.macToPhone))
            }
            burst.write(AoaFrame(AoaKind.FIN, stream).encode(keys.macToPhone))
            inbound.add(burst.toByteArray())
            return
        }
        send(AoaFrame(AoaKind.DATA, stream, raw.copyOfRange(0, 7)), corrupt = shape == AoaTestReply.Forged)
        send(AoaFrame(AoaKind.DATA, stream, raw.copyOfRange(7, raw.size)))
        send(AoaFrame(AoaKind.FIN, stream))
    }

    private fun send(frame: AoaFrame, sealed: Boolean = true, corrupt: Boolean = false) {
        val record = frame.encode(if (sealed) keys.macToPhone else null)
        if (corrupt) record[16] = (record[16].toInt() xor 1).toByte()
        inbound.add(record.copyOfRange(0, 5))
        inbound.add(record.copyOfRange(5, record.size))
    }

    override fun close() { closed.set(true) }
}
