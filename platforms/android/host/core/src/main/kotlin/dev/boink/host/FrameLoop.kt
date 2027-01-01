// The frame loop of `main.game` on the main thread: it asks for a vsync while the engine wants one. The engine decides
// which turns run (platforms/macos/engine/frame_loop.zig); an arrival turn runs inside the work-done turn.
package dev.boink.host

class FrameLoop(
    private val engine: Engine,
    /** Calls back at the next vsync with its time and the time when its frame shows, 0 when that is not known (Android: Choreographer, `System.nanoTime` base). */
    private val post: ((Long, Long) -> Unit) -> Unit,
    /** True while the session may enter the engine. */
    private val alive: () -> Boolean,
    /** ns between two refreshes of the display. */
    private val period: () -> Long,
    /** The pixels of one CSS pixel (the display density). */
    private val scale: () -> Float,
    /** Runs an engine entry as a turn, which applies its batch (Host.call). */
    private val turn: ((Engine) -> Int) -> Unit,
    /** Runs before each vsync turn, outside the engine: the state of the gamepads. */
    private val before: () -> Unit = {},
) {
    private var waiting = false

    /** Asks for a vsync when the engine wants one and none is asked for. Call after each change: a turn, a surface, a resume. */
    fun poke() {
        if (waiting || !alive() || engine.frameState() and 2 == 0) return
        waiting = true
        post(::vsync)
    }

    private fun vsync(time: Long, shown: Long) {
        waiting = false
        if (!alive()) return
        val present = if (shown > time) shown else time + period()
        val pixels = scale()
        before()
        turn {
            it.frameVsync(time, present, pixels)
            1
        }
        poke()
    }

    /** The app is paused or hidden (off), or resumed (on). */
    fun visible(on: Boolean) {
        if (!alive()) return
        engine.frameVisible(on)
        poke()
    }
}
