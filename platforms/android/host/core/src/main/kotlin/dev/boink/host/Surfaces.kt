// The windows of the `gpu-surface` elements, by the name of the element.
package dev.boink.host

/**
 * The system takes the window of an element when the app goes to the background, and a rotation makes a new Activity with
 * new views. The element stays in the page then, and the engine keeps its surface for the next window. Only the page
 * takes the element away. [send] is `BoinkEngine.gpuSurface`: the name, the window, the size and `what`.
 */
class Surfaces(private val send: (String, Long, Int, Int, Int) -> Unit) {
    private val windows = HashMap<String, Long>()

    fun made(name: String, window: Long, w: Int, h: Int) {
        windows[name] = window
        send(name, window, w, h, 0)
    }

    fun sized(name: String, window: Long, w: Int, h: Int) {
        if (windows[name] == window) send(name, window, w, h, 1)
    }

    /** The system takes [window]. An old window can go after the next one came. */
    fun lost(name: String, window: Long) {
        if (windows.remove(name, window)) send(name, 0, 0, 0, 0)
    }

    /** The page has no element of this name any more. */
    fun gone(name: String) {
        windows.remove(name)
        send(name, 0, 0, 0, 2)
    }
}
