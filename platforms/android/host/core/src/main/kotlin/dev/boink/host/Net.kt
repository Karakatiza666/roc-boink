// HTTP for the Android host: HttpURLConnection on a thread pool (ad.md 2). The model is platforms/macos/host/Http.swift.
package dev.boink.host

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.ProtocolException
import java.net.URL
import java.nio.charset.StandardCharsets.ISO_8859_1
import java.nio.charset.StandardCharsets.UTF_8
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadFactory
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.GZIPInputStream
import java.util.zip.InflaterInputStream

/** The HTTP transport the Host talks to. Every member runs on the main thread, except what the answer callback is given. */
interface Net {
    /** Set by the Host; called on the main thread, never for a canceled request. */
    var answer: (id: Int, status: Int, head: ByteArray, body: ByteArray) -> Unit

    /** [req] is `METHOD URL` then `name\tvalue` lines; [body] the request body. */
    fun start(id: Int, req: ByteArray, body: ByteArray)

    /** The request is not wanted any more: no answer follows. */
    fun cancel(id: Int)

    /** The session ends: nothing in flight is answered. */
    fun cancelAll()
}

/** The run's cookie jar; [nowSec] is Unix seconds. Callable from any thread. */
interface CookieJar {
    fun header(url: String, nowSec: Long): String?
    fun store(url: String, setCookie: String, nowSec: Long)
}

/** True for a header that Android's HttpURLConnection adds itself (X-Android-Sent-Millis and others). */
fun isPlatformField(name: String?): Boolean = name != null && name.startsWith("x-android-", ignoreCase = true)

private fun daemonFactory(prefix: String) = object : ThreadFactory {
    private val n = AtomicInteger()
    override fun newThread(r: Runnable) = Thread(r, "$prefix-${n.incrementAndGet()}").apply { isDaemon = true }
}

/** Eight daemon threads; more requests wait in the queue. */
fun boinkHttpPool(): ExecutorService =
    ThreadPoolExecutor(8, 8, 30, TimeUnit.SECONDS, LinkedBlockingQueue(), daemonFactory("boink-http")).apply { allowCoreThreadTimeOut(true) }

/** The default body limit of a request without `boink-max-bytes`, as macOS (256 MiB). */
const val MAX_HTTP_BODY_BYTES = 256L shl 20

/** Fetch's redirect limit. */
const val MAX_HTTP_REDIRECTS = 20

private const val IDLE_MS = 600_000

/**
 * The upload body of `boink-file` (core `Http.file_body`): the file at [path], or for `boink-file-range` (`Http.file_part_body`)
 * at most `range.second` bytes of it from byte `range.first` (fewer at its end, none past it). Null when the file cannot be read
 * or the part is over 2 GiB.
 */
fun fileBody(path: String, range: Pair<Long, Long>?): ByteArray? = try {
    RandomAccessFile(path, "r").use { f ->
        val size = f.length()
        val start = minOf(range?.first ?: 0L, size)
        val n = minOf(range?.second ?: size, size - start)
        if (n > Int.MAX_VALUE - 8) return null
        val out = ByteArray(n.toInt())
        f.seek(start)
        f.readFully(out)
        out
    }
} catch (_: IOException) {
    null
}

/** True on the Android runtime: its HttpURLConnection reads header bytes as UTF-8, the JDK's as ISO-8859-1. */
private val onAndroidVm = System.getProperty("java.vendor")?.contains("Android", ignoreCase = true) == true

/**
 * [main] hands a Runnable to the main thread. [hook] is called by a job at named points (tests).
 * [latin1Wire]: the platform maps header bytes one to one to chars (the JDK); the Android runtime does not.
 */
