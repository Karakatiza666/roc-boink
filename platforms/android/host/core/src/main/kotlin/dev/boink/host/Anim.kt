// The animation plan and registry of the mobile hosts (docs/MOBILE_ANIMATION_DESIGN.md 6, 8): no Compose here.
// A record of the engine becomes plays (6.1); the registry gives each exit its one `left` (6.2); a Player plays.
package dev.boink.host

import kotlin.math.floor
import kotlin.math.min

// ---------------------------------------------------------------- specs

/** One spec as boink_anim_parse gives it (hostlib/anim/boink_anim.h): 10 head floats, then n frames of 9. */
class Spec(val floats: FloatArray) {
    private val flags get() = floats[0].toInt()
    val always get() = flags and 1 != 0
    val global get() = flags and 2 != 0
    val spring get() = flags and 4 != 0
    val pose get() = flags and 8 != 0
    val alternate get() = flags and 16 != 0

    /** Ms of a curve; for a spring its settle time. */
    val duration get() = floats[1]
    val delay get() = floats[2]
    val stagger get() = floats[3]

    /** 0 is forever; 1 when the text has no `repeat`. */
    val repeat get() = floats[4].toInt()

    /** The x1, y1, x2, y2 of the Bezier, or the mass, stiffness, damping and 0 of the spring. */
    fun timing(k: Int) = floats[5 + k]
    val frames get() = floats[9].toInt()

    /** The 8 fields of the frame at [pos] (0 to 1, linear between frames): opacity, dx, dy, mx, my, sx, sy, rotate. */
    fun sample(pos: Float, out: FloatArray) = sample(floats, pos, out)

    /** Ms of all passes of a `play:`, without the delay. */
    val length get() = if (repeat == 0) Double.POSITIVE_INFINITY else duration.toDouble() * repeat

    /**
     * The place in the frames, 0 to 1 before the easing, [ms] after the start of a `play:`. NaN is the own state: in the [delay],
     * which is once before the first pass, and after the last pass. With `alternate` each second pass goes back; it counts as a pass.
     */
    fun pass(ms: Double, delay: Double): Float {
        val t = ms - delay
        if (t < 0 || t >= length) return Float.NaN
        val n = floor(t / duration)
        val x = (t / duration - n).toFloat()
        return if (alternate && n % 2 == 1.0) 1 - x else x
    }

    /** A frame has a shift (`mx`, `my`): the FLIP delta of `animate:flip`. No other layer draws it. */
    val shifted get() = (0 until frames).any { floats[HEAD + FRAME * it + 4] != 0f || floats[HEAD + FRAME * it + 5] != 0f }

    /** The fields of the last frame: the value that a pose gives. */
    fun last(): FloatArray = FloatArray(FIELDS) { floats[HEAD + FRAME * (frames - 1) + 1 + it] }

    companion object {
        const val HEAD = 10
        const val FRAME = 9
        const val FIELDS = 8

        /** The own state: opacity 1, offsets 0, scale 1, rotate 0. */
        val OWN = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 1f, 0f)
    }
}

/**
 * The frame values at [pos] of the float list [floats]: linear between the two frames around [pos]; a [pos] past
 * the ends goes on with the slope of the first or the last pair. It is the twin of `at_pos` in tests/mobile/anim/vectors.py.
 */
fun sample(floats: FloatArray, pos: Float, out: FloatArray) {
    val n = floats[9].toInt()
    var i = 0
    while (i + 2 < n && floats[Spec.HEAD + Spec.FRAME * (i + 1)] <= pos) i += 1
    val a = Spec.HEAD + Spec.FRAME * i
    val b = a + Spec.FRAME
    val ta = floats[a]
    val tb = floats[b]
    val k = if (tb > ta) (pos - ta) / (tb - ta) else 1f
    for (j in 0 until Spec.FIELDS) out[j] = floats[a + 1 + j] + (floats[b + 1 + j] - floats[a + 1 + j]) * k
}

/**
 * The CSS cubic Bezier easing at [x], by bisection. Not Compose's CubicBezierEasing: in 1.9.4 its solver throws ("has no
 * solution at"), or is wrong by more than 1, where x1 - x2 is near -1/3, for example `cubic-bezier(0,0,0.33333334,1)`.
 */
