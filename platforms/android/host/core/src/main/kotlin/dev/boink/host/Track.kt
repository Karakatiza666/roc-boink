// The numbers of plays that overlap on one layer (docs/MOBILE_ANIMATION_DESIGN.md 4.1, 6.1): the blend rule of SwiftUI.
package dev.boink.host

/** One running play on a [Track]: it goes to [to] on the fields of [mask], and its [progress] goes from 0 to 1. */
abstract class Piece(val to: FloatArray, var mask: Int) {
    abstract val progress: Float
}

/**
 * Numbers that play together: the progress of an enter or an exit, the 8 fields of a pose, or the x and y of a move.
 * From the oldest play to the newest, `v = v + (to - v) * progress`, for each field in the mask of the play. The value
 * under the oldest play is [base]. When a play ends, its target is the value of its fields whatever runs below, so the
 * plays below it leave the drawing for these fields (their ends are not the business of the track) and [base] is the target.
 */
class Track(val base: FloatArray) {
    /** Where the track goes when no play stops: the target of the newest play for each field. */
    val target: FloatArray = base.copyOf()

    /** The running plays, the oldest first. */
    val pieces = ArrayList<Piece>(1)

    /** The drawn number [i]. */
    fun value(i: Int): Float {
        var v = base[i]
        val bit = 1 shl i
        for (k in pieces.indices) {
            val p = pieces[k]
            if (p.mask and bit != 0) v += (p.to[i] - v) * p.progress
        }
        return v
    }

    /** A new play, the newest. */
    fun add(p: Piece) {
        pieces.add(p)
        for (i in target.indices) if (p.mask and (1 shl i) != 0) target[i] = p.to[i]
    }

    /** The play [p] ended (or is cut): its fields are at its target now, and the plays below it do not show in them. */
    fun done(p: Piece) {
        val at = pieces.indexOf(p)
        if (at < 0) return
        for (i in base.indices) {
            val bit = 1 shl i
            if (p.mask and bit == 0) continue
            base[i] = p.to[i]
            for (k in 0 until at) pieces[k].mask = pieces[k].mask and bit.inv()
        }
        pieces.removeAt(at)
        pieces.removeAll { it.mask == 0 }
    }

    /** The track is at [to] now and no play runs; the plays that were running are given back. */
    fun snap(to: FloatArray): List<Piece> {
        val old = pieces.toList()
        pieces.clear()
        to.copyInto(base)
        to.copyInto(target)
        return old
    }

    /** The zero of the numbers moves by [d] (the place of an item changed): every value, base and target keep their place on the screen. */
    fun shift(d: FloatArray) {
        for (i in base.indices) {
            base[i] += d[i]
            target[i] += d[i]
        }
        for (p in pieces) for (i in d.indices) p.to[i] += d[i]
    }
}
