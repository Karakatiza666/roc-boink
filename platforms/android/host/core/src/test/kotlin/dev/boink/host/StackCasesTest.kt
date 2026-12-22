// The host rules of the native stack (Nav.kt): the scripted cases of tests/mobile/nav/stack.cases, where the case is the
// container. The Swift core reads the same file; the play logs of both must be byte-equal to the lines of the case.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

private class StackCaseNode(override val key: NodeKey, override val id: Int, override val tag: String, override val block: Long, val parent: StackCaseNode?, val marks: Map<String, String>) : StackNode {
    val list = ArrayList<StackCaseNode>()
    override val kids: List<PlanNode> get() = list
    override val up: StackNode? get() = parent
    override var leaving = false
    override fun attr(attr: String) = marks[attr]
}

private class StackRun(val name: String, val specs: Map<String, String>) {
    val root = StackCaseNode(NodeKey(0, 0), 0, "window", 0, null, emptyMap())
    val nodes = HashMap<Int, StackCaseNode>()
    var generations = 0L
    val player = FakePlayer()
    val plays = ArrayList<String>()
    val reasons = ArrayList<String>()
    val queue = ArrayDeque<Pair<Long, Long>>()
    var turns = 0
    var now = 0L
    var gesture: NodeKey? = null
    val anim = Anim(player, NativeParser, { now }, { turns }, { b, t -> queue.addLast(b to t) }, { reasons.add(it) }, { plays.add(it) })
    val screens = Screens(root, anim)
    val expectPlays = ArrayList<String>()
    val expectReasons = ArrayList<String>()
    val errors = ArrayList<String>()

    fun node(id: Int, tag: String, kv: List<String>) {
        var block = 0L
        var parent = root
        val marks = HashMap<String, String>()
        for (w in kv) {
            // NV11: a flag, present with an empty value.
            if (w == Screens.SELECTED) {
                marks[w] = ""
                continue
            }
            val (k, v) = w.split("=", limit = 2)
            when (k) {
                "block" -> block = v.toLong()
                "parent" -> parent = nodes.getValue(v.toInt())
                "out" -> marks[Anim.OUT] = specs[v] ?: v
                "present" -> marks[Screens.PRESENT] = v
                else -> throw IllegalArgumentException("node: $w")
            }
        }
        generations += 1
        val n = StackCaseNode(NodeKey(id, generations), id, tag, block, parent, marks)
        parent.list.add(n)
        nodes[id] = n
    }

    fun range(first: Int, last: Int): List<StackCaseNode> {
        val a = nodes.getValue(first)
        val sib = a.parent!!.list
        return sib.subList(sib.indexOf(a), sib.indexOf(nodes.getValue(last)) + 1).toList()
    }

    fun gone(n: StackCaseNode) {
        for (k in n.list.toList()) gone(k)
        anim.gone(n.key)
        n.parent?.list?.remove(n)
        nodes.remove(n.id)
    }

    fun line(l: String) {
        val w = l.split(" ")
        fun expect(got: Any?, want: Any?) {
            if (got != want) errors.add("$name: `$l`: got $got")
        }
        when (w[0]) {
            "node" -> node(w[1].toInt(), w[2], w.drop(3))
            "container" -> if (w[1] == "off") screens.detach() else if (w.size > 2) screens.attach(w[2].toLong()) else screens.attach()
            "batch" -> anim.begin(turns)
            "commit" -> {
                anim.end()
                turns += 1
            }
            "leave" -> range(w[2].toInt(), w[3].toInt()).let { r ->
                r.forEach { it.leaving = true }
                anim.leave(w[1].toLong(), r)
            }
            "revive" -> {
                range(w[2].toInt(), w[3].toInt()).forEach { it.leaving = false }
                anim.revive(w[1].toLong())
            }
            "gone" -> gone(nodes.getValue(w[1].toInt()))
            "screens" -> expect(screens.live().map { it.id }, w.drop(1).map { it.toInt() })
            "groups" -> expect(screens.groups().joinToString(" | ") { g -> g.joinToString(" ") { it.id.toString() } }, w.drop(1).joinToString(" "))
            "tabs" -> expect(screens.tabs().map { it.id }, w.drop(1).map { it.toInt() })
            "selected" -> expect(screens.selected(), w[1].toInt())
            "close" -> expect(screens.closeCount(nodes.getValue(w[1].toInt()).key), w[2].toInt())
            "gesture" -> if (w[1] == "start") gesture = screens.gestureStart() else expect(if (screens.gestureEnd(gesture)) "sent" else "ignored", w[2])
            "event" -> expect(if (screens.dropped(nodes.getValue(w[1].toInt()))) "dropped" else "sent", w[2])
            // GP4: the dialog that shows (A1), and where a Back goes first (A2).
            "dialog" -> expect(screens.dialog()?.let { (it as StackCaseNode).id.toString() } ?: "none", w[1])
            "back" -> expect(screens.backToDialog()?.let { "dialog ${it.id}" } ?: "router", w.drop(1).joinToString(" "))
            "ended" -> screens.ended(nodes.getValue(w[1].toInt()).key)
            "end" -> player.end(w[1].toLong())
            "time" -> {
                now = w[1].toLong()
                anim.tick(now)
            }
            "turn" -> queue.removeFirstOrNull().let { q ->
                if (q == null) errors.add("$name: `$l`: no queued turn") else if (anim.takeLeft(q.first, q.second)) turns += 1
            }
            "reduced" -> anim.reduced = w[1] == "on"
            "queued" -> expect(queue.size, w[1].toInt())
            "background" -> anim.setBackground(w[1] == "on")
            "agree" -> expect(if (screens.disagreement(w[1].toInt()) == null) "ok" else "differs", w[2])
            else -> errors.add("$name: `$l`: unknown command")
        }
    }

    fun finish() {
        if (plays != expectPlays) errors.add("$name: play log\n  got:  ${plays.joinToString("\n        ")}\n  want: ${expectPlays.joinToString("\n        ")}")
        if (reasons != expectReasons) errors.add("$name: reason log: got $reasons, want $expectReasons")
    }
}

class StackCasesTest {
    @Test fun stackCases() {
        loadAnimLib()
        val specs = LinkedHashMap<String, String>()
        val errors = ArrayList<String>()
        var run: StackRun? = null
        var cases = 0
        fun close() {
            run?.let { it.finish(); errors.addAll(it.errors) }
        }
        for (l in File(REPO, "tests/mobile/nav/stack.cases").readLines()) {
            if (l.isEmpty() || l.startsWith("#")) continue
            val w = l.split(" ")
            when (w[0]) {
                "spec" -> specs[w[1]] = l.substring("spec ${w[1]} ".length)
                "case" -> {
                    close()
                    run = StackRun(w[1], specs)
                    cases += 1
                }
                ">" -> run!!.expectPlays.add(l.substring(2))
                "!" -> run!!.expectReasons.add(l.substring(2))
                else -> run!!.line(l)
            }
        }
        close()
        assertTrue("cases in the file: $cases", cases >= 19)
        assertEquals(errors.joinToString("\n"), 0, errors.size)
    }
}
