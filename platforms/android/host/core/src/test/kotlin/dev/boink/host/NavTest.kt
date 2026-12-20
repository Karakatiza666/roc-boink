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

    override fun navBack() = if (entries.size == 1) 0 else if (held) 2 else 1
    override fun ask(): ByteArray? = asks.removeFirstOrNull()
}

class NavTest {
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
        assertEquals(listOf("start", "push /a", "push /b", "go -1", "go -1"), e.calls)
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
        assertEquals(listOf("start", "push /a", "push /b?x=1"), e.calls)
        assertEquals(listOf("/", "/a", "/b?x=1"), e.entries)
        // Nothing saved: nothing pushed.
        val (h2, e2) = host()
        h2.restore(emptyList())
        h2.restore(listOf("/"))
        assertEquals(listOf("start"), e2.calls)
        assertEquals(0, h2.back)
    }

    @Test fun aReplacedFirstEntryIsSavedButNotRestored() {
        // The app replaced the URL of its first entry: the host knows it and saves it.
        val (h, e) = host()
        e.asks.add(byteArrayOf(2) + "0\n/home?tab=2".toByteArray())
        h.call("probe") { 1 }
        h.restore(listOf("/", "/a"))
        assertEquals(listOf("/home?tab=2", "/a"), h.stack)
        // A new process starts at its own first URL and pushes the rest: the replaced URL is lost (design 8.4, "The first entry after a restore").
        val (h2, e2) = host()
        h2.restore(h.stack)
        assertEquals(listOf("start", "push /a"), e2.calls)
        assertEquals(listOf("/", "/a"), e2.entries)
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
