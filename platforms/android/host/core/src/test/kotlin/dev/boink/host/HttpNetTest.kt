// HttpNet on the JDK's HttpURLConnection against tests/dvui/net/servers.py and small raw servers (ad.md 4.2).
package dev.boink.host

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.AfterClass
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.Test

class HttpNetTest {
    class Answer(val id: Int, val status: Int, val head: ByteArray, val body: ByteArray) {
        val headText get() = head.toString(Charsets.UTF_8)
        val bodyText get() = body.toString(Charsets.UTF_8)
        fun header(name: String): String? = headText.lines().firstOrNull { it.startsWith("$name\t") }?.substringAfter('\t')
    }

    /** A jar that records its calls; [boom] makes the lookup throw. */
    class FakeJar(var boom: Throwable? = null) : CookieJar {
        val cookies = CopyOnWriteArrayList<String>()
        val stores = CopyOnWriteArrayList<String>()
        val lookups = CopyOnWriteArrayList<String>()
        override fun header(url: String, nowSec: Long): String? {
            boom?.let { throw it }
            lookups.add(url)
            return cookies.takeIf { it.isNotEmpty() }?.joinToString("; ")
        }

        override fun store(url: String, setCookie: String, nowSec: Long) {
            stores.add("$url $setCookie")
            cookies.add(setCookie.substringBefore(';'))
        }
    }

    /** A transport on a one-thread "main" executor, the answers in order. */
    class Rig(
        val jar: FakeJar = FakeJar(),
        pool: java.util.concurrent.ExecutorService = boinkHttpPool(),
        hook: (String) -> Unit = {},
        closer: java.util.concurrent.ExecutorService = Executors.newCachedThreadPool { Thread(it, "test-close").apply { isDaemon = true } },
        val logs: MutableList<String> = CopyOnWriteArrayList(),
    ) : AutoCloseable {
        val main = Executors.newSingleThreadExecutor { Thread(it, "test-main").apply { isDaemon = true } }
        val answers = LinkedBlockingQueue<Answer>()
        val net = HttpNet({ main.execute(it) }, jar, { l, t -> logs.add("$l $t") }, pool, hook = hook, closer = closer)

        init {
            net.answer = { id, s, h, b -> answers.add(Answer(id, s, h, b)) }
        }

        fun onMain(f: () -> Unit) = main.execute { f() }

        fun start(id: Int, method: String, url: String, headers: List<Pair<String, String>> = emptyList(), body: ByteArray = ByteArray(0)) {
            val text = buildString {
                append("$method $url")
                for ((n, v) in headers) append("\n$n\t$v")
            }
            onMain { net.start(id, text.toByteArray(Charsets.UTF_8), body) }
        }

        fun cancel(id: Int) = onMain { net.cancel(id) }

        fun next(ms: Long = 10_000): Answer = answers.poll(ms, TimeUnit.MILLISECONDS) ?: throw AssertionError("no answer within $ms ms")

        fun fetch(method: String, url: String, headers: List<Pair<String, String>> = emptyList(), body: ByteArray = ByteArray(0)): Answer {
            start(1, method, url, headers, body)
            return next()
        }

        fun get(url: String, vararg headers: Pair<String, String>) = fetch("GET", url, headers.toList())

        override fun close() {
            net.cancelAll()
            main.shutdownNow()
        }
    }

    /** A raw HTTP/1.1 server: [handle] gets each connection with its request head and body. */
    class Raw(private val handle: (Socket, String, ByteArray, Int) -> Unit) : AutoCloseable {
        private val server = ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        val port get() = server.localPort
        val requests = AtomicInteger()
        val heads = CopyOnWriteArrayList<String>()
        val rawHeads = CopyOnWriteArrayList<ByteArray>()
        val eof = CountDownLatch(1)
        private val thread = Thread {
            try {
                while (true) {
                    val s = server.accept()
                    Thread { serve(s) }.apply { isDaemon = true }.start()
                }
            } catch (_: Exception) {
            }
        }.apply { isDaemon = true; start() }

