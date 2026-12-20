// The spec floats of boink_anim_parse through JNI, the sample twin, and the specs cache (docs/MOBILE_ANIMATION_DESIGN.md 7.3, 8, 10).
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnimTest {
    private fun num(x: Any?): Double = (x as Number).toDouble()

    private fun vectors(): List<Map<*, *>> = (MiniJson(File(REPO, "tests/mobile/anim/vectors.json").readText()).parse() as List<*>).map { it as Map<*, *> }

    @Test fun sampleTwinOfTheVectors() {
        var checked = 0
        for (v in vectors()) {
            val floats = (v["floats"] as? List<*>)?.map { num(it).toFloat() }?.toFloatArray() ?: continue
            val rows = v["at"] as? List<*> ?: continue
            // The vectors of a side `out` read the frames the other way round.
            if (v["side"] == "out") continue
            val flags = floats[0].toInt()
            // A curve has the easing of Anim.kt. A spring is Compose's (tests/android/anim.py): here only its ends.
            val curve = flags and 4 == 0
            val out = FloatArray(8)
            for (r in rows) {
                r as List<*>
                val ms = num(r[0])
                val want = (r[1] as List<*>).map { num(it) }
                val pos = if (curve) bezier(floats[5], floats[6], floats[7], floats[8], ((ms - floats[2]) / floats[1]).toFloat()).toDouble() else if (ms <= floats[2]) 0.0 else if (ms >= floats[1] + floats[2]) 1.0 else continue
                sample(floats, pos.toFloat(), out)
                for (k in 0 until 8) assertEquals("${v["name"]} at $ms field $k", want[k], out[k].toDouble(), 1e-4 * maxOf(1.0, Math.abs(want[k])))
                checked += 1
            }
        }
        assertTrue("$checked rows", checked > 100)
    }

    @Test fun aBezierNearADegenerateCubicHasAValue() {
        // The curve x = s (x1 = 1/3, x2 = 2/3), and the same curve moved: here the solver of Compose 1.9.4 throws or jumps.
        for (i in 0..1000) {
            val x = i / 1000f
            assertEquals(x, bezier(1f / 3, 1f / 3, 2f / 3, 2f / 3, x), 1e-6f)
            val y = bezier(1e-6f, -2f, 0.33333334f, -2f, x)
            assertTrue("$y at $x", y in -2f..1f)
            if (i == 998) assertEquals(0.991f, y, 1e-3f)
        }
    }

    @Test fun parseThroughJni() {
        loadAnimLib()
        var checked = 0
        for (v in vectors()) {
            val text = v["spec"] as? String ?: continue
            val ios = v["os"] == "ios"
            val r = BoinkEngine.animParse(text.toByteArray(), if (ios) 1 else 0)
            when {
                v["none"] != null -> assertNull(r)
                v["bad"] != null -> {
                    assertEquals(1, r!!.size)
                    assertEquals(v["bad"], BoinkEngine.animReason(r[0].toInt()).decodeToString())
                }
                v["floats"] != null -> {
                    val want = (v["floats"] as List<*>).map { num(it).toFloat() }
                    assertEquals(v["name"].toString(), want, r!!.toList())
                }
                else -> continue
            }
            checked += 1
        }
        assertTrue("$checked vectors", checked > 70)
        assertEquals("an unknown reason", BoinkEngine.animReason(-99).decodeToString())
    }

    @Test fun theLargestTextParsesOnASmallStack() {
        loadAnimLib()
        // 64 KiB with 64 frames: the parse takes 160 KiB of the stack of its thread; a JVM thread of 512 KiB has it.
        val sb = StringBuilder("keyframes duration=100 delay=0 easing=linear frames=")
        repeat(64) { sb.append("${it}%25{opacity:0.5}") }
        while (sb.length < 65536) sb.append(' ')
        var got: FloatArray? = null
        val t = Thread(null, { got = BoinkEngine.animParse(sb.toString().toByteArray(), 0) }, "small", 512 * 1024)
        t.start()
        t.join()
        assertEquals(10 + 9 * 65, got!!.size)
    }

    @Test fun theSpecsCacheIsBoundedAndTheLogHasAtMost64Texts() {
        var parses = 0
        val lines = ArrayList<String>()
        val specs = Specs({ parses += 1; Parsed.Bad(-1, "an empty spec") }, { lines.add(it) })
        repeat(300) { specs.directive("t$it") }
        assertEquals(300, parses)
        assertEquals(64, lines.size)
        specs.directive("t299")
        assertEquals(300, parses)
        // A pose text is not cached.
        specs.pose("p")
        specs.pose("p")
        assertEquals(302, parses)
        // Every text of 256 is gone when the cache is full: t0 parses again.
        specs.directive("t0")
        assertEquals(303, parses)
        assertEquals("anim: an empty spec: t0", lines[0])
    }

    @Test fun theLogLineClipsToEightyBytesAndMasksTheRest() {
        val lines = ArrayList<String>()
        Specs({ Parsed.Bad(-1, "x") }, { lines.add(it) }).directive("a\u00e9" + "b".repeat(100))
        assertEquals("anim: x: a??" + "b".repeat(77), lines[0])
    }

    @Test fun theBlockOfAnIntroIsTheBlockOfTheNodeAtD() {
        // The range starts at the row of block 7 (100); the record names block 8 by its base handle 110 (d). The first node is not the rule.
        val (h, e) = fixtureHost()
        e.batches.add(Fixture.row(Ops(), 100, 7))
        h.event(h.mirror.node(Fixture.BUTTON)!!, "click", ByteArray(0))
        val ops = Fixture.row(Ops(), 110, 8).intro(100, 110, 110)
        val a = h.mirror.apply(Batch(ops.records(), ops.arena()), 99)
        val intro = a.events.filterIsInstance<Ev.Intro>().single()
        assertEquals(8L, intro.block)
        assertEquals(listOf(100, 110), intro.range.map { it.id })
    }
}
