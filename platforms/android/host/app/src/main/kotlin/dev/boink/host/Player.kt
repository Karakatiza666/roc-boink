// The playback of the plays of Anim.kt on Compose (docs/MOBILE_ANIMATION_DESIGN.md 4, 6.1): each play is an AnimationState
// with Compose's tween or spring. The state is of the session: no composition starts, ends or forgets a play.
package dev.boink.host

import android.animation.ValueAnimator
import android.content.Context
import android.provider.Settings
import androidx.compose.animation.core.AnimationConstants
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.FloatAnimationSpec
import androidx.compose.animation.core.FloatSpringSpec
import androidx.compose.animation.core.animateTo
import androidx.compose.animation.core.tween
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.round
import java.lang.ref.WeakReference
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch

/** One running play: its progress goes from 0 to 1, and it takes the fields of [mask] to [to]. [begin]: the frame of its time 0, if not the next one. */
internal class Part(val id: Long, val layers: Layers, val track: Track, to: FloatArray, mask: Int, private val begin: Long = AnimationConstants.UnspecifiedTime) : Piece(to, mask) {
    private val state = AnimationState(0f, lastFrameTimeNanos = begin)
    override val progress get() = state.value
    var job: Job? = null

    suspend fun run(timing: AnimationSpec<Float>) = state.animateTo(1f, timing, sequentialAnimation = begin != AnimationConstants.UnspecifiedTime)
}

/** An item of a FLIP that waits for its new place. */
internal class Flip(val spec: Spec, val old: IntOffset)

/** A child of a column or a row: where the layout put it. */
class Spot internal constructor() {
    // The screen owns the layout: the session must not keep an old one.
    private var at: WeakReference<LayoutCoordinates>? = null

    /** The place in the parent and the size, px, of a node that left the flow. */
    internal var pin: IntRect? by mutableStateOf(null)

    fun placed(here: LayoutCoordinates) {
        if (at?.get() !== here) at = WeakReference(here)
    }

    internal fun here(): LayoutCoordinates? = at?.get()?.takeIf { it.isAttached }

    /** The place and the size in the last layout, px, with no move offset; null before the first one. */
    internal fun box(): IntRect? = pin ?: here()?.let { IntRect(placeOf(it), it.size) }
}

/** The place that the parent gave to a node of the layout, with no layer of the node in it. */
internal fun placeOf(a: LayoutCoordinates): IntOffset = a.parentCoordinates?.localPositionOf(a, Offset.Zero)?.round() ?: IntOffset.Zero

/** The layers of one node (section 2). [spec] of a layer: the frames that its progress reads. */
class Layers internal constructor() {
    internal val enter = Track(floatArrayOf(1f))
    internal val exit = Track(floatArrayOf(1f))
    internal val pose = Track(Spec.OWN.copyOf())

    /** The offset of the node from its place, px. */
    internal val move = Track(floatArrayOf(0f, 0f))
    internal var enterSpec: Spec? = null
    internal var exitSpec: Spec? = null

    internal var loopSpec: Spec? = null

    /** The place of a `play:` in the frames of [loopSpec]; NaN is the own state. */
    internal var loop by mutableFloatStateOf(Float.NaN)

    /** The node had its INTRO: a second one does not go back to the closed state. */
    internal var entered = false

    /** Set from the FLIP to the layout of its batch. The placement reads it, so a FLIP lays the item out again. */
    internal var flip: Flip? by mutableStateOf(null)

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
    private val spots = HashMap<NodeKey, Spot>()
    private val running = HashMap<Long, Part>()

    // Each part that has not ended, also one that its track does not draw any more: its end is still to come.
    private val live = LinkedHashSet<Part>()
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

    /** The spot of a child of a column or a row, made at its first composition; it goes with the node. */
    fun spot(node: NodeKey): Spot = spots.getOrPut(node) { Spot() }

