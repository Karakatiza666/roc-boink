// The engine entries a host calls (boink_engine.h): JniEngine on a device, a replay or a fake in tests.
package dev.boink.host

interface Engine {
    fun start(flags: ByteArray, options: Int)
    fun dispatch(block: Int, handler: Int, data: ByteArray): Int
    fun fire(block: Int, sub: Int, data: ByteArray): Int
    fun timer(id: Int, now: Long): Int
    fun left(block: Int): Int
    fun httpDone(id: Int, status: Int, head: ByteArray, body: ByteArray) {}
    fun saveDone(id: Int, status: Int, where: ByteArray) {}
    fun workDone() {}

    /** A lazy each (WN8): mount the places [start, end) of slot [slot] of [block] (a window move); [view] is the first place in view. */
    fun lazyRange(block: Int, slot: Int, start: Int, end: Int, view: Int) {}

    /** A lazy each: [row] is the block of the row that holds the focus, or Wire.NONE. */
    fun lazyPin(block: Int, slot: Int, row: Int) {}

    /** A lazy each: the place of the row with [key], or Wire.NONE. */
    fun lazyFind(block: Int, slot: Int, key: ByteArray): Int = Wire.NONE

    /** The next ask of the last turn: its kind in the first byte, then its text; null or empty when there is none. */
    fun ask(): ByteArray? = null

    /** The records of the last entry, copied (count x 36 bytes, native order). */
    fun ops(): ByteArray

    /** The arena of the last entry, copied. */
    fun arena(): ByteArray
    fun clear()
    fun deinit()
}

/** The engine through JNI (BoinkEngine): every array is a fresh copy that the bridge made. */
class JniEngine : Engine {
    override fun start(flags: ByteArray, options: Int) = BoinkEngine.start(flags, options)
    override fun dispatch(block: Int, handler: Int, data: ByteArray) = BoinkEngine.dispatch(block, handler, data)
    override fun fire(block: Int, sub: Int, data: ByteArray) = BoinkEngine.fire(block, sub, data)
    override fun timer(id: Int, now: Long) = BoinkEngine.timer(id, now)
    override fun left(block: Int) = BoinkEngine.left(block)
    override fun httpDone(id: Int, status: Int, head: ByteArray, body: ByteArray) = BoinkEngine.httpDone(id, status, head, body)
    override fun saveDone(id: Int, status: Int, where: ByteArray) = BoinkEngine.saveDone(id, status, where)
    override fun workDone() = BoinkEngine.workDone()
    override fun lazyRange(block: Int, slot: Int, start: Int, end: Int, view: Int) = BoinkEngine.lazyRange(block, slot, start, end, view)
    override fun lazyPin(block: Int, slot: Int, row: Int) = BoinkEngine.lazyPin(block, slot, row)
    override fun lazyFind(block: Int, slot: Int, key: ByteArray) = BoinkEngine.lazyFind(block, slot, key)
    override fun ask() = BoinkEngine.ask()
    override fun ops() = BoinkEngine.ops()
    override fun arena() = BoinkEngine.arena()
    override fun clear() = BoinkEngine.clear()
    override fun deinit() = BoinkEngine.deinit()
}
