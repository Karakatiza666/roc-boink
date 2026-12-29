// The input devices, motors and sound focus of a game (core `Controls` and `Audio`) between Android and the engine.
// Everything here is on the main thread.
package dev.boink.host

import android.app.Activity
import android.content.Context
import android.hardware.input.InputManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerButtons
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isBackPressed
import androidx.compose.ui.input.pointer.isForwardPressed
import androidx.compose.ui.input.pointer.isPrimaryPressed
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.isTertiaryPressed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import java.nio.ByteBuffer
import java.nio.ByteOrder

class Devices(private val context: Context, private val density: Float) {
    private val pads = Pads()
    private val input = context.getSystemService(InputManager::class.java)
    private var activity: Activity? = null

    /** `main.game` runs (`boink_engine_frame_state`). */
    private val playing get() = BoinkEngine.frameState() and 1 != 0

    /** After `BoinkEngine.start`. */
    fun begin() {
        send(BoinkEngine.INPUT_UNIT, x = density)
        if (!playing) return
        for (id in InputDevice.getDeviceIds()) added(id)
        labels()
        input.registerInputDeviceListener(object : InputManager.InputDeviceListener {
            override fun onInputDeviceAdded(id: Int) {
                added(id)
                labels()
            }

            override fun onInputDeviceRemoved(id: Int) {
                pads.remove(id)
                labels()
            }

            // A new layout of a keyboard is a change.
            override fun onInputDeviceChanged(id: Int) = labels()
        }, Handler(Looper.getMainLooper()))
    }

    fun attach(activity: Activity) {
        this.activity = activity
    }

    fun detach(activity: Activity) {
        if (this.activity === activity) this.activity = null
    }

    private fun send(what: Int, id: Long = 0, x: Float = 0f, y: Float = 0f, z: Float = 0f, w: Float = 0f, time: Long = -1) =
        BoinkEngine.input(what, id, x, y, z, w, time)

    // ---------------------------------------------------------------- gamepads and keys

    private fun added(id: Int) {
        val d = InputDevice.getDevice(id) ?: return
        if (d.isVirtual || !(d.supportsSource(InputDevice.SOURCE_GAMEPAD) || d.supportsSource(InputDevice.SOURCE_JOYSTICK))) return
        pads.add(id, Pads.hash("${d.vendorId}:${d.productId}\t${d.name}"), d.vendorId, motorOf(d)?.hasVibrator() == true)
    }

    /** Before each vsync turn. */
    fun sendPads() = pads.send { ids, axes, count -> BoinkEngine.pads(ids, axes, count) }

