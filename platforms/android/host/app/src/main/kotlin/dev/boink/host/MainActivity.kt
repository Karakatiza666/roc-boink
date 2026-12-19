// The Activity and the process session: one Host per process, reattached on rotation (DESIGN-android-host.md 1).
package dev.boink.host

import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import java.io.File

/** The process-wide session: the engine starts once; Activities attach and detach. */
object Session {
    private val main = Handler(Looper.getMainLooper())
    private var host: Host? = null
    private var context: Context? = null

    // The system keeps only a weak reference to it.
    private var scaleListener: Any? = null
    private val pump = Runnable { host?.pump() }

    fun get(context: Context): Host = host ?: run {
        BoinkEngine.load("boink_app")
        // The local storage area: one file in the app's files directory (ad.md 1).
        val store = FileStore(File(context.applicationContext.filesDir, "boink"), log = { level, text -> Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", text) })
        val h = Host(JniEngine(), clock = System::currentTimeMillis, uptime = SystemClock::uptimeMillis, player = ComposePlayer(), playLog = Probe.playLog(context), isMain = { Looper.myLooper() == Looper.getMainLooper() }, store = store,
            net = HttpNet({ main.post(it) }, JniCookieJar(), { level, text -> Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", text) }))
        // Native callbacks arrive after the entry returned; effects become turns of their own.
        BoinkEngine.callbacks = object : NativeCallbacks {
            override fun log(level: Int, bytes: ByteArray) {
                Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", "$level: ${bytes.decodeToString()}")
            }

            override fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) = h.effect(kind, id, a, b)

            // A worker thread: hop to the main thread, as a turn.
            override fun workWake() {
                main.post { h.call("work-done") { it.workDone(); 1 } }
            }
        }
        h.onLog = { level, text -> Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", text) }
        h.onWake = { due ->
            main.removeCallbacks(pump)
            if (due != null) main.postAtTime(pump, SystemClock.uptimeMillis() + maxOf(0L, due - System.currentTimeMillis()))
        }
        host = h
        this.context = context.applicationContext
        readMotion()
        if (Build.VERSION.SDK_INT >= 33) {
            val listener = ValueAnimator.DurationScaleChangeListener { main.post(::readMotion) }
            ValueAnimator.registerDurationScaleChangeListener(listener)
            scaleListener = listener
        }
        h.start()
        h
    }

    /** The animator duration scale of the system; 0 is reduced motion. Read at the start, when the app comes back, and (API 33) at each change. */
    fun readMotion() {
        val h = host ?: return
        val s = ComposePlayer.systemScale(context!!)
        (h.player as ComposePlayer).scale = s
        h.reducedMotion = s == 0f
    }

    fun post(r: Runnable) = main.post(r)
}

class MainActivity : ComponentActivity() {
    private lateinit var host: Host

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        host = Session.get(this)
        host.attach(this)
        Probe.watch(this, host)
        Probe.handle(this, host, intent)
        setContent {
            BoinkRoot(host)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Probe.handle(this, host, intent)
    }

    override fun onStart() {
        super.onStart()
        Session.readMotion()
        if (host.stopped) host.resume()
    }

    override fun onStop() {
        // A rotation is not the background: timers and plays go on. A new screen that took the tree goes on too.
        if (!isChangingConfigurations && host.owns(this)) host.stop()
        super.onStop()
    }

    override fun onDestroy() {
        host.detach(this)
        super.onDestroy()
    }
}
