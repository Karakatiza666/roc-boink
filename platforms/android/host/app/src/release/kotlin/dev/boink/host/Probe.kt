// The release build has no probes: these hooks do nothing (the real ones are in src/debug).
package dev.boink.host

import android.content.Context
import android.content.Intent

object Probe {
    fun watch(ctx: Context, host: Host) {}

    fun handle(ctx: Context, host: Host, intent: Intent?) {}
}
