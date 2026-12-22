// Dev mode of the debug host (`boink dev`, docs/MOBILE_DEV_DESIGN.md 2.3): boink writes files/boink-dev/ through
// `run-as`; the app loads the library there, polls the engine each 50 ms and shows the build error in a banner.
package dev.boink.host

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.system.Os
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.lang.ref.WeakReference

object Dev {
    private const val INTERVAL_MS = 50L
    private val main = Handler(Looper.getMainLooper())
    private var activity = WeakReference<Activity>(null)
    private var banner: View? = null
    private var error = ""
    private var pushed = false

    /** The library that boink pushed, with its environment, else the APK's. */
    fun load(context: Context) {
        val dir = File(context.filesDir, "boink-dev")
        val lib = File(dir, "libboink_app.so")
        // An APK that was installed after the push (another app, the same application id) has its own library.
        val installed = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
        if (!lib.exists() || lib.lastModified() < installed) return BoinkEngine.load("boink_app")
        // boink removes the quit file before each start. One that is left (boink ended, then a start from the launcher) would end the app at once.
        File(dir, "dev-state.quit").delete()
        Os.setenv("BOINK_DEV_STATE", File(dir, "dev-state").path, true)
        (context as? Activity)?.intent?.getStringExtra("boink.dev.build")?.let { Os.setenv("BOINK_DEV_BUILD", it, true) }
        Log.i("Boink", "dev: loading ${lib.path}")
        BoinkEngine.load(lib.path)
        pushed = true
    }

    /** After the engine started: the poll runs while the process lives, when dev mode is on. */
    fun start(host: Host) {
        if (!pushed || BoinkEngine.devOn() != 1) return
        val engine = object : DevEngine {
            override fun devPoll() = BoinkEngine.devPoll()
            override fun devSave(where: ByteArray) = BoinkEngine.devSave(where)
            override fun devError() = BoinkEngine.devError()
        }
        val poll = DevPoll(host, engine, ::show) {
            activity.get()?.finishAndRemoveTask()
            android.os.Process.killProcess(android.os.Process.myPid())
        }
        val tick = object : Runnable {
            override fun run() {
                if (poll.tick()) main.postDelayed(this, INTERVAL_MS)
            }
        }
        main.postDelayed(tick, INTERVAL_MS)
    }

    /** A new screen (also after a rotation): it shows the error of the last poll. */
    fun attach(activity: Activity) {
        this.activity = WeakReference(activity)
        banner = null
        show(error)
    }

    private fun show(text: String) {
        error = text
        (banner?.parent as? ViewGroup)?.removeView(banner)
        banner = null
        val a = activity.get() ?: return
        if (text.isEmpty()) return
        val pad = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 12f, a.resources.displayMetrics).toInt()
        val report = TextView(a).apply {
            this.text = text
            typeface = Typeface.MONOSPACE
            textSize = 12f
            setTextColor(Color.WHITE)
            setTextIsSelectable(true)
            setPadding(pad, pad, pad, pad)
        }
        val scroll = object : ScrollView(a) {
            // At most half of the window, at the bottom: an app lays out from the top and stays usable.
            override fun onMeasure(widthSpec: Int, heightSpec: Int) =
                super.onMeasure(widthSpec, MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(heightSpec) / 2, MeasureSpec.AT_MOST))
        }
        scroll.addView(report)
        scroll.setBackgroundColor(Color.rgb(0x7f, 0x1d, 0x1d))
        // Above the navigation bar: the window is edge to edge.
        scroll.setOnApplyWindowInsetsListener { v, insets ->
            @Suppress("DEPRECATION")
            v.setPadding(0, 0, 0, insets.systemWindowInsetBottom)
            insets
        }
        a.addContentView(scroll, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))
        scroll.requestApplyInsets()
        banner = scroll
    }
}
