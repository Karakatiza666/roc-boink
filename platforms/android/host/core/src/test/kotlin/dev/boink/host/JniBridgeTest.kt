// The JNI bridge (platforms/android/engine/jni.zig) in a real JVM, on a fake engine that serves the counter corpus (risk 4).
package dev.boink.host

import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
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
        BoinkEngine.deinit()
    }
}
