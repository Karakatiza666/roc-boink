// The Activity and the process session: one Host per process, reattached on rotation (DESIGN-android-host.md 1).
package dev.boink.host

import android.animation.ValueAnimator
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.Display
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsetsController
import android.view.WindowManager
import androidx.activity.BackEventCompat
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import java.io.File
import java.lang.ref.WeakReference

/** Core Clipboard on ClipboardManager. Android 10 and later give a read only to the app in front (else: no text). */
class AndroidClipboard(private val context: Context) : SystemClipboard {
    private val manager = context.getSystemService(ClipboardManager::class.java)

    override fun text(): String? {
        val clip = manager.primaryClip ?: return null
        return if (clip.itemCount == 0) null else clip.getItemAt(0).coerceToText(context)?.toString()
    }

    override fun setText(text: String) = manager.setPrimaryClip(ClipData.newPlainText("text", text))
}

/** The process-wide session: the engine starts once; Activities attach and detach. */
object Session {
    private val main = Handler(Looper.getMainLooper())
    private var host: Host? = null
    private var context: Context? = null

    // The system keeps only a weak reference to it.
    private var scaleListener: Any? = null
    private val pump = Runnable { host?.pump() }

    /** The input devices and the sound of a game; null before the session starts. */
    var devices: Devices? = null
        private set

    /** The windows of the `gpu-surface` elements, which outlive an Activity. */
    val surfaces = Surfaces { name, window, w, h, what -> BoinkEngine.gpuSurface(name.toByteArray(), window, w, h, what) }

    /** The frame loop of `main.game`; null before the session starts. */
    var frames: FrameLoop? = null
        private set

    /** [restore]: the URLs of a stack that the last process saved; the new process pushes them before its first frame. */
    fun get(context: Context, restore: List<String> = emptyList()): Host = host ?: run {
        Dev.load(context)
        // The local storage area: one file in the app's files directory (ad.md 1).
        val store = FileStore(File(context.applicationContext.filesDir, "boink"), log = { level, text -> Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", text) })
        val engine = JniEngine()
        val sockets = systemSockets { main.post(it) }
        val h = Host(engine, clock = System::currentTimeMillis, uptime = SystemClock::uptimeMillis, player = ComposePlayer(), playLog = Probe.playLog(context), isMain = { Looper.myLooper() == Looper.getMainLooper() }, store = store,
            net = HttpNet({ main.post(it) }, JniCookieJar(), { level, text -> Log.println(if (level == 2) Log.ERROR else Log.INFO, "Boink", text) }),
            sockets = sockets, clipboard = AndroidClipboard(context.applicationContext))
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
        h.onSurfaceGone = surfaces::gone
        // `Router.load!`: the system opens a web or mail link; any other text is dropped.
        h.onOpen = { url ->
            if (url.startsWith("https://") || url.startsWith("http://") || url.startsWith("mailto:")) {
                try {
                    context.applicationContext.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                } catch (_: ActivityNotFoundException) {
                    Log.w("Boink", "no app opens $url")
                }
            }
        }
        h.onPhone = ::phone
        h.onWake = { due ->
            main.removeCallbacks(pump)
            if (due != null) main.postAtTime(pump, SystemClock.uptimeMillis() + maxOf(0L, due - System.currentTimeMillis()))
        }
        val density = context.applicationContext.resources.displayMetrics.density
        val display = context.applicationContext.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
        val devices = Devices(context.applicationContext, density)
        this.devices = devices
        h.onGame = devices::effect
        val loop = FrameLoop(engine, ::nextVsync, { !h.terminated && h.halted == null && !h.stopped },
            { (1_000_000_000f / (display?.refreshRate?.takeIf { it > 0f } ?: 60f)).toLong() }, { density }, { run -> h.call("frame", run) }, devices::sendPads)
        frames = loop
        h.afterTurn = loop::poke
        host = h
        this.context = context.applicationContext
        readMotion()
        if (Build.VERSION.SDK_INT >= 33) {
            val listener = ValueAnimator.DurationScaleChangeListener { main.post(::readMotion) }
            ValueAnimator.registerDurationScaleChangeListener(listener)
            scaleListener = listener
        }
        BoinkEngine.text = SystemText
        BoinkEngine.host(context.applicationContext.assets, File(context.applicationContext.filesDir, "saves").path.toByteArray(), sockets != null)
        // A debuggable (check) build runs the convention check; a release build has 0 B of it.
        h.start(options = if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) 1 else 0)
        devices.begin()
        h.restore(restore)
        Dev.start(h)
        h
    }

    private fun nextVsync(run: (Long, Long) -> Unit) {
        val choreographer = Choreographer.getInstance()
        if (Build.VERSION.SDK_INT >= 33) choreographer.postVsyncCallback { run(it.frameTimeNanos, it.preferredFrameTimeline.expectedPresentationTimeNanos) }
        else choreographer.postFrameCallback { run(it, 0) }
    }

    /** The animator duration scale of the system; 0 is reduced motion. Read at the start, when the app comes back, and (API 33) at each change. */
    fun readMotion() {
        val h = host ?: return
        val s = ComposePlayer.systemScale(context!!)
        (h.player as ComposePlayer).scale = s
        h.reducedMotion = s == 0f
    }

    /** The window of the screen that has the tree: what a haptic feedback plays on. */
    var view: WeakReference<View>? = null

    private fun phone(command: PhoneCommand) {
        val app = context ?: return
        // A text too large for a system transaction is a RuntimeException.
        try {
            when (command) {
                is PhoneCommand.Share -> {
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, command.text)
                    app.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                is PhoneCommand.Copy -> app.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("text", command.text))
                is PhoneCommand.Haptic -> view?.get()?.performHapticFeedback(feedback(command.kind))
            }
        } catch (e: RuntimeException) {
            Log.w("Boink", "a phone effect failed: ${e.javaClass.simpleName}")
        }
    }