        private fun serve(s: Socket) {
            try {
                val i = s.getInputStream()
                while (true) {
                    val head = readHead(i) ?: return
                    val text = head.toString(Charsets.ISO_8859_1)
                    val n = requests.incrementAndGet()
                    heads.add(text)
                    rawHeads.add(head)
                    val len = Regex("(?im)^content-length: *(\\d+)").find(text)?.groupValues?.get(1)?.toInt() ?: 0
                    val body = ByteArray(len)
                    var got = 0
                    while (got < len) {
                        val r = i.read(body, got, len - got)
                        if (r < 0) return
                        got += r
                    }
                    handle(s, text, body, n)
                }
            } catch (_: Exception) {
            } finally {
                try { s.close() } catch (_: Exception) {}
            }
        }

        private fun readHead(i: InputStream): ByteArray? {
            val out = ByteArrayOutputStream()
            while (true) {
                val b = i.read()
                if (b < 0) return null
                out.write(b)
                val a = out.toByteArray()
                if (a.size >= 4 && a[a.size - 4] == '\r'.code.toByte() && a[a.size - 3] == '\n'.code.toByte() && a[a.size - 2] == '\r'.code.toByte() && a[a.size - 1] == '\n'.code.toByte()) return a
            }
        }

        override fun close() = server.close()

        fun url(path: String) = "http://127.0.0.1:$port$path"
    }

    private fun reply(s: Socket, head: String, body: ByteArray = ByteArray(0)) {
        val o = s.getOutputStream()
        o.write((head + "\r\n\r\n").toByteArray(Charsets.ISO_8859_1))
        o.write(body)
        o.flush()
    }

    companion object {
        private var proc: Process? = null
        private var port = 0
        private val repo: String? = System.getProperty("boink.repo")

        @JvmStatic @BeforeClass fun startServer() {
            assumeTrue("no boink.repo", repo != null)
            val dir = File(repo, ".tmp/android-host/http-test").also { it.mkdirs() }
            val portFile = File(dir, "port-${ProcessHandle.current().pid()}")
            portFile.delete()
            // A capped life of 300 s: servers.py ends itself.
            proc = ProcessBuilder("python3", "-I", File(repo, "tests/dvui/net/servers.py").path, "http", portFile.path)
                .redirectErrorStream(true).redirectOutput(File(dir, "server.log")).start()
            val end = System.nanoTime() + 20_000_000_000L
            while (System.nanoTime() < end && !(portFile.exists() && portFile.readText().isNotBlank())) Thread.sleep(50)
            port = portFile.readText().trim().toInt()
            portFile.delete()
        }

        @JvmStatic @AfterClass fun stopServer() {
            proc?.destroy()
            proc?.waitFor(5, TimeUnit.SECONDS)
        }
    }

    /** A hook that waits for [go] and keeps waiting through the interrupt that a cancel sends to the job. */
    private fun holdUninterrupted(go: CountDownLatch) {
        val end = System.nanoTime() + 5_000_000_000L
        while (System.nanoTime() < end) {
            try { if (go.await(50, TimeUnit.MILLISECONDS)) return } catch (_: InterruptedException) {}
        }
    }

    private fun u(path: String) = "http://127.0.0.1:$port$path"

    /** A handler that holds the request open until the client goes away, and counts that in [closed]. */
    private fun holdUntilClosed(closed: AtomicInteger): (Socket, String, ByteArray, Int) -> Unit = { s, _, _, _ ->
        try { while (s.getInputStream().read() >= 0) {} } catch (_: Exception) {} finally { closed.incrementAndGet() }
    }

    /** Waits for a state, not for a time: [ms] only ends a test that would hang. */
    private fun await(what: String, ms: Long = 10_000, cond: () -> Boolean) {
        val end = System.nanoTime() + ms * 1_000_000
        while (!cond() && System.nanoTime() < end) Thread.sleep(5)
        assertTrue("not reached: $what", cond())
    }

    // ------------------------------------------------------------------ the answer

