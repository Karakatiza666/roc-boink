// The Kotlin side of the frame loop: one vsync asked at a time, each as a turn, no entry when the session cannot take one.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class FrameLoopTest {
    private val calls = ArrayList<String>()
    private val posted = ArrayList<(Long, Long) -> Unit>()
    private var state = 1
    private var alive = true
    private var next = 3
    private val engine = object : Engine {
        override fun start(flags: ByteArray, options: Int) {}
        override fun dispatch(block: Long, handler: Int, data: ByteArray) = 0
        override fun fire(block: Long, sub: Int, data: ByteArray) = 0
        override fun timer(id: Int, now: Long) = 0
        override fun left(block: Long) = 0
        override fun ops() = ByteArray(0)
        override fun arena() = ByteArray(0)
        override fun clear() {}
        override fun deinit() {}
        override fun frameState() = state
        override fun frameVsync(now: Long, present: Long, scale: Float) { calls.add("vsync $now $present $scale"); state = next }
        override fun frameVisible(on: Boolean) { calls.add("visible $on") }
    }
    private val loop = FrameLoop(engine, { posted.add(it) }, { alive }, { 16L }, { 2.5f }, { run -> calls.add("turn"); run(engine) }, { calls.add("before") })

    private fun fire(t: Long, shown: Long = 0) = posted.removeAt(0)(t, shown)

    @Test fun oneVsyncAtATimeWhileTheEngineWantsIt() {
        loop.poke()
        assertEquals(0, posted.size)
        state = 3
        loop.poke()
        loop.poke()
        assertEquals(1, posted.size)
        fire(7)
        assertEquals(1, posted.size)
        next = 1
        fire(8)
        assertEquals(0, posted.size)
        assertEquals(listOf("before", "turn", "vsync 7 23 2.5", "before", "turn", "vsync 8 24 2.5"), calls)
    }

    @Test fun theTimeOfTheDisplayReplacesTheGuess() {
        state = 3
        loop.poke()
        fire(7, 40)
        // A time that is over is no time of this frame.
        fire(8, 8)
        assertEquals(listOf("vsync 7 40 2.5", "vsync 8 24 2.5"), calls.filter { it.startsWith("vsync") })
    }

    @Test fun visibilityAsksAgain() {
        state = 3
        loop.visible(false)
        assertEquals(listOf("visible false"), calls)
        assertEquals(1, posted.size)
    }

    @Test fun aDeadSessionIsNotEntered() {
        state = 3
        loop.poke()
        alive = false
        fire(1)
        loop.visible(true)
        assertEquals(emptyList<String>(), calls)
        assertEquals(0, posted.size)
    }
}
