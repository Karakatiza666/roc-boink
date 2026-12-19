// The real engine and counter_tpl behind jni.zig in a JVM (PLAN.md A8): the corpus of tests/mobile/parity/counter.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class RealEngineTest {
    private val lib: String? = System.getProperty("boink.jniReal")

    @Test fun counterOnTheRealEngine() {
        // zig build android-apk passes the library (libboink_jni_real.so, x86_64 glibc); other runs skip this.
        assumeTrue("no -PjniReal", lib != null)
        BoinkEngine.load(File(lib!!).absolutePath)
        val case = Case("counter")
        BoinkEngine.callbacks = object : NativeCallbacks {
            override fun log(level: Int, bytes: ByteArray) {}
            override fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) = throw AssertionError("counter has no effect: $kind")
            override fun workWake() {}
        }
        BoinkEngine.clock(case.clockStart)
        // Each engine call and its result, each turn's tree, as the Linux sink recorded them.
        val r = Replayer(case, JniEngine()).run()
        assertEquals(case.states, r.got)
        BoinkEngine.deinit()
    }

    @Test fun aStoredValueIsInTheFirstTree() {
        // The persist app (persist_tpl) in its own library: a value put before start is in the first tree.
        val persist: String? = System.getProperty("boink.jniRealPersist")
        assumeTrue("no -PjniRealPersist", persist != null)
        BoinkEngine.load(File(persist!!).absolutePath)
        lateinit var host: Host
        BoinkEngine.callbacks = object : NativeCallbacks {
            override fun log(level: Int, bytes: ByteArray) {}
            override fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) = host.effect(kind, id, a, b)
            override fun workWake() {}
        }
        BoinkEngine.clock(1_000_000)
        val store = MemoryStore(listOf("saved".toByteArray() to "from the store".toByteArray(Charsets.UTF_8)))
        host = Host(JniEngine(), clock = { 1_000_000L }, store = store)
        host.start()
        val tree = host.mirror.dump()
        assertTrue(tree, "\"from the store\"" in tree)
        assertFalse(tree, "\"none\"" in tree)
        BoinkEngine.deinit()
    }
}