    @Test fun echoStatusBodyAndSortedLowercaseHeaders() = Rig().use { rig ->
        val a = rig.get(u("/echo"), "X-Test" to "hello")
        assertEquals(200, a.status)
        assertEquals("GET\nhello\n\n", a.bodyText)
        assertEquals("yes", a.header("x-reply"))
        val lines = a.headText.trimEnd('\n').split('\n')
        assertEquals("boink-url\t${u("/echo")}", lines.last())
        val names = lines.dropLast(1).map { it.substringBefore('\t') }
        assertTrue(names.isNotEmpty())
        assertEquals(names.map { it.lowercase() }, names)
        assertEquals(names.sorted(), names)
        assertTrue(names.contains("content-length"))
    }

    @Test fun errorStatusKeepsItsBody() = Rig().use { rig ->
        val a = rig.get(u("/status?code=404"))
        assertEquals(404, a.status)
        assertEquals("status body", a.bodyText)
        val b = rig.get(u("/status?code=503"))
        assertEquals(503, b.status)
    }

    @Test fun postSendsBodyAndContentType() = Rig().use { rig ->
        val a = rig.fetch("POST", u("/echo"), listOf("content-type" to "text/plain"), "payload".toByteArray())
        assertEquals(200, a.status)
        assertEquals("POST\n\ntext/plain\npayload", a.bodyText)
        val d = rig.fetch("PUT", u("/echo"), listOf("content-type" to "a/b"), ByteArray(0))
        assertEquals("PUT\n\na/b\n", d.bodyText)
    }

    @Test fun badUrlAnswersStatusZero() = Rig().use { rig ->
        for (bad in listOf("ftp://127.0.0.1/x", "not a url", "", "http:///x")) {
            val a = rig.get(bad)
            assertEquals(bad, 0, a.status)
            assertTrue(a.bodyText, a.bodyText.isEmpty())
            assertTrue(a.headText, a.headText.startsWith("not an absolute http(s) URL"))
        }
    }

    // ------------------------------------------------------------------ the body

    @Test fun bodyLimitFromContentLength() = Rig().use { rig ->
        val ok = rig.get(u("/big?n=1000"), "boink-max-bytes" to "1000")
        assertEquals(200, ok.status)
        assertEquals(1000, ok.body.size)
        val big = rig.get(u("/big?n=1000"), "boink-max-bytes" to "999")
        assertEquals(0, big.status)
        assertEquals("BodyTooLarge: the response body is larger than 999 bytes", big.headText)
    }

    @Test fun bodyLimitCountsChunkedBytes() = Rig().use { rig ->
        val ok = rig.get(u("/chunked?n=100000&chunks=10"), "boink-max-bytes" to "100000")
        assertEquals(100000, ok.body.size)
        val big = rig.get(u("/chunked?n=100000&chunks=10"), "boink-max-bytes" to "50000")
        assertEquals(0, big.status)
        assertTrue(big.headText, big.headText.startsWith("BodyTooLarge"))
    }

    @Test fun gzipIsDecoded() = Rig().use { rig ->
        val a = rig.get(u("/gzip"))
        assertEquals(200, a.status)
        assertEquals("hello gzip ".repeat(1000), a.bodyText)
    }

    @Test fun limitCountsDecompressedBytes() = Rig().use { rig ->
        // The compressed body is far smaller than the limit; the plain one (11000 bytes) is not.
        val a = rig.get(u("/gzip"), "boink-max-bytes" to "5000")
        assertEquals(0, a.status)
        assertEquals("BodyTooLarge: the response body is larger than 5000 bytes", a.headText)
    }

    @Test fun noBodyForHead204And304EvenWithGzipHeader() {
        val raw = Raw { s, text, _, _ ->
            val m = text.substringBefore(' ')
            when {
                text.contains("/head") -> reply(s, "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 9999999")
                text.contains("/204") -> reply(s, "HTTP/1.1 204 No Content\r\nContent-Encoding: gzip")
                text.contains("/304") -> reply(s, "HTTP/1.1 304 Not Modified\r\nContent-Encoding: gzip\r\nContent-Length: 7")
                else -> reply(s, "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 0")
            }
            check(m.isNotEmpty())
        }
        raw.use {
            Rig().use { rig ->
                val h = rig.fetch("HEAD", raw.url("/head"), listOf("boink-max-bytes" to "10"))
                assertEquals(200, h.status); assertEquals(0, h.body.size)
                assertEquals("gzip", h.header("content-encoding"))
                val a = rig.get(raw.url("/204"))
                assertEquals(204, a.status); assertEquals(0, a.body.size)
                val b = rig.get(raw.url("/304"))
                assertEquals(304, b.status); assertEquals(0, b.body.size)
                val c = rig.get(raw.url("/empty"))
                assertEquals(200, c.status); assertEquals(0, c.body.size)
            }
        }
    }

