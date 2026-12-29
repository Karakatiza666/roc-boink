// The applier: records into the logical mirror (DESIGN-android-host.md 1, "Batch and record()").
package dev.boink.host

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.runtime.snapshots.SnapshotStateList

/** A node's identity: a recycled handle gets a new generation, so old keys never match it. */
data class NodeKey(val id: Int, val generation: Long)

class AttrDef(val code: Int, val name: String, val value: String)
class Proto(val kind: Int, val parent: Int, val name: String, val arg: String, val defs: List<AttrDef>)
class HandlerDef(val proto: Int, val index: Int, val mode: Int, val event: String)
class Template(val id: Int, val protos: List<Proto>, val handlers: List<HandlerDef>)

class Node internal constructor(
    override val id: Int,
    val generation: Long,
    /** The 64-bit block handle of the node's CLONE (Wire.NO_BLOCK for the root). */
    override val block: Long,
    val tmpl: Int,
    val base: Int,
    val kind: Int,
    name: String,
    val defs: List<AttrDef>,
) : StackNode {
    override val key = NodeKey(id, generation)
    var parent: Node? = null
        internal set
    override val kids: SnapshotStateList<Node> = mutableStateListOf()

    /** The tag of an element, the text of a text node, the kind of a subscription. */
    var name: String by mutableStateOf(name)
        internal set

    /** One value per definition: null is absent, "" is present and empty (BOOL presence). */
    internal val values: SnapshotStateList<String?> = mutableStateListOf<String?>().also { l -> defs.forEach { l.add(if (it.code == Wire.STATIC) it.value else null) } }

    /** The lazy each of a `list` (the LAZY record, WN8), or null. */
    var lazy: LazyList? by mutableStateOf(null)
        internal set

    /** A `ctx.scroll_to!` that brings this node into view in a `scroll` around it, until the view ran it. */
    var reveal: Reveal? by mutableStateOf(null)

    /** A top node of a leaving block: it stays on screen for its outro. */
    override var leaving: Boolean by mutableStateOf(false)
        internal set

    override val up: StackNode? get() = parent

    /** The node or a node around it leaves: no input, no accessibility, no focus. */
    val inert: Boolean
        get() {
            var n: Node? = this
            while (n != null) {
                if (n.leaving) return true
                n = n.parent
            }
            return false
        }

    /** The node has an enter, an exit, a `play:` or a `pose`: it draws through a layer of the player. Fixed by its template. */
    val animated = defs.any { it.name == "pose" || (it.name in Wire.ANIM_ATTRS && it.name != Anim.ANIMATE) }

    /** The node has `animate:`: a FLIP moves it from its old place. Fixed by its template. */
    val moves = defs.any { it.name == Anim.ANIMATE }

    override val tag: String get() = if (kind == Wire.ELEMENT) name else ""

    /** The value of attribute [attr] (the last set definition of that name), or null. */
    override fun attr(attr: String): String? {
        var out: String? = null
        for (i in defs.indices) if (defs[i].name == attr && values[i] != null) out = values[i]
        return out
    }

    /** The decoded value of [attr] (Props), or null when absent. */
    fun prop(attr: String): Any? = attr(attr)?.let { Props.decode(tag, attr, it) }
}

/** A `ctx.scroll_to!` in a `scroll`: the `scroll` node and the alignment word (`start`, `center`, `end`, `nearest`). */
class Reveal(val scroll: NodeKey, val align: String)

/** The records of a batch that the animation plan reads, in record order. */
sealed interface Ev {
    /** INTRO: [block] (the block of the node at `d`, not of the first node) mounted [range], the top nodes. */
    class Intro(val block: Long, val range: List<Node>) : Ev

    /** A CLONE made [nodes], which have a `play:`. */
    class Made(val nodes: List<Node>) : Ev
    class Leave(val block: Long, val range: List<Node>) : Ev {
        /** The range gives its room up now and leaves at the place that it had (Mirror.outOfFlow). */
        var out = false
            internal set
    }
    class Revive(val block: Long, val range: List<Node>) : Ev

    /** The attribute `pose` of [node] has the wire text [text] (empty: none). */
    class Pose(val node: Node, val text: String) : Ev

    /** FLIP: the marked siblings before [anchor], as they are after the batch, move from their old places. */
    class Flip(val anchor: Node) : Ev

    /** A node went with a REMOVE. */
    class Gone(val key: NodeKey) : Ev
}

