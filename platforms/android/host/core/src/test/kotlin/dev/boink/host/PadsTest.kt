// The gamepads as the engine gets them: held keys and axes of Android events in the bits of core `Controls`.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PadsTest {
    private val pads = Pads()
    private val sent = ArrayList<String>()

    private fun send(): String? {
        sent.clear()
        pads.send { ids, axes, count ->
            sent.add((0 until count).joinToString("; ") { i ->
                val l = ids.copyOfRange(i * 4, i * 4 + 4)
                "${l[0]} ${l[1]} ${l[2]} ${(l[3] and 0xffffffffL).toString(16)} f${l[3] shr 32 and 0xff} r${l[3] shr 40} ${axes.copyOfRange(i * 6, i * 6 + 6).joinToString(",")}"
            })
        }
        return sent.firstOrNull()
    }

    private fun axes(vararg v: Pair<Int, Float>): (Int) -> Float = { v.toMap()[it] ?: 0f }

    @Test fun nothingIsSentWithoutAGamepadAndTheLastOneIsTakenAway() {
        assertEquals(null, send())
        pads.add(7, 99, 0x054c, true)
        assertEquals("7 99 -1 0 f1 r1 0.0,0.0,0.0,0.0,0.0,0.0", send())
        pads.remove(7)
        assertEquals("", send())
        assertEquals(null, send())
    }

    @Test fun keysAndTheHatAreBits() {
        pads.add(7, 1, 0, false)
        assertTrue(pads.key(7, 96, true, 5))
        assertTrue(pads.key(7, 108, true, 6))
        assertTrue(pads.motion(7, 8, axes(Pads.AXIS_HAT_X to -1f, Pads.AXIS_HAT_Y to 1f)))
        assertEquals("7 1 8 6201 f4 r0 0.0,0.0,0.0,0.0,0.0,0.0", send())
        assertTrue(pads.key(7, 96, false, 9))
        assertTrue(pads.motion(7, 10, axes()))
        assertEquals("7 1 10 200 f4 r0 0.0,0.0,0.0,0.0,0.0,0.0", send())
        assertFalse(pads.key(7, 4, true, 11)) // BACK
        assertFalse(pads.key(8, 96, true, 11))
        assertFalse(pads.motion(8, 11, axes()))
    }

    @Test fun eitherPairOfTriggerAxesCounts() {
        pads.add(7, 1, 0, false)
        pads.motion(7, 1, axes(Pads.AXIS_X to 0.5f, Pads.AXIS_Y to -0.5f, Pads.AXIS_Z to 0.25f, Pads.AXIS_RZ to 1f, Pads.AXIS_BRAKE to 0.75f, Pads.AXIS_RTRIGGER to 1.5f))
        assertEquals("7 1 1 0 f4 r0 0.5,-0.5,0.25,1.0,0.75,1.0", send())
        pads.release()
        assertEquals("7 1 1 0 f4 r0 0.0,0.0,0.0,0.0,0.0,0.0", send())
    }

    @Test fun moreGamepadsThanTheEngineTakesAreLeftOut() {
        for (i in 0..Pads.MAX) pads.add(i, 1, 0, false)
        assertTrue(pads.has(Pads.MAX - 1))
        assertFalse(pads.has(Pads.MAX))
        assertEquals(Pads.MAX, send()!!.split("; ").size)
    }
}
