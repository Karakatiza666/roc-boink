package dev.boink.host

import java.io.DataInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.file.Files
import java.security.KeyStore
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The client of `pf.WebSocket` against a server that each test plays by hand. */
class WebSocketsTest {
    private data class Event(val id: Int, val what: Int, val num: Long, val bytes: ByteArray) {
        val text get() = bytes.decodeToString()
        override fun toString() = "$id/$what/$num/${text.take(80)}"
    }

    private val events = LinkedBlockingQueue<Event>()
    private val servers = ArrayList<ServerSocket>()

    private fun client(tls: () -> SSLSocketFactory = { SSLSocketFactory.getDefault() as SSLSocketFactory }): WebSockets {
        val turns = LinkedBlockingQueue<Runnable>()
        // The "main thread": one thread for the events.
        thread(isDaemon = true) { while (true) turns.take().run() }
        return WebSockets({ turns.add(it) }, tls, closeMs = 500).also { it.event = { id, what, num, bytes -> events.add(Event(id, what, num, bytes)) } }
    }

    private fun next(): Event = events.poll(10, TimeUnit.SECONDS) ?: throw AssertionError("no event in 10 s")

    /** The next event that is no SENT. */
    private fun heard(): Event {
        while (true) next().let { if (it.what != Sockets.SENT) return it }
    }

    private fun quiet() = assertEquals(null, events.poll(300, TimeUnit.MILLISECONDS))

    /** One connection of a client, as the server sees it. */
    private class Peer(val socket: Socket) {
        val input = DataInputStream(socket.getInputStream())
        val out = socket.getOutputStream()
        lateinit var head: List<String>

        fun field(name: String) = head.firstOrNull { it.startsWith("$name: ", true) }?.substringAfter(": ")

        fun readHead() {
            val text = StringBuilder()
            while (!text.endsWith("\r\n\r\n")) text.append(input.readUnsignedByte().toChar())
            head = text.trim().split("\r\n")
        }

        fun accept(extra: String = "", key: String = field("Sec-WebSocket-Key")!!) {
            val sum = MessageDigest.getInstance("SHA-1").digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").toByteArray())
            raw("HTTP/1.1 101 Switching Protocols\r\nupgrade: WebSocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Accept: ${Base64.getEncoder().encodeToString(sum)}\r\n$extra\r\n".toByteArray())
        }

        fun raw(bytes: ByteArray) { out.write(bytes); out.flush() }

        fun frame(first: Int, body: ByteArray) {
            val n = body.size
            val size = if (n < 126) byteArrayOf(n.toByte()) else if (n < 65536) byteArrayOf(126, (n shr 8).toByte(), n.toByte()) else byteArrayOf(127, 0, 0, 0, 0, (n shr 24).toByte(), (n shr 16).toByte(), (n shr 8).toByte(), n.toByte())
            raw(byteArrayOf(first.toByte()) + size + body)
        }

        /** The first byte and the body of the next frame of the client, which must be masked. */
        fun read(): Pair<Int, ByteArray> {
            val first = input.readUnsignedByte()
            val b = input.readUnsignedByte()
            assertTrue("a client masks", b and 0x80 != 0)
            val n = when (b and 0x7f) { 126 -> input.readUnsignedShort(); 127 -> input.readLong().toInt(); else -> b and 0x7f }
            assertEquals("the shortest form of the length", if (n < 126) n else if (n < 65_536) 126 else 127, b and 0x7f)
            val mask = ByteArray(4).also(input::readFully)
            val body = ByteArray(n).also(input::readFully)
            return first to ByteArray(n) { (body[it].toInt() xor mask[it and 3].toInt()).toByte() }
        }

        /** The other end closed the TCP connection. */
        fun gone() = try { input.read() < 0 } catch (_: java.io.IOException) { true }
    }

    private fun serve(server: ServerSocket = ServerSocket(0, 5, InetAddress.getLoopbackAddress()), play: Peer.() -> Unit): Int {
        servers.add(server)
        thread(isDaemon = true) { server.accept().use { s -> try { Peer(s).apply { readHead(); play() } } catch (t: Throwable) { failed = t } } }
        return server.localPort
    }

    @Volatile private var failed: Throwable? = null