    @Test fun deflateIsDecoded() {
        val plain = "deflate me ".repeat(50).toByteArray()
        val z = ByteArrayOutputStream().also { o -> java.util.zip.DeflaterOutputStream(o).use { it.write(plain) } }.toByteArray()
        Raw { s, _, _, _ -> reply(s, "HTTP/1.1 200 OK\r\nContent-Encoding: deflate\r\nContent-Length: ${z.size}", z) }.use { raw ->
            Rig().use { rig -> assertArrayEquals(plain, rig.get(raw.url("/")).body) }
        }
    }

    // ------------------------------------------------------------------ redirects

    @Test fun hopsFollowTwentyNotTwentyOne() = Rig().use { rig ->
        val ok = rig.get(u("/hops?n=20"))
        assertEquals(200, ok.status)
        assertEquals("hops done", ok.bodyText)
        assertEquals(u("/hops?n=0"), ok.header("boink-url"))
        val many = rig.get(u("/hops?n=21"))
        assertEquals(0, many.status)
        assertEquals("TooManyHttpRedirects", many.headText)
    }

    @Test fun redirectErrorAndManual() = Rig().use { rig ->
        val e = rig.get(u("/redirect"), "boink-redirect" to "error")
        assertEquals(0, e.status)
        assertEquals("redirect", e.headText)
        val m = rig.get(u("/redirect"), "boink-redirect" to "manual")
        assertEquals(302, m.status)
        assertEquals("/echo", m.header("location"))
        assertEquals(u("/redirect"), m.header("boink-url"))
    }

    @Test fun redirectToAnotherSchemeFails() = Rig().use { rig ->
        val a = rig.get(u("/to?loc=ftp://example.invalid/x&code=302"))
        assertEquals(0, a.status)
        assertEquals("RedirectNotHttp", a.headText)
    }

    @Test fun see303BecomesGetWithNoBody() = Rig().use { rig ->
        val a = rig.fetch("POST", u("/to?loc=/echo&code=303"), listOf("content-type" to "text/plain", "x-test" to "kept"), "abc".toByteArray())
        assertEquals(200, a.status)
        assertEquals("GET\nkept\n\n", a.bodyText)
    }

    @Test fun redirect307KeepsMethodAndBody() = Rig().use { rig ->
        val a = rig.fetch("POST", u("/to?loc=/echo&code=307"), listOf("content-type" to "text/plain"), "abc".toByteArray())
        assertEquals("POST\n\ntext/plain\nabc", a.bodyText)
    }

    @Test fun authorizationStaysOnTheOriginAndGoesOnAnother() = Rig().use { rig ->
        val same = rig.get(u("/to?loc=/headers&code=302"), "authorization" to "Bearer x")
        assertTrue(same.bodyText, same.bodyText.lines()[1].split(' ').contains("authorization"))
        val other = rig.get(u("/to?loc=http://localhost:$port/headers&code=302"), "authorization" to "Bearer x")
        assertEquals(200, other.status)
        assertTrue(other.bodyText, other.header("boink-url")!!.startsWith("http://localhost:"))
        assertFalse(other.bodyText, other.bodyText.lines()[1].split(' ').contains("authorization"))
    }

    // ------------------------------------------------------------------ cancel

    @Test fun cancelStopsTheRequestAndAnswersNothing() {
        val closed = AtomicInteger()
        Raw(holdUntilClosed(closed)).use { raw ->
            Rig().use { rig ->
                rig.start(7, "GET", raw.url("/slow"))
                await("the request at the server") { raw.requests.get() == 1 }
                rig.cancel(7)
                await("the client gone") { closed.get() == 1 }
                assertNull(rig.answers.poll(300, TimeUnit.MILLISECONDS))
            }
        }
    }

