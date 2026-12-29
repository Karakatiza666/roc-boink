package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VirtualButtonsTest {
    private val sent = ArrayList<String>()
    private val buttons = VirtualButtons { finger, button, on, time -> sent += "$finger $button ${if (on) "down" else "up"} $time" }
    private val inner = Any()
    private val outer = Any()

    @Test
    fun theInnermostElementGetsTheFinger() {
        assertTrue(buttons.down(7, inner, 3, 10))
        assertFalse(buttons.down(7, outer, 4, 10))
        assertTrue(buttons.has(7, inner))
        assertFalse(buttons.has(7, outer))
        // The up comes to both of them.
        buttons.up(7, inner, 20)
        buttons.up(7, outer, 20)
        assertEquals(listOf("7 3 down 10", "7 3 up 20"), sent)
    }

    @Test
    fun twoFingersHoldOneButton() {
        buttons.down(1, inner, 5, 1)
        buttons.down(2, inner, 5, 2)
        buttons.up(1, inner, 3)
        assertTrue(buttons.has(2, inner))
        buttons.up(2, inner, 4)
        assertEquals(listOf("1 5 down 1", "2 5 down 2", "1 5 up 3", "2 5 up 4"), sent)
    }

    @Test
    fun anElementThatLeavesReleasesItsFingersOnly() {
        buttons.down(1, inner, 5, 1)
        buttons.down(2, outer, 6, 2)
        buttons.leave(inner)
        assertEquals(listOf("1 5 down 1", "2 6 down 2", "1 5 up -1"), sent)
        // The finger is free again.
        assertTrue(buttons.down(1, outer, 6, 3))
    }
}