    // CONFIRM and REJECT are API 30; Android 10 has a tap and a long press.
    private fun feedback(kind: PhoneCommand.Kind): Int = when (kind) {
        PhoneCommand.Kind.TAP -> HapticFeedbackConstants.CONTEXT_CLICK
        PhoneCommand.Kind.SUCCESS -> if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.CONTEXT_CLICK
        PhoneCommand.Kind.WARNING -> HapticFeedbackConstants.LONG_PRESS
        PhoneCommand.Kind.ERROR -> if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS
    }

    fun post(r: Runnable) = main.post(r)
}

private const val NAV_KEY = "boink.nav"

class MainActivity : ComponentActivity() {
    private lateinit var host: Host

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        host = Session.get(this, savedInstanceState?.getStringArrayList(NAV_KEY) ?: emptyList())
        host.attach(this)
        Session.view = WeakReference(window.decorView)
        Session.devices?.attach(this)
        volumeControlStream = AudioManager.STREAM_MUSIC
        // A link that starts the app, before its first frame. A saved state is a restart of a screen that had the link
        // already, and the history of recent apps repeats the old intent.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) open(intent)
        Probe.watch(this, host)
        Probe.handle(this, host, intent)
        // The system Back goes to the router while it has an entry back. At the first entry, and with no router, the
        // callback is off: the system leaves the app and shows the preview that it does. It is turned on and off in the
        // turn that changes the state, so a second quick Back does not find an old state.
        onBackPressedDispatcher.addCallback(this, back)
        back.isEnabled = host.back != 0
        host.onBack = { back.isEnabled = it != 0 }
        // The splash window background (Android 10 and 11) is the launch screen only: the app draws on a plain one.
        window.setBackgroundDrawableResource(R.color.boink_splash_background)
        if (fullScreen) {
            WindowCompat.setDecorFitsSystemWindows(window, false)
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= 30) WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                else WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        setContent {
            CompositionLocalProvider(LocalFullScreen provides fullScreen) { BoinkRoot(host) }
        }
        // API 35 and later draw the app behind the system bars: their icons must be dark on the light surface.
        // A change of the theme makes a new Activity.
        if (Build.VERSION.SDK_INT >= 35) {
            val light = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK != Configuration.UI_MODE_NIGHT_YES
            val bars = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (light) bars else 0, bars)
        }
        if (fullScreen) hideBars()
        // After setContent, which replaces the views of the window.
        Dev.attach(this)
    }

    // The container's handlers (Navigation.kt) come after this one and take the Back first; this one takes it in the frame
    // before the container shows a new screen. The Back belongs to the screen that was on top at its start (O5).
    private val back = object : OnBackPressedCallback(false) {
        override fun handleOnBackStarted(backEvent: BackEventCompat) = host.stackBack.started()

        override fun handleOnBackCancelled() = host.stackBack.cancelled()

        override fun handleOnBackPressed() {
            // The state was old: the router has no entry back now. The system takes this Back.
            if (!host.stackBack.completed()) {
                isEnabled = false
                onBackPressedDispatcher.onBackPressed()
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        // The URLs of the router's stack: a process that was killed starts at the first entry and pushes them again.
        outState.putStringArrayList(NAV_KEY, ArrayList(host.stack))
    }

    /** A link of the app's URL scheme (the intent filter that `apk.sh` adds with `URL_SCHEME=NAME`). */
    private fun open(intent: Intent) {
        if (intent.action != Intent.ACTION_VIEW) return
        val url = intent.dataString ?: return
        val route = DeepLink.route(url)
        if (route == null) Log.w("Boink", "a link was dropped: ${url.take(80).map { if (it.isISOControl()) '?' else it }.joinToString("")}") else host.link(route)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
        Probe.handle(this, host, intent)
    }

    override fun onStart() {
        super.onStart()
        Session.readMotion()
        if (host.stopped) {
            host.resume()
            Session.devices?.shown()
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (host.owns(this)) Session.devices?.focus(hasFocus)
        // The keyboard and a dialog bring the bars back.
        if (hasFocus && fullScreen) hideBars()
    }

    /** `apk.sh` with FULLSCREEN=1. */
    private val fullScreen by lazy { packageManager.getActivityInfo(componentName, PackageManager.GET_META_DATA).metaData?.getBoolean("boink.fullscreen") == true }

    private fun hideBars() = WindowCompat.getInsetsController(window, window.decorView).run {
        systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        hide(WindowInsetsCompat.Type.systemBars())
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean = Session.devices?.key(event) == true || super.dispatchKeyEvent(event)

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean = Session.devices?.motion(event) == true || super.dispatchGenericMotionEvent(event)

    // A paused app runs no frames; a rotation makes a new screen that resumes them.
    override fun onResume() {
        super.onResume()
        if (host.owns(this)) Session.frames?.visible(true)
    }

    override fun onPause() {
        if (host.owns(this)) Session.frames?.visible(false)
        super.onPause()
    }

    override fun onStop() {
        // A rotation is not the background: timers and plays go on. A new screen that took the tree goes on too.
        if (!isChangingConfigurations && host.owns(this)) {
            host.stop()
            Session.devices?.hidden()
        }
        super.onStop()
    }

    override fun onDestroy() {
        if (host.owns(this)) host.onBack = {}
        host.detach(this)
        Session.devices?.detach(this)
        super.onDestroy()
    }
}
