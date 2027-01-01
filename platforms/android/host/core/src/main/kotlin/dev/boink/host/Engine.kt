// The engine entries a host calls (boink_engine.h): JniEngine on a device, a replay or a fake in tests.
package dev.boink.host

interface Engine {
    fun start(flags: ByteArray, options: Int)
    fun dispatch(block: Long, handler: Int, data: ByteArray): Int
    fun fire(block: Long, sub: Int, data: ByteArray): Int
    fun timer(id: Int, now: Long): Int
    fun left(block: Long): Int
    fun httpDone(id: Int, status: Int, head: ByteArray, body: ByteArray) {}
    fun saveDone(id: Int, status: Int, where: ByteArray) {}
    fun socket(id: Int, what: Int, num: Long, bytes: ByteArray) {}
    /** The answer of clipboard call [id] (kinds 40 and 41): 200 ([text] the text of a read), 7 empty, 5 denied, 3 not here ([text] why). */
    fun clipboardDone(id: Int, status: Int, text: ByteArray) {}
    fun workDone() {}

    /** An entry of the app's store ([area] 0 local, 1 session): put every entry before [start]. */
    fun storagePut(area: Int, key: ByteArray, value: ByteArray) {}

    /** A lazy each (WN8): mount the places [start, end) of slot [slot] of [block] (a window move); [view] is the first place in view. */
    fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int) {}

    /** A lazy each: [row] is the block of the row that holds the focus, or Wire.NO_BLOCK. */
    fun lazyPin(block: Long, slot: Int, row: Long) {}

    /** A lazy each: the place of the row with [key], or Wire.NONE. */
    fun lazyFind(block: Long, slot: Int, key: ByteArray): Int = Wire.NONE

    /** The router's host: [n] entries along the history (the system Back is -1); 1 when it moved or a guard held it. */
    fun navGo(n: Int): Int = 0

    /** A push of the host's own (a restored stack). */
    fun navPush(url: ByteArray) {}

    /** A replace of the host's own (the first entry of a restored stack); the same URL changes nothing. */
    fun navReplace(url: ByteArray) {}

    /** The system opened the app with a link: a route. The app's router sets its stack. */
    fun navLink(url: ByteArray) {}

    /** NV11: the host's own selection of tab [k] (the tab bar): 1 when the active tab changed (the app gets a `tab`). */
    fun navTab(k: Int): Int = 0

    /** What a system Back does now: 0 the app leaves (the first entry, or no router), 1 one entry back is free, 2 a leave guard holds it. */
    fun navBack(): Int = 0

    /** The next ask of the last turn: its kind in the first byte, then its text; null or empty when there is none. */
    fun ask(): ByteArray? = null

    // The frame loop of `main.game` (FrameLoop.kt). frameVsync is a turn; the other two are not.
    fun frameState(): Int = 0
    fun frameVsync(now: Long, present: Long, scale: Float) {}
    fun frameVisible(on: Boolean) {}

    /** The records of the last entry, copied (count x 36 bytes, native order). */
    fun ops(): ByteArray

    /** The arena of the last entry, copied. */
    fun arena(): ByteArray
    /** The broken promises of the convention check since the last call (a check start only; empty otherwise). */
    fun checkReport(): ByteArray = ByteArray(0)
    fun clear()
    fun deinit()
}

/** The engine through JNI (BoinkEngine): every array is a fresh copy that the bridge made. */
class JniEngine : Engine {
    override fun start(flags: ByteArray, options: Int) = BoinkEngine.start(flags, options)
    override fun dispatch(block: Long, handler: Int, data: ByteArray) = BoinkEngine.dispatch(block, handler, data)
    override fun fire(block: Long, sub: Int, data: ByteArray) = BoinkEngine.fire(block, sub, data)
    override fun timer(id: Int, now: Long) = BoinkEngine.timer(id, now)
    override fun left(block: Long) = BoinkEngine.left(block)
    override fun httpDone(id: Int, status: Int, head: ByteArray, body: ByteArray) = BoinkEngine.httpDone(id, status, head, body)
    override fun saveDone(id: Int, status: Int, where: ByteArray) = BoinkEngine.saveDone(id, status, where)
    override fun socket(id: Int, what: Int, num: Long, bytes: ByteArray) = BoinkEngine.socket(id, what, num, bytes)
    override fun clipboardDone(id: Int, status: Int, text: ByteArray) = BoinkEngine.clipboardDone(id, status, text)
    override fun workDone() = BoinkEngine.workDone()
    override fun storagePut(area: Int, key: ByteArray, value: ByteArray) = BoinkEngine.storagePut(area, key, value)
    override fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int) = BoinkEngine.lazyRange(block, slot, start, end, view)
    override fun lazyPin(block: Long, slot: Int, row: Long) = BoinkEngine.lazyPin(block, slot, row)
    override fun lazyFind(block: Long, slot: Int, key: ByteArray) = BoinkEngine.lazyFind(block, slot, key)
    override fun navGo(n: Int) = BoinkEngine.navGo(n)
    override fun navPush(url: ByteArray) = BoinkEngine.navPush(url)
    override fun navReplace(url: ByteArray) = BoinkEngine.navReplace(url)
    override fun navLink(url: ByteArray) = BoinkEngine.navLink(url)
    override fun navTab(k: Int) = BoinkEngine.navTab(k)
    override fun navBack() = BoinkEngine.navBack()
    override fun ask() = BoinkEngine.ask()
    override fun frameState() = BoinkEngine.frameState()
    override fun frameVsync(now: Long, present: Long, scale: Float) = BoinkEngine.frameVsync(now, present, scale)
    override fun frameVisible(on: Boolean) = BoinkEngine.frameVisible(if (on) 1 else 0)
    override fun ops() = BoinkEngine.ops()
    override fun arena() = BoinkEngine.arena()
    override fun checkReport() = BoinkEngine.checkReport()
    override fun clear() = BoinkEngine.clear()
    override fun deinit() = BoinkEngine.deinit()
}
