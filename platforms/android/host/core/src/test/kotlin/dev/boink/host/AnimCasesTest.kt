// The plan rules (6.1) and the registry rows (6.2) of docs/MOBILE_ANIMATION_DESIGN.md: the scripted cases of
// tests/mobile/anim/registry.cases on a fake player, and those of play.cases. The Swift host reads registry.cases too; its play logs are byte-equal.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test

/** A player that only keeps the ids of the plays that run: the case says when a play ends. */
class FakePlayer : Player {
    override var onEnd: (Long) -> Unit = {}
    val moves = ArrayList<Int>()
    var claim: () -> Boolean = { false }
    override fun flip(items: List<Move>, claim: () -> Boolean) {
        items.mapTo(moves) { it.node.id }
        this.claim = claim
    }

    /** The handles of the nodes that are out of the flow. */
    val out = LinkedHashSet<Int>()
    override fun takeOut(node: NodeKey) {
        out.add(node.id)
    }

    override fun putBack(node: NodeKey) {
        out.remove(node.id)
    }

    val running = LinkedHashSet<Long>()
    override fun start(play: Play) {
        running.add(play.id)
    }

    override fun snapEnd(node: NodeKey, layer: Layer, open: Boolean, spec: Spec?) {}
    override fun snapPose(node: NodeKey, values: FloatArray) {}
    override fun finish(id: Long) {
        running.remove(id)
    }

    fun end(id: Long) {
        running.remove(id)
        onEnd(id)
    }

    /** A `play:` (an id below 0) runs on: a case ends one by its id. */
    fun endAll() {
        for (id in running.toList()) if (id > 0) end(id)
    }
}

/** Loads the JNI test library of zig build android-batch-replay (the parser is in it); a plain `gradle test` skips the test. */
fun loadAnimLib() {
    val lib = System.getProperty("boink.jni")
    assumeTrue("no -PjniLib", lib != null)
    BoinkEngine.load(File(lib!!).absolutePath)
}

private class CaseNode(override val key: NodeKey, override val id: Int, override val block: Long, val parent: CaseNode?, val marks: Map<String, String>) : PlanNode {
    val list = ArrayList<CaseNode>()
    override val kids: List<PlanNode> get() = list
    override fun attr(attr: String) = marks[attr]
}

/** One run of a case. */
private class CaseRun(val name: String, val specs: Map<String, String>) {
    val root = CaseNode(NodeKey(0, 0), 0, 0, null, emptyMap())
    val nodes = HashMap<Int, CaseNode>()
    var generations = 0L
    val player = FakePlayer()
    val plays = ArrayList<String>()
    val reasons = ArrayList<String>()
    val queue = ArrayDeque<Pair<Long, Long>>()
    var turns = 0
    var now = 0L
    private val flips = ArrayList<CaseNode>()
    val anim = Anim(player, NativeParser, { now }, { turns }, { b, t -> queue.addLast(b to t) }, { reasons.add(it) }, { plays.add(it) })
    val expectPlays = ArrayList<String>()
    val expectReasons = ArrayList<String>()
    var counts = false
    val errors = ArrayList<String>()

    fun fail(line: String, why: String) {
        errors.add("$name: `$line`: $why")
    }

    fun node(id: Int, kv: List<String>) {
        var block = 0L
        var parent: CaseNode = root
        val marks = HashMap<String, String>()
        for (w in kv) {
            val (k, v) = w.split("=", limit = 2)
            when (k) {
                "block" -> block = v.toLong()
                "parent" -> parent = nodes.getValue(v.toInt())
                "in" -> marks[Anim.IN] = specs.getValue(v)
                "out" -> marks[Anim.OUT] = specs.getValue(v)
                "t" -> marks[Anim.T] = specs.getValue(v)
                "play" -> marks[Anim.PLAY] = specs.getValue(v)
                "animate" -> marks[Anim.ANIMATE] = specs.getValue(v)
                else -> throw IllegalArgumentException("node: $w")
            }
        }
        generations += 1
        val n = CaseNode(NodeKey(id, generations), id, block, parent, marks)
        parent.list.add(n)
        nodes[id] = n
    }

    fun range(first: Int, last: Int): List<PlanNode> {
        val a = nodes.getValue(first)
        val sib = (a.parent ?: root).list
        return sib.subList(sib.indexOf(a), sib.indexOf(nodes.getValue(last)) + 1).toList()
    }

    fun gone(n: CaseNode) {
        for (k in n.list.toList()) gone(k)
        anim.gone(n.key)
        n.parent?.list?.remove(n)
        nodes.remove(n.id)
    }

