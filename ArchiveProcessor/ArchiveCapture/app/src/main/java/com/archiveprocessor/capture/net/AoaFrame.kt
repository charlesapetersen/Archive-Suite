package com.archiveprocessor.capture.net

import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal const val AOA_CHUNK = 4096
internal const val AOA_TRANSFER = 16384
internal const val AOA_CREDITS = 4

internal enum class AoaKind(val code: Int) {
    CLIENT_HELLO(1), SERVER_HELLO(2), CLIENT_PROOF(3), READY(4),
    OPEN(16), DATA(17), FIN(18), CREDIT(19);
    val sealed get() = code >= 4

    fun valid(stream: Long, size: Int): Boolean {
        if (stream !in 0..0xffffffffL) return false
        val active = stream % 2 == 1L
        return when (this) {
            CLIENT_HELLO, CLIENT_PROOF -> stream == 0L && size == 32
            SERVER_HELLO -> stream == 0L && size == 64
            READY -> stream == 0L && size == 0
            OPEN, FIN -> active && size == 0
            DATA -> active && size in 1..AOA_CHUNK
            CREDIT -> active && size == 1
        }
    }
}

internal data class AoaFrame(val kind: AoaKind, val stream: Long = 0, val body: ByteArray = byteArrayOf()) {
    fun encode(cipher: AoaCipher? = null): ByteArray {
        requireWire(kind.sealed == (cipher != null) && kind.valid(stream, body.size))
        requireWire(kind != AoaKind.CREDIT || body.single() == 1.toByte())
        val size = body.size + if (kind.sealed) 16 else 0
        val header = ByteBuffer.allocate(16).putInt(0x4143414f).put(1).put(kind.code.toByte())
            .putShort(0).putInt(stream.toInt()).putInt(size).array()
        val payload = cipher?.crypt(true, header, body) ?: body
        return if (size % 2 == 0) header + payload + byteArrayOf(0) else header + payload
    }
}

internal class AoaDecoder {
    private val bytes = ByteArray(AOA_TRANSFER + AOA_CHUNK + 32)
    private var size = 0
    val partial get() = size != 0

    fun append(input: ByteArray, count: Int = input.size) {
        requireWire(count in 0..minOf(AOA_TRANSFER, input.size) && size + count <= bytes.size)
        input.copyInto(bytes, size, 0, count)
        size += count
    }

    fun next(cipher: AoaCipher? = null): AoaFrame? {
        if (size < 16) return null
        val header = ByteBuffer.wrap(bytes, 0, 16)
        requireWire(header.int == 0x4143414f && header.get() == 1.toByte())
        val kind = AoaKind.entries.find { it.code == bytes[5].toInt() } ?: throw IOException("Unknown AOA record")
        header.get()
        requireWire(header.short == 0.toShort() && kind.sealed == (cipher != null))
        val stream = header.int.toLong() and 0xffffffffL
        val length = header.int
        requireWire(length in 0..(AOA_CHUNK + 16) && kind.valid(stream, length - if (kind.sealed) 16 else 0))
        val end = 16 + length
        val padded = end + if (end % 2 == 0) 1 else 0
        if (size < padded) return null
        requireWire(padded == end || bytes[end] == 0.toByte())
        val payload = bytes.copyOfRange(16, end)
        val body = cipher?.crypt(false, bytes.copyOfRange(0, 16), payload) ?: payload
        requireWire(kind != AoaKind.CREDIT || body.single() == 1.toByte())
        bytes.copyInto(bytes, 0, padded, size)
        size -= padded
        return AoaFrame(kind, stream, body)
    }
}

internal class AoaCipher(key: ByteArray) {
    private val key = SecretKeySpec(key, "AES")
    private var counter = 0L

    fun crypt(encrypt: Boolean, header: ByteArray, bytes: ByteArray): ByteArray {
        requireWire(counter != -1L)
        val nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter).array()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(if (encrypt) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, nonce))
        cipher.updateAAD(header)
        val result = cipher.doFinal(bytes)
        counter++
        return result
    }
}

internal class AoaKeys(token: String, phone: ByteArray, mac: ByteArray) {
    private val challenges = phone + mac
    private val extracted = hmac(challenges, token.toByteArray(Charsets.UTF_8))
    private val proofKey = key("proof")
    val phoneToMac = AoaCipher(key("phone-to-mac"))
    val macToPhone = AoaCipher(key("mac-to-phone"))

    fun proof(mac: Boolean) = hmac(proofKey, byteArrayOf(if (mac) 0x4d else 0x50) + challenges)
    fun verify(proof: ByteArray, mac: Boolean) = MessageDigest.isEqual(proof, proof(mac))

    private fun key(label: String) =
        hmac(extracted, "ArchiveCapture/AOA/v1/$label".toByteArray(Charsets.US_ASCII) + byteArrayOf(1))

    private fun hmac(key: ByteArray, bytes: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }.doFinal(bytes)
}

internal fun requireWire(condition: Boolean) {
    if (!condition) throw IOException("Invalid AOA record or HTTP exchange")
}