/** What a batch asks of the host after it is published (DESIGN-android-host.md: staged effects). */
class Applied {
    val timers = ArrayList<Pair<Int, Long>>() // id, delay ms; a negative delay cancels
    val events = ArrayList<Ev>()
    val props = ArrayList<Pair<Node, String>>() // a live value (PROP) the engine wrote
    val removed = ArrayList<NodeKey>()
    val surfaces = ArrayList<String>() // the names of the removed `gpu-surface` elements
}

class Mirror {
    private val tmpls = HashMap<Int, Template>()
    private val nodes = HashMap<Int, Node>()
    private var generations = 0L
    val root = Node(0, 0, Wire.NO_BLOCK, Wire.NONE, 0, Wire.ELEMENT, "window", emptyList())

    // Engine-side tables, kept in record order (the subjects of state.jsonl).
    val subs = LinkedHashMap<Pair<Long, Int>, Pair<String, String>>()
    val timers = LinkedHashMap<Int, Long>()
    val leaving = ArrayList<Long>()

    init {
        nodes[0] = root
    }

    fun node(h: Int): Node? = nodes[h]
    fun template(id: Int): Template? = tmpls[id]

    /** The node of [key] when it is still mounted with that generation. */
    fun live(key: NodeKey): Node? = nodes[key.id]?.takeIf { it.generation == key.generation }

    private fun node(h: Int, where: String): Node = nodes[h] ?: throw WireError("$where: no node ${u(h)}")

    /**
     * Applies every record of [batch] in one mutable snapshot: observers see the old tree or the
     * whole new one. A WireError leaves the published tree as it was (the host halts).
     */
    fun apply(batch: Batch, turn: Int): Applied {
        val out = Applied()
        val snap = Snapshot.takeMutableSnapshot()
        try {
            snap.enter { records(batch, turn, out) }
            snap.apply().check()
        } catch (e: WireError) {
            throw e
        } catch (e: RuntimeException) {
            throw WireError("turn $turn: malformed batch ($e)")
        } finally {
            snap.dispose()
        }
        return out
    }

