// Replays one P1 case through the production Host: the sink's steps drive it, the corpus is the engine.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.fail

/** An engine call of intents.txt: turns before it, the entry, its arguments, its result. */
class Call(val turn: Int, val what: String, val args: List<String>, val result: Int) {
    override fun toString() = "$turn $what ${args.joinToString(" ")} -> $result"
}

/** Serves the corpus turns in order, one per entry; ops and arena are buffers that clear() scribbles over. */
class CorpusEngine(private val turns: List<CorpusTurn>, private val results: List<Int>) : Engine {
    private var next = 0
    private var rec = ByteArray(0)
    private var arena = ByteArray(0)
    var cleared = 0

    private fun serve(): Int {
        check(next < turns.size) { "no corpus turn ${next} left" }
        rec = turns[next].records.copyOf()
        arena = turns[next].arena.copyOf()
        return results[next++]
    }

    override fun start(flags: ByteArray, options: Int) { serve() }
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = serve()
    override fun fire(block: Long, sub: Int, data: ByteArray) = serve()
    override fun timer(id: Int, now: Long) = serve()
    override fun left(block: Long) = serve()
    // A turn of the host's own (a Back, a push) has no line in intents.txt.
    override fun navGo(n: Int) = serve()
    override fun navPush(url: ByteArray) { serve() }
    override fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int) { serve() }
    override fun lazyPin(block: Long, slot: Int, row: Long) { serve() }
    override fun ops() = rec
    override fun arena() = arena

    // The native buffer is reused after clear: whoever kept a reference sees garbage.
    override fun clear() {
        rec.fill(0x55)
        arena.fill(0x55)
        cleared += 1
    }

    override fun deinit() {}
}

/** Checks each entry against the next call of intents.txt (entry, arguments, turn), then forwards it. */
class CheckingEngine(private val inner: Engine, private val calls: ArrayDeque<Call>, private val turnsNow: () -> Int) : Engine {
    val made = ArrayList<String>()

    private fun expect(what: String, vararg args: String, go: () -> Int): Int {
        val got = "$what ${args.joinToString(" ")}".trim()
        val c = calls.removeFirstOrNull() ?: throw AssertionError("engine call `$got` at turn ${turnsNow()}: intents.txt has no call left")
        assertEquals("engine call at turn ${turnsNow()}", "${c.turn} ${c.what} ${c.args.joinToString(" ")}".trim(), "${turnsNow()} $got")
        made.add(got)
        val r = go()
        assertEquals("result of `$c`", c.result, r)
        return r
    }

    private fun q(b: ByteArray) = quoteIntent(b)

    override fun start(flags: ByteArray, options: Int) { expect("start", quoteIntent(flags)) { inner.start(flags, options); 1 } }
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = expect("dispatch", block.toString(), Mirror.u(handler).toString(), q(data)) { inner.dispatch(block, handler, data) }
    override fun fire(block: Long, sub: Int, data: ByteArray) = expect("fire", block.toString(), Mirror.u(sub).toString(), q(data)) { inner.fire(block, sub, data) }
    override fun timer(id: Int, now: Long) = expect("timer", Mirror.u(id).toString(), now.toString()) { inner.timer(id, now) }
    override fun left(block: Long) = expect("left", block.toString()) { inner.left(block) }
    override fun navGo(n: Int) = inner.navGo(n)
    override fun navPush(url: ByteArray) = inner.navPush(url)
    override fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int) {
        expect("range", block.toString(), Mirror.u(slot).toString(), Mirror.u(start).toString(), Mirror.u(end).toString(), Mirror.u(view).toString()) { inner.lazyRange(block, slot, start, end, view); 1 }
    }
    override fun lazyPin(block: Long, slot: Int, row: Long) {
        expect("pin", block.toString(), Mirror.u(slot).toString(), row.toString()) { inner.lazyPin(block, slot, row); 1 }
    }
    /** The answer of an HTTP request: a turn of the engine, not an entry of [Engine] (the HTTP client has its own). */
    fun reply(id: String, status: String, body: ByteArray) = expect("reply", id, status, q(body)) { inner.timer(0, 0) }
    override fun ops() = inner.ops()
    override fun arena() = inner.arena()
    override fun clear() = inner.clear()
    override fun deinit() = inner.deinit()
}

/** Bytes as intents.txt quotes them (boink_mobile.h: \" \\ \xNN, other bytes 0x20 to 0x7e). */
fun quoteIntent(b: ByteArray): String {
    val out = StringBuilder("\"")
    for (x in b) {
        val c = x.toInt() and 0xff
        when {
            c == 34 -> out.append("\\\"")
            c == 92 -> out.append("\\\\")
            c in 0x20..0x7e -> out.append(c.toChar())
            else -> out.append("\\x%02x".format(c))
        }
    }
    return out.append('"').toString()
}