class HttpNet(
    private val main: (Runnable) -> Unit,
    private val jar: CookieJar,
    private val log: (Int, String) -> Unit,
    private val pool: ExecutorService = boinkHttpPool(),
    private val now: () -> Long = { System.currentTimeMillis() / 1000 },
    private val latin1Wire: Boolean = !onAndroidVm,
    private val hook: (String) -> Unit = {},
    /** disconnect() can do network I/O (a TLS close), so it runs here, not on the main thread or a busy pool thread; a test gives one thread to see when it ended. */
    private val closer: ExecutorService = Executors.newCachedThreadPool(daemonFactory("boink-http-close")),
) : Net {
    override var answer: (Int, Int, ByteArray, ByteArray) -> Unit = { _, _, _, _ -> }

    private class Canceled : RuntimeException(null, null, false, false)
    private class Fail(message: String) : IOException(message)

    /** One request. [conn] and [canceled] are shared by the main thread, the job and the closer. */
    private class Flight {
        @Volatile var conn: HttpURLConnection? = null
        @Volatile var canceled = false
        var future: Future<*>? = null

        /** Publishes the connection, then looks at the flag again: a cancel that came first stops the job here. */
        fun attach(c: HttpURLConnection) {
            conn = c
            stopIfCanceled(c)
        }

        /** After connect(): a cancel that came since attach() did its disconnect too early, so close here. */
        fun stopIfCanceled(c: HttpURLConnection) {
            if (canceled) {
                try { c.disconnect() } catch (_: Throwable) {}
                throw Canceled()
            }
        }

        fun check() {
            if (canceled) throw Canceled()
        }
    }

    private class Ans(val status: Int, val head: ByteArray, val body: ByteArray)

    private fun failure(message: String) = Ans(0, message.toByteArray(UTF_8), ByteArray(0))

    /** Main thread only. */
    private val flights = HashMap<Int, Flight>()
    private var stopped = false
    private val initLogged = AtomicBoolean()

    override fun start(id: Int, req: ByteArray, body: ByteArray) {
        val flight = Flight()
        flights[id] = flight
        if (stopped) return post(id, flight, failure("the HTTP transport is stopped"))
        try {
            flight.future = pool.submit { job(id, flight, req, body) }
        } catch (t: Throwable) {
            post(id, flight, failure(describe(t)))
        }
    }

    override fun cancel(id: Int) {
        val flight = flights.remove(id) ?: return
        abandon(flight)
    }

    override fun cancelAll() {
        val all = flights.values.toList()
        flights.clear()
        stopped = true
        for (f in all) abandon(f)
    }

    private fun abandon(flight: Flight) {
        flight.canceled = true
        flight.future?.cancel(true)
        try {
            closer.execute { try { flight.conn?.disconnect() } catch (_: Throwable) {} }
        } catch (_: Throwable) {}
    }

    /** Main thread: the answer enters only if this very flight is still tracked. */
    private fun deliver(id: Int, flight: Flight, ans: Ans) {
        if (flights[id] !== flight) return
        flights.remove(id)
        log(0, "http: request $id answered with status ${ans.status}")
        answer(id, ans.status, ans.head, ans.body)
    }

    private fun post(id: Int, flight: Flight, ans: Ans) = main(Runnable { deliver(id, flight, ans) })

    private fun describe(t: Throwable): String = t.message?.takeIf { it.isNotEmpty() } ?: t.javaClass.simpleName

    /** A pool thread. Any throwable gives a status 0 answer; a canceled flight gives none. */
    private fun job(id: Int, flight: Flight, req: ByteArray, body: ByteArray) {
        try {
            if (flight.canceled) return
            val ans = try {
                perform(flight, req, body)
            } catch (_: Canceled) {
                return
            } catch (t: Throwable) {
                if (flight.canceled) return
                failure(describe(t))
            }
            if (flight.canceled) return
            hook("post")
            post(id, flight, ans)
        } catch (t: Throwable) {
            log(2, "http: request $id could not be answered: ${describe(t)}")
        }
    }

    private class Req(
        val method: String, val url: String, val headers: List<Pair<String, String>>, val body: ByteArray,
        val maxBytes: Long, val redirect: String, val filePath: String?, val fileRange: Pair<Long, Long>?, val creds: Boolean,
    )

    private fun parse(req: ByteArray, body: ByteArray): Req {
        val lines = String(req, UTF_8).split('\n').filter { it.isNotEmpty() }
        val first = lines.firstOrNull() ?: ""
        val sp = first.indexOf(' ')
        val method = if (sp >= 0) first.substring(0, sp) else first.ifEmpty { "GET" }
        val url = if (sp >= 0) first.substring(sp + 1) else ""
        val headers = ArrayList<Pair<String, String>>()
        var maxBytes = MAX_HTTP_BODY_BYTES
        var redirect = "follow"
        var filePath: String? = null
        var fileRange: Pair<Long, Long>? = null
        var creds = false
        for (line in lines.drop(1)) {
            val tab = line.indexOf('\t')
            if (tab < 0) continue
            val name = line.substring(0, tab)
            val value = line.substring(tab + 1)
            when (name) {
                "boink-max-bytes" -> maxBytes = maxOf(0L, value.toLongOrNull() ?: MAX_HTTP_BODY_BYTES)
                "boink-redirect" -> redirect = value
                // The engine puts the picked file's path here, and the part after it (`START\tLEN`).
                "boink-file" -> filePath = value
                "boink-file-range" -> value.split('\t').mapNotNull { it.toLongOrNull() }.takeIf { it.size == 2 && it.all { n -> n >= 0 } }?.let { fileRange = it[0] to it[1] }
                "boink-credentials" -> creds = value == "include"
                "boink-init" -> if (initLogged.compareAndSet(false, true)) log(1, "http: the Http.web options (boink-init) are the web's own; ignored")
                else -> if (!name.startsWith("boink-")) headers.add(name to value)
            }
        }
        return Req(method, url, headers, body, maxBytes, redirect, filePath, fileRange, creds)
    }

    private fun httpUrl(text: String): URL? {
        val u = try { URL(text) } catch (_: Exception) { return null }
        val scheme = u.protocol.lowercase()
        return if ((scheme == "http" || scheme == "https") && !u.host.isNullOrEmpty()) u else null
    }

    private fun origin(u: URL) = Triple(u.protocol.lowercase(), u.host.lowercase(), if (u.port >= 0) u.port else u.defaultPort)

    /** A received header value as text with the right chars (for the jar). */
    private fun textIn(v: String): String = if (latin1Wire && v.all { it.code <= 0xff }) String(v.toByteArray(ISO_8859_1), UTF_8) else v

    /** A received header value as the bytes the server sent, where the platform kept them. */
    private fun bytesIn(v: String): ByteArray = if (latin1Wire && v.all { it.code <= 0xff }) v.toByteArray(ISO_8859_1) else v.toByteArray(UTF_8)

    private fun tooLarge(max: Long) = Fail("BodyTooLarge: the response body is larger than $max bytes")

    private fun perform(flight: Flight, rawReq: ByteArray, rawBody: ByteArray): Ans {
        val r = parse(rawReq, rawBody)
        val upload = r.filePath?.let { fileBody(it, r.fileRange) ?: return failure("files: cannot read the file") }
        var url = httpUrl(r.url) ?: return failure("not an absolute http(s) URL: ${r.url}")
        var method = r.method
        var headers: List<Pair<String, String>> = r.headers
        var body = upload ?: r.body
        var redirects = 0
        while (true) {
            flight.check()
            val conn = url.openConnection() as? HttpURLConnection ?: throw Fail("not an absolute http(s) URL: $url")
            hook("open")
            flight.attach(conn)
            conn.instanceFollowRedirects = false
            conn.useCaches = false
            conn.connectTimeout = IDLE_MS
            conn.readTimeout = IDLE_MS
            try {
                conn.requestMethod = method
            } catch (_: ProtocolException) {
                throw Fail("method $method: not on android")
            }
            for ((n, v) in headers) conn.addRequestProperty(n, v)
            if (r.creds && headers.none { it.first.equals("cookie", true) }) {
                jar.header(url.toString(), now())?.let { conn.addRequestProperty("Cookie", it) }
            }
            // The code decodes the body itself, so the result is the same on Android and the JDK.
            if (headers.none { it.first.equals("accept-encoding", true) }) conn.addRequestProperty("Accept-Encoding", "gzip, deflate")
            val send = method != "GET" && method != "HEAD" && body.isNotEmpty()
            if (send) {
                conn.doOutput = true
                conn.setFixedLengthStreamingMode(body.size)
            }
            hook("connect")
            // A disconnect before the connect does not stop it (JDK): connect here, look at the flag again, and write after it.
            conn.connect()
            flight.stopIfCanceled(conn)
            if (send) conn.outputStream.use { it.write(body) }
            val code = conn.responseCode
            flight.check()
            // A reply that is no valid HTTP gives code -1: it is an error answer with a text, not a status.
            if (code < 0) {
                try { conn.disconnect() } catch (_: Throwable) {}
                return failure("the server did not answer with valid HTTP")
            }
            val fields = conn.headerFields.entries.filter { it.key != null && !isPlatformField(it.key) }
            if (r.creds) {
                for (e in fields) if (e.key.equals("set-cookie", true)) for (v in e.value) jar.store(url.toString(), textIn(v), now())
            }
            val location = conn.getHeaderField("Location")
            if (location != null && (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) && r.redirect != "manual") {
                if (r.redirect == "error") throw Fail("redirect")
                val next = try { URL(url, location) } catch (_: Exception) { null }
                if (next == null || (next.protocol.lowercase() != "http" && next.protocol.lowercase() != "https")) throw Fail("RedirectNotHttp")
                redirects += 1
                if (redirects > MAX_HTTP_REDIRECTS) throw Fail("TooManyHttpRedirects")
                if (code == 303 && method != "HEAD" || (code == 301 || code == 302) && method == "POST") {
                    method = "GET"
                    body = ByteArray(0)
                    headers = headers.filter { !it.first.startsWith("content-", ignoreCase = true) }
                }
                if (origin(url) != origin(next)) headers = headers.filter { !it.first.equals("authorization", true) }
                try { conn.disconnect() } catch (_: Throwable) {}
                url = next
                continue
            }
            return answerOf(flight, conn, url, method, code, fields, r.maxBytes)
        }
    }

    private fun answerOf(flight: Flight, conn: HttpURLConnection, url: URL, method: String, code: Int, fields: List<Map.Entry<String?, List<String>>>, max: Long): Ans {
        val hasBody = !(method == "HEAD" || code == 204 || code == 304 || code < 200)
        if (hasBody && conn.contentLengthLong > max) {
            try { conn.disconnect() } catch (_: Throwable) {}
            throw tooLarge(max)
        }
        val bytes = if (hasBody) readBody(flight, conn, code, max) else ByteArray(0)
        val pairs = ArrayList<Pair<String, String>>()
        for (e in fields) for (v in e.value) pairs.add(e.key!!.lowercase() to v)
        pairs.sortBy { it.first }
        val out = ByteArrayOutputStream()
        for ((n, v) in pairs) {
            out.write(n.toByteArray(UTF_8)); out.write('\t'.code); out.write(bytesIn(v)); out.write('\n'.code)
        }
        out.write("boink-url\t$url\n".toByteArray(UTF_8))
        return Ans(code, out.toByteArray(), bytes)
    }

    private fun readBody(flight: Flight, conn: HttpURLConnection, code: Int, max: Long): ByteArray {
        val stream: InputStream = (if (code >= 400) conn.errorStream else conn.inputStream) ?: return ByteArray(0)
        val raw = BufferedInputStream(stream)
        raw.use { s ->
            // An empty body with a gzip header is no error.
            s.mark(1)
            if (s.read() < 0) return ByteArray(0)
            s.reset()
            val enc = (conn.getHeaderField("Content-Encoding") ?: "").trim().lowercase()
            val src: InputStream = when (enc) {
                "gzip", "x-gzip" -> GZIPInputStream(s)
                "deflate" -> InflaterInputStream(s)
                else -> s
            }
            val out = ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            var total = 0L
            while (true) {
                val n = src.read(buf)
                if (n < 0) break
                total += n
                if (total > max) {
                    try { conn.disconnect() } catch (_: Throwable) {}
                    throw tooLarge(max)
                }
                out.write(buf, 0, n)
                flight.check()
            }
            return out.toByteArray()
        }
    }
}
