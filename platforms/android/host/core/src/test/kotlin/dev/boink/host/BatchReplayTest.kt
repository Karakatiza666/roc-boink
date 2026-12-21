// android-batch-replay: each P1 corpus through the production Host gives the trees, dispatches and calls of the Linux sink.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class BatchReplayTest {
    private fun replay(name: String) {
        // The fade and motion recordings have animation marks: the parser is the JNI library.
        loadAnimLib()
        val r = corpusReplay(name)
        assertEquals("$name: state lines", r.case.states.size, r.got.size)
    }

    @Test fun counter() = replay("counter")
    @Test fun controls() = replay("controls")
    @Test fun rows() = replay("rows")
    @Test fun fade() = replay("fade")
    @Test fun motion() = replay("motion")
    @Test fun tasks() = replay("tasks")
    @Test fun persist() = replay("persist")
    @Test fun fetch() = replay("fetch")
    @Test fun value() = replay("value")
}
