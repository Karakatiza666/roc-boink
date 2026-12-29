// The surface of a full screen game and the part of the window that the camera and the bars of the system leave free.
package dev.boink.host

object SafeArea {
    /**
     * How far a box grows at its left, top, right and bottom to reach the edges of a window of [width] x [height]. Each side
     * that touches the safe area's edge, or lies outside it, grows. [box] and [insets] are left, top, right, bottom.
     */
    fun grow(box: IntArray, insets: IntArray, width: Int, height: Int): IntArray {
        val space = intArrayOf(box[0], box[1], width - box[2], height - box[3])
        return IntArray(4) { if (space[it] in 1..insets[it]) space[it] else 0 }
    }
}