    /** What the letters, digits and signs show on the keyboard that is there, else on the one of the system. */
    private fun labels() {
        val board = InputDevice.getDeviceIds().asSequence().mapNotNull(InputDevice::getDevice)
            .find { !it.isVirtual && it.keyboardType == InputDevice.KEYBOARD_TYPE_ALPHABETIC }
        val map = board?.keyCharacterMap ?: KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)
        val lines = (KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_AT).mapNotNull { code ->
            val label = map.getDisplayLabel(code)
            if (label.code <= ' '.code) null else "$code\t$label"
        }
        BoinkEngine.keyLabels(lines.joinToString("\n").toByteArray())
    }

    /** A key event of the window before its views get it. True: a button of a gamepad, which the game alone gets. */
    fun key(e: KeyEvent): Boolean {
        if (!playing) return false
        val down = e.action == KeyEvent.ACTION_DOWN
        val time = nanos(e.eventTime)
        if (pads.has(e.deviceId) && pads.key(e.deviceId, e.keyCode, down, time)) return true
        if (e.action == KeyEvent.ACTION_MULTIPLE) return false
        val phase = if (!down) 2f else if (e.repeatCount > 0) 1f else 0f
        val writes = activity?.currentFocus?.onCheckIsTextEditor() == true
        send(BoinkEngine.INPUT_KEY, e.keyCode.toLong(), phase, if (writes) 1f else 0f, time = time)
        return false
    }

    /** A motion of the window that is not a touch. True: a gamepad moved. */
    fun motion(e: MotionEvent): Boolean =
        playing && e.isFromSource(InputDevice.SOURCE_JOYSTICK) && pads.motion(e.deviceId, nanos(e.eventTime), e::getAxisValue)

    fun focus(on: Boolean) {
        if (!on) pads.release()
        send(BoinkEngine.INPUT_FOCUS, x = if (on) 1f else 0f)
    }

    // ---------------------------------------------------------------- the surface of the game

    /** Gives the place of the `gpu-surface` [name] to the engine, and its fingers and mouse when it is the one of the game. */
    fun surface(name: String): Modifier {
        val bytes = name.toByteArray()
        var at = Offset.Zero
        var game = false
        return Modifier
            .onGloballyPositioned {
                at = it.positionInWindow()
                game = BoinkEngine.surfacePlace(bytes, at.x, at.y, it.size.width.toFloat(), it.size.height.toFloat()) != 0
            }
            .pointerInput(name) {
                var first: PointerInputChange? = null
                var held = 0
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        if (!game) continue
                        for (c in event.changes) {
                            val p = at + c.position
                            val time = nanos(c.uptimeMillis)
                            if (c.type == PointerType.Touch) {
                                // The system took the finger: Compose gives an up that is consumed.
                                val phase = if (c.pressed) (if (c.previousPressed) 1f else 0f) else if (c.isConsumed) 3f else 2f
                                if (c.pressed || c.previousPressed) send(BoinkEngine.INPUT_TOUCH, c.id.value and 0xffffff, p.x, p.y, phase, time = time)
                                // The first finger is the primary button of a mouse too, as in a browser.
                                if (c.pressed && !c.previousPressed && first == null) first = c
                                if (first?.id != c.id) continue
                                send(BoinkEngine.INPUT_POINTER, x = p.x, y = p.y, time = time)
                                if (!c.previousPressed) send(BoinkEngine.INPUT_BUTTON, 0, 1f, 1f, time = time)
                                if (!c.pressed) {
                                    send(BoinkEngine.INPUT_BUTTON, 0, 0f, time = time)
                                    send(BoinkEngine.INPUT_POINTER_LEAVE, time = time)
                                    first = null
                                }
                            } else {
                                if (event.type == PointerEventType.Exit) send(BoinkEngine.INPUT_POINTER_LEAVE, time = time)
                                else send(BoinkEngine.INPUT_POINTER, x = p.x, y = p.y, time = time)
                                val now = maskOf(event.buttons)
                                for (b in 0..4) if ((now xor held) shr b and 1 != 0) {
                                    send(BoinkEngine.INPUT_BUTTON, b.toLong(), (now shr b and 1).toFloat(), 1f, time = time)
                                }
                                held = now
                                val d = c.scrollDelta
                                if (event.type == PointerEventType.Scroll) send(BoinkEngine.INPUT_WHEEL, 0, d.x * NOTCH, d.y * NOTCH, d.x, d.y, time)
                            }
                            // A drag on the game does not scroll the page.
                            c.consume()
                        }
                    }
                }
            }
    }

    private val virtual = VirtualButtons { finger, button, on, time ->
        send(BoinkEngine.INPUT_VIRTUAL, finger, button.toFloat(), if (on) 1f else 0f, time = time)
    }

    /** An element with `data-control`, the virtual [button] (`VirtualButtons`). */
    fun control(button: Int): Modifier = Modifier.pointerInput(button) {
        val from = HashMap<Long, Offset>()
        try {
            awaitPointerEventScope {
                while (true) {
                    for (c in awaitPointerEvent().changes) {
                        val id = c.id.value
                        if (c.pressed && !c.previousPressed) {
                            if (virtual.down(id, from, button, nanos(c.uptimeMillis))) from[id] = c.position
                        } else if (!c.pressed) {
                            from.remove(id)
                            virtual.up(id, from, nanos(c.uptimeMillis))
                        } else if (from[id]?.let { (c.position - it).getDistance() > viewConfiguration.touchSlop / 2 } == true) {
                            // A parent does not scroll. A shorter move stays free, so that a button still clicks.
                            c.consume()
                        }
                    }
                }
            }
        } finally {
            virtual.leave(from)
        }
    }

    /** By the numbers of `BOINK_INPUT_BUTTON`. */
    private fun maskOf(b: PointerButtons): Int =
        listOf(b.isPrimaryPressed, b.isSecondaryPressed, b.isTertiaryPressed, b.isBackPressed, b.isForwardPressed)
            .foldIndexed(0) { i, mask, on -> if (on) mask or (1 shl i) else mask }

    // ---------------------------------------------------------------- the effects of a game

    fun effect(kind: Int, id: Long, bytes: ByteArray) {
        when (kind) {
            BoinkEngine.EFFECT_AUDIO_OPEN -> openAudio()
            BoinkEngine.EFFECT_RUMBLE -> {
                val b = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                rumble(b.int, id.toInt(), b.float, b.float, b.int)
            }
            BoinkEngine.EFFECT_FOCUS -> moveFocus(id.toInt())
        }
    }

    @Suppress("DEPRECATION") // The managers of several motors are API 31.
    private fun motorOf(d: InputDevice): Vibrator? = d.vibrator

    @Suppress("DEPRECATION")
    private fun rumble(pad: Int, device: Int, low: Float, high: Float, ms: Int) {
        val motor = (if (pad == PHONE) context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator else InputDevice.getDevice(device)?.let(::motorOf)) ?: return
        val strength = (maxOf(low, high) * 255).toInt().coerceIn(0, 255)
        if (strength == 0 || ms <= 0) motor.cancel()
        else motor.vibrate(VibrationEffect.createOneShot(ms.toLong(), if (motor.hasAmplitudeControl()) strength else VibrationEffect.DEFAULT_AMPLITUDE))
    }

    /** Moves the focus of the page, or presses what has it, with the keys that Compose knows. */
    private fun moveFocus(action: Int) {
        val window = activity?.window ?: return
        val code = when (action) {
            0, 1 -> KeyEvent.KEYCODE_TAB
            2 -> KeyEvent.KEYCODE_DPAD_UP
            3 -> KeyEvent.KEYCODE_DPAD_DOWN
            4 -> KeyEvent.KEYCODE_DPAD_LEFT
            5 -> KeyEvent.KEYCODE_DPAD_RIGHT
            6 -> KeyEvent.KEYCODE_ENTER
            else -> return
        }
        // A button takes the focus only outside of the touch mode.
        val view = window.currentFocus ?: window.decorView
        if (view.isInTouchMode) view.requestFocusFromTouch()
        val now = android.os.SystemClock.uptimeMillis()
        val meta = if (action == 1) KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON else 0
        for (what in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) window.superDispatchKeyEvent(KeyEvent(now, now, what, code, 0, meta))
    }

    // ---------------------------------------------------------------- the focus of the sound

    private val audio = context.getSystemService(AudioManager::class.java)
    private var opened = false
    private var hasSound = false
    private val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
        .setOnAudioFocusChangeListener({ change ->
            when (change) {
                AudioManager.AUDIOFOCUS_GAIN -> sound(true)
                // For a lower volume the system does it by itself.
                AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> sound(false)
            }
        }, Handler(Looper.getMainLooper()))
        .build()

    private fun sound(on: Boolean) {
        hasSound = on
        Log.i("Boink", "the sound ${if (on) "is back" else "went to another app"}")
        BoinkEngine.app(if (on) BoinkEngine.APP_AUDIO_BACK else BoinkEngine.APP_AUDIO_LOST, 0)
    }

    private fun openAudio() {
        opened = true
        ask()
    }

    private fun ask() {
        val got = audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        // A call refuses it.
        if (got != hasSound || !got) sound(got)
    }

    /** onStart after onStop. */
    fun shown() {
        BoinkEngine.app(BoinkEngine.APP_SHOWN, 0)
        if (opened) ask()
    }

    /** onStop: the sound stops, and the saves are on the disk before the system can end the process. */
    fun hidden() {
        BoinkEngine.app(BoinkEngine.APP_HIDDEN, 0)
        if (opened) audio.abandonAudioFocusRequest(request)
        if (BoinkEngine.app(BoinkEngine.APP_FLUSH, FLUSH_MS) == 0) Log.w("Boink", "the saves were not on the disk in $FLUSH_MS ms")
    }

    private companion object {
        /** `boink_host_parts.rumble`: the pad that is the phone. */
        const val PHONE = 4
        const val FLUSH_MS = 2000

        /** CSS pixels of a notch of the wheel, as Android scrolls. */
        const val NOTCH = 64f

        fun nanos(ms: Long) = ms * 1_000_000
    }
}