    fun line(l: String) {
        val w = l.split(" ")
        try {
            when (w[0]) {
                "spec", "case" -> {}
                "node" -> node(w[1].toInt(), w.drop(2))
                "nodes" -> for (i in 0 until w[2].toInt()) node(w[1].toInt() + i, w.drop(3))
                "batch" -> {
                    player.moves.clear()
                    flips.clear()
                    anim.begin(turns)
                }
                "made" -> anim.plays((w[1].toInt()..w[2].toInt()).map { nodes.getValue(it) })
                "running" -> if (player.running.size != w[1].toInt()) fail(l, "${player.running} run")
                "intro" -> anim.intro(w[1].toLong(), range(w[2].toInt(), w[3].toInt()))
                "leave" -> anim.leave(w[1].toLong(), range(w[2].toInt(), w[3].toInt()))
                "revive" -> anim.revive(w[1].toLong())
                "pose" -> anim.pose(nodes.getValue(w[1].toInt()), if (w[2] == "-") "" else specs.getValue(w[2]))
                // As Anim.apply: the items are those of the tree after the batch.
                "flip" -> flips.add(nodes.getValue(w[1].toInt()))
                "moves" -> if (player.moves != w.drop(1).map { it.toInt() }) fail(l, "the player got ${player.moves}")
                "claim" -> (1..w[1].toInt()).count { player.claim() }.let { if (it != w[2].toInt()) fail(l, "$it moves") }
                "gone" -> gone(nodes.getValue(w[1].toInt()))
                "commit" -> {
                    for (a in flips) anim.flip((a.parent ?: root).list.takeWhile { it !== a })
                    anim.end()
                    turns += 1
                }
                "end" -> player.end(w[1].toLong())
                "endall" -> player.endAll()
                "time" -> {
                    now = w[1].toLong()
                    anim.tick(now)
                }
                "turn" -> {
                    val q = queue.removeFirstOrNull() ?: return fail(l, "no queued turn")
                    if (anim.takeLeft(q.first, q.second)) turns += 1
                }
                "queued" -> if (queue.size != w[1].toInt()) fail(l, "${queue.size} queued")
                "container" -> anim.container = w[1] == "on"
                "reduced" -> anim.reduced = w[1] == "on"
                "background" -> anim.setBackground(w[1] == "on")
                "count" -> {
                    counts = true
                    val text = l.substring("count ${w[1]} ".length)
                    val got = plays.count { text in it }
                    if (got != w[1].toInt()) fail(l, "$got lines")
                }
                else -> fail(l, "unknown command")
            }
        } catch (e: Exception) {
            fail(l, e.toString())
        }
    }

    fun finish() {
        if (!counts || expectPlays.isNotEmpty()) if (plays != expectPlays) errors.add("$name: play log\n  got:  ${plays.joinToString("\n        ")}\n  want: ${expectPlays.joinToString("\n        ")}")
        if (reasons != expectReasons) errors.add("$name: reason log\n  got:  ${reasons.joinToString("\n        ")}\n  want: ${expectReasons.joinToString("\n        ")}")
    }
}

class AnimCasesTest {
    private fun run(file: File, least: Int): List<String> {
        val specs = LinkedHashMap<String, String>()
        val errors = ArrayList<String>()
        var run: CaseRun? = null
        var cases = 0
        for (l in file.readLines()) {
            if (l.isEmpty() || l.startsWith("#")) continue
            val w = l.split(" ")
            when {
                w[0] == "spec" -> specs[w[1]] = l.substring("spec ${w[1]} ".length)
                w[0] == "case" -> {
                    run?.let { it.finish(); errors.addAll(it.errors) }
                    run = CaseRun(w[1], specs)
                    cases += 1
                }
                w[0] == ">" -> run!!.expectPlays.add(l.substring(2))
                w[0] == "!" -> run!!.expectReasons.add(l.substring(2))
                else -> run!!.line(l)
            }
        }
        run?.let { it.finish(); errors.addAll(it.errors) }
        assertEquals("cases in the file", true, cases >= least)
        return errors
    }

    @Test fun registryCases() {
        loadAnimLib()
        val errors = run(File(REPO, "tests/mobile/anim/registry.cases"), 30)
        assertEquals(errors.joinToString("\n"), 0, errors.size)
    }

    @Test fun playCases() {
        loadAnimLib()
        val errors = run(File(REPO, "tests/mobile/anim/play.cases"), 15)
        assertEquals(errors.joinToString("\n"), 0, errors.size)
    }

    private fun spec(text: String): Spec {
        loadAnimLib()
        return (NativeParser.parse("keyframes $text frames=0%25{opacity:0}") as Parsed.Ok).spec
    }

    /** The places of a `play:`: the own state is null. */
    private fun places(text: String, delay: Double, vararg ms: Double) = spec(text).let { s -> ms.map { t -> s.pass(t, delay).takeUnless { it.isNaN() }?.let { Math.round(it * 1000).toInt() } } }

    @Test fun passesOfAPlay() {
        // The delay is once. A pass ends where the next one begins.
        assertEquals(listOf(null, null, 0, 500, 0, 500), places("duration=100 repeat=forever", 50.0, 0.0, 49.0, 50.0, 100.0, 150.0, 200.0))
        // A pass back counts one: two passes end where they began, and then the own state.
        assertEquals(listOf(250, 750, 250, 10, null), places("duration=100 repeat=2 alternate=1", 0.0, 25.0, 125.0, 175.0, 199.0, 200.0))
        assertEquals(listOf(250, 750, 250, 750), places("duration=100 repeat=forever alternate=1", 0.0, 25.0, 125.0, 225.0, 1000125.0))
        assertEquals(listOf(0, 990, null), places("duration=100", 0.0, 0.0, 99.0, 100.0))
        assertEquals(listOf(0, null), places("duration=100 repeat=3", 0.0, 200.0, 300.0))
        // No drift after a day.
        assertEquals(listOf(250), places("duration=800 repeat=forever", 0.0, 86400200.0))
    }
}
