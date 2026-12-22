// The system Back of a routed app (NV3): what the host asks of the engine, and what it keeps for a new process.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** An engine with a router of its own: `entries` are the URLs, `held` makes the Back of the top entry a held one. */
class NavEngine : Engine {
    val calls = ArrayList<String>()
    val entries = arrayListOf("/")
    var held = false
    val asks = ArrayDeque<ByteArray>()

    override fun start(flags: ByteArray, options: Int) { calls.add("start") }
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = 1
    override fun fire(block: Long, sub: Int, data: ByteArray) = 1
    override fun timer(id: Int, now: Long) = 1
    override fun left(block: Long) = 1
    override fun ops() = ByteArray(0)
    override fun arena() = ByteArray(0)
    override fun clear() {}
    override fun deinit() {}

    override fun navGo(n: Int): Int {
        calls.add("go $n")
        if (held) return 1
        val to = entries.size - 1 + n
        if (n >= 0 || to < 0) return 0
        while (entries.size > to + 1) entries.removeAt(entries.size - 1)
        asks.add(byteArrayOf(3) + "$to\n${entries[to]}".toByteArray())
        return 1
    }

    override fun navPush(url: ByteArray) {
        calls.add("push ${url.decodeToString()}")
        entries.add(url.decodeToString())
        asks.add(byteArrayOf(1) + "${entries.size - 1}\n${url.decodeToString()}".toByteArray())
    }

    override fun navReplace(url: ByteArray) {
        calls.add("replace ${url.decodeToString()}")
        if (entries.last() == url.decodeToString()) return
        entries[entries.size - 1] = url.decodeToString()
        asks.add(byteArrayOf(2) + "${entries.size - 1}\n${url.decodeToString()}".toByteArray())
    }

    override fun navBack() = if (entries.size == 1) 0 else if (held) 2 else 1
    override fun ask(): ByteArray? = asks.removeFirstOrNull()
}

/** NV11: an engine with tabs (roots `/` and `/p`): one list for each tab; a tab ask (7) at the start and at each change. */
class TabEngine : Engine {
    val calls = ArrayList<String>()
    val lists = hashMapOf(0 to arrayListOf("/"))
    var active = 0
    val asks = ArrayDeque<ByteArray>(listOf(byteArrayOf(7) + "0\n/".toByteArray()))

    override fun start(flags: ByteArray, options: Int) { calls.add("start") }
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = 1
    override fun fire(block: Long, sub: Int, data: ByteArray) = 1
    override fun timer(id: Int, now: Long) = 1
    override fun left(block: Long) = 1
    override fun ops() = ByteArray(0)
    override fun arena() = ByteArray(0)
    override fun clear() {}
    override fun deinit() {}
    private val list get() = lists.getValue(active)

    override fun navTab(k: Int): Int {
        calls.add("tab $k")
        if (k == active || k > 1) return 0
        active = k
        lists.getOrPut(k) { arrayListOf(if (k == 0) "/" else "/p") }
        asks.add(byteArrayOf(7) + "$k\n${list.last()}".toByteArray())
        return 1
    }

    override fun navGo(n: Int): Int {
        calls.add("go $n")
        if (list.size == 1) return if (active != 0) navTab(0) else 0
        list.removeAt(list.size - 1)
        asks.add(byteArrayOf(3) + "${list.size - 1}\n${list.last()}".toByteArray())
        return 1
    }

    override fun navPush(url: ByteArray) {
        calls.add("push ${url.decodeToString()}")
        list.add(url.decodeToString())
        asks.add(byteArrayOf(1) + "${list.size - 1}\n${url.decodeToString()}".toByteArray())
    }

    override fun navReplace(url: ByteArray) {
        calls.add("replace ${url.decodeToString()}")
        if (list.last() == url.decodeToString()) return
        list[list.size - 1] = url.decodeToString()
        asks.add(byteArrayOf(2) + "${list.size - 1}\n${url.decodeToString()}".toByteArray())
    }

    override fun navBack() = if (list.size > 1 || active != 0) 1 else 0
    override fun ask(): ByteArray? = asks.removeFirstOrNull()
}