fun bezier(x1: Float, y1: Float, x2: Float, y2: Float, x: Float): Float {
    if (x <= 0f) return 0f
    if (x >= 1f) return 1f
    // Linear: a loop asks for it in each frame.
    if (x1 == y1 && x2 == y2) return x
    fun at(a: Float, b: Float, s: Double) = 3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
    var lo = 0.0
    var hi = 1.0
    repeat(32) {
        val s = (lo + hi) / 2
        if (at(x1, x2, s) < x) lo = s else hi = s
    }
    return at(y1, y2, lo).toFloat()
}

/** The answer of the parser for one text. */
sealed interface Parsed {
    /** The spec has no part for this OS: the author's choice, no play, no log. */
    data object None : Parsed

    class Ok(val spec: Spec) : Parsed

    /** The text does not play; [why] is the fixed text of the reason. */
    class Bad(val code: Int, val why: String) : Parsed
}

fun interface AnimParser {
    fun parse(text: String): Parsed
}

/**
 * boink_anim_parse through JNI, for Android. The parse works in 160 KiB of the stack of the calling thread: the
 * main thread of Android has 8 MiB, a JVM thread at least 512 KiB. Never call it from a thread with less.
 */
object NativeParser : AnimParser {
    override fun parse(text: String): Parsed {
        val r = BoinkEngine.animParse(text.toByteArray(Charsets.UTF_8), OS_ANDROID) ?: return Parsed.None
        if (r.size == 1) {
            val code = r[0].toInt()
            return Parsed.Bad(code, BoinkEngine.animReason(code).decodeToString())
        }
        return Parsed.Ok(Spec(r))
    }

    const val OS_ANDROID = 0
}

/**
 * The specs of a session. A directive text (`in`, `out`, `t`) is parsed once and cached (at most 256 texts, then the
 * cache is emptied); a `pose` text is parsed at each change and not cached (hole 2). A text that does not play gives
 * one log line, for at most 64 different texts (hole 3).
 */
class Specs(private val parser: AnimParser, private val log: (String) -> Unit) {
    private val cache = HashMap<String, Spec?>()
    private val seen = HashSet<String>()

    /** [moves]: the text is for `animate:`, where a shift is the move (row AN8). [loops]: it is for `play:`, which has passes. */
    fun directive(text: String, moves: Boolean = false, loops: Boolean = false): Spec? {
        val spec = if (cache.containsKey(text)) {
            cache[text]
        } else {
            if (cache.size >= CACHE) cache.clear()
            parse(text).also { cache[text] = it }
        }
        return check(text, spec, moves, loops)
    }

    fun pose(text: String): Spec? = check(text, parse(text), moves = false, loops = false)

    /** The spec of a `play:`, or null with one log line when it has no passes. */
    fun play(text: String): Spec? {
        val spec = directive(text, loops = true) ?: return null
        val why = if (spec.duration <= 0f) "a play of 0 ms is not played" else if (spec.spring && (spec.repeat != 1 || spec.alternate)) "a spring with repeat or alternate is not played" else return spec
        note(text, why)
        return null
    }

    /** What the layer of the text does not play gives one log line (also for a cached text): passes are for `play:`, a shift is for `animate:`. */
    private fun check(text: String, spec: Spec?, moves: Boolean, loops: Boolean): Spec? {
        if (!loops && spec != null && (spec.alternate || spec.repeat != 1)) note(text, "repeat and alternate are not played here")
        if (!moves && spec != null && spec.shifted) note(text, "a shift (mx, my) is only for animate:flip and is not played here")
        return spec
    }

    private fun parse(text: String): Spec? = when (val r = parser.parse(text)) {
        Parsed.None -> null
        is Parsed.Bad -> note(text, r.why).let { null }
        is Parsed.Ok -> r.spec
    }

    private fun note(text: String, why: String) {
        if (text in seen || seen.size >= LOGGED) return
        seen.add(text)
        val b = text.toByteArray(Charsets.UTF_8)
        val clip = StringBuilder()
        for (i in 0 until min(b.size, 80)) clip.append(if (b[i] in 0x20..0x7e) b[i].toInt().toChar() else '?')
        log("anim: $why: $clip")
    }

    companion object {
        const val CACHE = 256
        const val LOGGED = 64
    }
}