    private fun records(batch: Batch, t: Int, out: Applied) {
        val before = generations
        var k = 0
        val n = batch.count
        while (k < n) {
            val where = "turn $t record $k"
            val code = batch.word(k, 0)
            val a = batch.word(k, 1)
            val b = batch.word(k, 2)
            val c = batch.word(k, 3)
            val d = batch.word(k, 4)
            val blk = batch.block(k)
            val s1 = batch.str(k, 5)
            val s2 = batch.str(k, 7)
            need(batch.word(k, 9) == 0) { "$where: pad ${u(batch.word(k, 9))}" }
            need(blk == 0L || code in Wire.BLOCK_CODES) { "$where: record code $code with a block handle" }
            k += 1
            when (code) {
                Wire.TEMPLATE -> {
                    val protos = ArrayList<Proto>()
                    for (p in 0 until b) {
                        need(k < n && batch.word(k, 0) == Wire.PROTO) { "$where: TEMPLATE ${u(a)}: PROTO $p expected" }
                        val kind = batch.word(k, 1)
                        val parent = batch.word(k, 2)
                        val ndefs = batch.word(k, 3)
                        need(kind in Wire.ELEMENT..Wire.SUB_NODE) { "$where: proto kind $kind" }
                        need(parent == Wire.NONE || (parent in 0 until p)) { "$where: proto $p parent ${u(parent)}" }
                        val name = batch.str(k, 5)
                        val arg = batch.str(k, 7)
                        if (kind == Wire.ELEMENT) need(name in Wire.TAG) { "$where: tag \"$name\" is not a mobile tag" }
                        k += 1
                        val defs = ArrayList<AttrDef>()
                        for (i in 0 until ndefs) {
                            need(k < n && batch.word(k, 0) == Wire.ATTRDEF && batch.word(k, 2) == i) { "$where: ATTRDEF $i of proto $p expected" }
                            val ac = batch.word(k, 1)
                            need(ac in Wire.STATIC until Wire.HOLE_STYLE) { "$where: ATTRDEF code $ac" }
                            val an = batch.str(k, 5)
                            val av = batch.str(k, 7)
                            if (ac == Wire.STATIC) valid(name, an, av, where)
                            defs.add(AttrDef(ac, an, av))
                            k += 1
                        }
                        protos.add(Proto(kind, parent, name, arg, defs))
                    }
                    val handlers = ArrayList<HandlerDef>()
                    for (i in 0 until c) {
                        need(k < n && batch.word(k, 0) == Wire.HANDLER) { "$where: HANDLER $i expected" }
                        val p = batch.word(k, 1)
                        need(p in protos.indices && protos[p].kind == Wire.ELEMENT) { "$where: HANDLER on proto ${u(p)}, not an element" }
                        val ev = batch.str(k, 5)
                        need(ev in Wire.EVENT) { "$where: HANDLER event \"$ev\" is not a mobile event" }
                        handlers.add(HandlerDef(p, batch.word(k, 2), batch.word(k, 3), ev))
                        k += 1
                    }
                    for (i in 0 until d) {
                        need(k < n && batch.word(k, 0) == Wire.SLOT) { "$where: SLOT $i expected" }
                        val p = batch.word(k, 1)
                        need(p in protos.indices && protos[p].kind == Wire.ANCHOR) { "$where: SLOT on proto ${u(p)}, not an anchor" }
                        need(batch.word(k, 2) in Wire.SLOT_KINDS) { "$where: SLOT kind ${batch.word(k, 2)}" }
                        k += 1
                    }
                    // The engine gives a freed template's index to a new template: it may be defined again once no node of the old one is left.
                    need(nodes.values.none { it.tmpl == a }) { "$where: TEMPLATE ${u(a)} again while its nodes live" }
                    tmpls[a] = Template(a, protos, handlers)
                }
                Wire.CLONE -> {
                    val tm = tmpls[a] ?: throw WireError("$where: CLONE of template ${u(a)} before its TEMPLATE")
                    need(blk != Wire.NO_BLOCK && d == 0) { "$where: CLONE with no block" }
                    val made = ArrayList<Node>()
                    for ((p, pr) in tm.protos.withIndex()) {
                        val h = b + p
                        need(h != Wire.NONE && h !in nodes) { "$where: node ${u(h)} is in use" }
                        generations += 1
                        val node = Node(h, generations, blk, a, b, pr.kind, pr.name, pr.defs)
                        nodes[h] = node
                        if (node.animated && node.attr(Anim.PLAY) != null) made.add(node)
                        if (pr.parent == Wire.NONE) insert(node, c, where) else nodes.getValue(b + pr.parent).also { node.parent = it; it.kids.add(node) }
                    }
                    if (made.isNotEmpty()) out.events.add(Ev.Made(made))
                }
                Wire.TEXT -> {
                    val node = node(a, where)
                    need(node.kind == Wire.TEXT_NODE || node.kind == Wire.HOLE_TEXT) { "$where: TEXT on node ${u(a)}, not a text node" }
                    if (node.name != s2) node.name = s2
                }
                Wire.ATTR, Wire.PROP, Wire.BOOL -> {
                    val node = node(a, where)
                    need(b in node.defs.indices && node.defs[b].name == s1) { "$where: node ${u(a)} has no attribute $b \"$s1\"" }
                    val v = if (code == Wire.BOOL) {
                        need(c == 0 || c == 1) { "$where: BOOL $c" }
                        if (c == 1) "" else null
                    } else {
                        valid(node.tag, s1, s2, where)
                        s2
                    }
                    if (node.values[b] != v) {
                        node.values[b] = v
                        if (s1 == "pose") out.events.add(Ev.Pose(node, v ?: ""))
                    }
                    if (code == Wire.PROP) out.props.add(node to s1)
                }
                Wire.STYLE -> throw WireError("$where: STYLE, and the V1 schema has no style groups")
                Wire.SUB -> {
                    node(a, where)
                    subs.remove(blk to c)
                    subs[blk to c] = s1 to s2
                }
                Wire.UNSUB -> subs.remove(blk to c)
                Wire.MOVE, Wire.REMOVE -> {
                    val p = node(a, where).parent ?: throw WireError("$where: node ${u(a)} has no parent")
                    val i = p.kids.indexOfFirst { it.id == a }
                    val j = p.kids.indexOfFirst { it.id == b }
                    need(i >= 0 && j >= i) { "$where: ${u(a)}..${u(b)} is not a sibling range" }
                    val range = p.kids.subList(i, j + 1).toList()
                    p.kids.removeRange(i, j + 1)
                    for (h in range) if (code == Wire.MOVE) insert(h, c, where) else drop(h, out)
                }
                Wire.INTRO -> {
                    val first = node(a, where)
                    // The record has no block word: the node at d (the base handle of the block) is the block's own.
                    out.events.add(Ev.Intro((nodes[d] ?: first).block, siblings(first, node(b, where))))
                }
                Wire.FLIP -> out.events.add(Ev.Flip(node(a, where)))
                Wire.LEAVE -> {
                    val first = node(b, where)
                    val range = siblings(first, node(c, where))
                    range.forEach { it.leaving = true }
                    leaving.add(blk)
                    out.events.add(Ev.Leave(blk, range))
                }
                Wire.REVIVE -> {
                    need(blk in leaving) { "$where: REVIVE of block $blk, which is not leaving" }
                    leaving.remove(blk)
                    val range = siblings(node(a, where), node(b, where))
                    range.forEach { it.leaving = false }
                    out.events.add(Ev.Revive(blk, range))
                }
                Wire.LAZY -> {
                    // block=block, b=slot, c=anchor (its parent is the list), d=len; s1="START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE".
                    val list = node(c, where).parent ?: throw WireError("$where: LAZY anchor ${u(c)} has no parent")
                    val nums = s1.split(" ")
                    need(nums.size == 8 && nums.all { w -> NUMBER.matches(w) }) { "$where: LAZY numbers \"$s1\"" }
                    val v = nums.map { w -> w.toLong().toInt() }
                    need(v[0] >= 0 && v[0] <= v[1]) { "$where: LAZY range ${v[0]} ${v[1]}" }
                    val lz = list.lazy?.takeIf { it.block == blk && it.slot == b } ?: LazyList(blk, b).also { list.lazy = it }
                    lz.record(d, v)
                }
                Wire.TIMER -> {
                    val ms = (b.toLong() and 0xffffffffL) or ((c.toLong() and 0xffffffffL) shl 32)
                    timers.remove(a)
                    timers[a] = ms
                    out.timers.add(a to ms)
                }
                Wire.TIMER_CANCEL -> {
                    timers.remove(a)
                    out.timers.add(a to -1L)
                }
                else -> throw WireError("$where: record code $code" + if (code in Wire.PROTO..Wire.SLOT) " outside a TEMPLATE" else " is not a record")
            }
        }
        outOfFlow(out, before)
    }

