// The release build has no probes: these hooks do nothing (the real ones are in src/debug).
package dev.boink.host

import android.content.Context
import android.content.Intent

object Probe {
    fun watch(ctx: Context, host: Host) {}

    fun handle(ctx: Context, host: Host, intent: Intent?) {}

    fun playLog(ctx: Context): ((String) -> Unit)? = null

    @Suppress("NOTHING_TO_INLINE")
    inline fun frame(nanos: Long) {}

    @Suppress("NOTHING_TO_INLINE")
    inline fun drawn(n: Node, v: FloatArray) {}

    @Suppress("NOTHING_TO_INLINE")
    inline fun shown(n: Node, on: Boolean) {}

    @Suppress("NOTHING_TO_INLINE")
    inline fun moved(n: Node, dx: Float, dy: Float) {}
}