class Case(val name: String) {
    val dir = caseDir(name)
    val manifest = MiniJson(File(dir, "manifest.json").readText()).parse() as Map<*, *>
    val turns = readTurns(File(dir, "turns.bin").readBytes())
    val intents = File(dir, "intents.txt").readLines().filter { it.isNotEmpty() }
    val states = File(dir, "state.jsonl").readLines().filter { it.isNotEmpty() }
    val transcript = transcriptBlocks(File(REPO, manifest["transcript"] as String).readText())
    val calls = intents.map(::intentWords).filter { it[1] != "step" }.map {
        val arrow = it.indexOf("->")
        Call(it[0].toInt(), it[1], it.subList(2, if (arrow < 0) it.size else arrow), if (arrow < 0) 1 else it[arrow + 1].toInt())
    }
    val clockStart = (manifest["clock_start_ms"] as Long)
}

/**
 * Replays [case] through a Host on [engine] (wrapped in a CheckingEngine) with a fake clock.
 * Checks each turn's state line, each dump, each caret, and that every engine call matches.
 */
class Replayer(val case: Case, engine: Engine, private val container: Boolean = false) {
    var now = case.clockStart
    val calls = ArrayDeque(case.calls)
    lateinit var host: Host
    val checking = CheckingEngine(engine, calls) { host.turns }
    val got = ArrayList<String>()
    val player = FakePlayer()
    val plays = ArrayList<String>()

    /** The count of live screens at each `expect-current-location` step (a routed app with a stack). */
    val screens = ArrayList<Int>()
    private val stepTurns = case.intents.map(::intentWords).filter { it[1] == "step" }.map { it[0].toInt() }
    private var at = 0

    init {
        host = Host(checking, clock = { now }, player = player, playLog = { plays.add(it) })
        host.onTurn = { t, _ -> got.add(host.mirror.state(t)) }
        host.onLog = { _, msg -> fail("${case.name}: $msg") }
    }

    fun run(): Replayer {
        val steps = case.intents.map(::intentWords).filter { it[1] == "step" }.map { unquote(it[2]).decodeToString() }
        assertEquals("${case.name}: steps of intents.txt and the transcript", case.transcript.map { it.first }, steps)
        if (container) host.screens.attach()
        for ((i, block) in case.transcript.withIndex()) {
            val (line, output) = block
            at = i
            step(line, output)
            // Every engine call of this step was made: the next one belongs to a later step.
            val at = host.turns
            calls.firstOrNull()?.let { if (it.turn < at) fail("${case.name}: after `$line`: call `$it` was not made") }
            checkStates()
        }
        assertEquals("${case.name}: calls not made", emptyList<Call>(), calls.toList())
        assertEquals("${case.name}: turns", case.turns.size, host.turns)
        checkStates()
        // The plays of the recording, when the case has a play log (the Swift host must give the same bytes).
        val log = File(case.dir, "plays.jsonl")
        if (log.exists()) assertEquals("${case.name}: plays.jsonl", log.readText(), plays.joinToString("") { it + "\n" })
        return this
    }

    private fun checkStates() {
        for (t in got.indices) if (got[t] != case.states[t]) {
            fail("${case.name}: turn $t state differs from state.jsonl\n  kotlin: ${got[t]}\n  python: ${case.states[t]}")
        }
    }