// ---------------------------------------------------------------- plan

/** What the plan reads of a node of the tree: the mirror node, or a node of a scripted case. */
interface PlanNode {
    val key: NodeKey
    val id: Int

    /** The block of the CLONE that made the node. */
    val block: Long
    val kids: List<PlanNode>

    /** An attribute (`data-boink-in`, `-out`, `-t`), or null. */
    fun attr(attr: String): String?
}

enum class Layer(val word: String) { ENTER("enter"), EXIT("exit"), POSE("pose"), PLAY("play") }

/**
 * One play: a part on the track of a layer of a node (section 4.1). An enter or an exit goes in progress to 1 ([up]) or
 * 0; a pose goes to the values [to] on the fields of [mask]; a `play:` runs the passes of its spec, and its [id] is below 0. [delay] is in ms with the stagger. A play ends when the
 * player calls Player.onEnd with its [id].
 */
class Play(
    val id: Long,
    val node: NodeKey,
    val layer: Layer,
    val up: Boolean,
    val delay: Double,
    val spec: Spec,
    val text: String,
    val mask: Int = 0,
    val to: FloatArray? = null,
)

/** An item of a FLIP: it plays from its old place to its new one with the timing of [spec]. */
class Move(val node: NodeKey, val spec: Spec)

/** The playback of the plays of a [Anim]: ComposePlayer in the app, a fake in tests. All calls are on the main thread. */
interface Player {
    /** Set by [Anim]: the player calls it with the id of a play when the play ended. */
    var onEnd: (Long) -> Unit

    /** Starts [play]. The player may end it at once. */
    fun start(play: Play)

    /** The enter or exit layer of [node] goes to its end state now: [open] is progress 1 of the frames of [spec] (null: `screen`). */
    fun snapEnd(node: NodeKey, layer: Layer, open: Boolean, spec: Spec?)

    /** The pose of [node] goes to [values] now. */
    fun snapPose(node: NodeKey, values: FloatArray)

    /** Ends the running play [id] now at its end state. The player does not call onEnd for it. */
    fun finish(id: Long)

    /**
     * A FLIP: each of [items] whose place in its parent changes in the layout of this batch moves there from its old place.
     * The player calls [claim] for each of them: false, and it goes there at once. A move has no id, and no exit waits for it.
     */
    fun flip(items: List<Move>, claim: () -> Boolean) {}

    /** [node] leaves the flow: it keeps the place and the size that it has, and its parent lays the others out without it. */
    fun takeOut(node: NodeKey) {}

    /** [node] came back (REVIVE) and is in the flow again. */
    fun putBack(node: NodeKey) {}

    /** Each move ends now at the place of its item. */
    fun endMoves() {}

    /** The node went (REMOVE), and its plays ended before: the player drops what it keeps for it. */
    fun gone(node: NodeKey) {}

    /** The session ends: no play runs on. */
    fun clear() {}
}

/** A player with no screen (tests): every play ends at once. */
class InstantPlayer : Player {
    override var onEnd: (Long) -> Unit = {}
    override fun start(play: Play) = onEnd(play.id)
    override fun snapEnd(node: NodeKey, layer: Layer, open: Boolean, spec: Spec?) {}
    override fun snapPose(node: NodeKey, values: FloatArray) {}
    override fun finish(id: Long) {}
}

// ---------------------------------------------------------------- registry

/**
 * The plan (6.1) and the registry (6.2) of one session, by node and block, not by screen. [queue] is called with
 * (block, token) when an exit has nothing left to wait for; the host runs that as a turn of its own, which calls
 * [takeLeft]. [turns] is the number of applied batches (the number of the next one). [playLog] gets the lines of
 * tests/mobile/anim/registry.cases.
 */
