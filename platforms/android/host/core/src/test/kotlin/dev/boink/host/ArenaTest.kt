// Arena ownership: the mirror keeps copies; a reuse of the engine's buffers after the turn changes nothing (risk 4).
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class ArenaTest {
    @Test fun aBatchOwnsItsBytes() {
        val ops = Ops().text(7, "café 😀")
        val rec = ops.records()
        val arena = ops.arena()
        val b = Batch(rec, arena)
        rec.fill(0)
        arena.fill(0x41)
        assertEquals(Wire.TEXT, b.word(0, 0))
        assertEquals("café 😀", b.str(0, 7))
    }

    @Test fun reusedEngineBuffersDoNotChangeTheMirror() {
        val (h, e) = fixtureHost()
        e.batches.add(Ops().text(Fixture.LABEL, "kept").prop(Fixture.FIELD, 0, "value", "typed"))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        val before = h.mirror.state(0)
        // The engine writes its next batch into the same buffers (ScriptEngine.clear scribbles them too).
        e.ops().fill(0x7f)
        e.arena().fill(0x7f)
        assertEquals(before, h.mirror.state(0))
        assertEquals("kept", h.mirror.node(Fixture.LABEL)!!.name)
        assertEquals("typed", h.mirror.node(Fixture.FIELD)!!.attr("value"))
    }
}
