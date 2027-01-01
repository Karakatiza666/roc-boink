// The JNI object: platforms/android/engine/jni.zig registers these natives (RegisterNatives, no Java_ exports).
package dev.boink.host

import java.nio.ByteBuffer

/** What native code tells Kotlin; the bridge calls it only after an engine entry returned, on the JNI thread. */
interface NativeCallbacks {
    fun log(level: Int, bytes: ByteArray)
    fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray)
    fun workWake()
}

/**
 * The text engine for core `TextRaster` (`boink_text` of boink_engine.h, with the same rules). jni.zig calls it on a
 * thread of the engine, one call at a time. An exception is a failure of the call.
 */
interface TextEngine {
    fun add(family: String, bytes: ByteArray): Boolean

    /** The ascent in the high half and the descent in the low half, as the bits of two floats. */
    fun metrics(family: String, weight: Int, px: Int): Long
    fun measure(family: String, weight: Int, px: Int, text: String): Float
    fun draw(family: String, weight: Int, px: Int, text: String, x: Float, y: Float, rgba: ByteBuffer, w: Int, h: Int): Boolean
}

object BoinkEngine {
    // Effect kinds of the native queue (jni.zig): the boink_host_* calls of the engine.
    const val EFFECT_HTTP_START = 1
    const val EFFECT_HTTP_CANCEL = 2
    const val EFFECT_STORAGE_WRITE = 3
    const val EFFECT_STORAGE_REMOVE = 4
    const val EFFECT_SAVE = 5
    const val EFFECT_POINTER = 6
    const val EFFECT_CLIPBOARD_READ = 11
    const val EFFECT_CLIPBOARD_WRITE = 12

    /** The first sound comes soon. */
    const val EFFECT_AUDIO_OPEN = 7

    /** The motors of a gamepad (the id is its device) or of the phone; the bytes have the pad, low, high and ms. */
    const val EFFECT_RUMBLE = 8

    /** The id is an action of core `Controls.port`: 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press. */
    const val EFFECT_FOCUS = 9

    /** [Sockets.ask]: the id has `what` in its high half, and the first bytes are `num`. */
    const val EFFECT_SOCKET = 10

    // `BOINK_INPUT_*` of boink_engine.h.
    const val INPUT_KEY = 0
    const val INPUT_POINTER = 1
    const val INPUT_POINTER_LEAVE = 2
    const val INPUT_BUTTON = 4
    const val INPUT_WHEEL = 5
    const val INPUT_TOUCH = 7
    const val INPUT_VIRTUAL = 8
    const val INPUT_FOCUS = 10
    const val INPUT_UNIT = 12

    // `BOINK_APP_*` of boink_engine.h.
    const val APP_SHOWN = 0
    const val APP_HIDDEN = 1
    const val APP_AUDIO_LOST = 2
    const val APP_AUDIO_BACK = 3
    const val APP_FLUSH = 5

    @Volatile
    var callbacks: NativeCallbacks? = null

    @Volatile
    var text: TextEngine? = null

    /** Loads the app library by name (APK) or by path (JVM tests); JNI_OnLoad registers the natives. */
    fun load(nameOrPath: String) {
        check(java.nio.ByteOrder.nativeOrder() == java.nio.ByteOrder.LITTLE_ENDIAN) { "boink: a little-endian ABI only" }
        if ('/' in nameOrPath) System.load(nameOrPath) else System.loadLibrary(nameOrPath)
    }

    @JvmStatic external fun start(flags: ByteArray, options: Int)
    @JvmStatic external fun dispatch(block: Long, handler: Int, data: ByteArray): Int
    @JvmStatic external fun fire(block: Long, sub: Int, data: ByteArray): Int
    @JvmStatic external fun timer(id: Int, now: Long): Int
    @JvmStatic external fun left(block: Long): Int
    @JvmStatic external fun httpDone(id: Int, status: Int, head: ByteArray, body: ByteArray)
    @JvmStatic external fun socket(id: Int, what: Int, num: Long, bytes: ByteArray)
    @JvmStatic external fun saveDone(id: Int, status: Int, where: ByteArray)
    @JvmStatic external fun clipboardDone(id: Int, status: Int, text: ByteArray)
    @JvmStatic external fun workDone()

