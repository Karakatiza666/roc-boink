package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class SurfacesTest {
    private val sent = ArrayList<String>()
    private val surfaces = Surfaces { name, window, w, h, what -> sent.add("$name $window $w $h $what") }

    private fun take() = sent.toList().also { sent.clear() }

    @Test fun aRotationGivesTheSameSurfaceANewWindow() {
        surfaces.made("pic", 1, 40, 20)
        surfaces.lost("pic", 1)
        surfaces.made("pic", 2, 20, 40)
        surfaces.sized("pic", 2, 20, 38)
        assertEquals(listOf("pic 1 40 20 0", "pic 0 0 0 0", "pic 2 20 40 0", "pic 2 20 38 1"), take())
    }

    @Test fun theOldWindowThatGoesLateDoesNotStopTheNewOne() {
        surfaces.made("pic", 1, 40, 20)
        surfaces.made("pic", 2, 20, 40)
        take()
        surfaces.sized("pic", 1, 5, 5)
        surfaces.lost("pic", 1)
        assertEquals(emptyList<String>(), take())
        surfaces.lost("pic", 2)
        assertEquals(listOf("pic 0 0 0 0"), take())
    }

    @Test fun theWindowOfAnElementThatIsGoneSendsNothing() {
        surfaces.made("pic", 1, 40, 20)
        surfaces.made("map", 3, 8, 8)
        take()
        surfaces.gone("pic")
        surfaces.lost("pic", 1)
        assertEquals(listOf("pic 0 0 0 2"), take())
        surfaces.lost("map", 3)
        assertEquals(listOf("map 0 0 0 0"), take())
    }

    @Test fun onlyTheRemovalOfTheElementTakesItAway() {
        val (h, e) = fixtureHost()
        val gone = ArrayList<String>()
        h.onSurfaceGone = { gone.add(it) }
        // A column with the surface, as one block.
        val page = Ops().template(9, 2)
            .proto(Wire.ELEMENT, Wire.NONE, name = "column")
            .proto(Wire.ELEMENT, 0, 1, "gpu-surface").attrdef(Wire.STATIC, 0, "name", "pic")
            .clone(9, 300, Fixture.ANCHOR, 5)
        e.batches.add(page)
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        assertEquals("gpu-surface", h.mirror.node(301)!!.tag)
        assertEquals(emptyList<String>(), gone)
        e.batches.add(Ops().remove(300, 300))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        assertEquals(listOf("pic"), gone)
    }
}
