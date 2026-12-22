// The Kotlin half of the poll of dev mode (`boink dev`); the debug host runs it each 50 ms, the release APK has none (R8).
package dev.boink.host

/** The dev entries of the engine (boink_engine.h), through JNI in the app, a fake in tests. */
interface DevEngine {
    fun devPoll(): Int
    fun devSave(where: ByteArray)
    fun devError(): ByteArray
}

class DevPoll(
    private val host: Host,
    private val engine: DevEngine,
    /** The build error to show, "" to remove it; called when the text changes. */
    private val show: (String) -> Unit,
    /** The app ends: the model is saved. */
    private val quit: () -> Unit,
) {
    private var ended = false
    private var shown = ""

    /** One poll, on the main thread, between turns. False after the end. */
    fun tick(): Boolean {
        if (ended) return false
        // The engine is in a turn: the next tick takes it.
        if (host.inTurn) return true
        when (engine.devPoll()) {
            2 -> {
                ended = true
                engine.devSave(ByteArray(0))
                host.flush()
                quit()
                return false
            }
            // The records of the new markup are in the op buffer: a turn applies them.
            1 -> host.call("dev-swap") { 1 }
        }
        val error = engine.devError().decodeToString()
        if (error != shown) {
            shown = error
            show(error)
        }
        return true
    }
}
