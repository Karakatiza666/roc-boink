// The blend rule of a Track (docs/MOBILE_ANIMATION_DESIGN.md 6.1): v = v + (to - v) * progress, the oldest play first.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TrackTest {
    private class P(to: FloatArray, mask: Int, var p: Float = 0f) : Piece(to, mask) {
        override val progress get() = p
    }

    private fun one(to: Float, p: Float = 0f) = P(floatArrayOf(to), 1, p)

    private fun same(want: Float, got: Float, why: String) = assertEquals(why, want, got, 1e-5f)

    @Test fun oneAndTwoPlaysBlend() {
        val t = Track(floatArrayOf(0f))
        val a = one(100f, 0.5f)
        t.add(a)
        same(50f, t.value(0), "one play")
        val b = one(20f, 0.25f)
        t.add(b)
        // 50 + (20 - 50) * 0.25: not 50 + (20 - 100) * 0.25, the sum of the deltas.
        same(42.5f, t.value(0), "a second play blends")
        same(20f, t.target[0], "target")
    }

    @Test fun noJumpAtTheStartOfAPlay() {
        val t = Track(floatArrayOf(0f))
        val a = one(100f, 0.3f)
        t.add(a)
        val before = t.value(0)
        t.add(one(-40f, 0f))
        same(before, t.value(0), "a new play starts where the old one is drawn")
    }

    @Test fun aShortPlayOverALongOneEndsWithoutAJump() {
        val t = Track(floatArrayOf(0f))
        val long = one(100f, 0.4f)
        val short = one(10f, 0.9999f)
        t.add(long)
        t.add(short)
        val before = t.value(0)
        short.p = 1f
        same(10f, t.value(0), "at its end the short play is its target, whatever runs below")
        t.done(short)
        same(10f, t.value(0), "no jump when the short play leaves the list")
        assertTrue("the long play is not drawn", t.pieces.isEmpty())
        same(10f, t.base[0], "the value below")
        assertTrue(before != 0f)
        long.p = 0.7f
        same(10f, t.value(0), "the long play goes on below and shows nothing")
    }

    @Test fun theOldestEndingMovesTheBase() {
        val t = Track(floatArrayOf(0f))
        val a = one(100f, 1f)
        val b = one(20f, 0.5f)
        t.add(a)
        t.add(b)
        same(60f, t.value(0), "before the end of the old play")
        t.done(a)
        same(60f, t.value(0), "after it")
        same(100f, t.base[0], "base")
        b.p = 1f
        t.done(b)
        same(20f, t.value(0), "at rest")
        assertTrue(t.pieces.isEmpty())
    }

    @Test fun aPlayThatTouchesSomeFieldsLeavesTheOthersAlone() {
        val t = Track(floatArrayOf(1f, 0f))
        val a = P(floatArrayOf(0f, 100f), 3, 0.5f)
        // The second play goes to dx 100 (it is there already), and only the opacity changes: mask 1.
        val b = P(floatArrayOf(0.25f, 100f), 1, 0.5f)
        t.add(a)
        t.add(b)
        same(0.375f, t.value(0), "opacity: blend of both")
        same(50f, t.value(1), "the other field goes on with its own play, at the same progress")
        a.p = 0.75f
        same(75f, t.value(1), "the other field is not pulled by the second play")
    }

    @Test fun anEndedPlayCoversOnlyItsFields() {
        val t = Track(floatArrayOf(1f, 0f))
        val a = P(floatArrayOf(0f, 100f), 3, 0.5f)
        val b = P(floatArrayOf(0.25f, 0f), 1, 1f)
        t.add(a)
        t.add(b)
        t.done(b)
        assertEquals("the old play stays for the other field", 1, t.pieces.size)
        same(0.25f, t.value(0), "field 0 is the target of the ended play")
        same(50f, t.value(1), "field 1 still has the old play")
        a.p = 1f
        t.done(a)
        same(0.25f, t.value(0), "field 0 after the end of the old play: not 0")
        same(100f, t.value(1), "field 1")
    }

    @Test fun aMoveInAMoveBlendsOnTheScreen() {
        // Screen coordinates: the item is at 0, then at 100, then at 160. A play to each place; the value is the offset from the place.
        val t = Track(floatArrayOf(0f))
        val a = P(floatArrayOf(0f), 1, 0f)
        t.shift(floatArrayOf(-100f))
        t.add(a)
        // Place moved by +100: the offset of the old place from the new one is -100. Drawn: -100 (still at the old place).
        same(-100f, t.value(0), "no jump at the first layout")
        a.p = 0.5f
        same(-50f, t.value(0), "half way")
        val b = P(floatArrayOf(0f), 1, 0f)
        t.shift(floatArrayOf(-60f))
        t.add(b)
        same(-110f, t.value(0), "second layout: no jump")
        b.p = 0.5f
        // On the screen: the first play goes from 0 to 100 (progress 0.5 = at 50), the second from 50 - ... blend gives 50 + (160 - 50) * 0.5 = 105, so offset -55.
        same(-55f, t.value(0), "blend on the screen")
    }

    @Test fun snapGivesTheRunningPlaysBack() {
        val t = Track(floatArrayOf(0f))
        val a = one(5f, 0.5f)
        t.add(a)
        val gone = t.snap(floatArrayOf(7f))
        assertEquals(listOf<Piece>(a), gone)
        same(7f, t.value(0), "value")
        same(7f, t.target[0], "target")
    }

    @Test fun aReferenceRuleAgreesForManyPlays() {
        // Random progress for 6 plays on 3 fields, each with a random mask; a part that is at 1 is taken out as the player does.
        val rnd = java.util.Random(7)
        repeat(200) {
            val base = FloatArray(3) { rnd.nextFloat() * 10 }
            val t = Track(base.copyOf())
            val all = ArrayList<P>()
            repeat(6) {
                val p = P(FloatArray(3) { rnd.nextFloat() * 10 }, 1 + rnd.nextInt(7), rnd.nextFloat())
                all.add(p)
                t.add(p)
            }
            fun reference(): FloatArray {
                val v = base.copyOf()
                for (p in all) for (i in 0 until 3) if (p.mask and (1 shl i) != 0) v[i] += (p.to[i] - v[i]) * p.p
                return v
            }
            // The masks of the pieces change when one ends, so the reference keeps the first masks.
            val masks = all.map { it.mask }
            val got = FloatArray(3) { t.value(it) }
            val want = reference()
            for (i in 0 until 3) same(want[i], got[i], "value $i")
            // One play ends: the track and the reference agree.
            val k = rnd.nextInt(6)
            all[k].p = 1f
            t.done(all[k])
            for (i in 0 until 3) same(reference()[i], t.value(i), "after the end of play $k, field $i, masks $masks")
        }
    }
}