    /**
     * The exits out of the flow (docs/MOBILE_ANIMATION_DESIGN.md 6.5): an item with `animate:`, and what this batch replaces:
     * the next node beside the range that does not leave is new or came back. The anchor of each slot is between the nodes
     * of two slots, so a node of another `{#if}` is never the next one.
     */
    private fun outOfFlow(out: Applied, before: Long) {
        val back = out.events.filterIsInstance<Ev.Revive>().flatMap { it.range }
        for (e in out.events) if (e is Ev.Leave) {
            val kids = e.range.first().parent?.kids ?: continue
            fun came(from: Node, step: Int): Boolean {
                var i = kids.indexOf(from)
                while (kids.getOrNull(i)?.leaving == true) i += step
                return kids.getOrNull(i)?.let { it.generation > before || it in back } == true
            }
            e.out = e.range.any { it.moves } || came(e.range.last(), 1) || came(e.range.first(), -1)
        }
    }

    private fun valid(tag: String, attr: String, value: String, where: String) {
        try {
            Props.decode(tag, attr, value)
        } catch (e: WireError) {
            throw WireError("$where: <$tag $attr=\"$value\">: ${e.message}")
        }
    }

    /** The siblings from [first] to [last], in order (a range of one parent). */
    private fun siblings(first: Node, last: Node): List<Node> {
        val kids = first.parent?.kids ?: return listOf(first)
        val i = kids.indexOf(first)
        val j = kids.indexOf(last)
        return if (i >= 0 && j >= i) kids.subList(i, j + 1).toList() else listOf(first)
    }

    private fun insert(h: Node, before: Int, where: String) {
        val p: Node
        val at: Int
        if (before == Wire.NONE) {
            p = root
            at = root.kids.size
        } else {
            p = node(before, where).parent ?: throw WireError("$where: node ${u(before)} has no parent")
            at = p.kids.indexOfFirst { it.id == before }
        }
        h.parent = p
        p.kids.add(at, h)
    }

    private fun drop(h: Node, out: Applied) {
        for (k in h.kids) drop(k, out)
        nodes.remove(h.id)
        h.parent = null
        out.removed.add(h.key)
        if (h.tag == "gpu-surface") out.surfaces.add(h.attr("name") ?: "")
        out.events.add(Ev.Gone(h.key))
    }