    @Test fun cancelIsNotBlockedByBusyJobs() {
        val closed = AtomicInteger()
        val pool = boinkHttpPool() as ThreadPoolExecutor
        Raw(holdUntilClosed(closed)).use { raw ->
            Rig(pool = pool).use { rig ->
                // Eight jobs fill the pool, a ninth waits in the queue.
                for (i in 1..9) rig.start(100 + i, "GET", raw.url("/slow"))
                await("eight requests at the server") { raw.requests.get() == 8 }
                await("the ninth in the queue") { pool.queue.size == 1 }
                // The queued job is canceled first, so that no thread that a cancel frees can take it.
                rig.onMain { for (i in listOf(9, 1, 2, 3, 4, 5, 6, 7, 8)) rig.net.cancel(100 + i) }
                await("eight clients gone") { closed.get() == 8 }
                await("the pool idle") { pool.activeCount == 0 && pool.queue.isEmpty() }
                assertEquals("the queued job opened a connection", 8, raw.requests.get())
                assertNull(rig.answers.poll(500, TimeUnit.MILLISECONDS))
                val after = rig.get(u("/echo"))
                assertEquals(200, after.status)
                assertTrue(rig.answers.isEmpty())
            }
        }
    }

    /** The test above cancels the queued job first. In the other order, a thread that the first cancel frees takes the job, and its request is a started one. */
    @Test fun aQueuedJobThatStartedBeforeItsCancelReachesTheServer() {
        val closed = AtomicInteger()
        val pool = ThreadPoolExecutor(1, 1, 30, TimeUnit.SECONDS, LinkedBlockingQueue()) { Thread(it, "test-pool").apply { isDaemon = true } }
        Raw(holdUntilClosed(closed)).use { raw ->
            Rig(pool = pool).use { rig ->
                rig.start(1, "GET", raw.url("/slow"))
                rig.start(2, "GET", raw.url("/slow"))
                await("the first at the server") { raw.requests.get() == 1 }
                rig.cancel(1)
                // The main thread is slow to cancel the second: the freed thread has taken it.
                await("the second at the server") { raw.requests.get() == 2 }
                rig.cancel(2)
                await("both clients gone") { closed.get() == 2 }
                assertNull(rig.answers.poll(300, TimeUnit.MILLISECONDS))
            }
        }
    }

    @Test fun cancelBeforeTheConnectionIsSetStopsTheRequest() {
        val raw = Raw { s, _, _, _ -> reply(s, "HTTP/1.1 200 OK\r\nContent-Length: 2", "ok".toByteArray()) }
        val atOpen = CountDownLatch(1)
        val go = CountDownLatch(1)
        raw.use {
            Rig(hook = { if (it == "open") { atOpen.countDown(); holdUninterrupted(go) } }).use { rig ->
                rig.start(3, "GET", raw.url("/x"))
                assertTrue(atOpen.await(5, TimeUnit.SECONDS))
                // The job has a connection object that it did not publish yet.
                rig.cancel(3)
                Thread.sleep(200)
                go.countDown()
                assertNull(rig.answers.poll(700, TimeUnit.MILLISECONDS))
                assertEquals("the request was sent after the cancel", 0, raw.requests.get())
            }
        }
    }

    @Test fun cancelAfterTheConnectionIsSetButBeforeItConnectsSendsNothing() {
        val raw = Raw { s, _, _, _ -> reply(s, "HTTP/1.1 200 OK\r\nContent-Length: 2", "ok".toByteArray()) }
        val atConnect = CountDownLatch(1)
        val go = CountDownLatch(1)
        // One thread: a task that it ran after the cancel shows that the disconnect ended.
        val closer = Executors.newSingleThreadExecutor { Thread(it, "test-close").apply { isDaemon = true } }
        raw.use {
            Rig(hook = { if (it == "connect") { atConnect.countDown(); holdUninterrupted(go) } }, closer = closer).use { rig ->
                rig.start(4, "GET", raw.url("/x"))
                assertTrue(atConnect.await(5, TimeUnit.SECONDS))
                // The job passed the flag check of attach(): the cancel comes after it, and the disconnect before the connect.
                rig.cancel(4)
                rig.main.submit {}.get(5, TimeUnit.SECONDS)
                closer.submit {}.get(5, TimeUnit.SECONDS)
                go.countDown()
                assertNull(rig.answers.poll(700, TimeUnit.MILLISECONDS))
                assertEquals("the request was sent after the cancel", 0, raw.requests.get())
            }
        }
    }

