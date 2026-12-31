// The probes of the device runner (PLAN.md A9, tests/android/device.py and anim.py); debuggable builds only.
//   am start -n dev.boink.host/.MainActivity --es boink.probe WHAT --ei boink.seq N [--es boink.script S] [--ei boink.ms M]
// The answer goes to files/probe.json with the key "seq": N. WHAT:
//   state   the mirror state
//   npe     implicit null checks of ART
//   play    runs the script S and answers "trace": what was clicked, applied, played and drawn. A script is steps with
//           `;` between: `click TEXT` (the button with that text, through the host, not the screen) and `wait MS`
//           (from the step before). The answer comes after the last wait.
//   idle    counts the frame callbacks of the main thread for M ms (2000), after W ms (--ei boink.wait W, 500): "frames"
//   fingers runs the script S of touches on the window, with `;` between: `down N X Y`, `move N X Y`, `up N` (finger N, in px
//           of the window) and `wait MS`. The answer "done" comes after the last step
//   state also gives "screens" (the handles of the live screens of the stack, O1), "shown" (those that the container
//           composes now, in the order they came) and "back" (boink_engine_nav_back).
//           A script click is on the screen on top of the stack when there is one.
//   a11y    "panes": the pane title of each node that has one (Android 9 and later). And the accessibility node of each progress: "nodes", each [class, name, state text, [min, max, value] in thousandths
//           or null (no range: busy)]
// A trace, in the order of the calls: [ms, "step", S], [ms, "turn", INDEX, LEAVING], [ms, "play", LINE of the play log],
//   [ms, "create"] for a new Activity, [ms, "frame"] for each frame of the player, and
//   [ms, "draw", ID, opacity, dx, dy, sx, sy, rotate] for each change of the numbers of a node. ms and the six numbers
//   are in thousandths; ms is from the first step. ID is the attribute `id`, or the node handle. The ms of a draw is that
//   of the last frame, because the numbers are those of that time (docs/MOBILE_ANIMATION_DESIGN.md 10.1); before the
//   first frame of the player it is an old time.
//   [ms, "paint", [[ID, x, y, dx, dy, w, h], ...]] after each drawing of the window, with the ms of a draw: each node with
//   an `id` that is laid out in a column or a row, its place in it (px), the offset of its moves that the layer drew
//   (px / 1000), and its size (px).
package dev.boink.host

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.unit.round
import java.io.File

object Probe {
    private const val TAG = "BoinkProbe"

    fun on(ctx: Context) = ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    /** Each applied turn as a log line: the runner times outros with it. */
    fun watch(ctx: Context, host: Host) {
        if (!on(ctx)) return
        note(SystemClock.uptimeMillis(), "create")
        (ctx as Activity).window.decorView.viewTreeObserver.addOnDrawListener { main.postAtFrontOfQueue { painted(host) } }
        host.onTurn = { t, r ->
            Log.i(TAG, "turn $t $r leaving=${host.mirror.leaving.size}")
            note(SystemClock.uptimeMillis(), "turn", t.toLong(), host.mirror.leaving.size.toLong())
        }
    }

    // ------------------------------------------------ the trace of a script

    private val main = Handler(Looper.getMainLooper())
    private var trace: ArrayList<Any?>? = null
    private var began = 0L
    private var frameUs = 0L
    private var handled = -1

    private fun noteUs(us: Long, vararg what: Any?) {
        trace?.add(listOf<Any?>(us - began * 1000, *what))
    }

    private fun note(ms: Long, vararg what: Any?) = noteUs(ms * 1000, *what)

    fun playLog(ctx: Context): ((String) -> Unit)? = if (on(ctx)) { line -> note(SystemClock.uptimeMillis(), "play", line) } else null

    /** The player steps its plays to the time of a frame. */
    fun frame(nanos: Long) {
        frameUs = nanos / 1000
        noteUs(frameUs, "frame")
    }

    /** The numbers that the layer of [n] draws: those of the last frame of the player. */
    fun drawn(n: Node, v: FloatArray) {
        if (trace == null) return
        noteUs(frameUs, "draw", n.attr("id") ?: n.id.toString(), *Array(6) { Math.round(v[it] * 1000.0) })
    }

    private val offsets = HashMap<NodeKey, Pair<Float, Float>>()

