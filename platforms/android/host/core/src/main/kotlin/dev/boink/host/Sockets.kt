// The WebSocket of `pf.WebSocket` for the Android host: the asks and events of boink_engine.h (BOINK_SOCKET_*).
package dev.boink.host

/** The connections the Host talks to. Every member runs on the main thread. */
interface Sockets {
    /** Set by the Host; called on the main thread, never for a dropped connection. */
    var event: (id: Int, what: Int, num: Long, bytes: ByteArray) -> Unit

    fun ask(id: Int, what: Int, num: Long, bytes: ByteArray)

    /** The session ends: no event follows. */
    fun dropAll()

    companion object {
        const val OPEN = 1
        const val TEXT = 2
        const val BINARY = 3
        const val CLOSE = 4
        const val DROP = 5

        const val OPENED = 1
        const val FAILED = 2
        const val GOT_TEXT = 3
        const val GOT_BINARY = 4
        const val CLOSED = 5
        const val SENT = 6

        /** In the number of [CLOSED]: both ends said the close. */
        const val CLEAN = 65536L
    }
}