    @After fun end() {
        servers.forEach { it.close() }
        failed?.let { throw it }
    }

    private fun WebSockets.open(port: Int, rest: String = "\n", max: Long = 1 shl 20, id: Int = 1, scheme: String = "ws", host: String = "127.0.0.1") = ask(id, Sockets.OPEN, max, "$scheme://$host:$port/chat?a=b$rest".toByteArray())

    private fun close(code: Int, why: String = "") = byteArrayOf((code shr 8).toByte(), code.toByte()) + why.toByteArray()

    @Test fun `messages of each size go both ways, and the server closes`() {
        val big = ByteArray(70_000) { it.toByte() }
        val answered = LinkedBlockingQueue<Pair<Int, ByteArray>>()
        val port = serve {
            assertEquals("GET /chat?a=b HTTP/1.1", head[0])
            assertEquals("chat, other", field("Sec-WebSocket-Protocol"))
            assertEquals("yes", field("X-Test"))
            accept("Sec-WebSocket-Protocol: other\r\n")
            repeat(3) { read().let { (first, body) -> frame(first, body) } }
            // A text in three frames with a Ping between them.
            frame(0x01, "a".toByteArray())
            frame(0x89, "ping".toByteArray())
            frame(0x00, "b".toByteArray())
            frame(0x80, "c".toByteArray())
            answered.add(read())
            frame(0x88, close(4001, "bye"))
            answered.add(read())
            assertTrue(gone())
        }
        val c = client()
        c.open(port, "\nchat,other\nX-Test\tyes")
        assertEquals("1/1/0/other", next().toString())
        c.ask(1, Sockets.TEXT, 0, "héllo".toByteArray())
        c.ask(1, Sockets.BINARY, 0, ByteArray(300) { 7 })
        c.ask(1, Sockets.BINARY, 0, big)
        val all = List(8) { next() }
        assertEquals(listOf(6L, 300L, 70_000L), all.filter { it.what == Sockets.SENT }.map { it.num })
        val got = all.filter { it.what != Sockets.SENT }
        assertEquals(listOf(Sockets.GOT_TEXT, Sockets.GOT_BINARY, Sockets.GOT_BINARY, Sockets.GOT_TEXT, Sockets.CLOSED), got.map { it.what })
        assertEquals("héllo", got[0].text)
        assertArrayEquals(big, got[2].bytes)
        assertEquals("abc", got[3].text)
        assertEquals(Sockets.CLEAN or 4001, got[4].num)
        assertEquals("bye", got[4].text)
        val pong = answered.poll(5, TimeUnit.SECONDS)!!
        assertEquals("138 ping", "${pong.first} ${pong.second.decodeToString()}")
        val said = answered.poll(5, TimeUnit.SECONDS)!!
        assertEquals(0x88, said.first)
        assertArrayEquals(close(4001), said.second)
        c.ask(1, Sockets.TEXT, 0, "late".toByteArray())
        quiet()
    }

    @Test fun `this end closes after what it sent, and hears what was on its way`() {
        val port = serve {
            accept()
            assertEquals("last", read().second.decodeToString())
            assertArrayEquals(close(4000, "done"), read().second)
            frame(0x82, byteArrayOf(9))
            frame(0x88, close(4000, "done"))
            assertTrue(gone())
        }
        val c = client()
        c.open(port)
        assertEquals(Sockets.OPENED, next().what)
        c.ask(1, Sockets.TEXT, 0, "last".toByteArray())
        c.ask(1, Sockets.CLOSE, 4000, "done".toByteArray())
        c.ask(1, Sockets.TEXT, 0, "never".toByteArray())
        assertEquals(Sockets.GOT_BINARY, heard().what)
        assertEquals("1/5/${Sockets.CLEAN or 4000}/done", next().toString())
        quiet()
    }

    @Test fun `a server that does not answer the close is left after a while`() {
        val port = serve { accept(); read(); assertTrue(gone()) }
        val c = client()
        c.open(port)
        next()
        c.ask(1, Sockets.CLOSE, 1000, ByteArray(0))
        assertEquals("1/5/1006/", heard().toString())
    }

