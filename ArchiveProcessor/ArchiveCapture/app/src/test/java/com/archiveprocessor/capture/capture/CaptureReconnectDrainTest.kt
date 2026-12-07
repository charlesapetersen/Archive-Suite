package com.archiveprocessor.capture.capture

import android.os.Looper
import androidx.lifecycle.viewModelScope
import com.archiveprocessor.capture.data.Prefs
import com.archiveprocessor.capture.data.SessionStore
import com.archiveprocessor.capture.net.MacEndpoint
import kotlinx.coroutines.cancel
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.BufferedInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketException
import java.time.Duration
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

@RunWith(RobolectricTestRunner::class)
class CaptureReconnectDrainTest {
    @Test fun restoredJpegsStayBoundedUntilTheReceiverAcknowledgesThem() {
        val app = RuntimeEnvironment.getApplication()
        val main = shadowOf(Looper.getMainLooper())
        val pageCount = 48
        val jpeg = Base64.getDecoder().decode(
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwg" +
                "JC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAA" +
                "AAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z"
        )
        val dir = File(app.filesDir, "capture").apply { mkdirs() }
        val pages = (1..pageCount).map { seq ->
            val file = File(dir, "img_%04d.jpg".format(seq)).apply { writeBytes(jpeg) }
            CapturedItem(seq.toLong(), file, "gScratch", seq, GroupType.DOCUMENT)
        }
        val store = SessionStore(app)
        assertTrue(store.save(pages, pageCount, pageCount.toLong() + 1, "gNext", null, emptyList()))

        val release = CountDownLatch(1)
        val live = AtomicInteger()
        val peak = AtomicInteger()
        val attempts = ConcurrentHashMap<Int, Int>()
        val acked = ConcurrentHashMap.newKeySet<Int>()
        val heartbeats = ConcurrentLinkedQueue<Int>()
        val workerFailure = ConcurrentLinkedQueue<Throwable>()
        val workers = Executors.newCachedThreadPool()
        val server = ServerSocket(0, pageCount, InetAddress.getByName("127.0.0.1"))
        val listener = thread(isDaemon = true, name = "s196-loopback") {
            while (!server.isClosed) {
                val connection = try {
                    server.accept()
                } catch (error: SocketException) {
                    if (!server.isClosed) workerFailure.add(error)
                    break
                }
                workers.execute {
                    connection.use { socket ->
                        try {
                            val input = socket.getInputStream().buffered()
                            val path = input.httpLine().split(' ')[1]
                            val headers = generateSequence { input.httpLine() }.takeWhile { it.isNotEmpty() }
                                .associate { it.substringBefore(": ").lowercase() to it.substringAfter(": ") }
                            val body = input.readNBytes(headers.getValue("content-length").toInt())
                            val response = when (path) {
                                "/photo" -> {
                                    assertArrayEquals(jpeg, body)
                                    val concurrent = live.incrementAndGet()
                                    peak.accumulateAndGet(concurrent, ::maxOf)
                                    val seq = headers.getValue("x-seq").toInt()
                                    val attempt = attempts.merge(seq, 1, Int::plus)!!
                                    try {
                                        check(release.await(20, TimeUnit.SECONDS))
                                        if (seq != 1 || attempt > 3) {
                                            acked.add(seq)
                                            "204 No Content"
                                        } else "503 Service Unavailable"
                                    } finally {
                                        live.decrementAndGet()
                                    }
                                }
                                "/phone/status" -> {
                                    heartbeats.add(headers.getValue("x-pending").toInt())
                                    "204 No Content"
                                }
                                else -> error("Unexpected request $path")
                            }
                            socket.getOutputStream().write(
                                "HTTP/1.1 $response\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray()
                            )
                        } catch (failure: Throwable) {
                            workerFailure.add(failure)
                        }
                    }
                }
            }
        }
        Prefs(app).saveEndpoint(MacEndpoint("127.0.0.1", server.localPort, "TESTTK", "Scratch Mac"))

        fun waitFor(what: String, until: () -> Boolean) {
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
            do {
                main.idle()
                workerFailure.peek()?.let { throw AssertionError("Scratch receiver failed", it) }
                if (until()) return
                Thread.sleep(10)
            } while (System.nanoTime() < deadline)
            error("Timed out waiting for $what")
        }

        val vm = CaptureViewModel(app)
        try {
            val admitted = vm.items.count { it.state == UploadState.UPLOADING }
            assertTrue(admitted >= 2)
            waitFor("all admitted JPEGs and a heartbeat before any ack") {
                attempts.size == admitted && heartbeats.contains(pageCount)
            }
            println("S-196 Android before acknowledgement: ${peak.get()}/$pageCount JPEGs loaded")
            assertTrue(acked.isEmpty())
            assertEquals(pageCount, store.load()?.items?.size)
            assertTrue(pages.all { it.file.exists() })
            assertEquals("JPEGs held by stalled sends", 2, peak.get())

            // Startup offers at most one heartbeat per admitted photo plus the resume report.
            // Advance the virtual retry clock until we've seen more reports than startup could send.
            repeat(admitted + 1) {
                val reports = heartbeats.size
                main.idleFor(Duration.ofSeconds(8))
                waitFor("another heartbeat while photo slots are occupied") { heartbeats.size > reports }
                assertEquals(pageCount, heartbeats.last())
                assertEquals(admitted, live.get())
                assertTrue(acked.isEmpty())
            }
            assertTrue(heartbeats.size > admitted + 1)
            release.countDown()
            waitFor("all other photos to drain and the failed page to yield its slot") {
                vm.sentCount == pageCount - 1 && vm.items.any { it.seq == 1 && it.state == UploadState.FAILED }
            }
            assertEquals(3, attempts[1])
            main.idleFor(Duration.ofSeconds(8))
            waitFor("automatic retry and drained heartbeat") { vm.sentCount == pageCount && heartbeats.lastOrNull() == 0 }
            main.idleFor(Duration.ofMillis(650))
            waitFor("acknowledgements saved and JPEGs retired") { vm.items.isEmpty() }
            assertEquals((1..pageCount).toSet(), acked)
            println("S-196 Android drained all $pageCount JPEGs, retried the failed page, and reported zero pending")
        } finally {
            release.countDown()
            vm.viewModelScope.cancel()
            server.close()
            listener.join()
            workers.shutdownNow()
        }
    }

    private fun BufferedInputStream.httpLine(): String = buildString {
        while (true) {
            val byte = read()
            if (byte == -1 || byte == '\n'.code) break
            if (byte != '\r'.code) append(byte.toChar())
        }
    }
}
