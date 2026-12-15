// Two key events inside one frame (A9): the hoisted edit state takes both, in order, with the caret.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class KeyBurstTest {
    private fun field(): Triple<Host, ScriptEngine, Node> {
        val (h, e) = fixtureHost()
        val n = h.mirror.node(Fixture.FIELD)!!
        e.batches.add(Ops().prop(Fixture.FIELD, 0, "value", "milk"))
        h.userEdit(n, "milk", 4, 4)
        return Triple(h, e, n)
    }

    @Test fun twoTypedCharactersStayInOrder() {
        val (h, _, n) = field()
        h.type(n, "a")
        h.type(n, "b")
        assertEquals("milkab", h.edit(n).text)
        assertEquals(6, h.edit(n).selStart)
    }

    @Test fun caretKeysAndATypedCharacterInOneFrame() {
        val (h, _, n) = field()
        // No recomposition between the events: each one starts from the caret the one before left.
        h.key(n, Host.EditKey.Home)
        h.key(n, Host.EditKey.Right)
        h.key(n, Host.EditKey.Right)
        h.type(n, "X")
        assertEquals("miXlk", h.edit(n).text)
        assertEquals(3, h.edit(n).selStart)
    }

    @Test fun deletionsInOneFrameAndTheEngineEcho() {
        val (h, _, n) = field()
        h.key(n, Host.EditKey.Backspace)
        h.key(n, Host.EditKey.Backspace)
        assertEquals("mi", h.edit(n).text)
        h.key(n, Host.EditKey.Left)
        h.key(n, Host.EditKey.Delete)
        assertEquals("m", h.edit(n).text)
        assertEquals(1, h.edit(n).selStart)
    }

    @Test fun aSurrogatePairMovesAsOneCharacter() {
        val (h, _, n) = field()
        h.userEdit(n, "a😀b", 4, 4)
        h.key(n, Host.EditKey.Left)
        h.key(n, Host.EditKey.Left)
        assertEquals(1, h.edit(n).selStart)
        h.key(n, Host.EditKey.Delete)
        assertEquals("ab", h.edit(n).text)
    }

    @Test fun eightForwardDeletesThenABackspaceInOneFrame() {
        val (h, _, n) = field()
        h.userEdit(n, "miXabcdefghlk", 3, 3)
        h.select(n, 3)
        repeat(8) { h.key(n, Host.EditKey.Delete) }
        h.key(n, Host.EditKey.Backspace)
        assertEquals("milk", h.edit(n).text)
        assertEquals(2, h.edit(n).selStart)
    }
}
