package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class SafeAreaTest {
    // A phone on its side: the camera at the left takes 113 px.
    private val camera = intArrayOf(113, 0, 0, 0)

    private fun grow(l: Int, t: Int, r: Int, b: Int, insets: IntArray = camera) =
        SafeArea.grow(intArrayOf(l, t, r, b), insets, 2244, 1008).joinToString(" ")

    @Test fun aBoxAtTheSafeEdgeReachesTheEdgeOfTheWindow() {
        assertEquals("113 0 0 0", grow(113, 0, 2244, 1008))
        assertEquals("113 60 40 21", grow(113, 60, 2204, 987, intArrayOf(113, 60, 40, 21)))
    }

    @Test fun aBoxAwayFromTheEdgeStaysAsItIs() {
        assertEquals("0 0 0 0", grow(114, 0, 2244, 900))
        // A menu above the game: only the sides and the bottom touch the edge.
        assertEquals("113 0 0 21", grow(113, 200, 2244, 987, intArrayOf(113, 60, 0, 21)))
    }

    @Test fun aBoxThatIsPartlyOutsideReachesTheEdgeToo() {
        assertEquals("50 0 0 0", grow(50, 0, 2244, 1008))
        assertEquals("0 0 0 0", grow(-20, 0, 2300, 1008))
    }

    @Test fun aWindowWithNoInsetsChangesNothing() {
        assertEquals("0 0 0 0", grow(0, 0, 2244, 1008, IntArray(4)))
    }
}
