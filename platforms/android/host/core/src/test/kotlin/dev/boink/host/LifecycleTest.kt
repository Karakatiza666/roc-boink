// Lifecycle and turn protocol: create, mount, rotation, stop, dispose, recreate; FIFO, threads, halts (risk 4).
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class LifecycleTest {
    @Test fun mountOnceAndRotationKeepsIdentity() {
        val (h, e) = fixtureHost()
        val activity1 = Any()
        h.attach(activity1)
        val button = h.mirror.node(Fixture.BUTTON)!!
        val label = h.mirror.node(Fixture.LABEL)!!.name
        // Rotation: the Activity goes, a new one takes the same session: no start, no turn.
        h.detach(activity1)
        val activity2 = Any()
        h.attach(activity2)
        assertSame(button, h.mirror.node(Fixture.BUTTON))
        assertEquals(label, h.mirror.node(Fixture.LABEL)!!.name)
        assertEquals(listOf("start"), e.calls)
        assertEquals(1, h.turns)
        try {
            h.start()
            fail("a second start")
        } catch (_: IllegalStateException) {}
    }

    @Test fun aNewScreenTakesOverBeforeTheOldOneDetaches() {
        val (h, e) = fixtureHost()
        h.attach("one")
        // Android (A9, FLAG_ACTIVITY_CLEAR_TASK): the new Activity's onCreate, then the old one's onDestroy.
        h.attach("two")
        h.detach("one")
        assertTrue(h.attached)
        h.detach("two")
        assertFalse(h.attached)
        assertEquals(listOf("start"), e.calls)
    }

    @Test fun shutdownIsTerminalAndRecreateIsAFreshMount() {
        val (h, e) = fixtureHost()
        val button = h.mirror.node(Fixture.BUTTON)!!
        h.shutdown()
        h.shutdown()
        assertEquals(1, e.deinits)
        assertFalse(h.event(button, "click", ByteArray(0)))
        assertEquals(listOf("start"), e.calls)
        try {
            h.attach("screen")
            fail("attach after shutdown")
        } catch (_: IllegalStateException) {}
        // A new process: a new Host and a new start mount the tree again (no handle kept).
        val (h2, e2) = fixtureHost()
        assertEquals(listOf("start"), e2.calls)
        assertEquals(1, h2.turns)
        assertNotSame(button, h2.mirror.node(Fixture.BUTTON))
        assertTrue(h.terminated)
    }

    @Test fun entriesOffTheMainThreadFail() {
        var main = true
        val e = ScriptEngine()
        e.batches.add(Fixture.mount())
        val h = Host(e, { 0L }, isMain = { main })
        h.start()
        main = false
        try {
            h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
            fail("an event off the main thread")
        } catch (_: IllegalStateException) {}
        assertEquals(listOf("start"), e.calls)
    }

    @Test fun callbacksDuringATurnQueueInOrderWithoutReentry() {
        val (h, e) = fixtureHost()
        val button = h.mirror.node(Fixture.BUTTON)!!
        val field = h.mirror.node(Fixture.FIELD)!!
        var once = true
        // An engine callback (a log flush, a UI event) posts two turns while the engine runs.
        e.onEntry = {
            if (once) {
                once = false
                h.event(field, "input", "a".toByteArray())
                h.event(button, "click", "second".toByteArray())
            }
        }
        h.event(button, "click", "first".toByteArray())
        assertEquals(0, e.reentered)
        assertEquals(listOf("start", "dispatch 0 0 first", "dispatch 0 1 a", "dispatch 0 0 second"), e.calls)
    }

    @Test fun aBatchIsAppliedWhenTheEntryReturnsZero() {
        val (h, e) = fixtureHost()
        e.result = 0
        e.batches.add(Ops().text(Fixture.LABEL, "zero"))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        assertEquals("zero", h.mirror.node(Fixture.LABEL)!!.name)
    }

    @Test fun aMalformedBatchHaltsAndPublishesNothing() {
        val (h, e) = fixtureHost()
        val label = h.mirror.node(Fixture.LABEL)!!
        // A good write, then a record with no node: the whole batch is not published.
        e.batches.add(Ops().text(Fixture.LABEL, "half").text(999, "x"))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        assertNotNull(h.halted)
        assertEquals("0", label.name)
        assertFalse(h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0)))
        assertEquals(2, e.calls.size)
    }

    @Test fun anEventForANodeThatWentIsDropped() {
        val (h, e) = fixtureHost()
        h.attach(this)
        val row = run {
            e.batches.add(Fixture.row(Ops(), 100, 7))
            h.call("mount row") { it.dispatch(0, 0, ByteArray(0)) }
            h.mirror.node(100)!!
        }
        // The row's click is queued behind a turn that removes the row and mounts a new row on the same handle.
        e.onEntry = { if (it == "dispatch 0 0 x") h.event(row, "click", ByteArray(0)) }
        e.batches.add(Fixture.row(Ops().remove(100, 100), 100, 8))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", "x".toByteArray())
        assertEquals(1, h.staleDrops)
        assertTrue(e.calls.none { it.startsWith("dispatch 7") || it.startsWith("dispatch 8") })
        assertTrue(h.mirror.node(100)!!.key != row.key)
    }

    @Test fun timersPauseWhenStoppedAndFireOnceOnResume() {
        var now = 1000L
        val (h, e) = fixtureHost { now }
        e.batches.add(Ops().timer(5, 100))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        assertEquals(1100L, h.nextDue())
        h.stop()
        now = 5000
        h.pump()
        assertTrue(e.calls.none { it.startsWith("timer") })
        h.resume()
        h.pump()
        assertEquals(listOf("timer 5 5000"), e.calls.filter { it.startsWith("timer") })
        assertNull(h.nextDue())
    }

    @Test fun aReplacedTimerQueuedBeforeItsReplacementIsDropped() {
        var now = 1000L
        val (h, e) = fixtureHost { now }
        e.batches.add(Ops().timer(5, 10).timer(6, 10))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        // The timers come due while a turn runs: both deliveries queue; that turn replaces timer 6.
        now = 2000
        e.onEntry = { if (it.startsWith("dispatch 0 0 x")) h.pump() }
        e.batches.add(Ops().timer(6, 500))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", "x".toByteArray())
        assertEquals(listOf("timer 5 2000"), e.calls.filter { it.startsWith("timer") })
        assertEquals(2500L, h.nextDue())
    }

    @Test fun eventsGoToTheNearestNodeWithThatEvent() {
        val e = ScriptEngine()
        // form (submit, handler 0) > button (click, handler 1) > text
        e.batches.add(
            Ops().template(1, 3, 2).proto(Wire.ELEMENT, Wire.NONE, name = "form").proto(Wire.ELEMENT, 0, name = "button").proto(Wire.TEXT_NODE, 1, name = "Add")
                .handler(0, 0, "submit").handler(1, 1, "click").clone(1, 1, Wire.NONE, 0),
        )
        val h = Host(e, { 0L })
        h.start()
        val button = h.mirror.node(2)!!
        assertTrue(h.event(h.mirror.node(3)!!, "click", ByteArray(0)))
        assertTrue(h.event(button, "submit", ByteArray(0)))
        assertFalse(h.event(button, "input", ByteArray(0)))
        assertEquals(listOf("start", "dispatch 0 1 ", "dispatch 0 0 "), e.calls)
    }
}
