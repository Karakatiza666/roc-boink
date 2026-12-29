// The gamepads of core `Controls` from the key and motion events of Android, which come one change at a time: the
// engine wants the whole state before each vsync turn (`boink_engine_pads`).
package dev.boink.host

class Pads {
    /** [family]: 0 xbox, 1 playstation, 2 nintendo, 3 steam, 4 other. */
    private class Pad(val device: Int, val model: Long, val family: Int, val motors: Boolean) {
        /** The held keys and the D-pad of the axes, as bits of a gamepad in core `Controls`. */
        var keys = 0
        var hat = 0
        var time = -1L
        val axes = FloatArray(FLOATS)
    }

    private val pads = ArrayList<Pad>()
    private val ids = LongArray(MAX * LONGS)
    private val axes = FloatArray(MAX * FLOATS)

    /** The engine has a gamepad that is gone here. */
    private var told = 0

    fun has(device: Int) = pads.any { it.device == device }

    fun add(device: Int, model: Long, vendor: Int, motors: Boolean) {
        if (!has(device) && pads.size < MAX) pads.add(Pad(device, model, familyOf(vendor), motors))
    }

    fun remove(device: Int) {
        pads.removeAll { it.device == device }
    }

    /** False: no button of a gamepad. [time] in ns. */
    fun key(device: Int, code: Int, down: Boolean, time: Long): Boolean {
        val pad = pads.find { it.device == device } ?: return false
        val bit = bitOf(code) ?: return false
        pad.keys = if (down) pad.keys or (1 shl bit) else pad.keys and (1 shl bit).inv()
        pad.time = time
        return true
    }

    /** A motion event: [axis] gives the value of an axis of `MotionEvent`. */
    fun motion(device: Int, time: Long, axis: (Int) -> Float): Boolean {
        val pad = pads.find { it.device == device } ?: return false
        pad.time = time
        val a = pad.axes
        a[0] = axis(AXIS_X)
        a[1] = axis(AXIS_Y)
        a[2] = axis(AXIS_Z)
        a[3] = axis(AXIS_RZ)
        // A gamepad has its triggers on one pair of axes or on the other.
        a[4] = maxOf(axis(AXIS_LTRIGGER), axis(AXIS_BRAKE)).coerceIn(0f, 1f)
        a[5] = maxOf(axis(AXIS_RTRIGGER), axis(AXIS_GAS)).coerceIn(0f, 1f)
        val x = axis(AXIS_HAT_X)
        val y = axis(AXIS_HAT_Y)
        pad.hat = (if (y < -0.5f) 1 shl DPAD_UP else 0) or (if (y > 0.5f) 1 shl DPAD_DOWN else 0) or
            (if (x < -0.5f) 1 shl DPAD_LEFT else 0) or (if (x > 0.5f) 1 shl DPAD_RIGHT else 0)
        return true
    }

    /** The app lost the focus: the releases go to another window. */
    fun release() {
        for (p in pads) {
            p.keys = 0
            p.hat = 0
            p.axes.fill(0f)
        }
    }

    /** Gives the state of every gamepad to [engine], as `BoinkEngine.pads` takes it; nothing when there was none and is none. */
    fun send(engine: (LongArray, FloatArray, Int) -> Unit) {
        if (pads.isEmpty() && told == 0) return
        pads.forEachIndexed { i, p ->
            ids[i * LONGS] = p.device.toLong()
            ids[i * LONGS + 1] = p.model
            ids[i * LONGS + 2] = p.time
            ids[i * LONGS + 3] = (p.keys or p.hat).toLong() or (p.family.toLong() shl 32) or ((if (p.motors) 1L else 0L) shl 40)
            p.axes.copyInto(axes, i * FLOATS)
        }
        told = pads.size
        engine(ids, axes, pads.size)
    }

    companion object {
        /** The sizes of jni.zig `jPads`. */
        const val MAX = 16
        const val LONGS = 4
        const val FLOATS = 6

        // The axes of MotionEvent.
        const val AXIS_X = 0
        const val AXIS_Y = 1
        const val AXIS_Z = 11
        const val AXIS_RZ = 14
        const val AXIS_HAT_X = 15
        const val AXIS_HAT_Y = 16
        const val AXIS_LTRIGGER = 17
        const val AXIS_RTRIGGER = 18
        const val AXIS_GAS = 22
        const val AXIS_BRAKE = 23

        private const val DPAD_UP = 12
        private const val DPAD_DOWN = 13
        private const val DPAD_LEFT = 14
        private const val DPAD_RIGHT = 15

        /** The bit in core `Controls` of a key code of `KeyEvent`: the D-pad and `KEYCODE_BUTTON_*`. */
        fun bitOf(code: Int): Int? = when (code) {
            19 -> DPAD_UP
            20 -> DPAD_DOWN
            21 -> DPAD_LEFT
            22 -> DPAD_RIGHT
            96 -> 0 // A
            97 -> 1 // B
            99 -> 2 // X
            100 -> 3 // Y
            102 -> 4 // L1
            103 -> 5 // R1
            104 -> 6 // L2
            105 -> 7 // R2
            109 -> 8 // SELECT
            108 -> 9 // START
            106 -> 10 // THUMBL
            107 -> 11 // THUMBR
            110 -> 16 // MODE
            else -> null
        }

        /** By the USB vendor. */
        fun familyOf(vendor: Int): Int = when (vendor) {
            0x045e -> 0
            0x054c -> 1
            0x057e -> 2
            0x28de -> 3
            else -> 4
        }

        /** FNV-1a: the same gamepad has the same number in each process. */
        fun hash(text: String): Long = text.toByteArray().fold(-0x340d631b7bdddcdbL) { h, b -> (h xor (b.toLong() and 0xff)) * 0x100000001b3L }
    }
}