class NavTest {
    @Test fun tabsKeepAStackForEachTabAndANewProcessRestoresEachTab() {
        val e = TabEngine()
        val h = Host(e, { 0L })
        h.start()
        h.call("probe") { 1 }
        h.call("push") { it.navPush("/a".toByteArray()); 1 }
        assertTrue(h.selectTab(1))
        h.call("push") { it.navPush("/p/x".toByteArray()); 1 }
        assertEquals(listOf("\ttabs 1", "\ttab 0", "", "/a", "\ttab 1", "/p", "/p/x"), h.stack)
        // Back at the root of the second tab selects the first one, as a Back of the router.
        assertTrue(h.systemBack())
        assertTrue(h.systemBack())
        assertEquals(listOf("\ttabs 0", "\ttab 0", "", "/a", "\ttab 1", "/p"), h.stack)
        // A new process: each tab with its entries, then the active tab.
        val e2 = TabEngine()
        val h2 = Host(e2, { 0L })
        h2.start()
        h2.call("probe") { 1 }
        h2.restore(listOf("\ttabs 1", "\ttab 0", "/", "/a", "\ttab 1", "/p", "/p/x"))
        assertEquals(listOf("start", "tab 0", "replace /", "push /a", "tab 1", "replace /p", "push /p/x", "tab 1"), e2.calls)
        assertEquals(listOf("\ttabs 1", "\ttab 0", "", "/a", "\ttab 1", "/p", "/p/x"), h2.stack)
    }

    private fun host(e: NavEngine = NavEngine()): Pair<Host, NavEngine> {
        val h = Host(e, { 0L })
        h.start()
        return h to e
    }

    @Test fun backAtTheFirstEntryIsTheSystemsAndAsksNothing() {
        val (h, e) = host()
        assertEquals(0, h.back)
        assertFalse(h.systemBack())
        assertEquals(listOf("start"), e.calls)
    }

    @Test fun backGoesOneEntryBackAsATurnAndTheStateFollows() {
        val (h, e) = host()
        h.restore(listOf("/", "/a", "/b"))
        assertEquals(listOf("", "/a", "/b"), h.stack)
        assertEquals(1, h.back)
        val turns = h.turns
        assertTrue(h.systemBack())
        assertEquals(turns + 1, h.turns)
        assertEquals(listOf("", "/a"), h.stack)
        assertEquals(1, h.back)
        assertTrue(h.systemBack())
        assertEquals(listOf("/"), h.stack)
        assertEquals(0, h.back)
        // A quick second Back at the first entry is the system's: no engine entry.
        assertFalse(h.systemBack())
        assertEquals(listOf("start", "replace /", "push /a", "push /b", "go -1", "go -1"), e.calls)
        assertEquals(listOf("/"), e.entries)
    }

    @Test fun aHeldBackStillGoesToTheRouterAndStaysWhereItIs() {
        val (h, e) = host()
        h.restore(listOf("/", "/a"))
        e.held = true
        // The engine reads the guard after the turn: the state shows 2 once a turn ran.
        h.call("probe") { 1 }
        assertEquals(2, h.back)
        assertTrue(h.systemBack())
        assertTrue(h.systemBack())
        assertEquals(2, h.back)
        assertEquals(listOf("", "/a"), h.stack)
        assertEquals(2, e.calls.count { it == "go -1" })
    }

    @Test fun theBackCallbackFollowsTheStateInTheTurnThatChangesIt() {
        val (h, _) = host()
        val seen = ArrayList<Int>()
        h.onBack = { seen.add(it) }
        h.restore(listOf("/", "/a"))
        h.systemBack()
        // On at the first push, off at the pop, and no call for a push that changes nothing.
        assertEquals(listOf(1, 0), seen)
        assertFalse(h.systemBack())
        assertEquals(listOf(1, 0), seen)
    }

    @Test fun aSessionThatEndedTakesNoBack() {
        val (h, e) = host()
        h.restore(listOf("/", "/a"))
        h.shutdown()
        assertFalse(h.systemBack())
        assertFalse(e.calls.contains("go -1"))
    }

    @Test fun anAppWithNoRouterKeepsTheSystemsBack() {
        val e = ScriptEngine()
        e.batches.add(Fixture.mount())
        val h = Host(e, { 0L }, parser = FakeParser)
        h.start()
        assertEquals(0, h.back)
        assertFalse(h.systemBack())
        assertEquals(listOf("start"), e.calls)
    }

    @Test fun aNewProcessPushesTheSavedEntriesAfterTheFirstOne() {
        val (h, e) = host()
        h.restore(listOf("/", "/a", "/b?x=1"))
        assertEquals(listOf("start", "replace /", "push /a", "push /b?x=1"), e.calls)
        assertEquals(listOf("/", "/a", "/b?x=1"), e.entries)
        // Nothing saved: nothing pushed.
        val (h2, e2) = host()
        h2.restore(emptyList())
        h2.restore(listOf("/"))
        assertEquals(listOf("start", "replace /"), e2.calls)
        assertEquals(0, h2.back)
    }

