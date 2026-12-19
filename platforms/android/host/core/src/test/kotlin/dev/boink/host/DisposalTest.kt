// Compose disposal (PLAN.md risk 5): generation keys, list identity, hoisted edit state, outro completion on a fake clock.
package dev.boink.host

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DisposalTest {
    private var made = 0
    private val seen = HashMap<NodeKey, Int>()
    private val disposed = ArrayList<NodeKey>()

    // A node's view: a remembered object (transient UI state) and a disposal record.
    @Composable
    private fun View(n: Node) {
        val mine = remember { ++made }
        seen[n.key] = mine
        DisposableEffect(Unit) { onDispose { disposed.add(n.key) } }
        ForEachChild(n) { View(it) }
    }

    private fun click(h: Host) = h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))

    @Test fun aRecycledHandleGetsFreshRememberedState() {
        val (h, e) = fixtureHost()
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        Headless().use { ui ->
            ui.compose { View(h.mirror.root) }
            val old = h.mirror.node(100)!!.key
            val oldState = seen.getValue(old)
            // One batch removes row block 7 and mounts block 8 on the same handles.
            e.batches.add(Fixture.row(Ops().remove(100, 100), 100, 8))
            click(h)
            ui.settle()
            val now = h.mirror.node(100)!!.key
            assertNotEquals(old, now)
            assertNotEquals(oldState, seen.getValue(now))
            assertTrue(old in disposed)
        }
    }

    @Test fun movedRowsKeepTheirState() {
        val (h, e) = fixtureHost()
        e.batches.add(Fixture.row(Fixture.row(Fixture.row(Ops(), 100, 7), 110, 8), 120, 9))
        click(h)
        Headless().use { ui ->
            ui.compose { View(h.mirror.root) }
            val before = listOf(100, 110, 120).associateWith { seen.getValue(h.mirror.node(it)!!.key) }
            // The last row goes first (a keyed each reorder).
            e.batches.add(Ops().move(120, 120, 100))
            click(h)
            ui.settle()
            assertEquals(listOf(120, 100, 110), h.mirror.node(Fixture.LIST)!!.kids.map { it.id }.filter { it >= 100 })
            for (id in listOf(100, 110, 120)) assertEquals("row $id", before[id], seen.getValue(h.mirror.node(id)!!.key))
            assertTrue(disposed.isEmpty())
        }
    }

    @Test fun editStateOutlivesItsComposable() {
        val (h, e) = fixtureHost()
        val field = h.mirror.node(Fixture.FIELD)!!
        var shown by mutableStateOf(true)
        Headless().use { ui ->
            var edit: Edit? = null
            ui.compose { if (shown) edit = rememberEdit(h, field) }
            // The user types; the engine echoes the same value; the caret stays inside the text.
            e.batches.add(Ops().prop(Fixture.FIELD, 0, "value", "milk"))
            h.userEdit(field, "milk", 2, 2)
            assertEquals(2, edit!!.selStart)
            // Lazy eviction: the composable goes and comes back.
            shown = false
            ui.settle()
            shown = true
            ui.settle()
            assertEquals("milk", edit!!.text)
            assertEquals(2, edit!!.selStart)
            // A distinct value from the engine replaces the text and clamps the selection.
            e.batches.add(Ops().prop(Fixture.FIELD, 0, "value", "m"))
            click(h)
            assertEquals("m", edit!!.text)
            assertEquals(1, edit!!.selStart)
        }
    }

    @Test fun anExitEndsInOneLeftAfterItsPlay() {
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player)
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        e.batches.add(Ops().leave(7, 100, 100, 100))
        click(h)
        assertTrue(h.mirror.node(100)!!.leaving)
        assertEquals(false, h.event(h.mirror.node(100)!!, "click", ByteArray(0)))
        // The play runs: no left yet, however long it takes.
        assertEquals(1, player.running.size)
        assertTrue(e.calls.none { it.startsWith("left") })
        e.batches.add(Ops().remove(100, 100))
        player.endAll()
        player.endAll()
        assertEquals(listOf("left 7"), e.calls.filter { it.startsWith("left") })
        assertEquals(null, h.mirror.node(100))
    }

    @Test fun aReplacedBlockAndAMarkedItemLeaveOutOfTheFlow() {
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player)
        fun turn(o: Ops) = e.batches.add(o).also { click(h) }
        // A column with two slots: its anchors are 201 and 202.
        turn(Fixture.row(Fixture.row(Ops().template(4, 3).proto(Wire.ELEMENT, Wire.NONE, name = "column").proto(Wire.ANCHOR, 0).proto(Wire.ANCHOR, 0)
            .clone(4, 200, Fixture.ANCHOR, 20), 100, 7, 201), 110, 8, 201))
        // Nothing comes in its place: it stays in the flow. The same with a new node in the next slot.
        turn(Ops().leave(8, 110, 110, 110))
        turn(Ops().revive(110, 110, 8, 110))
        turn(Fixture.row(Ops().leave(8, 110, 110, 110), 120, 9, 202))
        assertEquals(emptySet<Int>(), player.out)
        // A new block beside it in its slot, also when another leaving one is between.
        turn(Fixture.row(Ops().leave(7, 100, 100, 100), 130, 10, 201))
        assertEquals(setOf(100), player.out)
        // The old one comes back: it is in the flow, and the one that it replaces is out.
        turn(Ops().leave(10, 130, 130, 130).revive(100, 100, 7, 100))
        assertEquals(setOf(130), player.out)
        // An item with `animate:` leaves the flow with nothing in its place.
        turn(Ops().template(5, 1).proto(Wire.ELEMENT, Wire.NONE, 1, "row").attrdef(Wire.STATIC, 0, Anim.ANIMATE, Fixture.FADE).clone(5, 140, Fixture.ANCHOR, 11))
        turn(Ops().leave(11, 140, 140, 140))
        assertEquals(setOf(130, 140), player.out)
    }

    @Test fun aFlipMovesTheMarkedItemsBeforeItsAnchor() {
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player)
        e.batches.add(Ops().template(4, 3).proto(Wire.ELEMENT, Wire.NONE, name = "column").proto(Wire.ANCHOR, 0).proto(Wire.ANCHOR, 0)
            .template(5, 1).proto(Wire.ELEMENT, Wire.NONE, 1, "row").attrdef(Wire.STATIC, 0, Anim.ANIMATE, Fixture.FADE)
            .clone(4, 200, Fixture.ANCHOR, 20).clone(5, 140, 201, 7).clone(5, 150, 201, 8).clone(5, 160, 202, 9))
        click(h)
        // The order is the one after the batch, and an item of the next slot is not one of them.
        e.batches.add(Ops().rec(Wire.FLIP, 201).move(150, 150, 140))
        click(h)
        assertEquals(listOf(150, 140), player.moves)
    }

    @Test fun aReviveBeforeTheEndTakesTheLeftBack() {
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player)
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        e.batches.add(Ops().leave(7, 100, 100, 100))
        click(h)
        e.batches.add(Ops().revive(100, 100, 7, 100))
        click(h)
        assertEquals(false, h.mirror.node(100)!!.leaving)
        player.endAll()
        assertTrue(e.calls.none { it.startsWith("left") })
    }

    @Test fun aReviveBeforeAQueuedLeftDropsIt() {
        val (h, e) = fixtureHost()
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        h.reducedMotion = true
        // Turn A leaves (reduced motion: its left is queued); a callback queued turn B before it, and B revives.
        var once = true
        e.onEntry = { if (once && it.startsWith("dispatch 0 0 a")) { once = false; h.event(h.mirror.node(Fixture.BUTTON)!!, "click", "b".toByteArray()) } }
        e.batches.add(Ops().leave(7, 100, 100, 100))
        e.batches.add(Ops().revive(100, 100, 7, 100))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", "a".toByteArray())
        assertTrue(e.calls.none { it.startsWith("left") })
    }

    @Test fun exitsEndWithoutPlaysWhenStoppedOrRemoved() {
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player)
        e.batches.add(Fixture.row(Fixture.row(Ops(), 100, 7), 110, 8))
        click(h)
        e.batches.add(Ops().leave(7, 100, 100, 100))
        click(h)
        // onStop: nobody sees the exit; it ends now, with no play.
        h.stop()
        assertEquals(listOf("left 7"), e.calls.filter { it.startsWith("left") })
        h.resume()
        // A leaving row whose nodes a REMOVE of the engine takes still releases its block once.
        e.batches.add(Ops().leave(8, 110, 110, 110))
        click(h)
        e.batches.add(Ops().remove(110, 110))
        click(h)
        assertEquals(listOf("left 7", "left 8"), e.calls.filter { it.startsWith("left") })
    }

    @Test fun aChangeOfTheWallClockDoesNotMoveTheCut() {
        var wall = 1_000_000L
        var up = 0L
        val e = ScriptEngine()
        e.batches.add(Fixture.mount())
        val h = Host(e, { wall }, parser = FakeParser, player = FakePlayer(), uptime = { up })
        h.start()
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        e.batches.add(Ops().leave(7, 100, 100, 100))
        click(h)
        assertEquals(1_010_000L, h.nextDue())
        // The clock of the phone goes an hour on: the exit still has 9 s.
        wall += 3_600_000L
        up = 1000L
        h.pump()
        assertTrue(e.calls.none { it.startsWith("left") })
        assertEquals(wall + 9000L, h.nextDue())
        up = 10_000L
        h.pump()
        assertEquals(listOf("left 7"), e.calls.filter { it.startsWith("left") })
    }

    @Test fun aNodeUnderALeavingOneIsInert() {
        val (h, e) = fixtureHost(player = FakePlayer())
        val field = h.mirror.node(Fixture.FIELD)!!
        val top = generateSequence(field) { it.parent }.last { it.parent != null }
        assertTrue(top !== field)
        e.batches.add(Ops().leave(top.block, top.id, top.id, top.id))
        click(h)
        assertEquals(true, field.inert)
        val calls = e.calls.size
        assertEquals(false, h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0)))
        assertEquals(false, h.userEdit(field, "late", 4, 4))
        assertEquals("", h.edit(field).text)
        assertEquals(calls, e.calls.size)
    }

    @Test fun anExitThatDoesNotEndIsCutAfterTenSeconds() {
        var now = 1000L
        val player = FakePlayer()
        val (h, e) = fixtureHost(player = player, clock = { now })
        e.batches.add(Fixture.row(Ops(), 100, 7))
        click(h)
        e.batches.add(Ops().leave(7, 100, 100, 100))
        click(h)
        assertEquals(11_000L, h.nextDue())
        now = 10_999L
        h.pump()
        assertTrue(e.calls.none { it.startsWith("left") })
        now = 11_000L
        h.pump()
        assertEquals(listOf("left 7"), e.calls.filter { it.startsWith("left") })
        assertEquals(null, h.nextDue())
    }
}
