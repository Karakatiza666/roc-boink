// The lazy list (WN8): the LAZY record in the mirror, the plan of the items, the host's range, pin, range event and scroll asks.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LazyTest {
    private val none = "4294967295"

    /** The fixture with row blocks 1, 2 and 3 (bases 7, 9 and 11) in the list, and a LAZY record of a list of ten items. */
    private fun lazyHost(lazy: String = "0 3 $none 0 $none 3 2 2", rows: Int = 3): Pair<Host, ScriptEngine> {
        val e = ScriptEngine()
        var ops = Fixture.mount()
        for (i in 0 until rows) ops = Fixture.row(ops, 7 + 2 * i, 1L + i)
        e.batches.add(ops.rec(Wire.LAZY, 0, 0, Fixture.ANCHOR, 10, s1 = lazy))
        val h = Host(e, { 1000L })
        h.start()
        return h to e
    }

    private fun list(h: Host): Node = h.mirror.node(Fixture.LIST)!!

    @Test fun theLazyRecordSetsTheNumbersOfItsList() {
        val (h, _) = lazyHost()
        val lz = list(h).lazy
        assertNotNull(lz)
        lz!!
        assertEquals(listOf(10, 0, 3, Wire.NONE), listOf(lz.len, lz.start, lz.end, lz.pin))
        assertEquals(listOf(Wire.NONE, 3, 2, 2), listOf(lz.range, lz.initial, lz.overscan, lz.stripe))
        assertTrue(h.mirror.state(0).contains("\"lazy\":[[0,0,10,0,3,4294967295,0,4294967295,3,2,2]]"))
    }

    @Test fun aListWithNoLazyRecordHasNoPlan() {
        val (h, _) = fixtureHost()
        assertNull(list(h).lazy)
        assertEquals(0, lazyPlan(list(h)).count)
        assertTrue(!h.mirror.state(0).contains("\"lazy\""))
    }

    @Test fun aBadRecordHaltsTheSession() {
        val (h, _) = lazyHost(lazy = "5 2 0 0 0 0 0 0")
        assertNotNull(h.halted)
    }

    @Test fun theItemsAreTheMountedRowsAndPlaceholders() {
        val (h, _) = lazyHost()
        val plan = lazyPlan(list(h))
        assertEquals(10, plan.count)
        assertEquals(listOf(0, 1, 2), plan.rows.map { it.place })
        assertNotNull(plan.rowAt(1))
        assertNull(plan.rowAt(3))
        assertNull(plan.rowAt(9))
    }

    @Test fun aPinnedRowOutOfTheSliceKeepsItsPlace() {
        // The slice is the places 4 to 6; the third row is the pinned place 1.
        val (h, _) = lazyHost(lazy = "4 6 1 0 $none 3 2 2")
        val plan = lazyPlan(list(h))
        assertEquals(listOf(1, 4, 5), plan.rows.map { it.place })
        val (h2, _) = lazyHost(lazy = "4 6 8 0 $none 3 2 2")
        assertEquals(listOf(4, 5, 8), lazyPlan(list(h2)).rows.map { it.place })
    }

    @Test fun theViewAsksForTheRowsPastItsEdgesOnlyWhenTheyAreNotMounted() {
        val (h, e) = lazyHost()
        h.lazyView(list(h), 0, 1)
        // The places 0 to 3 and two more are wanted; [0, 3) has 0 to 2 and 1 + 2 = 3 is covered.
        assertEquals(listOf("start"), e.calls)
        h.lazyView(list(h), 6, 8)
        assertEquals("range 0 0 4 10 6", e.calls.last())
        assertEquals(2, e.calls.size)
        assertEquals(listOf(6, 8), listOf(list(h).lazy!!.shownFirst, list(h).lazy!!.shownEnd))
    }

    @Test fun theRangeEventGetsTheRowsInViewOnceForEachChange() {
        val (h, e) = lazyHost(lazy = "0 3 $none 0 5 3 2 2")
        // The SUB record of the range handler: block 0, index 5.
        e.batches.add(Ops().rec(Wire.SUB, Fixture.BUTTON - 1, 0, 5, s1 = "range", s2 = ""))
        h.call("sub") { it.timer(0, 0); 1 }
        h.lazyView(list(h), 0, 2)
        h.lazyView(list(h), 0, 2)
        h.lazyView(list(h), 1, 3)
        assertEquals(listOf("fire 0 5", "fire 0 5"), e.calls.filter { it.startsWith("fire") })
    }

    @Test fun theFocusOfARowPinsItAndTheFocusLeavingUnpinsIt() {
        val (h, e) = lazyHost()
        val field = h.mirror.node(Fixture.FIELD)!!
        // The text field of the fixture is not in the list: no pin.
        h.focused(field, true)
        assertEquals(listOf("start"), e.calls)
        // A control in the row of block 2.
        val row = list(h).kids.first { it.block == 2L }
        val text = row.kids.first()
        h.focused(text, true)
        assertEquals("pin 0 0 2", e.calls.last())
        h.focused(text, false)
        assertEquals("pin 0 0 4294967295", e.calls.last()) // Wire.NO_BLOCK
    }

    @Test fun aScrollAskFindsTheListAndTheKeyAndLeavesTheRequest() {
        val (h, e) = lazyHost()
        e.found = 7
        e.asks.add(byteArrayOf(6) + "#none\nk abc center".toByteArray())
        e.asks.add(byteArrayOf(6) + "list\ni 99 end".toByteArray())
        e.asks.add(byteArrayOf(6) + "list\nk abc center".toByteArray())
        h.call("turn") { it.timer(0, 0); 1 }
        // The first selector matches nothing, the second is an index past the end (clamped to 9), the third a key.
        val lz = list(h).lazy!!
        assertEquals("find 0 0 abc", e.calls.last())
        val request = lz.scroll
        assertNotNull(request)
        assertEquals(listOf(7, "center"), listOf(request!!.place, request.align))
        lz.scrolled(request)
        assertNull(lz.scroll)
    }
}