    /** An entry of the store ([area] 0 local, 1 session), before [start]; keys and values are exact bytes. */
    @JvmStatic external fun storagePut(area: Int, key: ByteArray, value: ByteArray)

    // The run's cookie jar (hostlib/jar.zig, F12): callable from any thread, never touches the engine. [now] is Unix seconds.
    /** The `Cookie` header for [url], or null when no cookie applies. */
    @JvmStatic external fun cookieHeader(url: ByteArray, now: Long): ByteArray?

    /** Keeps (or refuses) the cookie of one `Set-Cookie` value that [url] sent. */
    @JvmStatic external fun cookieStore(url: ByteArray, setCookie: ByteArray, now: Long)
    @JvmStatic external fun cookieClear()

    // A lazy each (WN8): the places to mount, the row that holds the focus, the place of a key, and the next ask of the turn.
    @JvmStatic external fun lazyRange(block: Long, slot: Int, start: Int, end: Int, view: Int)
    @JvmStatic external fun lazyPin(block: Long, slot: Int, row: Long)
    @JvmStatic external fun lazyFind(block: Long, slot: Int, key: ByteArray): Int

    /**
     * boink_anim_parse (hostlib/anim/boink_anim.h) for the OS [os] (0 Android): null when the spec has no part for it; else
     * its floats, or, when the text does not play, one float that is the negative reason code. It needs 160 KiB of the
     * stack of the calling thread.
     */
    @JvmStatic external fun animParse(text: ByteArray, os: Int): FloatArray?

    /** The fixed ASCII text of a reason code of [animParse]. */
    @JvmStatic external fun animReason(code: Int): ByteArray

    // The router's host (nav.zig): the system Back, a push and a replace of the host's own, and what a Back does now.
    @JvmStatic external fun navGo(n: Int): Int
    @JvmStatic external fun navPush(url: ByteArray)
    @JvmStatic external fun navReplace(url: ByteArray)
    @JvmStatic external fun navLink(url: ByteArray)

    /** NV11: the host's own selection of tab [k] (the tab bar): 1 when the active tab changed. */
    @JvmStatic external fun navTab(k: Int): Int

    /** What a system Back does now: 0 the app leaves, 1 one entry back is free, 2 a leave guard holds it. */
    @JvmStatic external fun navBack(): Int

    /** The kind of the next ask in the first byte, then its text; empty when there is none. */
    @JvmStatic external fun ask(): ByteArray
    @JvmStatic external fun ops(): ByteArray
    @JvmStatic external fun arena(): ByteArray
    @JvmStatic external fun clear()
    @JvmStatic external fun render(): ByteArray
    @JvmStatic external fun checkReport(): ByteArray
    @JvmStatic external fun deinit()

    // Dev mode (`boink dev`): jni.zig registers these apart; only the debug host calls them. 1 when on (after start);
    // 0 nothing, 1 new markup swapped in (apply the batch), 2 save (`devSave`) and quit; the build error to show.
    @JvmStatic external fun devOn(): Int
    @JvmStatic external fun devPoll(): Int
    @JvmStatic external fun devSave(where: ByteArray)
    @JvmStatic external fun devError(): ByteArray

    // A `gpu-surface` (GPU14, GpuSurface.kt), on the main thread: the ANativeWindow of a Surface (0: none) and its
    // release; the element [what] 0 laid out with [window] at [w] x [h] pixels, 1 a new size, 2 it goes (the GPU
    // thread has let go of the window when it returns, then release it).
    @JvmStatic external fun gpuWindow(surface: Any): Long
    @JvmStatic external fun gpuSurface(name: ByteArray, window: Long, w: Int, h: Int, what: Int)
    @JvmStatic external fun gpuRelease(window: Long)