    @Test fun aReplacedFirstEntryIsRestored() {
        // The app replaced the URL of its first entry: the host knows it and saves it.
        val (h, e) = host()
        e.asks.add(byteArrayOf(2) + "0\n/home?tab=2".toByteArray())
        h.call("probe") { 1 }
        h.restore(listOf("/", "/a"))
        assertEquals(listOf("/home?tab=2", "/a"), h.stack)
        // A new process starts at its own first URL: the host puts the saved one back, then pushes the rest.
        val (h2, e2) = host()
        h2.restore(h.stack)
        assertEquals(listOf("start", "replace /home?tab=2", "push /a"), e2.calls)
        assertEquals(listOf("/home?tab=2", "/a"), e2.entries)
        assertEquals(listOf("/home?tab=2", "/a"), h2.stack)
        // A first entry that the router never announced is left as it is.
        val (h3, e3) = host()
        h3.restore(listOf("", "/a"))
        assertEquals(listOf("start", "push /a"), e3.calls)
    }

    @Test fun aLoadAskOpensTheUrl() {
        val (h, e) = host()
        val opened = ArrayList<String>()
        h.onOpen = { opened.add(it) }
        e.asks.add(byteArrayOf(4) + "https://example.com/x".toByteArray())
        h.call("probe") { 1 }
        assertEquals(listOf("https://example.com/x"), opened)
    }
}

/** A stack of two screens (blocks 6 and 7), each with a button (handler 0) and a text field (handler 1): the handles 3 to 5 and 6 to 8. */
private fun twoScreens(): Ops = Ops()
    .template(1, 2).proto(Wire.ELEMENT, Wire.NONE, name = "stack").proto(Wire.ANCHOR, 0)
    .template(2, 3, 2).proto(Wire.ELEMENT, Wire.NONE, 1, "screen").attrdef(Wire.STATIC, 0, "data-boink-out", "screen")
    .proto(Wire.ELEMENT, 0, name = "button").proto(Wire.ELEMENT, 0, 1, "text-field").attrdef(Wire.HOLE_PROP, 0, "value")
    .handler(1, 0, "click").handler(2, 1, "input")
    .clone(1, 1, Wire.NONE, 0)
    .clone(2, 3, 2, 6L)
    .clone(2, 6, 2, 7L)

/**
 * GP4: a stack of two screens (blocks 6 and 7, each a button with handler 0, the handles 3 to 5 and 6 to 8); the top one has a
 * dialog (block 9, handle 9, handler 0 close) with a button (handle 10, handler 1 click).
 */
private fun dialogOverScreens(): Ops = Ops()
    .template(1, 2).proto(Wire.ELEMENT, Wire.NONE, name = "stack").proto(Wire.ANCHOR, 0)
    .template(2, 3, 1).proto(Wire.ELEMENT, Wire.NONE, 1, "screen").attrdef(Wire.STATIC, 0, "data-boink-out", "screen")
    .proto(Wire.ELEMENT, 0, name = "button").proto(Wire.ANCHOR, 0)
    .handler(1, 0, "click")
    .template(3, 2, 2).proto(Wire.ELEMENT, Wire.NONE, name = "dialog").proto(Wire.ELEMENT, 0, name = "button")
    .handler(0, 0, "close").handler(1, 1, "click")
    .clone(1, 1, Wire.NONE, 0)
    .clone(2, 3, 2, 6L)
    .clone(2, 6, 2, 7L)
    .clone(3, 9, 8, 9L)

/** The script engine with a router that has an entry back: each navigation is recorded in [gone] and gives an empty batch. */
private class RouterScript(private val s: ScriptEngine) : Engine by s {
    val gone = ArrayList<Int>()
    private var nav = false

    override fun navBack() = 1
    override fun navGo(n: Int): Int {
        gone.add(n)
        nav = true
        return 1
    }
    override fun ops() = if (nav) ByteArray(0) else s.ops()
    override fun arena() = if (nav) ByteArray(0) else s.arena()
    override fun clear() {
        nav = false
        s.clear()
    }
}

class StackHostTest {
    private val engine = ScriptEngine()