    // ---------------------------------------------------------------- routing (C5)

    /** The handler of [event] on [node] itself: (block, index), or null. */
    fun handler(node: Node, event: String): Pair<Long, Int>? {
        val t = tmpls[node.tmpl] ?: return null
        val proto = node.id - node.base
        return t.handlers.firstOrNull { it.proto == proto && it.event == event }?.let { node.block to it.index }
    }

    /** Every mounted HANDLER: [block, index, event, handle], sorted as state.jsonl has them. */
    fun listeners(): List<List<Any>> {
        val out = ArrayList<List<Any>>()
        for ((h, n) in nodes) {
            val t = tmpls[n.tmpl] ?: continue
            for (x in t.handlers) if (n.base + x.proto == h) out.add(listOf(n.block, u(x.index), x.event, u(h)))
        }
        return out.sortedWith(Json.order)
    }

    // ---------------------------------------------------------------- dumps

    /** The state.jsonl line of turn [t] (tests/mobile/parity.py `Mirror.state`). */
    fun state(t: Int): String {
        val m = LinkedHashMap<String, Any>()
        // [block, slot, len, start, end, pin, shift, range, initial, overscan, stripe] of each lazy list; the key is there only when one is.
        val lazies = nodes.values.mapNotNull { n ->
            n.lazy?.let { z -> listOf<Any>(z.block, u(z.slot), u(z.len), u(z.start), u(z.end), u(z.pin), z.shift.toLong(), u(z.range), u(z.initial), u(z.overscan), u(z.stripe)) }
        }
        if (lazies.isNotEmpty()) m["lazy"] = lazies.sortedWith(Json.order)
        m["leaving"] = leaving.toList()
        m["listeners"] = listeners()
        m["subs"] = subs.map { (k, v) -> listOf(k.first, u(k.second), v.first, v.second) }.sortedWith(Json.order)
        m["timers"] = timers.map { (id, ms) -> listOf(u(id), ms.toULong()) }.sortedWith(Json.order)
        m["tree"] = tree(root)
        m["turn"] = t.toLong()
        return Json.write(m)
    }

    private fun tree(n: Node): List<Any> {
        val attrs = sortedMapOf<String, Any>(Json.keys)
        for ((i, d) in n.defs.withIndex()) n.values[i]?.let { attrs[d.name] = if (d.code == Wire.HOLE_BOOL) true else it }
        return listOf(u(n.id), n.block, n.kind.toLong(), n.name, attrs, n.kids.map(::tree))
    }

    /** The tree as the recording sink's `dump` step prints it. */
    fun dump(n: Node = root, depth: Int = 0): String {
        if (n.kind != Wire.ELEMENT) return quote(n.name)
        val out = StringBuilder("(").append(n.name)
        for ((i, d) in n.defs.withIndex()) {
            val v = n.values[i] ?: continue
            out.append(" :").append(d.name)
            if (d.code != Wire.HOLE_BOOL) out.append(' ').append(quote(v))
        }
        val inline = n.kids.all { it.kind != Wire.ELEMENT }
        for (k in n.kids) {
            if (k.kind == Wire.ELEMENT || k.kind == Wire.TEXT_NODE || k.kind == Wire.HOLE_TEXT) {
                out.append(if (inline) " " else "\n" + "  ".repeat(depth + 1))
                out.append(dump(k, depth + 1))
            }
        }
        return out.append(')').toString()
    }

    companion object {
        private val NUMBER = Regex("-?[0-9]+")

        /** A u32 field as its unsigned value. */
        fun u(x: Int): Long = x.toLong() and 0xffffffffL

        fun quote(s: String): String {
            val out = java.io.ByteArrayOutputStream()
            out.write('"'.code)
            for (c in s.toByteArray(Charsets.UTF_8)) {
                val b = c.toInt() and 0xff
                when {
                    b == 34 -> out.write("\\\"".toByteArray())
                    b == 92 -> out.write("\\\\".toByteArray())
                    b == 10 -> out.write("\\n".toByteArray())
                    b == 9 -> out.write("\\t".toByteArray())
                    b < 0x20 -> out.write("\\x%02x".format(b).toByteArray())
                    else -> out.write(b)
                }
            }
            out.write('"'.code)
            return out.toString(Charsets.UTF_8)
        }
    }
}