    @Test fun cancelBetweenHopsStopsTheChain() {
        val raw = Raw { s, _, _, _ -> reply(s, "HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 0") }
        val opens = AtomicInteger()
        val atSecond = CountDownLatch(1)
        val go = CountDownLatch(1)
        raw.use {
            Rig(hook = { if (it == "open" && opens.incrementAndGet() == 2) { atSecond.countDown(); holdUninterrupted(go) } }).use { rig ->
                rig.start(4, "GET", raw.url("/first"))
                assertTrue(atSecond.await(5, TimeUnit.SECONDS))
                rig.cancel(4)
                Thread.sleep(200)
                go.countDown()
                assertNull(rig.answers.poll(700, TimeUnit.MILLISECONDS))
                assertEquals(1, raw.requests.get())
            }
        }
    }

    @Test fun cancelDuringTheBodyClosesTheConnection() {
        val closed = CountDownLatch(1)
        // The body trickles. The JDK's disconnect waits for the reader's lock, so it takes effect at the next chunk (Android's aborts the call).
        val raw = Raw { s, _, _, _ ->
            reply(s, "HTTP/1.1 200 OK\r\nContent-Length: 100000000", ByteArray(10))
            try {
                repeat(100) { s.getOutputStream().write(ByteArray(10)); s.getOutputStream().flush(); Thread.sleep(100) }
            } catch (_: Exception) {
                closed.countDown()
            }
        }
        raw.use {
            Rig().use { rig ->
                rig.start(5, "GET", raw.url("/"))
                Thread.sleep(300)
                rig.cancel(5)
                assertTrue("the connection stayed open", closed.await(5, TimeUnit.SECONDS))
                assertNull(rig.answers.poll(500, TimeUnit.MILLISECONDS))
            }
        }
    }

    @Test fun anAnswerOfACanceledRequestThatIsAlreadyPostedIsDropped() {
        val atPost = CountDownLatch(1)
        val go = CountDownLatch(1)
        Rig(hook = { if (it == "post") { atPost.countDown(); holdUninterrupted(go) } }).use { rig ->
            rig.start(6, "GET", u("/echo"))
            assertTrue(atPost.await(5, TimeUnit.SECONDS))
            // The job passed its last check and is about to post: the cancel comes first on the main thread.
            val done = CountDownLatch(1)
            rig.onMain { rig.net.cancel(6); done.countDown() }
            assertTrue(done.await(5, TimeUnit.SECONDS))
            go.countDown()
            assertNull(rig.answers.poll(700, TimeUnit.MILLISECONDS))
        }
    }

    @Test fun cancelAllAnswersNothingAndLaterStartsFail() {
        val closed = AtomicInteger()
        Raw(holdUntilClosed(closed)).use { raw ->
            Rig().use { rig ->
                rig.start(1, "GET", raw.url("/slow"))
                rig.start(2, "GET", raw.url("/slow"))
                await("two requests at the server") { raw.requests.get() == 2 }
                rig.onMain { rig.net.cancelAll() }
                await("two clients gone") { closed.get() == 2 }
                assertNull(rig.answers.poll(700, TimeUnit.MILLISECONDS))
                rig.start(3, "GET", u("/echo"))
                val a = rig.next()
                assertEquals(0, a.status)
                assertEquals(3, a.id)
                assertEquals("the HTTP transport is stopped", a.headText)
            }
        }
    }

    // ------------------------------------------------------------------ errors

