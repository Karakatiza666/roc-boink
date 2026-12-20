// Hand-made batches and a scripted engine for the lifecycle, arena and disposal tests.
package dev.boink.host

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Records and arena of one batch, written as boink_engine.h lays them out. */
class Ops {
    private val recs = ByteArrayOutputStream()
    private val arena = ByteArrayOutputStream()

    private fun s(v: String): Pair<Int, Int> {
        if (v.isEmpty()) return 0 to 0
        val b = v.toByteArray()
        val off = arena.size()
        arena.write(b)
        return off to b.size
    }

    fun rec(code: Int, a: Int = 0, b: Int = 0, c: Int = 0, d: Int = 0, s1: String = "", s2: String = "", block: Long = 0L): Ops {
        val (o1, l1) = s(s1)
        val (o2, l2) = s(s2)
        val bb = ByteBuffer.allocate(Wire.RECORD_SIZE).order(ByteOrder.LITTLE_ENDIAN)
        for (x in intArrayOf(code, a, b, c, d, o1, l1, o2, l2, 0)) bb.putInt(x)
        bb.putLong(block)
        recs.write(bb.array())
        return this
    }

    fun template(id: Int, protos: Int, handlers: Int = 0, slots: Int = 0) = rec(Wire.TEMPLATE, id, protos, handlers, slots)
    fun proto(kind: Int, parent: Int, defs: Int = 0, name: String = "") = rec(Wire.PROTO, kind, parent, defs, s1 = name)
    fun attrdef(code: Int, index: Int, name: String, value: String = "") = rec(Wire.ATTRDEF, code, index, s1 = name, s2 = value)
    fun handler(proto: Int, index: Int, event: String) = rec(Wire.HANDLER, proto, index, 0, s1 = event)
    fun slot(anchor: Int, kind: Int, child: Int, list: Int) = rec(Wire.SLOT, anchor, kind, child, list)
    fun clone(tmpl: Int, base: Int, before: Int, block: Long) = rec(Wire.CLONE, tmpl, base, before, block = block)
    fun text(node: Int, v: String) = rec(Wire.TEXT, node, s2 = v)
    fun prop(node: Int, index: Int, name: String, v: String) = rec(Wire.PROP, node, index, s1 = name, s2 = v)
    fun move(first: Int, last: Int, before: Int) = rec(Wire.MOVE, first, last, before)
    fun remove(first: Int, last: Int) = rec(Wire.REMOVE, first, last)
    fun intro(first: Int, last: Int, base: Int) = rec(Wire.INTRO, first, last, 0, base)
    fun leave(block: Long, first: Int, last: Int, base: Int) = rec(Wire.LEAVE, 0, first, last, base, block = block)
    fun revive(first: Int, last: Int, block: Long, base: Int) = rec(Wire.REVIVE, first, last, 0, base, block = block)
    fun timer(id: Int, ms: Long) = rec(Wire.TIMER, id, ms.toInt(), (ms ushr 32).toInt())

    fun records(): ByteArray = recs.toByteArray()
    fun arena(): ByteArray = arena.toByteArray()
}

/**
 * The fixture app: a column with a button ("click" handler 0) whose text is a hole, a text field
 * (value hole, "input" handler 1), and a list anchor for row blocks (template 2: row > text with
 * data-boink-out, "click" handler 0 on the row). Root block 0 at base 1.
 */
object Fixture {
    /** The out spec of the row (a name for the test parser, FakeParser). */
    const val FADE = "fade"

    const val BUTTON = 2
    const val LABEL = 3
    const val FIELD = 4
    const val LIST = 5
    const val ANCHOR = 6