    // The frame loop of `main.game` (FrameLoop.kt), on the main thread: its state (bit 0 a game, bit 1 it wants a vsync),
    // the vsync turn at [now] that draws for [present] (`System.nanoTime` base), and whether the app is resumed.
    @JvmStatic external fun frameState(): Int
    @JvmStatic external fun frameVsync(now: Long, present: Long, scale: Float)
    @JvmStatic external fun frameVisible(on: Int)

    // The parts of the host for core Asset, Audio, Saves, TextRaster and Controls (boink_host_parts), on the main thread.
    // [host] comes before [start]: the AssetManager of the app and the folder of its saves.
    @JvmStatic external fun host(assets: Any?, saves: ByteArray, sockets: Boolean)

    /** An event of an input device (INPUT_*); [time] is in ns on the `System.nanoTime` base, negative when there is none. */
    @JvmStatic external fun input(what: Int, id: Long, x: Float, y: Float, z: Float, w: Float, time: Long)

    /** The place of a `gpu-surface` in the window in pixels; 1 when it is the surface of the frame loop. */
    @JvmStatic external fun surfacePlace(name: ByteArray, x: Float, y: Float, w: Float, h: Float): Int

    /** All gamepads, before each [frameVsync]: 4 longs and 6 floats each, as [Pads] lays them out. */
    @JvmStatic external fun pads(ids: LongArray, axes: FloatArray, count: Int)

    /** Lines of a key code, a tab and what the key shows. */
    @JvmStatic external fun keyLabels(text: ByteArray)

    /** The life of the app for its sounds and saves (APP_*). */
    @JvmStatic external fun app(what: Int, ms: Int): Int

    /** The clock of boink_host_now: a fixed epoch ms (tests), or a negative value for CLOCK_REALTIME. */
    @JvmStatic external fun clock(ms: Long)

    // Called by jni.zig after the entry, never from inside the engine (no Java on a fiber stack).
    @JvmStatic fun log(level: Int, bytes: ByteArray) {
        callbacks?.log(level, bytes)
    }

    @JvmStatic fun effect(kind: Int, id: Long, a: ByteArray, b: ByteArray) {
        callbacks?.effect(kind, id, a, b)
    }

    // Called on a native worker thread (attached by jni.zig): the host posts workDone to the main thread.
    @JvmStatic fun workWake() {
        callbacks?.workWake()
    }

    // Called on the thread of the engine that draws texts.
    @JvmStatic fun textAdd(family: ByteArray, bytes: ByteArray): Boolean = text!!.add(family.decodeToString(), bytes)
    @JvmStatic fun textMetrics(family: ByteArray, weight: Int, px: Int): Long = text!!.metrics(family.decodeToString(), weight, px)
    @JvmStatic fun textMeasure(family: ByteArray, weight: Int, px: Int, line: ByteArray): Float = text!!.measure(family.decodeToString(), weight, px, line.decodeToString())
    @JvmStatic fun textDraw(family: ByteArray, weight: Int, px: Int, line: ByteArray, x: Float, y: Float, rgba: ByteBuffer, w: Int, h: Int): Boolean =
        text!!.draw(family.decodeToString(), weight, px, line.decodeToString(), x, y, rgba, w, h)
}

/** The cookie jar of the engine library (hostlib/jar.zig), for HttpNet. */
class JniCookieJar : CookieJar {
    override fun header(url: String, nowSec: Long): String? = BoinkEngine.cookieHeader(url.toByteArray(Charsets.UTF_8), nowSec)?.toString(Charsets.UTF_8)
    override fun store(url: String, setCookie: String, nowSec: Long) =
        BoinkEngine.cookieStore(url.toByteArray(Charsets.UTF_8), setCookie.toByteArray(Charsets.UTF_8), nowSec)
}