    @Test fun `a dropped connection says its close and no event follows`() {
        val said = LinkedBlockingQueue<ByteArray>()
        val port = serve { accept(); said.add(read().second); frame(0x81, "x".toByteArray()); frame(0x88, close(1001)); assertTrue(gone()) }
        val c = client()
        c.open(port)
        next()
        c.ask(1, Sockets.DROP, 1001, ByteArray(0))
        assertArrayEquals(close(1001), said.poll(5, TimeUnit.SECONDS))
        quiet()
    }

    @Test fun `a connection that is dropped while it opens is closed`() {
        val seen = LinkedBlockingQueue<Boolean>()
        val port = serve { seen.add(true); seen.add(gone()) }
        val c = client()
        c.open(port)
        seen.take()
        c.ask(1, Sockets.DROP, 1001, ByteArray(0))
        assertEquals(true, seen.poll(5, TimeUnit.SECONDS))
        quiet()
    }

    @Test fun `a broken line, and a close with no code`() {
        val c = client()
        c.open(serve { accept(); socket.setSoLinger(true, 0) })
        assertEquals("1/1/0/", next().toString())
        assertEquals("1/5/1006/", next().toString())
        c.open(serve { accept(); frame(0x88, ByteArray(0)); read() }, id = 2)
        assertEquals("2/1/0/", next().toString())
        assertEquals("2/5/${Sockets.CLEAN or 1005}/", next().toString())
    }

    @Test fun `each breach of the protocol ends the connection with its code`() {
        val breaches = listOf<Pair<Int, Peer.() -> Unit>>(
            1002 to { frame(0xc1, "x".toByteArray()) },
            1002 to { raw(byteArrayOf(0x81.toByte(), 0x81.toByte(), 0, 0, 0, 0, 65)) },
            1002 to { frame(0x80, "x".toByteArray()) },
            1002 to { frame(0x01, "x".toByteArray()); frame(0x81, "y".toByteArray()) },
            1002 to { frame(0x83, "x".toByteArray()) },
            1002 to { frame(0x8b, "x".toByteArray()) },
            1002 to { frame(0x09, "x".toByteArray()) },
            1002 to { frame(0x89, ByteArray(126)) },
            1002 to { frame(0x88, byteArrayOf(3)) },
            1002 to { frame(0x88, close(1006)) },
            1002 to { frame(0x88, close(999)) },
            1009 to { frame(0x82, ByteArray(101)) },
            1009 to { frame(0x02, ByteArray(60)); frame(0x80, ByteArray(41)) },
            // A length below 0, and one that no machine has.
            1009 to { raw(byteArrayOf(0x82.toByte(), 127, -1, -1, -1, -1, -1, -1, -1, -1)) },
            1009 to { raw(byteArrayOf(0x82.toByte(), 127, 0x7f, -1, -1, -1, -1, -1, -1, -1)) },
        )
        val c = client()
        for ((k, b) in breaches.withIndex()) {
            val said = LinkedBlockingQueue<ByteArray>()
            c.open(serve { accept(); b.second(this); said.add(read().second); gone() }, max = 100, id = k + 1)
            assertEquals(Sockets.OPENED, next().what)
            val e = next()
            assertEquals("breach $k: $e", Sockets.CLOSED to b.first.toLong(), e.what to e.num)
            assertArrayEquals("breach $k", close(b.first), said.poll(5, TimeUnit.SECONDS))
        }
    }

    @Test fun `a message of the longest size is taken`() {
        val c = client()
        c.open(serve { accept(); frame(0x02, ByteArray(60)); frame(0x80, ByteArray(40)); gone() }, max = 100)
        next()
        assertEquals(100, next().bytes.size)
        c.dropAll()
    }

    @Test fun `a server that does not speak WebSocket`() {
        val answers = listOf<Pair<String, Peer.() -> Unit>>(
            "HTTP/1.1 404 Not Found" to { raw("HTTP/1.1 404 Not Found\r\n\r\n".toByteArray()) },
            "does not speak" to { accept(key = "other") },
            "does not speak" to { raw("HTTP/1.1 101 Yes\r\n\r\n".toByteArray()) },
            "extension" to { accept("Sec-WebSocket-Extensions: permessage-deflate\r\n") },
            "protocol" to { accept("Sec-WebSocket-Protocol: chat\r\n") },
            "too long" to { raw(ByteArray(20_000) { 65 }) },
            "closed during" to { },
        )
        val c = client()
        for ((k, a) in answers.withIndex()) {
            c.open(serve { a.second(this) }, id = k + 1)
            val e = next()
            assertTrue("answer $k: $e", e.what == Sockets.FAILED && a.first in e.text)
        }
    }