    /** The offset that the layer of the item [n] got for its moves. */
    fun moved(n: Node, dx: Float, dy: Float) {
        offsets[n.key] = dx to dy
    }

    private fun painted(host: Host) {
        val t = trace ?: return
        val items = ArrayList<Any?>()
        fun walk(n: Node) {
            val here = n.attr("id")?.let { (host.player as ComposePlayer).spot(n.key).here() }
            val at = here?.let { it.parentLayoutCoordinates?.localPositionOf(it, Offset.Zero)?.round() }
            if (at != null) {
                val (dx, dy) = offsets[n.key] ?: (0f to 0f)
                items.add(listOf(n.attr("id"), at.x.toLong(), at.y.toLong(), Math.round(dx * 1000.0), Math.round(dy * 1000.0), here.size.width.toLong(), here.size.height.toLong()))
            }
            n.kids.forEach(::walk)
        }
        walk(host.mirror.root)
        t.add(listOf(frameUs - began * 1000, "paint", items))
    }

    // A list, not a set: a finished Activity can dispose a screen after the next one composed it.
    private val shownScreens = ArrayList<Int>()

    /** The container composes the screen [n] ([on]) or no longer does. */
    fun shown(n: Node, on: Boolean) {
        if (on) shownScreens.add(n.id) else shownScreens.remove(n.id)
    }

    /** The pane titles that a screen reader gets, in the order of the semantics tree. */
    private fun panes(v: View): List<String> {
        if (Build.VERSION.SDK_INT < 28) return emptyList()
        if (v is RootForTest) {
            val out = ArrayList<String>()
            fun walk(n: SemanticsNode) {
                v.accessibilityNodeProvider.createAccessibilityNodeInfo(n.id)?.paneTitle?.let { out.add(it.toString()) }
                n.children.forEach(::walk)
            }
            walk(v.semanticsOwner.rootSemanticsNode)
            return out
        }
        return if (v is ViewGroup) (0 until v.childCount).flatMap { panes(v.getChildAt(it)) } else emptyList()
    }

    private fun button(n: Node, text: String): Node? {
        if (n.tag == "button" && n.kids.joinToString("") { it.name } == text) return n
        for (k in n.kids) button(k, text)?.let { return it }
        return null
    }

    private fun play(host: Host, script: String, done: (Map<String, Any?>) -> Unit) {
        val out = ArrayList<Any?>()
        trace = out
        // After the pause and the resume that the intent of the probe gives the Activity.
        began = SystemClock.uptimeMillis() + 600
        var at = began
        for (step in script.split(";")) {
            val (verb, arg) = step.trim().split(" ", limit = 2)
            if (verb == "wait") {
                at += arg.toLong()
                continue
            }
            main.postAtTime({
                note(SystemClock.uptimeMillis(), "step", step.trim())
                // With a stack, the button of the screen on top: the covered ones take no input (O7).
                val b = button(host.screens.live().lastOrNull() as Node? ?: host.mirror.root, arg)
                if (verb != "click" || b == null) note(SystemClock.uptimeMillis(), "error", "no $step") else host.event(b, "click", ByteArray(0))
            }, at)
        }
        main.postAtTime({
            trace = null
            done(mapOf("trace" to out, "reduced" to host.reducedMotion, "scale" to Math.round((host.player as ComposePlayer).scale * 1000.0)))
        }, at)
    }

    /** Each frame callback of the process is a message to the FrameHandler of the Choreographer: no frame loop can hide. */
    private fun idle(wait: Long, ms: Long, done: (Map<String, Any?>) -> Unit) {
        var frames = 0L
        main.postDelayed({
            Looper.getMainLooper().setMessageLogging { if (it.startsWith(">") && "Choreographer\$FrameHandler" in it) frames += 1 }
            main.postDelayed({
                Looper.getMainLooper().setMessageLogging(null)
                done(mapOf("frames" to frames))
            }, ms)
        }, wait)
    }

