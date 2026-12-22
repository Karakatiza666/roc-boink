// ImageStore against a server on this machine: the cache on disk, one download at a time, the failures and the decode size.
package dev.boink.host

import com.sun.net.httpserver.HttpServer
import java.io.File
import java.io.IOException
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ImageStoreTest {
    private val hits = ConcurrentHashMap<String, AtomicInteger>()
    private val gate = CountDownLatch(1)
    private val dir = File.createTempFile("boink-images", "").also { it.delete() }
    private val pool = Executors.newCachedThreadPool()
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        executor = pool
        createContext("/") { x ->
            val path = x.requestURI.path
            hits.computeIfAbsent(path) { AtomicInteger() }.incrementAndGet()
            if (path == "/slow") gate.await(10, TimeUnit.SECONDS)
            val status = when (path) {
                "/missing" -> 404
                "/moved" -> 302
                else -> 200
            }
            if (path == "/moved") x.responseHeaders.add("Location", "/a")
            if (path == "/private") x.responseHeaders.add("Cache-Control", "private, no-store")
            val body = body(path)
            x.sendResponseHeaders(status, body.size.toLong())
            x.responseBody.use { it.write(body) }
        }
        start()
    }

    private fun body(path: String) = ByteArray(100) { path.length.toByte() }
    private fun url(path: String) = "http://127.0.0.1:${server.address.port}$path"
    private fun hits(path: String) = hits[path]?.get() ?: 0

    @After
    fun stop() {
        server.stop(0)
        pool.shutdownNow()
        dir.deleteRecursively()
    }

    @Test
    fun `a second load is from the disk, also in a new store`() {
        assertArrayEquals(body("/a"), ImageStore(dir).bytes(url("/a")))
        assertArrayEquals(body("/a"), ImageStore(dir).bytes(url("/a")))
        assertEquals(1, hits("/a"))
    }

    @Test
    fun `two loads at once are one download`() {
        val store = ImageStore(dir)
        val loads = List(4) { pool.submit<ByteArray> { store.bytes(url("/slow")) } }
        Thread.sleep(500)
        gate.countDown()
        for (l in loads) assertArrayEquals(body("/slow"), l.get(10, TimeUnit.SECONDS))
        assertEquals(1, hits("/slow"))
    }

    @Test
    fun `a failure is not kept`() {
        val store = ImageStore(dir)
        repeat(2) { assertEquals("status 404", assertThrows(IOException::class.java) { store.bytes(url("/missing")) }.message) }
        assertEquals(2, hits("/missing"))
    }

    @Test
    fun `no-store is not written, drop forgets, a redirect is followed`() {
        val store = ImageStore(dir)
        repeat(2) { store.bytes(url("/private")) }
        assertEquals(2, hits("/private"))
        assertArrayEquals(body("/a"), store.bytes(url("/moved")))
        store.drop(url("/moved"))
        store.bytes(url("/moved"))
        assertEquals(2, hits("/moved"))
    }

    @Test
    fun `other schemes and large bodies are refused`() {
        assertThrows(IOException::class.java) { ImageStore(dir).bytes("file:///etc/hostname") }
        assertThrows(IOException::class.java) { ImageStore(dir, maxBytes = 99).bytes(url("/a")) }
    }

    @Test
    fun `the oldest use leaves a full cache`() {
        val store = ImageStore(dir, maxDisk = 250)
        for ((i, p) in listOf("/a", "/bb").withIndex()) {
            store.bytes(url(p))
            dir.listFiles()!!.maxBy { it.lastModified() }.setLastModified(1000L * (i + 1))
        }
        store.bytes(url("/a")) // a use
        store.bytes(url("/ccc"))
        store.bytes(url("/a"))
        store.bytes(url("/bb"))
        assertEquals(1, hits("/a"))
        assertEquals(2, hits("/bb"))
    }

    @Test
    fun `a log line has no query, fragment or user, and a release build has none`() {
        val url = "https://me:secret@example.com:8/a/b.png?token=secret#secret"
        assertEquals("image https://example.com:8/a/b.png: 1x1 of 2x2", imageLogLine(true, url, "1x1 of 2x2"))
        assertEquals("image https://example.com:8/a/b.png: no https://example.com:8/a/b.png", imageLogLine(true, url, "no $url"))
        assertEquals("image (not an http URL): no protocol: (not an http URL)", imageLogLine(true, "a.png?token=secret", "no protocol: a.png?token=secret"))
        assertEquals("image http://h/a: at http://h/b", imageLogLine(true, "http://h/a", "at http://h/b?token=secret"))
        assertEquals(null, imageLogLine(false, url, "status 404"))
    }

    @Test
    fun `the decode size`() {
        assertEquals(1, imageSample(100, 100, 300, 300))
        assertEquals(8, imageSample(3000, 2000, 262, null))
        assertEquals(2, imageSample(3000, 2000, 1080, 2400))
        assertEquals(1, imageSample(100, 4000, 100, null))
        assertEquals(4, imageSample(3000, 2000, 700, 500))
        assertEquals(4, imageSample(12000, 1000, null, null))
        assertEquals(4, imageSample(10000, 10000, 10000, 10000))
    }
}