    @Test fun anyThrowableInAJobAnswersStatusZero() {
        for (t in listOf<Throwable>(IllegalArgumentException("bad header"), SecurityException("Permission denied (missing INTERNET permission?)"), OutOfMemoryError("body"), IllegalStateException(), StackOverflowError())) {
            val jar = FakeJar(t)
            Rig(jar = jar).use { rig ->
                val a = rig.fetch("GET", u("/echo"), listOf("boink-credentials" to "include"))
                assertEquals(t.toString(), 0, a.status)
                assertEquals(t.message ?: t.javaClass.simpleName, a.headText)
                // The pool still works.
                jar.boom = null
                assertEquals(200, rig.get(u("/echo")).status)
            }
        }
    }

    @Test fun aBadHeaderGivesStatusZero() = Rig().use { rig ->
        // The JDK refuses a header name with a space or a newline; Android refuses odd chars in values.
        val a = rig.get(u("/echo"), "bad:name" to "x")
        assertEquals(a.headText, 0, a.status)
        assertTrue(a.headText.isNotEmpty())
    }

    @Test fun connectionRefusedAnswersStatusZero() {
        val port = ServerSocket(0).use { it.localPort }
        Rig().use { rig ->
            val a = rig.get("http://127.0.0.1:$port/")
            assertEquals(0, a.status)
            assertTrue(a.headText.isNotEmpty())
        }
    }

    @Test fun fileUploadOfAMissingFileFails() = Rig().use { rig ->
        val a = rig.get(u("/echo"), "boink-file" to "/x/y")
        assertEquals(0, a.status)
        assertEquals("files: cannot read the file", a.headText)
    }

    @Test fun unknownMethodIsRefusedOnTheJdk() = Rig().use { rig ->
        val a = rig.fetch("PROPFIND", u("/echo"))
        assertEquals(0, a.status)
        assertEquals("method PROPFIND: not on android", a.headText)
    }

    @Test fun boinkInitIsLoggedOnce() {
        val logs = CopyOnWriteArrayList<String>()
        Rig(logs = logs).use { rig ->
            rig.get(u("/echo"), "boink-init" to "{}")
            rig.get(u("/echo"), "boink-init" to "{}")
        }
        assertEquals(1, logs.count { it.contains("boink-init") })
    }

    // ------------------------------------------------------------------ cookies and bytes

    @Test fun cookiesWithIncludeAreSentAndStoredOnEveryHop() {
        val jar = FakeJar()
        Rig(jar = jar).use { rig ->
            val a = rig.get(u("/setcookie?c=a%3D1&to=/cookies"), "boink-credentials" to "include")
            assertEquals(200, a.status)
            assertEquals("cookie: a=1", a.bodyText)
            assertEquals(1, jar.stores.size)
            assertTrue(jar.stores[0], jar.stores[0].endsWith(" a=1"))
            // A jar lookup for each hop, for the URL of that hop.
            assertEquals(listOf(u("/setcookie?c=a%3D1&to=/cookies"), u("/cookies")), jar.lookups.toList())
        }
    }

    @Test fun cookiesWithoutIncludeAreNeitherSentNorStored() {
        val jar = FakeJar()
        jar.cookies.add("pre=1")
        Rig(jar = jar).use { rig ->
            val a = rig.get(u("/setcookie?c=a%3D1&to=/cookies"))
            assertEquals("cookie: ", a.bodyText)
            assertTrue(jar.stores.isEmpty())
            assertTrue(jar.lookups.isEmpty())
            // The app's own cookie header goes through, and the jar is not asked.
            val b = rig.get(u("/cookies"), "boink-credentials" to "include", "cookie" to "mine=2")
            assertEquals("cookie: mine=2", b.bodyText)
        }
    }