class Anim(
    private val player: Player,
    parser: AnimParser,
    /** Monotonic ms: the cut of an exit is in real time, and a change of the wall clock does not move it. */
    private val uptime: () -> Long,
    private val turns: () -> Int,
    private val queue: (block: Long, token: Long) -> Unit,
    log: (String) -> Unit,
    private val playLog: ((String) -> Unit)? = null,
) {
    val specs = Specs(parser, log)

    /** Reduced motion: no play, the end state at once, unless the spec has `always`. */
    var reduced = false
        set(on) {
            if (field == on) return
            field = on
            if (!on) return again()
            for (p in running.values.filter { it.layer == Layer.PLAY && !it.spec.always }) {
                running.remove(p.id)
                player.finish(p.id)
            }
        }

    /** The app is in the background: nothing plays, also not a spec with `always`. */
    var background = false
        private set

    /** [spec] is null for a node whose exit the container ends (`screen`): a revive has nothing to play for it. */
    private class Mark(val id: Int, val key: NodeKey, val text: String, val spec: Spec?)

    /** A `play:` of the node with the handle [id]; [play] is its last start. */
    private class Loop(val id: Int, val delay: Double, val spec: Spec, val text: String) {
        var play = 0L
    }

    private class Exit(val token: Long, val cutAt: Long) {
        val waits = LinkedHashSet<Long>()
        val marks = ArrayList<Mark>()
        var queued = false
    }

    private var turn = 0
    private var budget = 0
    private var inBatch = false
    private var nextId = 1L
    private var tokens = 0L
    private val running = LinkedHashMap<Long, Play>()
    private val exits = LinkedHashMap<Long, Exit>()

    /** The nodes that have a mark of a live exit, with the block of that exit. */
    private val marked = HashMap<NodeKey, Long>()
    private val poses = HashMap<NodeKey, FloatArray>()

    /** Each `play:` without an end whose node is there, running or not. */
    private val loops = LinkedHashMap<NodeKey, Loop>()
    private var loopIds = 0L

    private class Outside(val node: NodeKey, val dueAt: Long)

    /** Wait items that are not plays: "ended from outside" (the container reports them with [screenEnded]). */
    private val outside = LinkedHashMap<Long, Outside>()

    /** A container (a navigation stack) ends the exit of a node with `data-boink-out="screen"`. Until one exists that exit ends at once. */
    var container = false

    /** The longest transition of the container; a screen whose end it does not report [RESERVE_MS] after that is ended. Null: only the cut ends it. */
    var transitionMs: Long? = null

    private val note = log

    init {
        player.onEnd = ::ended
    }

    // ------------------------------------------------ a batch

    /** The records of one applied batch, in order (the batch has the number [turn]). */
    fun apply(a: Applied, turn: Int) {
        begin(turn)
        for (e in a.events) when (e) {
            is Ev.Intro -> intro(e.block, e.range)
            is Ev.Made -> plays(e.nodes)
            is Ev.Leave -> {
                if (e.out) e.range.forEach { player.takeOut(it.key) }
                leave(e.block, e.range)
            }
            is Ev.Revive -> {
                e.range.forEach { player.putBack(it.key) }
                revive(e.block)
            }
            is Ev.Pose -> pose(e.node, e.text)
            is Ev.Flip -> e.anchor.parent?.let { p -> flip(p.kids.takeWhile { it !== e.anchor }) }
            is Ev.Gone -> gone(e.key)
        }
        end()
    }

    /** A batch starts: the count of plays is 0. */
    fun begin(turn: Int) {
        this.turn = turn
        budget = 0
        inBatch = true
    }

    /** The batch is applied: an exit with nothing to wait for queues its turn now. */
    fun end() {
        inBatch = false
        for (b in exits.keys.toList()) check(b)
    }

    private fun check(block: Long) {
        val ex = exits[block] ?: return
        if (inBatch || ex.queued || ex.waits.isNotEmpty()) return
        ex.queued = true
        queue(block, ex.token)
    }

    // ------------------------------------------------ records

    private fun still(spec: Spec) = background || (reduced && !spec.always)

    private fun blocked(spec: Spec) = still(spec) || budget >= LIMIT

    private fun walk(range: List<PlanNode>, f: (PlanNode) -> Unit) {
        for (n in range) {
            f(n)
            walk(n.kids, f)
        }
    }

    /** The mark of [n] for [block]: its spec text and spec, when the node plays here (own mark, or `global`). */
    private fun mark(n: PlanNode, block: Long, a: String, b: String): Pair<String, Spec>? {
        val text = n.attr(a) ?: n.attr(b) ?: return null
        val spec = specs.directive(text) ?: return null
        return if (n.block == block || spec.global) text to spec else null
    }

    /** INTRO: the enter progress of each marked node of the block's own clone, and each global one in the range, plays to 1. */
    fun intro(block: Long, range: List<PlanNode>) {
        val steps = HashMap<String, Int>()
        walk(range) { n ->
            val (text, spec) = mark(n, block, IN, T) ?: return@walk
            val step = steps.merge(text, 1, Int::plus)!! - 1
            if (blocked(spec)) snapEnd(n, Layer.ENTER, true, spec) else start(n.id, n.key, Layer.ENTER, true, delay(spec, step), spec, text, null)
        }
    }

    /** LEAVE: the exit progress plays to 0; the block waits for each play of it, and for the exits that run in its range. */
    fun leave(block: Long, range: List<PlanNode>) {
        if (block in exits) return
        val ex = Exit(++tokens, uptime() + CUT_MS)
        exits[block] = ex
        val inRange = HashSet<NodeKey>()
        walk(range) { inRange.add(it.key) }
        for (p in running.values) if (p.layer == Layer.EXIT && !p.up && p.node in inRange) ex.waits.add(p.id)
        val steps = HashMap<String, Int>()
        walk(range) { n ->
            // A node that leaves already with an inner block goes on to leave with that block.
            if (n.key in marked) return@walk
            if (n.attr(OUT) == SCREEN) {
                // The word `screen` is reserved: no parser, no reason line.
                if (n.block != block) return@walk
                ex.marks.add(Mark(n.id, n.key, SCREEN, null))
                marked[n.key] = block
                if (container && !background) wait(n, ex.waits) else snapEnd(n, Layer.EXIT, false, null)
                return@walk
            }
            val (text, spec) = mark(n, block, OUT, T) ?: return@walk
            val step = steps.merge(text, 1, Int::plus)!! - 1
            ex.marks.add(Mark(n.id, n.key, text, spec))
            marked[n.key] = block
            if (blocked(spec)) snapEnd(n, Layer.EXIT, false, spec) else start(n.id, n.key, Layer.EXIT, false, delay(spec, step), spec, text, ex.waits)
        }
        check(block)
    }

    /** REVIVE: the exit progress of the nodes that this block's LEAVE marked plays back to 1, with no delay and no stagger. */
    fun revive(block: Long) {
        val ex = exits.remove(block) ?: return
        for (id in ex.waits) outside.remove(id)
        for (m in ex.marks) {
            if (marked[m.key] == block) marked.remove(m.key)
            val spec = m.spec ?: continue
            if (blocked(spec)) {
                player.snapEnd(m.key, Layer.EXIT, true, spec)
                playLog?.invoke("{\"turn\":$turn,\"node\":${m.id.toUInt()},\"layer\":\"exit\",\"snap\":\"open\"}")
            } else start(m.id, m.key, Layer.EXIT, true, 0.0, spec, m.text, null)
        }
    }

    /** CLONE made the nodes [made]: each `play:` starts, also at the first mount of the app. The stagger counts in one CLONE. */
    fun plays(made: List<PlanNode>) {
        val steps = HashMap<String, Int>()
        for (n in made) {
            val text = n.attr(PLAY) ?: continue
            val spec = specs.play(text) ?: continue
            val step = steps.merge(text, 1, Int::plus)!! - 1
            if (budget >= LIMIT) continue
            budget += 1
            val l = Loop(n.id, delay(spec, step), spec, text)
            if (spec.repeat == 0) loops[n.key] = l
            if (!still(spec)) loop(n.key, l)
        }
    }

    private fun loop(key: NodeKey, l: Loop) {
        // Own ids: the ids of the other plays are the same with and without a `play:`.
        l.play = --loopIds
        val p = Play(l.play, key, Layer.PLAY, true, l.delay, l.spec, l.text)
        running[p.id] = p
        playLog?.invoke("{\"turn\":${if (inBatch) turn else turns()},\"node\":${l.id.toUInt()},\"layer\":\"play\",\"delay\":${floor(l.delay + 0.5).toLong()},\"spec\":${json(l.text)}}")
        player.start(p)
    }

    /** The app is in front again, or reduced motion is off: each `play:` without an end starts at its first pass. One with an end does not come back. */
    private fun again() {
        for ((key, l) in loops) if (l.play !in running && !still(l.spec)) loop(key, l)
    }

    /** A new value of the attribute `pose` of [n]: [text] is the wire text, empty for none. */
    fun pose(n: PlanNode, text: String) {
        val old = poses[n.key]
        if (text.isEmpty()) {
            // Taken away: the node jumps to the own state.
            poses[n.key] = Spec.OWN.copyOf()
            if (old != null && !old.contentEquals(Spec.OWN)) snapPose(n, Spec.OWN)
            return
        }
        val spec = specs.pose(text) ?: return
        val to = spec.last()
        poses[n.key] = to
        if (old == null) return snapPose(n, to)
        var mask = 0
        for (i in 0 until Spec.FIELDS) if (old[i] != to[i]) mask = mask or (1 shl i)
        if (mask == 0) return
        if (blocked(spec)) snapPose(n, to) else start(n.id, n.key, Layer.POSE, true, delay(spec, 0), spec, text, null, mask, to)
    }

    /** FLIP: [items] are the siblings before the anchor. Those with the mark `animate` move, with no stagger. */
    fun flip(items: List<PlanNode>) {
        if (background) return
        val moves = items.mapNotNull { n -> n.attr(ANIMATE)?.let { specs.directive(it, moves = true) }?.takeUnless { reduced && !it.always }?.let { Move(n.key, it) } }
        if (moves.isNotEmpty()) player.flip(moves, ::claimMove)
    }

    /** An item of a FLIP has a new place: it takes one of the plays of the batch, or false when there is none left. */
    fun claimMove(): Boolean {
        if (budget >= LIMIT) return false
        budget += 1
        return true
    }

    /** A node went (REMOVE): its plays end now and leave each wait list; its marks and its pose go. */
    fun gone(key: NodeKey) {
        for (p in running.values.filter { it.node == key }) {
            running.remove(p.id)
            player.finish(p.id)
            dropWait(p.id)
        }
        screenEnded(key)
        player.gone(key)
        poses.remove(key)
        loops.remove(key)
        marked.remove(key)
        for (ex in exits.values) ex.marks.removeAll { it.key == key }
    }

    // ------------------------------------------------ plays

    private fun delay(spec: Spec, step: Int) = spec.delay.toDouble() + spec.stagger.toDouble() * min(step, STEPS)

    private fun start(id: Int, key: NodeKey, layer: Layer, up: Boolean, delay: Double, spec: Spec, text: String, waits: MutableSet<Long>?, mask: Int = 0, to: FloatArray? = null) {
        val p = Play(nextId++, key, layer, up, delay, spec, text, mask, to)
        budget += 1
        running[p.id] = p
        // In the wait list before the player starts: a player may end the play at once.
        waits?.add(p.id)
        playLog?.let { out ->
            val dir = if (layer == Layer.POSE) "to" else if (up) "up" else "down"
            val m = if (layer == Layer.POSE) ",\"mask\":$mask" else ""
            out("{\"turn\":$turn,\"id\":${p.id},\"node\":${id.toUInt()},\"layer\":\"${layer.word}\",\"dir\":\"$dir\",\"delay\":${floor(delay + 0.5).toLong()}$m,\"spec\":${json(text)}}")
        }
        player.start(p)
    }

    /** The exit of [n] waits for an item that is not a play. */
    private fun wait(n: PlanNode, waits: MutableSet<Long>) {
        val id = nextId++
        outside[id] = Outside(n.key, transitionMs?.let { uptime() + it + RESERVE_MS } ?: Long.MAX_VALUE)
        waits.add(id)
        playLog?.invoke("{\"turn\":$turn,\"id\":$id,\"node\":${n.id.toUInt()},\"layer\":\"exit\",\"wait\":\"outside\"}")
    }

    private fun snapEnd(n: PlanNode, layer: Layer, open: Boolean, spec: Spec?) {
        player.snapEnd(n.key, layer, open, spec)
        playLog?.invoke("{\"turn\":$turn,\"node\":${n.id.toUInt()},\"layer\":\"${layer.word}\",\"snap\":\"${if (open) "open" else "closed"}\"}")
    }

    private fun snapPose(n: PlanNode, values: FloatArray) {
        player.snapPose(n.key, values)
        playLog?.invoke("{\"turn\":$turn,\"node\":${n.id.toUInt()},\"layer\":\"pose\",\"snap\":\"pose\"}")
    }

    /** The player reports that the play [id] ended; an id that is not known (ended before, or removed) does nothing. */
    fun ended(id: Long) {
        running.remove(id)
        outside.remove(id)
        dropWait(id)
    }

    /** The transition of the screen [key] ended (the container, or the screen is gone): no exit waits for it now. */
    fun screenEnded(key: NodeKey) {
        for (id in outside.filterValues { it.node == key }.keys.toList()) ended(id)
    }

    /** No container reports these ends now: each screen exit stops waiting. */
    fun endScreens() {
        for (id in outside.keys.toList()) ended(id)
    }

    private fun dropWait(id: Long) {
        for ((b, ex) in exits.entries.toList()) if (ex.waits.remove(id)) check(b)
    }

    // ------------------------------------------------ the end of an exit (6.2)

    /**
     * The turn (block, token) that [queue] gave runs: true when the host must call `left` for [block] now. The token must
     * be the one of the exit that is still there: a REVIVE took it away, or a new LEAVE gave a new one.
     */
    fun takeLeft(block: Long, token: Long): Boolean {
        val ex = exits[block] ?: return false
        if (ex.token != token || !ex.queued) return false
        exits.remove(block)
        for (m in ex.marks) if (marked[m.key] == block) marked.remove(m.key)
        playLog?.invoke("{\"turn\":${turns()},\"left\":$block}")
        return true
    }

    /** The app goes to the background (each play goes to its end, each exit queues its turn) or comes back (each `play:` without an end starts). */
    fun setBackground(on: Boolean) {
        background = on
        if (!on) return again()
        player.endMoves()
        for (id in running.keys.toList()) {
            player.finish(id)
            ended(id)
        }
        endScreens()
    }

    /** The time of the next cut of an exit or of a screen with no reported end (on the monotonic clock), or null. */
    fun nextDue(): Long? = (exits.values.filter { !it.queued }.map { it.cutAt } + outside.values.map { it.dueAt }.filter { it != Long.MAX_VALUE }).minOrNull()

    /** An exit that did not end 10 s after its LEAVE is cut: its plays end, and it queues its turn. */
    fun tick(now: Long) {
        for ((id, o) in outside.entries.map { it.key to it.value }) {
            if (now < o.dueAt) continue
            note("nav: the end of a screen transition was not reported")
            ended(id)
        }
        for ((b, ex) in exits.entries.toList()) {
            if (ex.queued || now < ex.cutAt) continue
            playLog?.invoke("{\"turn\":${turns()},\"cut\":$b}")
            for (id in ex.waits.toList()) {
                if (running.remove(id) != null) player.finish(id)
                outside.remove(id)
                dropWait(id)
            }
            check(b)
        }
    }

    /** The session ends. */
    fun clear() {
        player.clear()
        running.clear()
        exits.clear()
        marked.clear()
        poses.clear()
        loops.clear()
        outside.clear()
    }

    companion object {
        const val IN = "data-boink-in"
        const val OUT = "data-boink-out"
        const val T = "data-boink-t"
        const val ANIMATE = "data-boink-animate"
        const val PLAY = "data-boink-play"

        /** The whole text of `data-boink-out` that the container of a navigation stack ends. */
        const val SCREEN = "screen"

        /** The plays that one batch starts (6.1); a play over it goes to its end state at once. */
        const val LIMIT = 256

        /** The steps of a stagger (6.1). */
        const val STEPS = 20

        /** An exit is cut this long after its LEAVE (6.1). */
        const val CUT_MS = 10_000L

        /** A screen with no reported end is ended this long after the transition of the container (docs/MOBILE_NAVIGATION_DESIGN.md 6.4). */
        const val RESERVE_MS = 1_000L

        /** A string as the play log has it: UTF-16, `\"`, `\\`, `\u` and 4 hex digits outside 0x20 to 0x7e. */
        fun json(s: String): String {
            val out = StringBuilder("\"")
            for (c in s) when {
                c == '"' -> out.append("\\\"")
                c == '\\' -> out.append("\\\\")
                c.code in 0x20..0x7e -> out.append(c)
                else -> out.append("\\u").append("%04x".format(c.code))
            }
            return out.append('"').toString()
        }
    }
}