    fun mount(): Ops = Ops()
        .template(1, 6, 2, 1)
        .proto(Wire.ELEMENT, Wire.NONE, name = "column")
        .proto(Wire.ELEMENT, 0, name = "button")
        .proto(Wire.HOLE_TEXT, 1)
        .proto(Wire.ELEMENT, 0, 1, "text-field").attrdef(Wire.HOLE_PROP, 0, "value")
        .proto(Wire.ELEMENT, 0, name = "list")
        .proto(Wire.ANCHOR, 4)
        .handler(1, 0, "click")
        .handler(3, 1, "input")
        .slot(5, 0, 2, 1)
        .template(2, 2, 1)
        .proto(Wire.ELEMENT, Wire.NONE, name = "row")
        .proto(Wire.ELEMENT, 0, 1, "text").attrdef(Wire.STATIC, 0, "data-boink-out", FADE)
        .handler(0, 0, "click")
        .clone(1, 1, Wire.NONE, 0)
        .text(LABEL, "0")

    /** Row block [block] at [base], before the list anchor (or before node [before]). */
    fun row(ops: Ops, base: Int, block: Long, before: Int = ANCHOR): Ops = ops.clone(2, base, before, block)
}

/** Each entry takes the next scripted batch; it checks that it is never entered twice at once. */
class ScriptEngine : Engine {
    val batches = ArrayDeque<Ops>()
    val calls = ArrayList<String>()
    var result = 1

    /** The place that lazyFind gives, and the asks (kind byte, then text) that the next turns leave. */
    var found = Wire.NONE
    val asks = ArrayDeque<ByteArray>()
    var inside = false
    var reentered = 0
    var deinits = 0
    var onEntry: (String) -> Unit = {}
    private var rec = ByteArray(0)
    private var arena = ByteArray(0)

    private fun entry(what: String): Int {
        if (inside) reentered += 1
        inside = true
        try {
            calls.add(what)
            onEntry(what)
            val b = batches.removeFirstOrNull() ?: Ops()
            rec = b.records()
            arena = b.arena()
            return result
        } finally {
            inside = false
        }
    }

    override fun storagePut(area: Int, key: ByteArray, value: ByteArray) { calls.add("put $area ${key.toString(Charsets.ISO_8859_1)} ${value.toString(Charsets.ISO_8859_1)}") }
    override fun start(flags: ByteArray, options: Int) { entry("start") }
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = entry("dispatch $block $handler ${data.decodeToString()}")
    override fun fire(block: Long, sub: Int, data: ByteArray) = entry("fire $block $sub")
    override fun timer(id: Int, now: Long) = entry("timer $id $now")
    override fun left(block: Long) = entry("left $block")
    override fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int) { entry("range $block $slot $start $end $view") }
    override fun lazyPin(block: Long, slot: Int, row: Long) { entry("pin $block $slot $row") }
    override fun lazyFind(block: Long, slot: Int, key: ByteArray): Int { calls.add("find $block $slot ${key.decodeToString()}"); return found }
    override fun ask(): ByteArray? = asks.removeFirstOrNull()
    override fun ops() = rec
    override fun arena() = arena

    // The native buffers are reused: clear() overwrites what ops() and arena() gave.
    override fun clear() {
        rec.fill(0x55)
        arena.fill(0x55)
    }

    override fun deinit() { deinits += 1 }
}

/** A started host on a ScriptEngine with the Fixture mounted. */
fun fixtureHost(player: Player = InstantPlayer(), playLog: ((String) -> Unit)? = null, clock: () -> Long = { 1000L }): Pair<Host, ScriptEngine> {
    val e = ScriptEngine()
    e.batches.add(Fixture.mount())
    val h = Host(e, clock, parser = FakeParser, player = player, playLog = playLog)
    h.start()
    return h to e
}

/** A parser with no native library: the text of Fixture.FADE is a fade out of 200 ms, any other text is not a spec. */
object FakeParser : AnimParser {
    private val fade = floatArrayOf(0f, 200f, 0f, 0f, 1f, 0f, 0f, 1f, 1f, 2f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 1f, 0f, 1f, 0f, 0f, 0f, 0f, 0f, 1f, 1f, 0f)
    override fun parse(text: String): Parsed = if (text == Fixture.FADE) Parsed.Ok(Spec(fade)) else Parsed.Bad(-1, "an empty spec")
}
