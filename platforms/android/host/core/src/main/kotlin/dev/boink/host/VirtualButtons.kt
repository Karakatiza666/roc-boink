// The fingers on the elements with `data-control` (core `Controls`, the virtual buttons).
package dev.boink.host

/** [send] gets the finger, the virtual button, true for a press, and the time in ns or -1. */
class VirtualButtons(private val send: (Long, Int, Boolean, Long) -> Unit) {
    private class Hold(val element: Any, val button: Int)

    private val held = HashMap<Long, Hold>()

    /**
     * A finger went down on [element]. It holds [button] until it goes up, wherever it is then. False: another element has
     * the finger. The innermost element asks first, because its events come first.
     */
    fun down(finger: Long, element: Any, button: Int, time: Long): Boolean {
        if (finger in held) return false
        held[finger] = Hold(element, button)
        send(finger, button, true, time)
        return true
    }

    fun has(finger: Long, element: Any) = held[finger]?.element === element

    fun up(finger: Long, element: Any, time: Long) {
        if (!has(finger, element)) return
        send(finger, held.remove(finger)!!.button, false, time)
    }

    /** The element left the page. */
    fun leave(element: Any) {
        for (finger in held.keys.toList()) up(finger, element, -1)
    }
}
