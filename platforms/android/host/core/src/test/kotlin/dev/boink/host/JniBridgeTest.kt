// The JNI bridge (platforms/android/engine/jni.zig) in a real JVM, on a fake engine that serves the counter corpus (risk 4).
package dev.boink.host

import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class JniBridgeTest {
    private val lib: String? = System.getProperty("boink.jni")

    @Test fun counterThroughTheBridge() {
        // zig build android-batch-replay always passes the library; a plain `gradle test` skips this.
        assumeTrue("no -PjniLib", lib != null)
        BoinkEngine.load(File(lib!!).absolutePath)
        val case = Case("counter")
        val logs = ArrayList<String>()
        val effects = ArrayList<String>()
        val inside = ArrayList<String>()
        BoinkEngine.callbacks = object : NativeCallbacks {
            // The fake engine says whether it runs: a callback from inside it would see inside=1.
            override fun log(level: Int, bytes: ByteArray) {
                logs.add(bytes.decodeToString())
                inside.add(BoinkEngine.checkReport().decodeToString())
            }

            override fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) {
                effects.add("$kind $id ${a.decodeToString()} ${b.decodeToString()}")
                inside.add(BoinkEngine.checkReport().decodeToString())
            }

            override fun workWake() {}
        }
        BoinkEngine.clock(case.clockStart)
        val kept = ArrayList<Pair<ByteArray, ByteArray>>()
        val corpus = File(case.dir, "turns.bin").readBytes()
        // The real JNI engine; start hands the fake its corpus; each batch's arrays are kept.
        val engine = object : Engine by JniEngine() {
            private var rec = ByteArray(0)
            override fun start(flags: ByteArray, options: Int) = BoinkEngine.start(corpus, options)
            override fun ops() = BoinkEngine.ops().also { rec = it }
            override fun arena() = BoinkEngine.arena().also { kept.add(rec to it) }
        }
        val r = Replayer(case, engine).run()
        assertEquals(case.states, r.got)

        // The bridge passed each call's arguments and bytes, and the native clock, to the engine.
        val want = case.calls.map { c ->
            val name = if (c.what == "dispatch") "dispatch ${c.args[0]} ${c.args[1]} ${unquote(c.args[2]).decodeToString()}" else c.what
            "$name now=${case.clockStart}"
        }
        assertEquals(want, logs)
        // Every callback came after the engine returned, never from inside it.
        assertTrue(inside.isNotEmpty())
        assertEquals(List(inside.size) { "inside=0" }, inside)
        assertEquals((1..case.calls.size).map { "${BoinkEngine.EFFECT_HTTP_START} $it GET https://example.invalid/ body" }, effects)
        // Each batch's arrays are its own: later turns and clears of the native buffers did not change them.
        assertEquals(case.turns.size, kept.size)
        for ((k, t) in case.turns.withIndex()) {
            assertArrayEquals("records of turn $k", t.records, kept[k].first)
            assertArrayEquals("arena of turn $k", t.arena, kept[k].second)
        }

        // The wall clock when no fixed time is set.
        BoinkEngine.clock(-1)
        val t0 = System.currentTimeMillis()
        BoinkEngine.workDone()
        val ms = logs.last().substringAfter("now=").toLong()
        assertTrue("wall clock $ms near $t0", ms >= t0 - 1000 && ms <= System.currentTimeMillis() + 1000)
        // A status outside u16 never reaches the engine.
        val before = logs.size
        try {
            BoinkEngine.httpDone(1, 70000, ByteArray(0), ByteArray(0))
            throw AssertionError("status 70000 was accepted")
        } catch (_: IllegalArgumentException) {}
        assertEquals(before, logs.size)

        // A 64-bit block (generation > 0) reaches the engine whole, in each call that takes one.
        val block = (3L shl 32) + 4
        val row = (((1L shl 21) - 1) shl 32) + 9 // the last generation
        val jni = JniEngine()
        jni.dispatch(block, 5, "x".encodeToByteArray())
        jni.fire(block, 6, ByteArray(0))
        jni.left(block)
        jni.lazyRange(block, 1, 2, 3, 4)
        jni.lazyPin(block, 1, row)
        jni.lazyPin(block, 1, Wire.NO_BLOCK)
        assertEquals(Wire.NONE, jni.lazyFind(block, 1, "k".encodeToByteArray()))
        assertEquals(
            listOf(
                "dispatch $block 5 x", "fire $block 6", "left $block", "lazy-range $block 1 2 3 4",
                "lazy-pin $block 1 $row", "lazy-pin $block 1 4294967295", "lazy-find $block 1 k",
            ),
            logs.drop(before).map { it.substringBefore(" now=") },
        )

        // The router's entries (NV3): the arguments reach the engine, and `navBack` reads without a turn of its own.
        val navLogs = logs.size
        jni.navGo(-1)
        jni.navPush("/held".encodeToByteArray())
        assertEquals(2, jni.navBack())
        jni.navPush("/x".encodeToByteArray())
        assertEquals(1, jni.navBack())
        jni.navReplace("/y".encodeToByteArray())
        jni.navLink("/z".encodeToByteArray())
        jni.navTab(2)
        assertEquals(listOf("nav-go -1", "nav-push /held", "nav-push /x", "nav-replace /y", "nav-link /z", "nav-tab 2"), logs.drop(navLogs).map { it.substringBefore(" now=") })

        // The frame loop: no game before a surface in the fake; the surface event reaches the engine; each native passes
        // its arguments.
        val frameLogs = logs.size
        assertEquals(0, jni.frameState())
        BoinkEngine.gpuSurface("board".encodeToByteArray(), 0, 640, 480, 0)
        assertEquals(3, jni.frameState())
        jni.frameVsync(1234567890123L, 1234567890140L, 2.5f)
        jni.frameVisible(false)
        jni.frameVisible(true)
        assertEquals(
            listOf("gpu-surface board 640 480 0", "frame-vsync 1234567890123 1234567890140 2.5", "frame-visible 0", "frame-visible 1"),
            logs.drop(frameLogs).map { it.substringBefore(" now=") },
        )

        // The parts of the host and the input of a game.
        val gameLogs = logs.size
        BoinkEngine.host(null, "/saves".encodeToByteArray(), true)
        BoinkEngine.socket(3, Sockets.CLOSED, Sockets.CLEAN or 4001, "bye".encodeToByteArray())
        BoinkEngine.input(BoinkEngine.INPUT_TOUCH, 3, 1f, 2f, 0f, 0f, 77)
        BoinkEngine.input(BoinkEngine.INPUT_FOCUS, 0, 1f, 0f, 0f, 0f, -1)
        assertEquals(1, BoinkEngine.surfacePlace("board".encodeToByteArray(), 1f, 2f, 3f, 4f))
        BoinkEngine.pads(longArrayOf(7, 8, -1, 5L or (2L shl 32) or (1L shl 40)), floatArrayOf(.1f, .2f, .3f, .4f, .5f, .6f), 1)
        BoinkEngine.keyLabels("29\tA".encodeToByteArray())
        assertEquals(1, BoinkEngine.app(BoinkEngine.APP_FLUSH, 2000))
        assertEquals(
            listOf(
                "host flags 1 saves /saves opener 0 text 1", "sockets 1", "socket 3 5 69537 bye", "input 7 3 1 2 0 0 77", "input 10 0 1 0 0 0 none", "place board 1 2 3 4",
                "pad 7 8 none f2 r1 b5 0.1 0.2 0.3 0.4 0.5 0.6", "labels 29\tA", "app 5 2000",
            ),
            logs.drop(gameLogs).map { it.substringBefore(" now=") },
        )

        // The dev natives: a name or a signature that is not jni.zig's fails here, not only in `boink dev` (UnsatisfiedLinkError).
        val devLogs = logs.size
        assertEquals(1, BoinkEngine.devOn())
        assertEquals(0, BoinkEngine.devPoll())
        BoinkEngine.devSave(byteArrayOf(0x31, 0x32))
        assertEquals("", BoinkEngine.devError().decodeToString())
        assertEquals(listOf("dev-poll", "dev-save 12"), logs.drop(devLogs).map { it.substringBefore(" now=") })
        BoinkEngine.deinit()
    }

    @Test fun storageAndCookiesThroughTheBridge() {
        assumeTrue("no -PjniLib", lib != null)
        BoinkEngine.load(File(lib!!).absolutePath)
        val logs = ArrayList<String>()
        BoinkEngine.callbacks = object : NativeCallbacks {
            override fun log(level: Int, bytes: ByteArray) { logs.add(bytes.decodeToString()) }
            override fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) {}
            override fun workWake() {}
        }
        // storagePut: the fake engine gets the exact bytes (U+0000, a byte that is not UTF-8, an empty key and value).
        val key = byteArrayOf(0x6b, 0x00, 0x6b)
        val value = byteArrayOf(0x00, 0xff.toByte(), 0xfe.toByte(), 0x80.toByte(), 0x61)
        val jni = JniEngine()
        jni.storagePut(0, key, value)
        jni.storagePut(1, ByteArray(0), ByteArray(0))
        assertEquals(listOf("storage-put 0 6b006b 00fffe8061", "storage-put 1  "), logs)
        try {
            jni.storagePut(2, key, value)
            throw AssertionError("area 2 was accepted")
        } catch (_: IllegalArgumentException) {}
        assertEquals(2, logs.size)

        // The jar: a stored cookie comes back; a cookie for a public suffix is refused.
        val now = 1000L
        BoinkEngine.cookieClear()
        fun header(url: String): String? = BoinkEngine.cookieHeader(url.encodeToByteArray(), now)?.decodeToString()
        fun store(url: String, setCookie: String) = BoinkEngine.cookieStore(url.encodeToByteArray(), setCookie.encodeToByteArray(), now)
        assertNull(header("https://www.example.com/a"))
        store("https://www.example.com/a", "sid=abc; Path=/")
        assertEquals("sid=abc", header("https://www.example.com/a/b"))
        assertNull(header("https://other.example.org/"))
        store("https://foo.co.uk/", "bad=1; Domain=co.uk; Path=/")
        assertNull(header("https://foo.co.uk/"))
        assertNull(header("https://bar.co.uk/"))
        store("https://www.example.com/", "wide=2; Domain=example.com; Path=/")
        assertEquals("wide=2", header("https://sub.example.com/a"))

        // Four threads read the jar at once, while one of them also writes a cookie of its own.
        val errors = java.util.concurrent.ConcurrentLinkedQueue<String>()
        val threads = (0 until 4).map { n ->
            Thread {
                try {
                    repeat(500) {
                        val got = header("https://www.example.com/a/b")
                        if (got == null || !got.startsWith("sid=abc")) errors.add("thread $n: $got")
                        if (n == 0 && it % 50 == 0) store("https://x$it.example.net/", "t=$it; Path=/")
                    }
                } catch (e: Throwable) {
                    errors.add("thread $n: $e")
                }
            }.also { it.start() }
        }
        threads.forEach { it.join() }
        assertEquals(emptyList<String>(), errors.toList())
        assertEquals("t=450", header("https://x450.example.net/"))
        BoinkEngine.cookieClear()
        assertNull(header("https://www.example.com/a"))
    }
}