    private fun step(line: String, output: List<String>) {
        val w = stepWords(line)
        val m = host.mirror
        when (w[0]) {
            "start" -> host.start(if (w.size > 1) w[1].substring(1).toByteArray() else ByteArray(0))
            "dump" -> assertEquals("${case.name}: dump after turn ${host.turns - 1}", output.joinToString("\n"), m.dump())
            "render" -> {} // a diagnostic of the engine, no turn (DESIGN-android-host.md 1)
            // The sink's store steps: the scripted engine has no store (RealEngineTest runs the real one with a stored value).
            "local-storage", "session-storage", "expect-storage", "expect-no-storage" -> {}
            "advance" -> {
                val end = now + w[1].toLong()
                while (true) {
                    val due = host.nextDue() ?: break
                    if (due > end) break
                    now = due
                    host.pump()
                }
                now = end
                host.pump()
            }
            // A Back is a turn only when the router has an entry back: the recording's next step says so.
            "back" -> if (stepTurns.getOrElse(at + 1) { host.turns } > host.turns) host.call("back") { it.navGo(-1) }
            // NV11: a tap on a tab is a turn only when the active tab changes: the recording's next step says so.
            "tab" -> if (stepTurns.getOrElse(at + 1) { host.turns } > host.turns) host.call("tab") { it.navTab(w[1].toInt()) }
            "navigate" -> host.call("navigate") { it.navPush(w[1].substring(1).toByteArray()); 1 }
            "expect-back" -> {} // the history is the engine's, and this one is the recording
            "expect-current-location" -> screens.add(host.screens.live().size)
            "left" -> if (w.size == 1) {
                // The exits end: the host itself calls left for each leaving block.
                if (container) leavingScreens(m.root).forEach { host.screens.ended(it) }
                player.endAll()
            } else {
                // `left late`: the exit of a revived block must not end in a left of the host...
                val before = checking.made.size
                player.endAll()
                assertEquals("${case.name}: a left after a REVIVE", before, checking.made.size)
                // ...and the sink's late left (an engine probe) gets 0 and an empty turn.
                val c = calls.first()
                host.call("left late") { it.left(c.args[0].toLong()) }
            }
            // The rows in view of a lazy list, on a host with no layout: the places [FIRST, FIRST + COUNT) are mounted.
            "scroll" -> {
                val first = w[w.size - 2].toInt()
                host.lazyRange(locate(w.subList(1, w.size - 2)), first, first + w[w.size - 1].toInt(), first)
            }
            "caret" -> {
                val n = locate(w.drop(1))
                val e = host.focus == n.key
                val text = if (e) "caret focused ${Utf8Offsets.toByte(host.edit(n).text, host.edit(n).selStart)}" else "caret not focused"
                assertEquals("${case.name}: $line", output.joinToString("\n"), text)
            }
            "select" -> locate(w.subList(1, w.size - 1)).let { n -> host.select(n, Utf8Offsets.toIndex(host.edit(n).text, w.last().toInt())) } // the corpus counts bytes
            "type" -> host.type(locate(w.subList(1, w.size - 1)), w.last().substring(1))
            "fill" -> {
                val text = w.last().substring(1)
                host.userEdit(locate(w.subList(1, w.size - 1)), text, text.length, text.length)
            }
            "choose" -> host.event(locate(w.subList(1, w.size - 1)), "change", w.last().substring(1).toByteArray())
            "click" -> host.event(locate(w.drop(1)), "click", ByteArray(0))
            "reply" -> host.call("reply") { checking.reply(w[1], w[2], w[3].substring(1).toByteArray()) }
            "submit" -> host.event(locate(w.drop(1)), "submit", ByteArray(0))
            "toggle" -> {
                val n = locate(w.drop(1))
                host.event(n, "change", (if (n.attr("checked") == "true") "false" else "true").toByteArray())
            }
            else -> fail("${case.name}: step `$line` is not known to the replay")
        }
    }

    private fun leavingScreens(n: Node): List<NodeKey> = (if (n.tag == Screens.SCREEN && n.leaving) listOf(n.key) else emptyList()) + n.kids.flatMap(::leavingScreens)

    /** The sink's locator: TAG ["TEXT" [@N]] or TAG@N, over the mirror in tree order. */
    fun locate(w: List<String>): Node {
        var tag = w[0]
        var nth: Int? = null
        var text: String? = null
        if ('@' in tag) {
            nth = tag.substringAfter('@').toInt()
            tag = tag.substringBefore('@')
        } else if (w.size > 1 && w[1].startsWith("\"")) {
            text = w[1].substring(1)
            if (w.size > 2 && w[2].startsWith("@")) nth = w[2].substring(1).toInt()
        }
        val found = ArrayList<Node>()
        fun walk(n: Node) {
            if (n.kind == Wire.ELEMENT && n.id != 0 && n.name == tag && (text == null || textOf(n) == text)) found.add(n)
            n.kids.forEach(::walk)
        }
        walk(host.mirror.root)
        if (nth != null) return found[nth]
        assertEquals("${case.name}: $tag \"$text\" found", 1, found.size)
        return found[0]
    }

    private fun textOf(n: Node): String {
        val out = StringBuilder()
        var gap = false
        fun walk(x: Node) {
            if (x.kind == Wire.TEXT_NODE || x.kind == Wire.HOLE_TEXT) {
                for (c in x.name) {
                    if (c == ' ' || c == '\t' || c == '\n') { gap = true; continue }
                    if (gap && out.isNotEmpty()) out.append(' ')
                    gap = false
                    out.append(c)
                }
                return
            }
            gap = true
            x.kids.forEach(::walk)
            gap = true
        }
        walk(n)
        return if (out.isNotEmpty()) out.toString() else n.attr("title") ?: n.attr("placeholder") ?: ""
    }
}

fun corpusReplay(name: String, container: Boolean = false): Replayer {
    val c = Case(name)
    // By turn: a turn of the host's own has no call.
    val byTurn = c.calls.associate { it.turn to it.result }
    val results = List(c.turns.size) { byTurn[it] ?: 1 }
    return Replayer(c, CorpusEngine(c.turns, results), container).run()
}
