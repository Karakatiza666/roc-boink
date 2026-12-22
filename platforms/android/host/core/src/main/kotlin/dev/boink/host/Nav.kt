// The host rules of the native stack with no container (docs/MOBILE_NAVIGATION_DESIGN.md 2.2: O1, O5, O6, O7; D2): which
// screens are live, whose a gesture is, which events are dropped, and the end of a screen's exit; and the dialog (GP4: A1 to
// A3): which one shows, where a Back goes, which events it drops. No Compose here: the
// container (NavDisplay) drives it. The Swift twin is platforms/ios/host/Core/Nav.swift; both run tests/mobile/nav/stack.cases.
package dev.boink.host

/** What the rules read of a node of the tree: the mirror node, or a node of a scripted case. */
interface StackNode : PlanNode {
    val tag: String

    /** A top node of a leaving block. */
    val leaving: Boolean

    /** The node around this one; null at the root. */
    val up: StackNode?
}

class Screens(private val root: StackNode, private val anim: Anim) {
    /** O1: the `screen` children of the `stack` that do not leave, in order: what the container shows, and nothing else. */
    fun live(): List<StackNode> = stack(root)?.let(::live) ?: emptyList()

    private fun live(stack: StackNode) = stack.kids.map { it as StackNode }.filter { it.tag == SCREEN && !it.leaving }

    // The first stack of the tree that does not leave; with tabs (T1), the stack of the selected tab.
    private fun stack(n: StackNode): StackNode? {
        if (n.leaving) return null
        if (n.tag == STACK) return n
        if (n.tag == TABS) return selectedTab(n)?.let { t -> t.kids.map { it as StackNode }.firstOrNull { it.tag == STACK && !it.leaving } }
        for (k in n.kids) stack(k as StackNode)?.let { return it }
        return null
    }

    private fun tabsNode(n: StackNode): StackNode? {
        if (n.leaving) return null
        if (n.tag == TABS) return n
        for (k in n.kids) tabsNode(k as StackNode)?.let { return it }
        return null
    }

    private fun selectedTab(tabs: StackNode): StackNode? = tabs.kids.map { it as StackNode }.firstOrNull { it.tag == TAB && it.attr(SELECTED) != null }

    /** NV11: the `tab` children of the `tabs` of the tree, in order; empty with no tabs. */
    fun tabs(): List<StackNode> = tabsNode(root)?.kids?.map { it as StackNode }?.filter { it.tag == TAB } ?: emptyList()

    /** NV11 (T1): the index of the selected tab (the attribute `selected`), or -1 with no tabs or none selected. */
    fun selected(): Int = tabs().indexOfFirst { it.attr(SELECTED) != null }

    /** The screen on top, or null with no stack. */
    fun top(): StackNode? = live().lastOrNull()

    /** O7: [node] is in a screen that is covered or leaves; the host drops its events. */
    fun blocked(node: StackNode): Boolean {
        var n: StackNode? = node
        while (n != null) {
            if (n.leaving) return true
            val up = n.up
            if (n.tag == SCREEN && up?.tag == STACK && live(up).lastOrNull()?.key != n.key) return true
            // T2: a node in a tab that is not selected (its stack is not shown).
            if (n.tag == TAB && up?.tag == TABS && n.attr(SELECTED) == null) return true
            n = up
        }
        return false
    }

    /**
     * GP4 (A1): the `dialog` that shows: the last one of the tree that is not in a leaving block, a covered screen or a tab
     * that is not selected (O7); null with none. One dialog shows at a time, over all screens, sheets and covers.
     */
    fun dialog(): StackNode? = lastDialog(root)

    private fun lastDialog(n: StackNode): StackNode? {
        for (k in n.kids.asReversed()) lastDialog(k as StackNode)?.let { return it }
        return if (n.tag == DIALOG && !blocked(n)) n else null
    }