    @Test fun `an address or a header that is none reaches no server`() {
        val c = client()
        for (bad in listOf("http://127.0.0.1/", "ws://", "ws:/x", "", "ws://a b/", "ws://127.0.0.1:1/\na b", "ws://127.0.0.1:1/\n\nX Y\tz", "ws://127.0.0.1:1/\n\nX\ta\r")) {
            c.ask(1, Sockets.OPEN, 100, bad.toByteArray())
            val e = next()
            assertTrue("'$bad': $e", e.what == Sockets.FAILED && ("not a ws" in e.text || "a bad" in e.text))
        }
    }

    // ---------------------------------------------------------------- wss

    /** A key and a certificate for [name], as a server and as what a client trusts. */
    private fun certificate(name: String): Pair<SSLContext, SSLContext> {
        val dir = Files.createTempDirectory("boink-ws").toFile()
        val file = File(dir, "k.p12")
        val keytool = File(System.getProperty("java.home"), "bin/keytool").path
        val made = ProcessBuilder(keytool, "-genkeypair", "-keystore", file.path, "-storetype", "PKCS12", "-storepass", "boink-test", "-alias", "a", "-keyalg", "RSA", "-dname", "CN=$name", "-ext", "san=dns:$name", "-validity", "2")
            .redirectErrorStream(true).start()
        made.inputStream.readAllBytes()
        assertEquals(0, made.waitFor())
        val keys = KeyStore.getInstance(file, "boink-test".toCharArray())
        dir.deleteRecursively()
        val server = SSLContext.getInstance("TLS").apply { init(KeyManagerFactory.getInstance("PKIX").apply { init(keys, "boink-test".toCharArray()) }.keyManagers, null, null) }
        val trusted = KeyStore.getInstance("PKCS12").apply { load(null); setCertificateEntry("a", keys.getCertificate("a")) }
        val client = SSLContext.getInstance("TLS").apply { init(null, TrustManagerFactory.getInstance("PKIX").apply { init(trusted) }.trustManagers, null) }
        return server to client
    }

    private fun secure(server: SSLContext) = server.serverSocketFactory.createServerSocket(0, 5, InetAddress.getLoopbackAddress())

    @Test fun `wss takes a certificate that is trusted, and only for its own host`() {
        val (server, trusting) = certificate("localhost")
        val c = client { trusting.socketFactory }
        c.open(serve(secure(server)) { accept(); frame(0x81, "safe".toByteArray()); gone() }, scheme = "wss", host = "localhost")
        assertEquals(Sockets.OPENED, next().what)
        assertEquals("safe", next().text)
        c.dropAll()

        val (other, trustingOther) = certificate("example.test")
        val d = client { trustingOther.socketFactory }
        d.open(refusing(secure(other)), scheme = "wss", host = "localhost")
        assertEquals(Sockets.FAILED, next().what)
        assertEquals("", leaked.poll(10, TimeUnit.SECONDS))
    }

    @Test fun `wss refuses a certificate that the system does not trust`() {
        val (server, _) = certificate("localhost")
        val c = client()
        c.open(refusing(secure(server)), scheme = "wss", host = "localhost")
        assertEquals(Sockets.FAILED, next().what)
        assertEquals("", leaked.poll(10, TimeUnit.SECONDS))
    }

    /** What each server of [refusing] got from its client: "" if nothing after the handshake. */
    private val leaked = LinkedBlockingQueue<String>()

    /** A server whose clients must leave during the TLS handshake. */
    private fun refusing(server: ServerSocket): Int {
        servers.add(server)
        thread(isDaemon = true) {
            try {
                server.accept().use { if (it.getInputStream().read() >= 0) leaked.add("the client sent its request") }
            } catch (_: java.io.IOException) {
            }
            leaked.add("")
        }
        return server.localPort
    }
}