    @Test fun aBackWhileADialogShowsIsItsCloseAndNotAPop() {
        val router = RouterScript(engine)
        engine.batches.add(dialogOverScreens())
        val h = Host(router, { 0L }, parser = FakeParser)
        h.start()
        assertEquals(9, h.screens.dialog()?.id)
        // A3: the dialog is modal: the button of the screen under it sends nothing, its own button does.
        assertFalse(h.event(h.at(7), "click", ByteArray(0)))
        assertTrue(h.event(h.at(10), "click", ByteArray(0)))
        engine.calls.clear()
        // A2: each Back (the system's, a gesture, the close of a sheet) is the close of the dialog, and no navigation.
        assertTrue(h.systemBack())
        assertTrue(h.gestureEnd(h.gestureStart()))
        assertFalse(h.closeModal(h.at(6).key))
        assertEquals(listOf("dispatch 9 0 ", "dispatch 9 0 ", "dispatch 9 0 "), engine.calls)
        assertEquals(emptyList<Int>(), router.gone)
        // The app takes the dialog away in its close: the next Back is the router's.
        engine.batches.add(Ops().remove(9, 9))
        assertTrue(h.systemBack())
        assertEquals(null, h.screens.dialog())
        assertTrue(h.systemBack())
        assertEquals(listOf(-1), router.gone)
        assertTrue(h.event(h.at(7), "click", ByteArray(0)))
    }

    private fun host(ops: Ops = twoScreens(), options: Int = 0): Host {
        engine.batches.add(ops)
        val h = Host(engine, { 0L }, parser = FakeParser)
        h.start(options = options)
        return h
    }

    private fun Host.at(id: Int): Node = mirror.node(id)!!

    @Test fun eventsOfACoveredScreenAreDropped() {
        val h = host()
        assertFalse(h.event(h.at(4), "click", ByteArray(0)))
        assertFalse(h.userEdit(h.at(5), "x", 1, 1))
        assertFalse(h.type(h.at(5), "x"))
        // The text of a covered field is not changed either.
        assertEquals("", h.edit(h.at(5)).text)
        assertTrue(h.event(h.at(7), "click", ByteArray(0)))
        assertTrue(h.userEdit(h.at(8), "y", 1, 1))
        assertEquals(listOf("start", "dispatch 7 0 ", "dispatch 7 1 y"), engine.calls)
    }

    @Test fun aPopWaitsForTheContainerAndLeftComesOnce() {
        val h = host()
        h.screens.attach()
        engine.batches.add(Ops().leave(7L, 6, 6, 6))
        h.call("pop") { it.left(0); 1 }
        engine.calls.clear()
        val top = h.at(6).key
        assertEquals(listOf(3), h.screens.live().map { it.id })
        assertEquals(emptyList<String>(), engine.calls)
        h.screens.ended(top)
        h.screens.ended(top)
        assertEquals(listOf("left 7"), engine.calls)
    }

    @Test fun theDetachOfAFormerContainerLeavesTheNewOneAttached() {
        val h = host()
        val old = h.screens.attach()
        h.screens.attach()
        // The finished Activity goes after the new one composed: a pop still waits for the new container.
        h.screens.detach(old)
        engine.batches.add(Ops().leave(7L, 6, 6, 6))
        h.call("pop") { it.left(0); 1 }
        engine.calls.clear()
        assertEquals(emptyList<String>(), engine.calls)
        h.screens.ended(h.at(6).key)
        assertEquals(listOf("left 7"), engine.calls)
    }

    @Test fun aCompletedGestureSendsTheBackInTheSameCall() {
        val h = host()
        // The history has one entry back.
        val nav = NavEngine()
        nav.entries.add("/a")
        val g = Host(nav, { 0L })
        g.start()
        assertFalse("no screen: no gesture", g.gestureEnd(g.gestureStart()))
        val token = h.gestureStart()
        assertEquals(h.at(6).key, token)
        // With no router entry back the Back is the system's (systemBack).
        assertFalse(h.gestureEnd(token))
    }

    @Test fun aCheckBuildSaysWhenScreensAndEntriesDiffer() {
        val log = ArrayList<String>()
        engine.batches.add(twoScreens().template(3, 1).proto(Wire.SUB_NODE, Wire.NONE, name = "port").clone(3, 20, Wire.NONE, 0).rec(Wire.SUB, 20, c = 0, s1 = "port", s2 = "boink.nav"))
        val h = Host(engine, { 0L }, parser = FakeParser)
        h.onLog = { _, m -> log.add(m) }
        h.start(options = 1)
        assertEquals(listOf("check: stack: 2 live screens, 1 history entries"), log)
    }
}
