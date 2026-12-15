// Hardware dead keys and compose sequences: the pending accent combines with the next printable key.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DeadKeysTest {
    private val acute = 0x00B4 or DeadKeys.COMBINING_ACCENT
    private val grave = 0x0060 or DeadKeys.COMBINING_ACCENT

    // A small stand-in for KeyCharacterMap.getDeadChar.
    private fun dk() = DeadKeys { a, c ->
        when {
            a == 0x00B4 && c == 'e'.code -> 'é'.code
            a == 0x0060 && c == 'e'.code -> 'è'.code
            c == ' '.code -> a
            else -> 0
        }
    }

    @Test fun deadKeyThenLetterCombines() {
        val d = dk()
        assertNull(d.key(acute))
        assertEquals("é", d.key('e'.code))
        assertEquals("e", d.key('e'.code))
    }

    @Test fun noPairInsertsAccentThenCharacter() {
        val d = dk()
        assertNull(d.key(acute))
        assertEquals("´x", d.key('x'.code))
        assertEquals("x", d.key('x'.code))
    }

    @Test fun twoDeadKeysKeepTheFirstAsSpacingCharacter() {
        val d = dk()
        assertNull(d.key(acute))
        assertEquals("´", d.key(grave))
        assertEquals("è", d.key('e'.code))
    }

    @Test fun resetDropsThePendingAccent() {
        val d = dk()
        assertNull(d.key(acute))
        d.reset()
        assertEquals("e", d.key('e'.code))
    }

    @Test fun deadKeyThenSpaceGivesTheSpacingAccent() {
        val d = dk()
        assertNull(d.key(acute))
        assertEquals("\u00B4", d.key(' '.code))
    }

    @Test fun aPendingAccentDoesNotCrossToAnotherField() {
        val d = dk()
        d.field("a")
        assertNull(d.key(acute))
        d.field("b")
        assertEquals("e", d.key('e'.code))
    }

    @Test fun aPendingAccentGoesWhenItsFieldLosesTheFocus() {
        val d = dk()
        d.field("a")
        assertNull(d.key(acute))
        d.focusLeft("a")
        d.field("a")
        assertEquals("e", d.key('e'.code))
    }
}
