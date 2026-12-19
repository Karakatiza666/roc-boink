// The session: one main-thread FIFO of turns, lifecycle, timers, routing and hoisted UI state (DESIGN-android-host.md 1).
package dev.boink.host

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** The text of a field with its selection, kept by node identity outside composition (risk 5). */
class Edit(text: String) {
    var text: String by mutableStateOf(text)
        internal set
    var selStart: Int by mutableStateOf(text.length)
        internal set
    var selEnd: Int by mutableStateOf(text.length)
        internal set
}

class Host(
    private val engine: Engine,
    /** Epoch ms for timers: the wall clock, or a fake clock. */
    private val clock: () -> Long,
    /** True on the main thread (Android: Looper.myLooper() == Looper.getMainLooper()). */
    private val isMain: () -> Boolean = { true },
    /** The local storage area: loaded before the engine starts, written on each engine write. */
    private val store: Store = MemoryStore(),
    /** The HTTP transport; none in a test session (every request then answers status 0). */
    private val net: Net? = null,
) {
    val mirror = Mirror()

    init {
        net?.answer = { id, status, head, body -> call("http-done") { it.httpDone(id, status, head, body); 1 } }
    }

    private sealed class Turn {
        class Start(val flags: ByteArray, val options: Int) : Turn()
        class Dispatch(val owner: NodeKey, val block: Long, val index: Int, val data: ByteArray) : Turn()
        class Fire(val block: Long, val sub: Int, val data: ByteArray) : Turn()
        class Timer(val id: Int, val token: Long, val now: Long) : Turn()
        class Left(val block: Long, val token: Long) : Turn()
        class Call(val what: String, val run: (Engine) -> Int) : Turn()
    }

    private val queue = ArrayDeque<Turn>()
    private var busy = false
    private var started = false
    private var screen: Any? = null

    /** The turns applied so far; the index of the next batch. */
    var turns = 0
        private set

    /** The failure that halted the session (a malformed batch): no turn runs after it. */
    var halted: Throwable? = null
        private set
    var terminated = false
        private set
    var stopped = false
        private set

    /** Events dropped because their node went away or got a new generation before delivery. */
    var staleDrops = 0
        private set

    /** Animations play no time: every outro ends at once (system setting). */
    var reducedMotion = false

    /** Called after each applied turn with its index and the engine's return value. */
    var onTurn: (turn: Int, result: Int) -> Unit = { _, _ -> }

    /** Called when the next timer due time changes (null: none); the platform wakes pump() then. */
    var onWake: (Long?) -> Unit = {}

    /** Diagnostics: log lines, halts. */
    var onLog: (level: Int, text: String) -> Unit = { _, _ -> }

    private fun checkMain() = check(isMain()) { "boink: an engine entry off the main thread" }

    // ---------------------------------------------------------------- lifecycle

    /** Starts the engine once per process; a second start is an error (rotation reattaches). */
    fun start(flags: ByteArray = ByteArray(0), options: Int = 0) {
        checkMain()
        check(!started) { "boink: start is once per session" }
        started = true
        post(Turn.Start(flags, options))
    }

    /** A screen (Activity) takes the tree; the newest one owns it (A9: Android creates the new Activity before the old one's onDestroy). */
    fun attach(owner: Any) {
        checkMain()
        check(!terminated) { "boink: the session ended; a new session needs a new process" }
        screen = owner
    }

    fun detach(owner: Any) {
        checkMain()
        if (screen === owner) screen = null
    }

    val attached: Boolean get() = screen != null

    /** onStop: sources pause, deadlines stay, outros that nobody sees end now. */
    fun stop() {
        checkMain()
        stopped = true
        finishOutros()
        store.flush()
    }

    /** onStart after onStop: overdue one-shot timers fire once. */
    fun resume() {
        checkMain()
        stopped = false
        pump()
    }

    /** The terminal shutdown (tests, explicit exit): no turn after it, deinit once. */
    fun shutdown() {
        checkMain()
        check(!busy) { "boink: shutdown inside a turn" }
        if (terminated) return
        store.flush()
        terminated = true
        net?.cancelAll()
        queue.clear()
        timerTable.clear()
        plays.clear()
        released.clear()
        edits.clear()
        focus = null
        if (started) {
            engine.clear()
            engine.deinit()
        }
        onWake(null)
    }

    // ---------------------------------------------------------------- turns

    private fun post(t: Turn) {
        if (terminated || halted != null) return
        queue.addLast(t)
        drain()
    }

    // A callback that posts during a turn only enqueues: the engine is never reentered.
    private fun drain() {
        while (!busy && halted == null && !terminated && queue.isNotEmpty()) run(queue.removeFirst())
    }

    private fun run(t: Turn) {
        busy = true
        try {
            val r = when (t) {
                is Turn.Start -> {
                    // Every stored entry goes in before start, in file order.
                    for ((k, v) in store.load()) engine.storagePut(0, k, v)
                    engine.start(t.flags, t.options)
                    1
                }
                is Turn.Dispatch -> {
                    // Revalidate at delivery: a node removed or recycled since the event drops it.
                    if (mirror.live(t.owner) == null) {
                        staleDrops += 1
                        return
                    }
                    engine.dispatch(t.block, t.index, t.data)
                }
                is Turn.Fire -> engine.fire(t.block, t.sub, t.data)
                is Turn.Timer -> {
                    if (timerToken[t.id] != t.token) return
                    timerToken.remove(t.id)
                    // A one-shot that fired is no longer pending.
                    mirror.timers.remove(t.id)
                    engine.timer(t.id, t.now)
                }
                is Turn.Left -> {
                    // A REVIVE after the outro ended takes the token back: no left.
                    if (released[t.block] != t.token) return
                    released.remove(t.block)
                    engine.left(t.block).also { if (it == 1) mirror.leaving.remove(t.block) }
                }
                is Turn.Call -> t.run(engine)
            }
            // Copy the whole batch (also when the entry returned 0) before the engine may reuse its buffers.
            val batch = Batch(engine.ops(), engine.arena())
            engine.clear()
            val applied = mirror.apply(batch, turns)
            turns += 1
            after(applied)
            asks()
            onTurn(turns - 1, r)
        } catch (e: WireError) {
            halted = e
            queue.clear()
            onLog(2, "boink: the session halted: ${e.message}")
        } finally {
            busy = false
        }
    }

    // ---------------------------------------------------------------- events (C5)

    /**
     * A user event on [node]: the nearest node with a handler of [event] (itself first) gets it.
     * Its block and handler are taken now and its generation is checked again at delivery.
     */
    fun event(node: Node, event: String, payload: ByteArray): Boolean {
        checkMain()
        if (terminated || halted != null || mirror.live(node.key) == null || node.leaving) return false
        var n: Node? = node
        while (n != null) {
            val h = mirror.handler(n, event)
            if (h != null) {
                post(Turn.Dispatch(n.key, h.first, h.second, payload))
                return true
            }
            n = n.parent
        }
        return false
    }

    /** A subscription delivery (SUB): fire(block, index, data). */
    fun fire(block: Long, sub: Int, data: ByteArray) {
        checkMain()
        if ((block to sub) in mirror.subs) post(Turn.Fire(block, sub, data))
    }

    /** An engine entry as its own turn (render, effect answers, test probes such as a late left). */
    fun call(what: String, run: (Engine) -> Int) {
        checkMain()
        post(Turn.Call(what, run))
    }

    // ---------------------------------------------------------------- timers

    private class Due(val due: Long, val token: Long)

    private val timerTable = LinkedHashMap<Int, Due>()
    private val timerToken = HashMap<Int, Long>()
    private var tokens = 0L

    /** The earliest timer due time, or null. */
    fun nextDue(): Long? = timerTable.values.minOfOrNull { it.due }

    /** Fires every due timer, earliest first, each as a turn with the clock's time. */
    fun pump() {
        checkMain()
        if (stopped || terminated) return
        while (halted == null) {
            val now = clock()
            val e = timerTable.entries.filter { it.value.due <= now }.minByOrNull { it.value.due } ?: break
            timerTable.remove(e.key)
            timerToken[e.key] = e.value.token
            post(Turn.Timer(e.key, e.value.token, now))
        }
        onWake(nextDue())
    }

    // ---------------------------------------------------------------- outros (LEAVE)

    private class Play(val token: Long, val nodes: List<NodeKey>, val start: Long, val ms: Long)

    private val plays = LinkedHashMap<Long, Play>()
    private val released = LinkedHashMap<Long, Long>()

    /** The frame time of animations (ms, monotonic); Compose reads it to draw outros. */
    var frameNow: Long by mutableLongStateOf(0L)
        private set

    /** A frame: outros that ended release their block (each a turn: left). */
    fun frame(ms: Long) {
        checkMain()
        frameNow = ms
        val done = plays.filter { (_, p) -> ms >= p.start + p.ms }.keys.toList()
        for (b in done) release(b)
    }

    /** 0 to 1: how far the outro of [node] is, or null when it does not leave. */
    fun outro(node: Node): Float? {
        val p = plays[node.block] ?: return null
        if (p.ms <= 0) return 1f
        return ((frameNow - p.start).toFloat() / p.ms).coerceIn(0f, 1f)
    }

    /** True while an outro of [block] is in flight or its left is queued. */
    fun leavingBlock(block: Long) = block in plays || block in released

    private fun release(block: Long) {
        val p = plays.remove(block) ?: return
        released[block] = p.token
        post(Turn.Left(block, p.token))
    }

    private fun finishOutros() {
        for (b in plays.keys.toList()) release(b)
    }

    // ---------------------------------------------------------------- after a batch

    private fun after(a: Applied) {
        for (key in a.removed) {
            edits.remove(key)
            if (focus == key) focus = null
        }
        // A play whose nodes went with a parent still releases its block (the engine answers 0).
        for ((b, p) in plays.toList()) if (p.nodes.any { it in a.removed }) release(b)
        for ((id, ms) in a.timers) {
            timerToken.remove(id)
            if (ms < 0) timerTable.remove(id) else {
                tokens += 1
                timerTable.remove(id)
                timerTable[id] = Due(clock() + ms, tokens)
            }
        }
        for (b in a.revives) {
            plays.remove(b)
            released.remove(b)
        }
        for ((b, nodes) in a.leaves) {
            tokens += 1
            val ms = nodes.flatMap(::subtree).maxOfOrNull { n -> (n.attr("data-boink-out") ?: n.attr("data-boink-t"))?.let(Props::animMs) ?: 0L } ?: 0L
            plays[b] = Play(tokens, nodes.flatMap(::subtree).map { it.key }, frameNow, if (reducedMotion) 0 else ms)
            // Nothing to play, nobody sees it, or reduced motion: left after this batch.
            if (ms <= 0 || stopped || reducedMotion) release(b)
        }
        for ((node, name) in a.props) if (name == "value") echo(node)
        onWake(nextDue())
    }

    private fun subtree(n: Node): List<Node> = listOf(n) + n.kids.flatMap(::subtree)

    // ---------------------------------------------------------------- hoisted field state

    private val edits = HashMap<NodeKey, Edit>()

    /** The logical focus, by identity (a recycled handle does not inherit it). */
    var focus: NodeKey? by mutableStateOf(null)
        private set

    /** The edit state of a text field; it outlives the composable (lazy eviction, rotation). */
    fun edit(node: Node): Edit = edits.getOrPut(node.key) { Edit(node.attr("value") ?: "") }

    /** The engine wrote the field's value: an equal echo keeps the selection, a new value clamps it. */
    private fun echo(node: Node) {
        val e = edits[node.key] ?: return
        val v = node.attr("value") ?: ""
        if (e.text == v) return
        e.text = v
        e.selStart = e.selStart.coerceAtMost(v.length)
        e.selEnd = e.selEnd.coerceAtMost(v.length)
    }

    /** The user changed the text: the edit state takes it at once and the engine gets `input`. */
    fun userEdit(node: Node, text: String, selStart: Int, selEnd: Int): Boolean {
        val e = edit(node)
        e.text = text
        e.selStart = selStart
        e.selEnd = selEnd
        return event(node, "input", text.toByteArray())
    }

    /** The field takes the focus with the caret at the end, unless it has it. */
    fun focusField(node: Node): Edit {
        checkMain()
        val e = edit(node)
        if (focus != node.key) {
            focus = node.key
            e.selStart = e.text.length
            e.selEnd = e.text.length
        }
        return e
    }

    /** Typing at the caret of a focused field (an IME commit). */
    fun type(node: Node, s: String): Boolean {
        val e = focusField(node)
        val at = e.selStart.coerceAtMost(e.text.length)
        return userEdit(node, e.text.substring(0, at) + s + e.text.substring(at), at + s.length, at + s.length)
    }

    /** A hardware editing key; Compose reads its own stale value for these when two arrive in one frame. */
    enum class EditKey { Left, Right, Home, End, Backspace, Delete }

    /** One editing key on the hoisted state, which is current at once; a deletion goes to the engine as `input`. */
    fun key(node: Node, k: EditKey): Boolean {
        val e = focusField(node)
        val t = e.text
        val a = minOf(e.selStart, e.selEnd).coerceIn(0, t.length)
        val b = maxOf(e.selStart, e.selEnd).coerceIn(0, t.length)
        fun before(i: Int) = if (i > 1 && Character.isLowSurrogate(t[i - 1]) && Character.isHighSurrogate(t[i - 2])) i - 2 else maxOf(i - 1, 0)
        fun after(i: Int) = if (i < t.length - 1 && Character.isHighSurrogate(t[i]) && Character.isLowSurrogate(t[i + 1])) i + 2 else minOf(i + 1, t.length)
        val caret = when (k) {
            EditKey.Left -> if (a != b) a else before(a)
            EditKey.Right -> if (a != b) b else after(b)
            EditKey.Home -> 0
            EditKey.End -> t.length
            else -> -1
        }
        if (caret >= 0) {
            selection(node, caret, caret)
            return false
        }
        val from = if (a != b) a else if (k == EditKey.Backspace) before(a) else a
        val to = if (a != b) b else if (k == EditKey.Delete) after(b) else a
        if (from == to) return false
        return userEdit(node, t.substring(0, from) + t.substring(to), from, from)
    }

    /** The user moved the selection (no text change): no engine call. */
    fun selection(node: Node, start: Int, end: Int) {
        val e = edit(node)
        e.selStart = start.coerceIn(0, e.text.length)
        e.selEnd = end.coerceIn(0, e.text.length)
    }

    /** The platform focus moved to or from [node]; the caret stays where the user put it. */
    fun focused(node: Node, has: Boolean) {
        if (has) focus = node.key else if (focus == node.key) focus = null
        pinRow(node, has)
    }

    // ---------------------------------------------------------------- lazy lists (WN8)

    /**
     * The engine mounts the places [start, end) of the lazy list [list] (a window move: no Roc update, no model
     * write); [view] is the place of the first row in view.
     */
    fun lazyRange(list: Node, start: Int, end: Int, view: Int) {
        checkMain()
        val lz = list.lazy ?: return
        if (terminated || halted != null || mirror.live(list.key) == null) return
        call("lazy-range") { it.lazyRange(lz.block, lz.slot, start, end, view); 1 }
    }

    /**
     * The places [first, end) of the lazy list [list] are in view (from the layout). The rows past each edge
     * (`overscan`) must be mounted: when they are not, the engine mounts them. Then the range event gets the rows in view.
     */
    fun lazyView(list: Node, first: Int, end: Int) {
        checkMain()
        val lz = list.lazy ?: return
        val len = lz.len
        val a = first.coerceIn(0, len)
        val b = end.coerceIn(a, len)
        lz.shownFirst = a
        lz.shownEnd = b
        val want0 = maxOf(0, a - lz.overscan)
        val want1 = minOf(len, b + lz.overscan)
        if (want0 < lz.start || want1 > lz.end) lazyRange(list, want0, want1, a)
        lazyReport(list, a, b)
    }

    /** The range event of [list]: the places in view, once for each change (the handler exists only when the template has `onrange`). */
    private fun lazyReport(list: Node, first: Int, end: Int) {
        val lz = list.lazy ?: return
        if (lz.range == Wire.NONE) return
        val pin = if (lz.pin == Wire.NONE) "-" else lz.pin.toString()
        val data = "$first $end ${lz.len} $pin"
        if (data == lz.sent) return
        lz.sent = data
        fire(lz.block, lz.range, data.toByteArray())
    }

    /** A control in a row of a lazy list took or lost the focus: the row is the engine's pin while the control holds the focus. */
    private fun pinRow(node: Node, has: Boolean) {
        var row: Node = node
        var p = node.parent
        while (p != null && p.lazy == null) {
            row = p
            p = p.parent
        }
        val list = p ?: return
        val lz = list.lazy ?: return
        if (terminated || halted != null) return
        if (has) {
            lz.pinnedBy = node.key
            call("lazy-pin") { it.lazyPin(lz.block, lz.slot, node.block); 1 }
            return
        }
        if (lz.pinnedBy != node.key) return
        // A field that scrolled out of the view loses the focus when Compose drops it: its row stays pinned until the focus moves.
        val place = lazyPlan(list).rows.firstOrNull { it.node === row }?.place
        val inView = place == null || lz.shownEnd == 0 || (place >= lz.shownFirst && place < lz.shownEnd)
        if (!inView) return
        lz.pinnedBy = null
        call("lazy-pin") { it.lazyPin(lz.block, lz.slot, Wire.NO_BLOCK); 1 }
    }

    /** The asks of the last turn: `ctx.scroll_to!` (kind 6) is for a lazy list; the others are not for this host. */
    private fun asks() {
        while (true) {
            val a = engine.ask()
            if (a == null || a.isEmpty()) return
            if (a[0].toInt() == 6) scrollAsk(a.copyOfRange(1, a.size).decodeToString())
        }
    }

    private fun scrollAsk(text: String) {
        val nl = text.indexOf('\n')
        if (nl < 0) return
        val first = firstMatch(mirror.root, text.substring(0, nl)) ?: return
        val list = firstLazy(first) ?: return
        val lz = list.lazy ?: return
        if (lz.len == 0) return
        val req = text.substring(nl + 1)
        val sp = req.lastIndexOf(' ')
        if (req.length < 5 || sp < 3) return
        val what = req.substring(2, sp)
        val place = when (req[0]) {
            'i' -> (what.toLongOrNull() ?: return).coerceIn(0L, (lz.len - 1).toLong()).toInt()
            'k' -> engine.lazyFind(lz.block, lz.slot, what.toByteArray())
            else -> return
        }
        if (place == Wire.NONE) return
        lz.ask(LazyScroll(place, req.substring(sp + 1)))
    }

    // The first element of the tree that [selector] matches (`#id`, else a tag name), and the first lazy list at or in it.
    private fun firstMatch(n: Node, selector: String): Node? {
        if (n !== mirror.root && n.kind == Wire.ELEMENT) {
            val hit = if (selector.startsWith("#")) n.attr("id") == selector.substring(1) else n.tag == selector
            if (hit) return n
        }
        for (k in n.kids) firstMatch(k, selector)?.let { return it }
        return null
    }

    private fun firstLazy(n: Node): Node? {
        if (n.lazy != null) return n
        for (k in n.kids) firstLazy(k)?.let { return it }
        return null
    }

    fun select(node: Node, at: Int) {
        val e = focusField(node)
        require(at <= e.text.length) { "caret $at is past the value's ${e.text.length}" }
        e.selStart = at
        e.selEnd = at
    }

    // ---------------------------------------------------------------- native callbacks

    /** An effect that jni.zig queued during the last entry, after it returned (main thread). */
    fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) {
        checkMain()
        when (kind) {
            BoinkEngine.EFFECT_HTTP_START ->
                if (net != null) net.start(id.toInt(), a, b)
                else call("http-done") { it.httpDone(id.toInt(), 0, "boink: no HTTP transport in this session".toByteArray(), ByteArray(0)); 1 }
            BoinkEngine.EFFECT_HTTP_CANCEL -> net?.cancel(id.toInt())
            BoinkEngine.EFFECT_STORAGE_WRITE -> store.write(a, b)
            BoinkEngine.EFFECT_STORAGE_REMOVE -> store.write(a, null)
            BoinkEngine.EFFECT_SAVE -> call("save-done") { it.saveDone(id.toInt(), 6, "boink: no save panel in the V1 host".toByteArray()); 1 }
            BoinkEngine.EFFECT_POINTER -> {}
            else -> onLog(2, "boink: effect kind $kind is not known")
        }
    }

    fun stored(key: String): ByteArray? = store.get(key.toByteArray())
}
