// The bytes and the decode size of remote images (`<image src>`): no Android type, so the JVM tests cover it. Views of it: Images.kt.
package dev.boink.host

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask

private const val MAX_IMAGE_REDIRECTS = 5
private const val MAX_IMAGE_SIDE = 4096
private const val MAX_IMAGE_PIXELS = 16L shl 20

/**
 * The bytes of an http(s) URL, kept in [dir] (at most [maxDisk] bytes, the oldest use goes first). One download at a time for a
 * URL. A response that is not 200 is a failure and is not kept; a `Cache-Control: no-store` response is not written.
 */
class ImageStore(private val dir: File, private val maxDisk: Long = 50L shl 20, private val maxBytes: Int = 16 shl 20) {
    private val flights = ConcurrentHashMap<String, FutureTask<ByteArray>>()

    /** Blocks: not for the main thread. */
    fun bytes(url: String): ByteArray {
        val task = FutureTask { read(url) ?: fetch(url) }
        val first = flights.putIfAbsent(url, task)
        if (first == null) {
            try {
                task.run()
            } finally {
                flights.remove(url, task)
            }
        }
        try {
            return (first ?: task).get()
        } catch (e: ExecutionException) {
            throw e.cause as? IOException ?: IOException(e.cause)
        }
    }

    /** The bytes of [url] were not an image: the next load asks the server again. */
    fun drop(url: String) {
        file(url).delete()
    }

    private fun file(url: String) = File(dir, MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).joinToString("") { "%02x".format(it) })

    private fun read(url: String): ByteArray? {
        val f = file(url)
        return try {
            f.readBytes().also { f.setLastModified(System.currentTimeMillis()) }
        } catch (_: IOException) {
            null
        }
    }

    private fun fetch(url: String): ByteArray {
        var at = URL(url)
        var hops = 0
        while (true) {
            val scheme = at.protocol.lowercase()
            if (scheme != "http" && scheme != "https") throw IOException("not an http or https URL")
            val c = at.openConnection() as HttpURLConnection
            try {
                c.connectTimeout = 15_000
                c.readTimeout = 30_000
                c.useCaches = false
                // By hand: HttpURLConnection does not follow from http to https, and https to http is refused.
                c.instanceFollowRedirects = false
                val status = c.responseCode
                if (status in 301..303 || status == 307 || status == 308) {
                    val next = URL(at, c.getHeaderField("Location") ?: throw IOException("status $status with no Location"))
                    if (++hops > MAX_IMAGE_REDIRECTS || (scheme == "https" && next.protocol.lowercase() != "https")) throw IOException("redirect refused")
                    at = next
                    continue
                }
                if (status != 200) throw IOException("status $status")
                val body = c.inputStream.use { input ->
                    val out = ByteArrayOutputStream()
                    val chunk = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(chunk)
                        if (n < 0) break
                        if (out.size() + n > maxBytes) throw IOException("over $maxBytes bytes")
                        out.write(chunk, 0, n)
                    }
                    out.toByteArray()
                }
                if (c.getHeaderField("Cache-Control")?.contains("no-store", ignoreCase = true) != true) write(url, body)
                return body
            } finally {
                c.disconnect()
            }
        }
    }

    /** A cache that cannot be written is only no cache. */
    @Synchronized
    private fun write(url: String, body: ByteArray) {
        try {
            dir.mkdirs()
            val tmp = File.createTempFile("new", ".tmp", dir)
            tmp.writeBytes(body)
            if (!tmp.renameTo(file(url))) tmp.delete()
        } catch (_: IOException) {
            return
        }
        val files = (dir.listFiles() ?: return).sortedBy { it.lastModified() }
        var total = files.sumOf { it.length() }
        for (f in files) {
            if (total <= maxDisk) break
            total -= f.length()
            f.delete()
        }
    }
}

/**
 * The power of two to shrink a [w] x [h] image by at the decode, so that it keeps at least the pixels that a box of [boxW] x
 * [boxH] shows (null: no limit on that side; the image is drawn whole, never enlarged here). Never over 4096 a side or 16 M pixels.
 */
fun imageSample(w: Int, h: Int, boxW: Int?, boxH: Int?): Int {
    var scale = 1.0
    if (boxW != null) scale = minOf(scale, boxW.toDouble() / w)
    if (boxH != null) scale = minOf(scale, boxH.toDouble() / h)
    var s = 1
    while (s * 2 * scale <= 1.0 && s < 1 shl 16) s *= 2
    while (maxOf(w, h) / s > MAX_IMAGE_SIDE || (w.toLong() / s) * (h.toLong() / s) > MAX_IMAGE_PIXELS) s *= 2
    return s
}

/** [url] as a log may show it: scheme, host and path, with no user, query or fragment; any other scheme is not shown. */
fun loggedUrl(url: String): String {
    if (!url.startsWith("http://", ignoreCase = true) && !url.startsWith("https://", ignoreCase = true)) return "(not an http URL)"
    return url.substringBefore('?').substringBefore('#').replace(Regex("^([A-Za-z]+://)[^/]*@"), "$1")
}

/** The log line of a load of [url], or null in a release build, which logs no image URL. [what] may quote the URL. */
fun imageLogLine(debug: Boolean, url: String, what: String?): String? {
    if (!debug) return null
    val shown = loggedUrl(url)
    return "image $shown: " + what.orEmpty().replace(url, shown).replace(Regex("[?#][\\s\\S]*"), "")
}
