// The poll of dev mode (`boink dev`): a swap batch is a turn of its own, the poll waits out a turn, 2 ends the app once.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DevPollTest {
    private class Dev : DevEngine {
        val calls = ArrayList<String>()
        var next = 0
        var error = ""
        /** As the engine: the records of a swap are in the op buffer when the poll gives 1. */
        var swap: () -> Unit = {}
        override fun devPoll(): Int {
            calls.add("poll")
            if (next == 1) swap()
            return next
        }
        override fun devSave(where: ByteArray) { calls.add("save ${where.size}") }
        override fun devError(): ByteArray = error.encodeToByteArray()
    }

    private val shown = ArrayList<String>()
    private var quits = 0

    private fun poll(h: Host, d: Dev) = DevPoll(h, d, shown::add) { quits += 1 }

    @Test fun aSwapIsATurnOfItsOwn() {
        val (h, e) = fixtureHost()
        val d = Dev()
        val p = poll(h, d)
        assertTrue(p.tick())
        assertEquals(1, h.turns)
        d.next = 1
        d.swap = {
            e.batches.add(Ops().text(Fixture.LABEL, "new markup"))
            e.timer(0, 0)
        }
        assertTrue(p.tick())
        assertEquals(2, h.turns)
        assertEquals("new markup", h.mirror.node(Fixture.LABEL)!!.name)
    }

    @Test fun thePollWaitsOutATurn() {
        val (h, _) = fixtureHost()
        val d = Dev().apply { next = 1 }
        val p = poll(h, d)
        var during = -1
        h.onTurn = { _, _ ->
            if (during < 0) {
                assertTrue(p.tick())
                during = d.calls.size
            }
        }
        h.call("any") { it.timer(0, 0) }
        assertEquals(0, during)
        assertTrue(d.calls.isEmpty())
        h.onTurn = { _, _ -> }
        p.tick()
        assertEquals(listOf("poll"), d.calls)
    }

    @Test fun theErrorIsShownOnceForEachText() {
        val (h, _) = fixtureHost()
        val d = Dev()
        val p = poll(h, d)
        p.tick()
        d.error = "boink: no"
        p.tick()
        p.tick()
        d.error = ""
        p.tick()
        assertEquals(listOf("boink: no", ""), shown)
    }

    @Test fun twoEndsTheAppOnce() {
        val (h, _) = fixtureHost()
        val d = Dev().apply { next = 2 }
        val p = poll(h, d)
        assertFalse(p.tick())
        assertFalse(p.tick())
        assertEquals(listOf("poll", "save 0"), d.calls)
        assertEquals(1, quits)
    }
}
