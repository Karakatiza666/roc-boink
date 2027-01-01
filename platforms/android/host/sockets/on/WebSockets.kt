// WebSocket (RFC 6455) over java.net, with the certificates that the system trusts. apk.sh compiles this folder into an app that opens a
// `pf.WebSocket`, and `sockets/off` into the others.
package dev.boink.host

import java.io.BufferedInputStream
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URI
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

fun systemSockets(main: (Runnable) -> Unit): Sockets? = WebSockets(main)

/** The time for the TCP and TLS connection and for each read of the handshake. */
private const val OPEN_MS = 15_000

/** How long an end waits for the Close of the other one. */
private const val CLOSE_MS = 5_000L
private const val MAX_HEAD_BYTES = 16_384
private const val MAX_CONTROL_BYTES = 125

private const val CONTINUATION = 0
private const val TEXT = 1
private const val BINARY = 2
private const val CLOSE = 8
private const val PING = 9
private const val PONG = 10

private const val NO_CODE = 1005
private const val LOST = 1006

/** [main] hands a Runnable to the main thread. [tls] is replaced by tests. */
class WebSockets(
    private val main: (Runnable) -> Unit,
    private val tls: () -> SSLSocketFactory = { SSLSocketFactory.getDefault() as SSLSocketFactory },
    private val closeMs: Long = CLOSE_MS,
) : Sockets {
    override var event: (Int, Int, Long, ByteArray) -> Unit = { _, _, _, _ -> }

    /** Main thread only. */
    private val open = HashMap<Int, Connection>()

    override fun ask(id: Int, what: Int, num: Long, bytes: ByteArray) {
        when (what) {
            Sockets.OPEN -> open[id] = Connection(id, num, bytes).also { it.start() }
            Sockets.TEXT -> open[id]?.send(TEXT, bytes)
            Sockets.BINARY -> open[id]?.send(BINARY, bytes)
            Sockets.CLOSE -> open[id]?.close(num.toInt(), bytes)
            Sockets.DROP -> open.remove(id)?.close(num.toInt(), bytes)
        }
    }

    override fun dropAll() {
        val all = open.values.toList()
        open.clear()
        for (c in all) c.close(1001, ByteArray(0))
    }

    /** A breach of the protocol by the server, with the code of the Close that says so. */
    private class Breach(val code: Int, message: String) : IOException(message)

    private class Frame(val op: Int, val payload: ByteArray, val counts: Boolean)

    private class Address(val secure: Boolean, val host: String, val port: Int, val path: String, val field: String)

    /** One connection: a thread that opens and reads it, and one that writes. */
    private inner class Connection(val id: Int, val maxBytes: Long, val request: ByteArray) {
        private val random = SecureRandom()
        private val out = LinkedBlockingQueue<Frame>()

        @Volatile private var socket: Socket? = null

        /** The app or this end asked for the close, so no more data goes out. */
        @Volatile private var closing = false
        @Volatile private var opened = false

        /** The writer sent the Close, or cannot. */
        private val closeSent = CountDownLatch(1)

        /** The connection is over. */
        private val ended = CountDownLatch(1)

        fun start() = daemon("boink-ws-$id") { run() }

        fun send(op: Int, bytes: ByteArray) {
            if (!closing) out.add(Frame(op, bytes, true))
        }

        /** Main thread. Before the connection is open there is nobody to say the close to. */
        fun close(code: Int, reason: ByteArray) {
            if (closing) return
            closing = true
            out.add(Frame(CLOSE, closeBody(code, reason), false))
            daemon("boink-ws-close-$id") {
                if (opened) ended.await(closeMs, TimeUnit.MILLISECONDS)
                shut()
            }
        }

        private fun shut() {
            ended.countDown()
            try { socket?.close() } catch (_: Throwable) {}
        }

        private fun tell(what: Int, num: Long, bytes: ByteArray, last: Boolean = false) = main(Runnable {
            if (open[id] !== this) return@Runnable
            if (last) open.remove(id)
            event(id, what, num, bytes)
        })

        private fun run() {
            val input: DataInputStream
            try {
                val (stream, protocol) = handshake()
                input = stream
                opened = true
                tell(Sockets.OPENED, 0, protocol.toByteArray())
            } catch (t: Throwable) {
                shut()
                return tell(Sockets.FAILED, 0, (t.message?.takeIf { it.isNotEmpty() } ?: t.javaClass.simpleName).toByteArray(), last = true)
            }
            daemon("boink-ws-out-$id") { write() }
            var num = LOST.toLong()
            var reason = ByteArray(0)
            try {
                val said = read(input)
                num = Sockets.CLEAN or codeOf(said).toLong()
                reason = said.copyOfRange(minOf(2, said.size), said.size)
                sayClose(said.copyOf(minOf(2, said.size)))
            } catch (b: Breach) {
                num = b.code.toLong()
                reason = b.message.orEmpty().toByteArray()
                sayClose(closeBody(b.code, ByteArray(0)))
            } catch (_: Throwable) {
                // The line is gone: LOST.
            }
            shut()
            tell(Sockets.CLOSED, num, reason, last = true)
        }

        /** The Close of this end, if it is not on its way already, and the wait until it is out. */
        private fun sayClose(body: ByteArray) {
            if (!closing) {
                closing = true
                out.add(Frame(CLOSE, body, false))
            }
            closeSent.await(closeMs, TimeUnit.MILLISECONDS)
        }

        // ------------------------------------------------------------ the handshake

        private fun handshake(): Pair<DataInputStream, String> {
            val lines = String(request).split('\n')
            val to = address(lines[0])
            val protocols = lines.getOrElse(1) { "" }.split(',').filter { it.isNotEmpty() }
            val headers = lines.drop(2).filter { '\t' in it }.map { it.substringBefore('\t') to it.substringAfter('\t') }
            for ((n, v) in headers) if (!isToken(n) || !isValue(v)) throw IOException("a bad header: $n")
            if (!protocols.all(::isToken)) throw IOException("a bad protocol")

            val plain = Socket()
            socket = plain
            if (closing) throw IOException("closed")
            plain.connect(InetSocketAddress(to.host, to.port), OPEN_MS)
            plain.tcpNoDelay = true
            plain.soTimeout = OPEN_MS
            val line = if (to.secure) secured(plain, to) else plain
            socket = line

            val key = Base64.getEncoder().encodeToString(ByteArray(16).also(random::nextBytes))
            val head = StringBuilder("GET ${to.path} HTTP/1.1\r\nHost: ${to.field}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n")
            head.append("Sec-WebSocket-Key: $key\r\nSec-WebSocket-Version: 13\r\n")
            if (protocols.isNotEmpty()) head.append("Sec-WebSocket-Protocol: ${protocols.joinToString(", ")}\r\n")
            for ((n, v) in headers) head.append("$n: $v\r\n")
            line.getOutputStream().run { write(head.append("\r\n").toString().toByteArray()); flush() }

            val input = DataInputStream(BufferedInputStream(line.getInputStream(), 65_536))
            val protocol = accepted(readHead(input), key, protocols)
            line.soTimeout = 0
            return input to protocol
        }

        /** The system checks the certificate, and `HTTPS` that it is one of this host. */
        private fun secured(plain: Socket, to: Address): Socket {
            val s = tls().createSocket(plain, to.host, to.port, true) as SSLSocket
            s.sslParameters = s.sslParameters.apply { endpointIdentificationAlgorithm = "HTTPS" }
            s.startHandshake()
            return s
        }

        private fun readHead(input: DataInputStream): List<String> {
            val head = StringBuilder()
            while (!head.endsWith("\r\n\r\n")) {
                val c = input.read()
                if (c < 0) throw EOFException("the server closed during the handshake")
                if (head.length == MAX_HEAD_BYTES) throw IOException("the answer of the server is too long")
                head.append(c.toChar())
            }
            return head.split("\r\n").filter { it.isNotEmpty() }
        }

        /** The protocol that the server chose, or "". */
        private fun accepted(lines: List<String>, key: String, asked: List<String>): String {
            val status = lines.first().split(' ')
            if (!status[0].startsWith("HTTP/1.") || status.getOrNull(1) != "101") throw IOException("the server answered ${lines.first().take(80)}")
            fun field(name: String) = lines.drop(1).filter { it.substringBefore(':').trim().equals(name, true) }.joinToString(",") { it.substringAfter(':').trim() }
            val upgrades = field("Upgrade").equals("websocket", true) && field("Connection").split(',').any { it.trim().equals("upgrade", true) }
            val sum = MessageDigest.getInstance("SHA-1").digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").toByteArray())
            if (!upgrades || field("Sec-WebSocket-Accept") != Base64.getEncoder().encodeToString(sum)) throw IOException("the server does not speak WebSocket")
            if (field("Sec-WebSocket-Extensions").isNotEmpty()) throw IOException("the server uses an extension that nobody asked for")
            val protocol = field("Sec-WebSocket-Protocol")
            if (protocol.isNotEmpty() && protocol !in asked) throw IOException("the server chose a protocol that nobody asked for")
            return protocol
        }

        // ------------------------------------------------------------ frames

        /** Reads until the Close of the server, and gives its body. */
        private fun read(input: DataInputStream): ByteArray {
            var kind = CONTINUATION
            var parts = ByteArray(0)
            while (true) {
                val b0 = input.readUnsignedByte()
                val b1 = input.readUnsignedByte()
                val last = b0 and 0x80 != 0
                val op = b0 and 0x0f
                if (b0 and 0x70 != 0) throw Breach(1002, "reserved bits")
                if (b1 and 0x80 != 0) throw Breach(1002, "a masked frame")
                val short = b1 and 0x7f
                val size = when (short) {
                    126 -> input.readUnsignedShort().toLong()
                    127 -> input.readLong()
                    else -> short.toLong()
                }
                if (op >= CLOSE) {
                    if (!last || size > MAX_CONTROL_BYTES) throw Breach(1002, "a bad control frame")
                    val body = ByteArray(size.toInt()).also(input::readFully)
                    when (op) {
                        CLOSE -> return checkedClose(body)
                        PING -> if (!closing) out.add(Frame(PONG, body, false))
                        PONG -> {}
                        else -> throw Breach(1002, "an unknown frame")
                    }
                    continue
                }
                if (op > BINARY || (op == CONTINUATION) != (kind != CONTINUATION)) throw Breach(1002, "a frame out of order")
                if (op != CONTINUATION) kind = op
                if (size < 0 || size > maxBytes - parts.size || size > Int.MAX_VALUE - 16 - parts.size) throw Breach(1009, "message too big")
                val from = parts.size
                parts = parts.copyOf(from + size.toInt())
                input.readFully(parts, from, size.toInt())
                if (last) {
                    tell(if (kind == TEXT) Sockets.GOT_TEXT else Sockets.GOT_BINARY, 0, parts)
                    kind = CONTINUATION
                    parts = ByteArray(0)
                }
            }
        }

        private fun checkedClose(body: ByteArray): ByteArray {
            val code = codeOf(body)
            val known = code in 1000..1003 || code in 1007..1014 || code in 3000..4999
            if (body.size == 1 || body.size >= 2 && !known) throw Breach(1002, "a bad close")
            return body
        }

        private fun codeOf(body: ByteArray) = if (body.size < 2) NO_CODE else (body[0].toInt() and 0xff shl 8) or (body[1].toInt() and 0xff)

        private fun closeBody(code: Int, reason: ByteArray) = byteArrayOf((code shr 8).toByte(), code.toByte()) + reason

        /** The thread that writes, until the Close is out. */
        private fun write() {
            try {
                val stream = socket!!.getOutputStream()
                while (ended.count > 0) {
                    val f = out.poll(1, TimeUnit.SECONDS) ?: continue
                    stream.write(framed(f))
                    stream.flush()
                    if (f.counts) tell(Sockets.SENT, f.payload.size.toLong(), ByteArray(0))
                    if (f.op == CLOSE) return
                }
            } catch (_: Throwable) {
                shut()
            } finally {
                closeSent.countDown()
            }
        }

        private fun framed(f: Frame): ByteArray {
            val n = f.payload.size
            val extra = if (n < 126) 0 else if (n < 65_536) 2 else 8
            val frame = ByteArray(2 + extra + 4 + n)
            frame[0] = (0x80 or f.op).toByte()
            frame[1] = (0x80 or if (extra == 0) n else if (extra == 2) 126 else 127).toByte()
            for (k in 0 until extra) frame[2 + k] = (n.toLong() shr 8 * (extra - 1 - k)).toByte()
            val mask = ByteArray(4).also(random::nextBytes)
            mask.copyInto(frame, 2 + extra)
            for (k in 0 until n) frame[6 + extra + k] = (f.payload[k].toInt() xor mask[k and 3].toInt()).toByte()
            return frame
        }
    }

    private fun daemon(name: String, body: () -> Unit) {
        Thread(body, name).apply { isDaemon = true }.start()
    }

    private fun address(url: String): Address {
        val u = try { URI(url) } catch (_: Exception) { throw IOException("not a ws(s) URL: $url") }
        val secure = u.scheme.equals("wss", true)
        if (!secure && !u.scheme.equals("ws", true) || u.host.isNullOrEmpty()) throw IOException("not a ws(s) URL: $url")
        val port = if (u.port >= 0) u.port else if (secure) 443 else 80
        val path = u.rawPath.orEmpty().ifEmpty { "/" } + (u.rawQuery?.let { "?$it" } ?: "")
        return Address(secure, u.host.removeSurrounding("[", "]"), port, path, if (u.port >= 0) "${u.host}:$port" else u.host)
    }

    private fun isToken(s: String) = s.isNotEmpty() && s.all { it in '!'..'~' && it !in "()<>@,;:\\\"/[]?={}" }

    private fun isValue(s: String) = s.all { it == '\t' || it in ' '..'~' }
}