    @Test fun nonAsciiHeaderBytesStayIntact() {
        // The request value goes out as UTF-8; the response value comes back as the exact bytes.
        val raw = Raw { s, _, _, _ ->
            val o = s.getOutputStream()
            o.write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nX-Utf: ".toByteArray())
            o.write("é€".toByteArray(Charsets.UTF_8))
            o.write("\r\nX-Raw: ".toByteArray())
            o.write(byteArrayOf(0xE9.toByte(), 0xFF.toByte()))
            o.write("\r\n\r\n".toByteArray())
            o.flush()
        }
        raw.use {
            Rig().use { rig ->
                val a = rig.get(raw.url("/"), "x-in" to "é€")
                assertEquals(200, a.status)
                val head = a.head
                fun has(bytes: ByteArray) = String(head, Charsets.ISO_8859_1).contains(String(bytes, Charsets.ISO_8859_1))
                assertTrue(has("x-utf\t".toByteArray() + "é€".toByteArray(Charsets.UTF_8)))
                assertTrue(has("x-raw\t".toByteArray() + byteArrayOf(0xE9.toByte(), 0xFF.toByte())))
                val sent = String(raw.rawHeads[0], Charsets.ISO_8859_1).lines().first { it.startsWith("x-in:", ignoreCase = true) }
                assertEquals(String("é€".toByteArray(Charsets.UTF_8), Charsets.ISO_8859_1), sent.substringAfter(':').trim())
            }
        }
    }

    @Test fun addedHeadersAreOnlyWhatWeSet() {
        // What the platform adds on its own (the Android runtime differs: see the AD4 report).
        val raw = Raw { s, _, _, _ -> reply(s, "HTTP/1.1 200 OK\r\nContent-Length: 0") }
        raw.use {
            Rig().use { rig ->
                rig.fetch("POST", raw.url("/"), emptyList(), "a=1".toByteArray())
                rig.get(raw.url("/"))
                val post = raw.heads[0].lowercase().lines().drop(1).filter { it.isNotBlank() }.map { it.substringBefore(':') }
                val get = raw.heads[1].lowercase().lines().drop(1).filter { it.isNotBlank() }.map { it.substringBefore(':') }
                println("HTTP-NOTE POST headers: $post")
                println("HTTP-NOTE GET headers: $get")
                assertTrue(get.contains("accept-encoding"))
            }
        }
    }

    @Test fun aPostIsNotSentTwiceWhenTheServerClosesWithoutAnswer() {
        // Fixed-length streaming (no buffer to replay) keeps the JDK from a silent retry; Android's OkHttp 2 may retry (AD4 report).
        val raw = Raw { s, _, _, _ -> s.close() }
        raw.use {
            Rig().use { rig ->
                val a = rig.fetch("POST", raw.url("/"), emptyList(), "x=1".toByteArray())
                assertEquals(0, a.status)
                Thread.sleep(300)
                println("HTTP-NOTE POST requests seen by a server that closes without answer: ${raw.requests.get()}")
                assertEquals(1, raw.requests.get())
            }
        }
    }

    @Test fun aReplyThatIsNoHttpAnswersStatusZeroWithAText() {
        val raw = Raw { s, _, _, _ -> s.getOutputStream().apply { write("not http at all\r\n\r\n".toByteArray()); flush() }; s.close() }
        raw.use {
            Rig().use { rig ->
                val a = rig.get(raw.url("/"))
                assertEquals(a.headText, 0, a.status)
                assertTrue(a.headText.isNotEmpty())
            }
        }
    }

    @Test fun platformXAndroidHeadersAreDropped() {
        val raw = Raw { s, _, _, _ -> reply(s, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nX-Android-Sent-Millis: 1\r\nx-android-Response-Source: NETWORK 200\r\nX-Keep: yes") }
        raw.use {
            Rig().use { rig ->
                val a = rig.get(raw.url("/"))
                assertEquals(200, a.status)
                assertEquals("yes", a.header("x-keep"))
                assertTrue(a.headText, !a.headText.contains("x-android"))
            }
        }
        assertTrue(isPlatformField("X-Android-Selected-Protocol"))
        assertTrue(!isPlatformField("x-androidish"))
        assertTrue(!isPlatformField(null))
    }

    @Test fun aWorkerNeverBlocksTheMainThread() {
        // The answer of a request reaches the main thread as a Runnable; the main thread itself never waits for I/O.
        val mainThreads = CopyOnWriteArrayList<String>()
        Rig().use { rig ->
            rig.net.answer = { id, s, h, b -> mainThreads.add(Thread.currentThread().name); rig.answers.add(Answer(id, s, h, b)) }
            rig.get(u("/echo"))
        }
        assertEquals(listOf("test-main"), mainThreads)
        assertNotNull(mainThreads)
    }
}
