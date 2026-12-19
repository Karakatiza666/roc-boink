// The playback of the plays of Anim.kt on Compose (docs/MOBILE_ANIMATION_DESIGN.md 4, 6.1): each play is an Animatable
// with Compose's tween or spring. The state is of the session: no composition starts, ends or forgets a play.
package dev.boink.host

import android.animation.ValueAnimator
import android.content.Context
import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.FloatAnimationSpec
import androidx.compose.animation.core.FloatSpringSpec
import androidx.compose.animation.core.tween
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.platform.AndroidUiDispatcher
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch

/** One running play: its progress goes from 0 to 1, and it takes [delta] with it. */
internal class Part(val id: Long, val layers: Layers, val track: Track, val delta: FloatArray) {
    val progress = Animatable(0f)
    var job: Job? = null
}

/** Numbers that play together: the progress of an enter or an exit, or the 8 fields of a pose. No play stops another. */
internal class Track(val target: FloatArray) {
    val parts = ArrayList<Part>(1)

    /** The drawn number [i]: the target less what each running part has still to go. */
    fun value(i: Int): Float {
        var v = target[i]
        for (k in parts.indices) v -= parts[k].delta[i] * (1f - parts[k].progress.value)
        return v
    }
}

/** The layers of one node (section 2). [spec] of a layer: the frames that its progress reads. */
class Layers internal constructor() {
    internal val enter = Track(floatArrayOf(1f))
    internal val exit = Track(floatArrayOf(1f))
    internal val pose = Track(Spec.OWN.copyOf())
    internal var enterSpec: Spec? = null
    internal var exitSpec: Spec? = null

    /** The node had its INTRO: a second one does not go back to the closed state. */
    internal var entered = false

    /** Targets, specs and part lists are plain: a draw reads this state, and each change of them writes it. */
    internal var version by mutableIntStateOf(0)
}

/** A spring with a delay (Compose has none), in play time, so the duration scale holds for both. It rests at [rest] ms, the parser's settle time. */
internal class LateSpring(private val spring: FloatSpringSpec, delay: Double, rest: Float) : FloatAnimationSpec {
    private val late = (delay * 1e6).toLong()
    private val end = late + (rest * 1e6).toLong()
    override fun getDurationNanos(initialValue: Float, targetValue: Float, initialVelocity: Float) = end
    override fun getValueFromNanos(playTimeNanos: Long, initialValue: Float, targetValue: Float, initialVelocity: Float) =
        if (playTimeNanos <= late) initialValue else if (playTimeNanos >= end) targetValue
        else spring.getValueFromNanos(playTimeNanos - late, initialValue, targetValue, initialVelocity)

    override fun getVelocityFromNanos(playTimeNanos: Long, initialValue: Float, targetValue: Float, initialVelocity: Float) =
        if (playTimeNanos <= late || playTimeNanos >= end) 0f
        else spring.getVelocityFromNanos(playTimeNanos - late, initialValue, targetValue, initialVelocity)
}

/** The Player of the app. All calls are on the main thread. */
class ComposePlayer : Player {
    override var onEnd: (Long) -> Unit = {}

    /** The animator duration scale of the system. At 0 only plays with `always` start, and they play at 1. */
    var scale = 1f

    private class Scale(override val scaleFactor: Float) : MotionDurationScale

    private val nodes = HashMap<NodeKey, Layers>()
    private val running = HashMap<Long, Part>()
    private val ui = AndroidUiDispatcher.Main

    // One callback for each frame in which a play waits, none when nothing plays. All parts step in it, and the draw of
    // the same frame hears of it: without the apply here it shows the values one frame late.
    private val frames = BroadcastFrameClock { ask() }
    private val scope = CoroutineScope(ui + frames + SupervisorJob())