    /** What Android gives to a screen reader for each node with a range or the class of a progress, in the order of the semantics tree. */
    private fun progress(v: View): List<Any?> {
        if (v is RootForTest) {
            val out = ArrayList<Any?>()
            fun walk(n: SemanticsNode) {
                val a = v.accessibilityNodeProvider.createAccessibilityNodeInfo(n.id)
                if (a != null && (a.rangeInfo != null || a.className == "android.widget.ProgressBar")) {
                    val r = a.rangeInfo?.let { listOf(it.min, it.max, it.current).map { x -> Math.round(x * 1000.0) } }
                    out.add(listOf(a.className?.toString(), a.contentDescription?.toString(), if (Build.VERSION.SDK_INT >= 30) a.stateDescription?.toString() else null, r))
                }
                n.children.forEach(::walk)
            }
            walk(v.semanticsOwner.rootSemanticsNode)
            return out
        }
        return if (v is ViewGroup) (0 until v.childCount).flatMap { progress(v.getChildAt(it)) } else emptyList()
    }

    /** The probe of [intent], once: a new Activity (rotation) has the old intent again. */
    fun handle(ctx: Context, host: Host, intent: Intent?) {
        val what = intent?.getStringExtra("boink.probe") ?: return
        if (!on(ctx)) return
        val seq = intent.getIntExtra("boink.seq", 0)
        if (seq == handled) return
        handled = seq
        val m = LinkedHashMap<String, Any?>()
        m["seq"] = seq.toLong()
        when (what) {
            "state" -> {
                m["turns"] = host.turns.toLong()
                m["halted"] = host.halted?.message
                m["state"] = host.mirror.state(host.turns - 1)
                m["screens"] = host.screens.live().map { it.id.toLong() }
                m["shown"] = shownScreens.distinct().map { it.toLong() }
                m["back"] = host.back.toLong()
            }
            "npe" -> m["npe"] = npe(100_000)
            "play" -> return play(host, intent.getStringExtra("boink.script") ?: "") { answer(ctx, seq, what, m + it) }
            "a11y" -> {
                val root = (ctx as Activity).window.decorView
                m["nodes"] = progress(root)
                m["panes"] = panes(root)
            }
            "fingers" -> return fingers(ctx as Activity, (intent.getStringExtra("boink.script") ?: "").split(";")) { answer(ctx, seq, what, m + ("done" to it)) }
            "idle" -> return idle(intent.getIntExtra("boink.wait", 500).toLong(), intent.getIntExtra("boink.ms", 2000).toLong()) { answer(ctx, seq, what, m + it) }
            else -> m["error"] = "no probe $what"
        }
        answer(ctx, seq, what, m)
    }

    private fun fingers(a: Activity, steps: List<String>, done: (Boolean) -> Unit) {
        val down = LinkedHashMap<Int, MotionEvent.PointerCoords>()
        var start = 0L
        var taken = true
        fun send(id: Int, action: Int) {
            val now = SystemClock.uptimeMillis()
            if (down.size == 1 && action == MotionEvent.ACTION_POINTER_DOWN) start = now
            val ids = down.keys.map { MotionEvent.PointerProperties().apply { this.id = it; toolType = MotionEvent.TOOL_TYPE_FINGER } }
            val all = if (action == MotionEvent.ACTION_MOVE) action
                else if (down.size == 1) action - MotionEvent.ACTION_POINTER_DOWN
                else action or (down.keys.indexOf(id) shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)
            val e = MotionEvent.obtain(start, now, all, down.size, ids.toTypedArray(), down.values.toTypedArray(), 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0)
            taken = a.dispatchTouchEvent(e) && taken
            e.recycle()
        }
        fun run(i: Int) {
            val w = steps.getOrNull(i)?.trim()?.split(" ") ?: return done(taken)
            if (w[0] == "wait") {
                main.postDelayed({ run(i + 1) }, w[1].toLong())
                return
            }
            val id = w[1].toInt()
            if (w[0] != "up") down[id] = MotionEvent.PointerCoords().apply { x = w[2].toFloat(); y = w[3].toFloat(); pressure = 1f; size = 1f }
            send(id, when (w[0]) { "down" -> MotionEvent.ACTION_POINTER_DOWN; "move" -> MotionEvent.ACTION_MOVE; else -> MotionEvent.ACTION_POINTER_UP })
            if (w[0] == "up") down.remove(id)
            run(i + 1)
        }
        run(0)
    }

    private fun answer(ctx: Context, seq: Int, what: String, m: Map<String, Any?>) {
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
