// The lazy `list` (WN8, the LAZY record of boink_engine.h): the model of the items of a LazyColumn and the plan of its rows.
package dev.boink.host

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** A scroll that the app asked for (`ctx.scroll_to!`): the place and the alignment word (`start`, `center`, `end`, `nearest`). */
class LazyScroll(val place: Int, val align: String)

/**
 * The lazy each of a `list`: the numbers of its last LAZY record. The list has [len] items. The mounted
 * rows (the children of the list) are the places [start, end) and the row at place [pin] when that is out
 * of them. A number that is absent is Wire.NONE.
 */
class LazyList(val block: Long, val slot: Int) {
    var len: Int by mutableIntStateOf(0)
        private set
    var start: Int by mutableIntStateOf(0)
        private set
    var end: Int by mutableIntStateOf(0)
        private set
    var pin: Int by mutableIntStateOf(Wire.NONE)
        private set

    /** How many places the first row in view moved in the write (the engine's anchor shift). */
    var shift: Int = 0
        private set

    /** The index of the SUB record of the range handler in the template of [block], or Wire.NONE. */
    var range: Int = Wire.NONE
        private set
    var initial: Int = 0
        private set
    var overscan: Int = 0
        private set
    var stripe: Int = 0
        private set

    /** A scroll to run by the view (it has the layout), then cleared by [scrolled]. */
    var scroll: LazyScroll? by mutableStateOf(null)
        private set

    /** The places in view, from the last layout: [shownFirst, shownEnd). Empty: the host has no layout. */
    var shownFirst: Int = 0
    var shownEnd: Int = 0

    /** The last range event data that was sent, so an unchanged range is not sent again. */
    var sent: String? = null

    /** The node of the control that holds the focus in a row (the pin), by identity. */
    var pinnedBy: NodeKey? = null

    /** The record: len, then START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE. */
    internal fun record(len: Int, v: List<Int>) {
        if (this.len != len) this.len = len
        if (start != v[0]) start = v[0]
        if (end != v[1]) end = v[1]
        if (pin != v[2]) pin = v[2]
        shift = v[3]
        range = v[4]
        initial = v[5]
        overscan = v[6]
        stripe = v[7]
    }

    internal fun ask(request: LazyScroll) {
        scroll = request
    }

    /** The view ran the request. */
    fun scrolled(request: LazyScroll) {
        if (scroll === request) scroll = null
    }
}

/** A mounted row of a lazy list at its place, with the rows that wait for their outro just before and after it. */
class PlacedRow(val place: Int, val node: Node) {
    val before = ArrayList<Node>()
    val after = ArrayList<Node>()
}

/**
 * The items of a lazy list: one for each place (a place that is not mounted is a placeholder), and one more for
 * leaving rows that have no mounted row to go with. The item at a place has the mounted row of that place.
 */
class LazyPlan(val len: Int, val rows: List<PlacedRow>, val orphans: List<Node>) {
    val count: Int get() = len + if (orphans.isEmpty()) 0 else 1

    /** The mounted row at [place], or null for a placeholder. */
    fun rowAt(place: Int): PlacedRow? {
        var lo = 0
        var hi = rows.size - 1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val p = rows[mid].place
            if (p == place) return rows[mid]
            if (p < place) lo = mid + 1 else hi = mid - 1
        }
        return null
    }
}

/** The plan of the lazy list [list] from its children and its LAZY numbers (it reads the snapshot state, so a view recomposes). */
fun lazyPlan(list: Node): LazyPlan {
    val lz = list.lazy ?: return LazyPlan(0, emptyList(), emptyList())
    val kids = list.kids.filter { it.kind == Wire.ELEMENT || it.kind == Wire.TEXT_NODE || it.kind == Wire.HOLE_TEXT }
    val live = kids.filter { !it.leaving }
    val len = lz.len
    val stop = minOf(lz.end, len)
    val inSlice = maxOf(0, stop - lz.start)
    // One mounted row more than the slice: the row that holds the focus, out of the slice (before it, or after it).
    val pinned = live.size == inSlice + 1 && lz.pin != Wire.NONE && (lz.pin < lz.start || lz.pin >= stop)
    val places = IntArray(live.size) { lz.start + it }
    if (pinned) {
        if (lz.pin < lz.start) {
            places[0] = lz.pin
            for (i in 1 until live.size) places[i] = lz.start + i - 1
        } else {
            places[live.size - 1] = lz.pin
        }
    }
    val rows = ArrayList<PlacedRow>()
    var waiting = ArrayList<Node>()
    var last: PlacedRow? = null
    var at = 0
    for (k in kids) {
        if (k.leaving) {
            waiting.add(k)
            continue
        }
        val row = PlacedRow(places[at], k)
        at += 1
        row.before.addAll(waiting)
        waiting = ArrayList()
        rows.add(row)
        last = row
    }
    val orphans = ArrayList<Node>()
    if (waiting.isNotEmpty()) {
        val l = last
        if (l != null) l.after.addAll(waiting) else orphans.addAll(waiting)
    }
    return LazyPlan(len, rows, orphans)
}
