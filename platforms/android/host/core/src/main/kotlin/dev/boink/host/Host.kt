// The session: one main-thread FIFO of turns, lifecycle, timers, routing and hoisted UI state (DESIGN-android-host.md 1).
package dev.boink.host

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** The text of a field with its selection, kept by node identity outside composition (risk 5). */
/** The first character of a marker line of a saved stack with tabs (Host.stack). */
private const val TAB_MARK = '\t'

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
    private val sockets: Sockets? = null,
    /** The system clipboard of core Clipboard (kinds 40 and 41); none: each call answers status 3. */
    private val clipboard: SystemClipboard? = null,
    /** The player of the animation plans: ComposePlayer in the app. It keeps the play state of the session, not a composition. */
    val player: Player = InstantPlayer(),
    /** The parser of the animation spec texts (boink_anim_parse through JNI, or a test double). */
    parser: AnimParser = NativeParser,
    /** The play log (tests/mobile/anim/registry.cases): one line for each play, snap, cut and left; null: none. */
    playLog: ((String) -> Unit)? = null,
    /** Monotonic ms for the cut of an exit (Android: SystemClock.uptimeMillis); tests with one clock give none. */
    private val uptime: () -> Long = clock,
) {
    val mirror = Mirror()

    /** The plays of the session: plan, registry and the end of each exit (docs/MOBILE_ANIMATION_DESIGN.md 6). */
    val anim = Anim(player, parser, uptime, { turns }, { block, token -> post(Turn.Left(block, token)) }, { onLog(1, it) }, playLog)

    /** The host rules of the native stack (Nav.kt); the container attaches to it and reports the end of each pop. */
    val screens = Screens(mirror.root, anim)

    init {
        sockets?.event = { id, what, num, bytes -> call("socket") { it.socket(id, what, num, bytes); 1 } }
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

    /** A turn runs now (a callback of the engine sees true). */
    val inTurn: Boolean get() = busy

    /** Writes the store's pending changes to the disk. */
    fun flush() = store.flush()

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

    /** Reduced motion (the system setting): no play, the end state at once, unless a spec has `always`. */
    var reducedMotion: Boolean
        get() = anim.reduced
        set(v) { anim.reduced = v }

    /** Called after each applied turn with its index and the engine's return value. */
    var onTurn: (turn: Int, result: Int) -> Unit = { _, _ -> }

    /** Called after each applied turn: the frame loop asks again (a write can wake an `Idle` loop). */
    var afterTurn: () -> Unit = {}

    /** Called when the next timer due time changes (null: none); the platform wakes pump() then. */
    var onWake: (Long?) -> Unit = {}

    /** What a system Back does now, read after each turn (boink_engine_nav_back): 0 the app leaves, 1 one entry back is free, 2 a leave guard holds it. */
    var back: Int by mutableStateOf(0)
        private set

    /** Called when [back] changes: the Activity turns its Back callback on or off at once, not at the next frame. */
    var onBack: (Int) -> Unit = {}

    /** The URLs of the router's entries, kept from the navigation asks (the first entry is not announced: its URL is ""); a new process pushes them again (docs/MOBILE_NAVIGATION_DESIGN.md 6.4). */
    val stack: List<String> get() = if (activeTab < 0) entries else tabbed()

    private val entries = ArrayList<String>()

    /** NV11: the active tab (-1: no tabs) and the entries of the other tabs that were selected once, by tab. */
    private var activeTab = -1
    private val parked = HashMap<Int, ArrayList<String>>()

    // With tabs the saved stack is `\ttabs ACTIVE`, then for each tab that has entries `\ttab K` and its URLs (a URL has no tab character).
    private fun tabbed(): List<String> {
        val all = HashMap<Int, List<String>>(parked)
        all[activeTab] = entries
        return listOf("${TAB_MARK}tabs $activeTab") + all.keys.sorted().flatMap { k -> listOf("${TAB_MARK}tab $k") + all.getValue(k) }
    }

    /** Called with a URL that the app asked the system to open (`Router.load!`). */
    var onOpen: (String) -> Unit = {}

    /** Called with a phone effect of `Mobile` (share, copy, haptic). */
    var onPhone: (PhoneCommand) -> Unit = {}

    /** Called with an effect of a game: AUDIO_OPEN, RUMBLE and FOCUS of [BoinkEngine]. */
    var onGame: (kind: Int, id: Long, bytes: ByteArray) -> Unit = { _, _, _ -> }

    // What each `app-state` subscription was told last: true is `background`.
    private val appStateTold = HashMap<Pair<Long, Int>, Boolean>()

    private var checking = false

    /** Called with the name of a `gpu-surface` that the page removed. */
    var onSurfaceGone: (String) -> Unit = {}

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
        // The places of the old screen are not those of this one.
        player.endMoves()
    }

    fun detach(owner: Any) {
        checkMain()
        if (screen === owner) screen = null
    }

    val attached: Boolean get() = screen != null

    /** True when [owner] is the screen that has the tree. */
    fun owns(owner: Any) = screen === owner

    /** onStop: sources pause, deadlines stay, plays that nobody sees end now. */
    fun stop() {
        checkMain()
        stopped = true
        anim.setBackground(true)
        // The handler runs before the flush: what it stores is on disk when the process can end.
        reportAppState()
        drain()
        store.flush()
    }

    /** onStart after onStop: overdue one-shot timers fire once. */
    fun resume() {
        checkMain()
        stopped = false
        anim.setBackground(false)
        reportAppState()
        drain()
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
        sockets?.dropAll()
        queue.clear()
        timerTable.clear()
        anim.clear()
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
                    checking = t.options and 1 != 0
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
                    // A REVIVE after the exit ended takes the token back, and a second LEAVE gives a new one: no left.
                    if (!anim.takeLeft(t.block, t.token)) return
                    engine.left(t.block).also { if (it == 1) mirror.leaving.remove(t.block) }
                }
                is Turn.Call -> t.run(engine)
            }
            // Copy the whole batch (also when the entry returned 0) before the engine may reuse its buffers.
            val batch = Batch(engine.ops(), engine.arena())
            // The check start (BOINK_START_CHECK): its report lines go to the log, as the macOS host does.
            if (checking) {
                val report = engine.checkReport().decodeToString().trimEnd('\n')
                if (report.isNotEmpty()) onLog(1, "check: $report")
            }
            engine.clear()
            val applied = mirror.apply(batch, turns)
            turns += 1
            after(applied)
            asks()
            reportAppState()
            // D2, in a check build: each screen of a routed app is an entry of its history.
            if (checking && mirror.subs.values.any { it.second == "boink.nav" }) screens.disagreement(maxOf(entries.size, 1))?.let { onLog(1, "check: $it") }
            onTurn(turns - 1, r)
            afterTurn()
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
     * Its block and handler are taken now and its generation is checked again at delivery. A node in a leaving
     * subtree sends nothing (docs/MOBILE_ANIMATION_DESIGN.md 6.4).
     */
    fun event(node: Node, event: String, payload: ByteArray): Boolean {
        checkMain()
        if (terminated || halted != null || mirror.live(node.key) == null || node.inert || screens.dropped(node)) return false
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

    /** The earliest due time on the wall clock (a timer, or the cut of an exit, which has its own clock), or null. */
    fun nextDue(): Long? = listOfNotNull(timerTable.values.minOfOrNull { it.due }, anim.nextDue()?.let { clock() + it - uptime() }).minOrNull()

    /** Fires every due timer, earliest first, each as a turn with the clock's time. */
    fun pump() {
        checkMain()
        if (stopped || terminated) return
        while (halted == null) {
            val now = clock()
            anim.tick(uptime())
            val e = timerTable.entries.filter { it.value.due <= now }.minByOrNull { it.value.due } ?: break
            timerTable.remove(e.key)
            timerToken[e.key] = e.value.token
            post(Turn.Timer(e.key, e.value.token, now))
        }
        onWake(nextDue())
    }

    // ---------------------------------------------------------------- after a batch

    private fun after(a: Applied) {
        for (key in a.removed) {
            edits.remove(key)
            if (focus == key) focus = null
        }
        a.surfaces.forEach(onSurfaceGone)
        for ((id, ms) in a.timers) {
            timerToken.remove(id)
            if (ms < 0) timerTable.remove(id) else {
                tokens += 1
                timerTable.remove(id)
                timerTable[id] = Due(clock() + ms, tokens)
            }
        }
        anim.apply(a, turns - 1)
        for ((node, name) in a.props) if (name == "value") echo(node)
        onWake(nextDue())
    }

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
        // A leaving or covered field takes no text, also not a late commit of the keyboard; nor a field under a dialog (A3).
        if (node.inert || screens.dropped(node)) return false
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

    /**
     * The asks of the last turn: a navigation (kinds 1 to 3, the text is the index of the entry after it, a newline and its URL),
     * `Router.load!` (4) and `ctx.scroll_to!` (6, for a lazy list or a `scroll`); the others are not for this host.
     */
    private fun asks() {
        while (true) {
            val a = engine.ask()
            if (a == null || a.isEmpty()) break
            val text = a.copyOfRange(1, a.size).decodeToString()
            when (a[0].toInt()) {
                1, 2, 3 -> navigated(text)
                7 -> tabChanged(text)
                4 -> opened(text)
                6 -> scrollAsk(text)
            }
        }
        val b = engine.navBack()
        if (b != back) {
            back = b
            onBack(b)
        }
    }

    // A URL that the app asked the system to open, or a `Mobile` effect in the form of one.
    private fun opened(url: String) {
        if (!url.startsWith(PhoneCommand.SCHEME)) return onOpen(url)
        val command = PhoneCommand.parse(url) ?: return onLog(2, "boink: not a phone command: ${url.take(40)}")
        onLog(1, command.log())
        onPhone(command)
    }

    // `<boink:media feature="app-state">`: each subscription is told the state when it mounts and at each change, as a turn.
    private fun reportAppState() {
        if (terminated || halted != null) return
        appStateTold.keys.retainAll(mirror.subs.keys)
        for ((key, sub) in mirror.subs) {
            if (sub.first != "media" || !sub.second.startsWith("app-state\n") || appStateTold[key] == stopped) continue
            appStateTold[key] = stopped
            queue.addLast(Turn.Fire(key.first, key.second, (if (stopped) "background" else "active").toByteArray()))
        }
    }

    private fun navigated(text: String) {
        val nl = text.indexOf('\n')
        val to = text.substring(0, maxOf(nl, 0)).toIntOrNull() ?: return
        val url = text.substring(nl + 1)
        // The entry `to` is [url] and none comes after it: a push, a replace and a pop of the mobile history alike.
        while (entries.size > to) entries.removeAt(entries.size - 1)
        while (entries.size < to) entries.add("")
        entries.add(url)
    }

    /** NV11, ask 7: tab K is active (text `K\nURL`, the URL of its top entry). The first one names the tab of the entries so far. */
    private fun tabChanged(text: String) {
        val nl = text.indexOf('\n')
        val k = text.substring(0, maxOf(nl, 0)).toIntOrNull() ?: return
        if (activeTab >= 0 && k != activeTab) {
            parked[activeTab] = ArrayList(entries)
            entries.clear()
            entries.addAll(parked.remove(k) ?: listOf(text.substring(nl + 1)))
        }
        activeTab = k
    }

    /** NV11 (T3): a tap on tab [k] of the tab bar. False when it is the selected tab already or the session ended; else the engine selects it in a turn. */
    fun selectTab(k: Int): Boolean {
        checkMain()
        if (terminated || halted != null || k < 0 || k == screens.selected()) return false
        call("nav-tab") { it.navTab(k) }
        return true
    }

    // ---------------------------------------------------------------- system Back

    /**
     * The system Back (Android: the Activity's back callback). With a router and an entry before this one it goes one entry
     * back, as a turn: a leave guard may hold it, and the app then asks its own question. True when the router took the Back;
     * false at the first entry and in an app with no router: the system leaves the app then.
     */
    fun systemBack(): Boolean {
        checkMain()
        if (dialogBack()) return true
        if (terminated || halted != null || back == 0) return false
        call("nav-back") { it.navGo(-1) }
        return true
    }

    /** O5: a Back gesture starts; give the result to [gestureEnd] when it completes. Progress and cancel do not reach the host (O3). */
    fun gestureStart(): NodeKey? {
        checkMain()
        return screens.gestureStart()
    }

    /** O4, O5: the gesture completed: the Back runs in this call, if the screen that it started on is still on top. */
    fun gestureEnd(screen: NodeKey?): Boolean {
        checkMain()
        if (dialogBack()) return true
        return screens.gestureEnd(screen) && systemBack()
    }

    /**
     * GP4 (A2): a Back while a dialog shows (the Back of its window, a tap outside it, any Back of the stack) is the `close` of
     * the dialog, before the stack, the sheets and the leave guards. True when a dialog showed: the Back is taken.
     */
    fun dialogBack(): Boolean {
        checkMain()
        val k = screens.backToDialog() ?: return false
        mirror.live(k)?.let { event(it, "close", ByteArray(0)) }
        return true
    }

    /**
     * M2, M3: the user closes the sheet or the cover that starts at [screen] (a drag down, a tap on the scrim): the Back of all
     * its entries, in this call (O4). True when the screen leaves now (or left before): the container lets it go. False when a
     * leave guard held the Back: the modal stays, and the app asks its question.
     */
    fun closeModal(screen: NodeKey): Boolean {
        checkMain()
        // A2: a dialog over the sheet takes the close first; the sheet stays.
        if (dialogBack()) return false
        val n = screens.closeCount(screen)
        if (n == 0) return true
        if (terminated || halted != null) return false
        call("nav-close") { it.navGo(-n) }
        return screens.closeCount(screen) == 0
    }

    /** A new process, before the first frame: put the saved URL of the first entry back and push the ones above it. */
    fun restore(saved: List<String>) {
        checkMain()
        // NV11: the stack of each tab, then the active tab again.
        if (saved.firstOrNull()?.startsWith("${TAB_MARK}tabs ") == true) {
            val active = saved[0].substringAfter(' ').toIntOrNull() ?: 0
            var group: Int? = null
            val urls = ArrayList<String>()
            val flush = {
                group?.let { k ->
                    call("nav-tab") { it.navTab(k) }
                    restore(ArrayList(urls))
                }
                urls.clear()
            }
            for (line in saved.drop(1)) {
                if (line.startsWith("${TAB_MARK}tab ")) {
                    flush()
                    group = line.substringAfter(' ').toIntOrNull()
                } else urls.add(line)
            }
            flush()
            call("nav-tab") { it.navTab(active) }
            return
        }
        // "" is a first entry that the router never announced: the app is at it already.
        saved.firstOrNull()?.takeIf { it.isNotEmpty() }?.let { u -> call("nav-replace") { it.navReplace(u.toByteArray()); 1 } }
        for (u in saved.drop(1)) call("nav-push") { it.navPush(u.toByteArray()); 1 }
    }

    /**
     * The system opened the app with a link ([DeepLink.route] of it): the app's router answers in the same call, so a link
     * that starts the app is on its first frame. Before [restore] it has no effect on the saved stack.
     */
    fun link(route: String) {
        checkMain()
        call("nav-link") { it.navLink(route.toByteArray()); 1 }
    }

    private fun scrollAsk(text: String) {
        val nl = text.indexOf('\n')
        if (nl < 0) return
        val first = firstMatch(mirror.root, text.substring(0, nl)) ?: return
        val box = firstScroller(first) ?: return
        val req = text.substring(nl + 1)
        val sp = req.lastIndexOf(' ')
        if (req.length < 5 || sp < 3) return
        val what = req.substring(2, sp)
        val align = req.substring(sp + 1)
        val lz = box.lazy
        if (lz == null) {
            // A `scroll`: the element of the id `what`, or its element child at the place `what`.
            val target = when (req[0]) {
                'i' -> box.kids.filter { it.kind == Wire.ELEMENT }.let { kids -> kids.getOrNull((what.toLongOrNull() ?: return).coerceIn(0L, maxOf(kids.size - 1, 0).toLong()).toInt()) }
                'k' -> byId(box, what)
                else -> return
            } ?: return
            target.reveal = Reveal(box.key, align)
            return
        }
        if (lz.len == 0) return
        val place = when (req[0]) {
            'i' -> (what.toLongOrNull() ?: return).coerceIn(0L, (lz.len - 1).toLong()).toInt()
            'k' -> engine.lazyFind(lz.block, lz.slot, what.toByteArray())
            else -> return
        }
        if (place == Wire.NONE) return
        lz.ask(LazyScroll(place, align))
    }

    private fun byId(n: Node, id: String): Node? {
        for (k in n.kids) {
            if (k.kind == Wire.ELEMENT && k.attr("id") == id) return k
            byId(k, id)?.let { return it }
        }
        return null
    }

    // The first element of the tree that [selector] matches (`#id`, else a tag name), and the first lazy list or `scroll` at or in it.
    private fun firstMatch(n: Node, selector: String): Node? {
        if (n !== mirror.root && n.kind == Wire.ELEMENT) {
            val hit = if (selector.startsWith("#")) n.attr("id") == selector.substring(1) else n.tag == selector
            if (hit) return n
        }
        for (k in n.kids) firstMatch(k, selector)?.let { return it }
        return null
    }

    private fun firstScroller(n: Node): Node? {
        if (n.lazy != null || (n.kind == Wire.ELEMENT && n.tag == "scroll")) return n
        for (k in n.kids) firstScroller(k)?.let { return it }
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
            BoinkEngine.EFFECT_SOCKET ->
                sockets?.ask(id.toInt(), (id shr 32).toInt(), java.nio.ByteBuffer.wrap(a).order(java.nio.ByteOrder.LITTLE_ENDIAN).long, b)
            BoinkEngine.EFFECT_AUDIO_OPEN, BoinkEngine.EFFECT_RUMBLE, BoinkEngine.EFFECT_FOCUS -> onGame(kind, id, a)
            BoinkEngine.EFFECT_CLIPBOARD_READ, BoinkEngine.EFFECT_CLIPBOARD_WRITE -> {
                val write = if (kind == BoinkEngine.EFFECT_CLIPBOARD_WRITE) a.decodeToString() else null
                val (status, text) = clipboardCall(clipboard, write)
                // As the phone commands: no text of the app.
                onLog(1, if (write != null) "clipboard: write, ${write.length} chars, $status" else "clipboard: read, $status")
                call("clipboard-done") { it.clipboardDone(id.toInt(), status, text.toByteArray()); 1 }
            }
            else -> onLog(2, "boink: effect kind $kind is not known")
        }
    }

    fun stored(key: String): ByteArray? = store.get(key.toByteArray())
}
