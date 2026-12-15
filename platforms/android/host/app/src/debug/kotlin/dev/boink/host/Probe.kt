// The probes of the device runner (PLAN.md A9, tests/android/device.py); debuggable builds only.
package dev.boink.host

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.util.Log
import java.io.File

object Probe {
    private const val TAG = "BoinkProbe"

    fun on(ctx: Context) = ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    /** Each applied turn as a log line: the runner times outros with it. */
    fun watch(ctx: Context, host: Host) {
        if (!on(ctx)) return
        host.onTurn = { t, r -> Log.i(TAG, "turn $t $r leaving=${host.mirror.leaving.size}") }
    }

    /** `am start ... --es boink.probe state|npe --ei boink.seq N`: the answer goes to files/probe.json. */
    fun handle(ctx: Context, host: Host, intent: Intent?) {
        val what = intent?.getStringExtra("boink.probe") ?: return
        if (!on(ctx)) return
        val seq = intent.getIntExtra("boink.seq", 0)
        val m = LinkedHashMap<String, Any?>()
        m["seq"] = seq.toLong()
        when (what) {
            "state" -> {
                m["turns"] = host.turns.toLong()
                m["halted"] = host.halted?.message
                m["state"] = host.mirror.state(host.turns - 1)
            }
            "npe" -> m["npe"] = npe(100_000)
            else -> m["error"] = "no probe $what"
        }
        // Write, then rename: the runner never reads half a file.
        val tmp = File(ctx.filesDir, "probe.tmp")
        tmp.writeText(Json.write(m))
        tmp.renameTo(File(ctx.filesDir, "probe.json"))
        Log.i(TAG, "probe $what $seq")
    }

    /** A null receiver of a Java (platform) type: no Kotlin check, so JIT code faults (SIGSEGV) and ART throws. */
    private fun npe(n: Int): String {
        var caught = 0
        for (i in 0 until n) {
            try {
                caught -= System.getProperty("boink.none.$i").length
            } catch (e: NullPointerException) {
                caught += 1
            }
        }
        return "caught $caught of $n"
    }
}