    /**
     * GP4 (A2): where a Back goes first (the system Back, a gesture, the Back of a bar, the close of a sheet): the dialog that
     * shows, as its `close`. Null: no dialog shows, and the Back goes to the stack rules and the router (O5, M2, the guards).
     */
    fun backToDialog(): NodeKey? = dialog()?.key

    /** GP4 (A3): O7, and while a dialog shows, each node that is not in it: the dialog is modal. The host drops its events. */
    fun dropped(node: StackNode): Boolean {
        if (blocked(node)) return true
        val d = dialog() ?: return false
        var n: StackNode? = node
        while (n != null) {
            if (n.key == d.key) return false
            n = n.up
        }
        return true
    }

    /** O5: a Back gesture (or a press of the bar's Back) starts: the screen that it belongs to, or null with nothing under the top. */
    fun gestureStart(): NodeKey? = live().takeIf { it.size > 1 }?.last()?.key

    /** O5: the gesture that started on [screen] completed: true when the host must send the Back; false when another screen is on top now. */
    fun gestureEnd(screen: NodeKey?): Boolean = screen != null && top()?.key == screen

    /**
     * A container shows the screens: from now an exit `screen` waits for [ended] (O6). [transitionMs] is the longest transition
     * of the container; an end that is not reported 1 s after it is made up. Exits that wait for a former container end now.
     * The result names this container for [detach].
     */
    fun attach(transitionMs: Long = TRANSITION_MS): Int {
        anim.endScreens()
        anim.transitionMs = transitionMs
        anim.container = true
        return ++container
    }

    private var container = 0

    /**
     * The container [of] goes (a rotation, the Activity ends): each screen that waits for it gets its `left` now. Nothing
     * happens when a newer container attached: the old Activity can be destroyed after the new one composed.
     */
    fun detach(of: Int = container) {
        if (of != container) return
        anim.container = false
        anim.transitionMs = null
        anim.endScreens()
    }

    /** O6: the container says that the transition of the leaving screen [screen] ended (`onPop`). Again, or for another node, it does nothing. */
    fun ended(screen: NodeKey) = anim.screenEnded(screen)

    /** NV8: how the screen [n] opens: `push`, `sheet`, `half-sheet` or `cover` (attribute `present`; M5: the container reads it at the mount). */
    fun present(n: StackNode): String = n.attr(PRESENT)?.takeIf { it in MODALS } ?: PUSH

    /**
     * M1: the live screens cut before each screen that opens as a sheet or a cover, except the first one. The first group is
     * the stack; each next group is one sheet or cover, with its own stack.
     */
    fun groups(): List<List<StackNode>> {
        val out = ArrayList<ArrayList<StackNode>>()
        for ((i, s) in live().withIndex()) {
            if (i == 0 || present(s) != PUSH) out.add(ArrayList())
            out.last().add(s)
        }
        return out
    }

    /**
     * M2, M3: the close of the modal [screen] (a drag down, a tap on the scrim, the close of the host) goes back this many
     * entries: from the screen to the top. 0 when the screen is not live (it left already), is the first one or is a push.
     */
    fun closeCount(screen: NodeKey): Int {
        val s = live()
        val i = s.indexOfFirst { it.key == screen }
        return if (i <= 0 || present(s[i]) == PUSH) 0 else s.size - i
    }

    /** D2: the live screens and the [entries] of the history must be the same number; the text of the log line when they are not. */
    fun disagreement(entries: Int): String? {
        val n = stack(root)?.let { live(it).size } ?: return null
        return if (n == entries) null else "stack: $n live screens, $entries history entries"
    }

    companion object {
        const val STACK = "stack"
        const val TABS = "tabs"
        const val TAB = "tab"
        const val SELECTED = "selected"
        const val SCREEN = "screen"
        const val PRESENT = "present"
        const val DIALOG = "dialog"
        const val PUSH = "push"
        val MODALS = listOf("sheet", "half-sheet", "cover")

        /** The default transition of Navigation 3. */
        const val TRANSITION_MS = 700L
    }
}