    /**
     * A running `play:` with its own clock: the delay of a `tween` in Compose's `repeatable` comes back in each pass, and a new
     * duration scale does not reach it. One job steps all of them, so a frame with many loops costs little.
     */
    private inner class Loop(val play: Play, val layers: Layers) {
        private val spring = if (play.spec.spring) springOf(play.spec) else null
        private val end = play.delay + play.spec.length
        private var last = AnimationConstants.UnspecifiedTime
        private var ms = 0.0

        /** The frame at [t]: the first one is the time 0. False after the last pass. */
        fun step(t: Long): Boolean {
            if (last != AnimationConstants.UnspecifiedTime) ms += (t - last) / 1e6 / (if (scale == 0f) 1f else scale)
            last = t
            val x = play.spec.pass(ms, play.delay)
            val at = if (x.isNaN()) x else spring?.getValueFromNanos((x * play.spec.duration * 1e6).toLong(), 0f, 1f, 0f) ?: ease(play.spec, x)
            // NaN is not equal to NaN: a write in the delay would draw each frame.
            if (!at.isNaN() || !layers.loop.isNaN()) layers.loop = at
            return ms < end
        }
    }

    private val loops = LinkedHashMap<Long, Loop>()
    private var looping = false

    private fun loop(play: Play) {
        val l = layers(play.node)
        l.loopSpec = play.spec
        loops[play.id] = Loop(play, l)
        if (looping) return
        looping = true
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            while (loops.isNotEmpty()) withFrameNanos { t ->
                for (x in loops.values.toList()) if (!x.step(t)) {
                    loops.remove(x.play.id)
                    onEnd(x.play.id)
                }
            }
            looping = false
        }
    }

    override fun start(play: Play) {
        if (play.layer == Layer.PLAY) return loop(play)
        val l = layers(play.node)
        val track: Track
        val to: FloatArray
        when (play.layer) {
            Layer.ENTER -> {
                track = l.enter
                if (!l.entered) {
                    track.base[0] = 0f
                    track.target[0] = 0f
                }
                l.entered = true
                l.enterSpec = play.spec
                to = floatArrayOf(1f)
            }
            Layer.EXIT -> {
                track = l.exit
                l.exitSpec = play.spec
                to = floatArrayOf(if (play.up) 1f else 0f)
            }
            else -> {
                track = l.pose
                to = FloatArray(Spec.FIELDS) { if (play.mask and (1 shl it) != 0) play.to!![it] else track.target[it] }
            }
        }
        val part = Part(play.id, l, track, to, if (play.layer == Layer.POSE) play.mask else 1)
        running[part.id] = part
        run(part, timing(play.spec, play.delay)) { onEnd(part.id) }
    }

    private fun run(part: Part, timing: AnimationSpec<Float>, end: () -> Unit) {
        part.track.add(part)
        live.add(part)
        part.layers.version += 1
        // Undispatched: the play asks for the next frame now, and that frame is its time 0.
        part.job = scope.launch(Scale(if (scale == 0f) 1f else scale), CoroutineStart.UNDISPATCHED) {
            part.run(timing)
            drop(part)
            end()
        }
    }

    private fun timing(s: Spec, delay: Double): AnimationSpec<Float> {
        if (s.spring) return LateSpring(springOf(s), delay, s.duration)
        return tween(s.duration.toInt(), delay.toInt()) { x -> ease(s, x) }
    }

    private fun springOf(s: Spec) = FloatSpringSpec(s.timing(2) / (2 * sqrt(s.timing(1) * s.timing(0))), s.timing(1) / s.timing(0))

    private fun ease(s: Spec, x: Float) = bezier(s.timing(0), s.timing(1), s.timing(2), s.timing(3), x)

    private fun drop(part: Part) {
        running.remove(part.id)
        live.remove(part)
        part.track.done(part)
        part.layers.version += 1
    }

    /** The track goes to its target [to] now; the plays on it end. */
    private fun snap(l: Layers, track: Track, to: FloatArray) {
        val old = live.filter { it.track === track }
        track.snap(to)
        for (p in old) {
            p.job?.cancel()
            live.remove(p)
            running.remove(p.id)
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
        loops.remove(id)?.let { it.layers.loop = Float.NaN }
        val p = running[id] ?: return
        p.job?.cancel()
        drop(p)
    }

    override fun gone(node: NodeKey) {
        spots.remove(node)
        val l = nodes.remove(node) ?: return
        for (p in live.filter { it.track === l.move }) {
            p.job?.cancel()
            live.remove(p)
        }
    }

    // ------------------------------------------------ moves

    private val flipping = ArrayList<Layers>()
    private var claim: () -> Boolean = { false }
    private var flipFrame = AnimationConstants.UnspecifiedTime
    private var flipJob: Job? = null

    /** The batch is applied and not laid out: each place here is still the old one. An item that was not laid out has none. */
    override fun flip(items: List<Move>, claim: () -> Boolean) {
        for (m in items) {
            val l = nodes[m.node] ?: continue
            l.flip = Flip(m.spec, spots[m.node]?.box()?.topLeft ?: continue)
            flipping.add(l)
        }
        this.claim = claim
        flipFrame = AnimationConstants.UnspecifiedTime
        flipJob?.cancel()
        flipJob = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            // The frame that lays the batch out: the moves have the same time 0 as the enters of the batch.
            withFrameNanos { flipFrame = it }
            // A place that changes after that layout, for another reason, starts no move.
            withFrameNanos { endFlip() }
        }
    }

    private fun endFlip() {
        for (l in flipping) l.flip = null
        flipping.clear()
    }

    /** The layout placed the item [node] of a FLIP. A new place starts its move now, so the draw of this frame has the old place. */
    fun placed(node: NodeKey, l: Layers) {
        val f = l.flip ?: return
        val at = spots[node]?.box()?.topLeft ?: return
        if (f.old == at) return
        l.flip = Flip(f.spec, at)
        if (!claim()) return
        // The zero of the offsets moves with the place: what is drawn and what the plays go to keep their place on the screen.
        val d = floatArrayOf((f.old.x - at.x).toFloat(), (f.old.y - at.y).toFloat())
        Snapshot.withoutReadObservation {
            l.move.shift(d)
            run(Part(MOVE, l, l.move, floatArrayOf(0f, 0f), 3, flipFrame), timing(f.spec, f.spec.delay.toDouble())) {}
        }
    }

    // Not laid out yet: the box is the one that the last frame showed.
    override fun takeOut(node: NodeKey) {
        val s = spots[node] ?: return
        s.pin = s.box()
    }

    override fun putBack(node: NodeKey) {
        spots[node]?.pin = null
    }

    override fun endMoves() {
        endFlip()
        for (p in live.filter { it.track === it.layers.move }) {
            p.job?.cancel()
            drop(p)
        }
    }

    override fun clear() {
        flipping.clear()
        scope.coroutineContext.cancelChildren()
        running.clear()
        loops.clear()
        looping = false
        live.clear()
        nodes.clear()
        spots.clear()
    }

    // ------------------------------------------------ the draw

    private val frame = FloatArray(Spec.FIELDS)

    /** The offset of a node from its place now, px, on the axis [i]. */
    fun offset(l: Layers, i: Int): Float {
        l.version
        return l.move.value(i)
    }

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
        if (!l.loop.isNaN()) l.loopSpec?.let { mix(it, l.loop, out) }
    }

    private fun add(t: Track, spec: Spec?, out: FloatArray) {
        // Open and at rest, a layer is the own state (6.1): the frames hold only while something plays, or closed.
        if (t.pieces.isEmpty() && t.target[0] == 1f) return
        if (spec == null) {
            out[0] = 0f
            return
        }
        mix(spec, t.value(0), out)
    }

    /** The frame of [spec] at [pos] on top of what the layers below draw. */
    private fun mix(spec: Spec, pos: Float, out: FloatArray) {
        spec.sample(pos, frame)
        out[0] *= frame[0]
        out[1] += frame[1]
        out[2] += frame[2]
        out[3] *= frame[5]
        out[4] *= frame[6]
        out[5] += frame[7]
    }

    companion object {
        /** The id of each move in its part: no exit waits for a move, and no play of the plan has it. */
        private const val MOVE = 0L

        /** The duration scale of the system now; 0 is reduced motion (also battery saver, where the system turns animators off). */
        fun systemScale(context: Context): Float =
            if (!ValueAnimator.areAnimatorsEnabled()) 0f else Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
    }
}
