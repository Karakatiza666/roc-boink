// The real engine and counter_tpl behind jni.zig in a JVM (PLAN.md A8): the corpus of tests/mobile/parity/counter.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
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
}