    private fun ask() {
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            ui[MonotonicFrameClock]!!.withFrameNanos { t ->
                Probe.frame(t)
                frames.sendFrame(t)
                Snapshot.sendApplyNotifications()
            }
        }
    }

    /** The layers of a node, made at its first play or its first composition; they go with the node. */
    fun layers(node: NodeKey): Layers = nodes.getOrPut(node) { Layers() }

    override fun start(play: Play) {
        val l = layers(play.node)
        val track: Track
        val to: FloatArray
        when (play.layer) {
            Layer.ENTER -> {
                track = l.enter
                if (!l.entered) track.target[0] = 0f
                l.entered = true
                l.enterSpec = play.spec
                to = floatArrayOf(1f)
            }
            Layer.EXIT -> {
                track = l.exit
                l.exitSpec = play.spec
                to = floatArrayOf(if (play.up) 1f else 0f)
            }
            Layer.POSE -> {
                track = l.pose
                to = FloatArray(Spec.FIELDS) { if (play.mask and (1 shl it) != 0) play.to!![it] else track.target[it] }
            }
        }
        val part = Part(play.id, l, track, FloatArray(to.size) { to[it] - track.target[it] })
        to.copyInto(track.target)
        track.parts.add(part)
        running[part.id] = part
        l.version += 1
        // Undispatched: the play asks for the next frame now, and that frame is its time 0.
        part.job = scope.launch(Scale(if (scale == 0f) 1f else scale), CoroutineStart.UNDISPATCHED) {
            part.progress.animateTo(1f, timing(play))
            drop(part)
            onEnd(part.id)
        }
    }

    private fun timing(p: Play): AnimationSpec<Float> {
        val s = p.spec
        if (s.spring) {
            val m = s.timing(0)
            val k = s.timing(1)
            return LateSpring(FloatSpringSpec(s.timing(2) / (2 * sqrt(k * m)), k / m), p.delay, s.duration)
        }
        return tween(s.duration.toInt(), p.delay.toInt()) { x -> bezier(s.timing(0), s.timing(1), s.timing(2), s.timing(3), x) }
    }

    private fun drop(part: Part) {
        running.remove(part.id)
        part.track.parts.remove(part)
        part.layers.version += 1
    }

    /** The track goes to its target [to] now; the plays on it end. */
    private fun snap(l: Layers, track: Track, to: FloatArray) {
        val old = track.parts.toList()
        to.copyInto(track.target)
        for (p in old) {
            p.job?.cancel()
            drop(p)
        }
        l.version += 1
        for (p in old) onEnd(p.id)
    }

    override fun snapEnd(node: NodeKey, layer: Layer, open: Boolean, spec: Spec?) {
        val l = layers(node)
        if (layer == Layer.ENTER) {
            l.entered = true
            l.enterSpec = spec
        } else l.exitSpec = spec
        snap(l, if (layer == Layer.ENTER) l.enter else l.exit, floatArrayOf(if (open) 1f else 0f))
    }

    override fun snapPose(node: NodeKey, values: FloatArray) = layers(node).let { snap(it, it.pose, values) }

    override fun finish(id: Long) {
        val p = running[id] ?: return
        p.job?.cancel()
        drop(p)
    }

    override fun gone(node: NodeKey) {
        nodes.remove(node)
    }

    override fun clear() {
        scope.coroutineContext.cancelChildren()
        running.clear()
        nodes.clear()
    }

    // ------------------------------------------------ the draw

    private val frame = FloatArray(Spec.FIELDS)

    /** The six drawn numbers of [l] in [out]: opacity, dx, dy, sx, sy, rotate. Opacities and scales multiply, offsets and angles add. */
    fun draw(l: Layers, out: FloatArray) {
        l.version
        for (i in 0 until Spec.FIELDS) frame[i] = l.pose.value(i)
        out[0] = frame[0]
        out[1] = frame[1]
        out[2] = frame[2]
        out[3] = frame[5]
        out[4] = frame[6]
        out[5] = frame[7]
        add(l.enter, l.enterSpec, out)
        add(l.exit, l.exitSpec, out)
    }

    private fun add(t: Track, spec: Spec?, out: FloatArray) {
        // Open and at rest, a layer is the own state (6.1): the frames hold only while something plays, or closed.
        if (t.parts.isEmpty() && t.target[0] == 1f) return
        if (spec == null) {
            out[0] = 0f
            return
        }
        spec.sample(t.value(0), frame)
        out[0] *= frame[0]
        out[1] += frame[1]
        out[2] += frame[2]
        out[3] *= frame[5]
        out[4] *= frame[6]
        out[5] += frame[7]
    }

    companion object {
        /** The duration scale of the system now; 0 is reduced motion (also battery saver, where the system turns animators off). */
        fun systemScale(context: Context): Float =
            if (!ValueAnimator.areAnimatorsEnabled()) 0f else Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
    }
}
