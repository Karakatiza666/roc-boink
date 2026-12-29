// The element `gpu-surface` (GPU14, docs/design/gpu-worker-design.md 6.6): an AndroidExternalSurface whose Surface goes
// to the engine as an ANativeWindow. The engine's GPU thread makes a Vulkan surface of it (core GpuDevice.surface!) and
// presents into it at each GpuDevice.frame!; nothing of it is drawn by Compose.
package dev.boink.host

import android.hardware.display.DisplayManager
import android.os.Build
import android.view.Display
import android.view.Surface
import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

/**
 * The surface of the element's `name`, with its size in device pixels. Without `width` it fills the width, without
 * `height` it is 200 high. The system takes the window of a hidden app: the engine keeps the surface for the next
 * window. When the window or the element goes, the engine lets go of the window first; then the window is released.
 */
@Composable
internal fun GpuSurface(n: Node, mod: Modifier) {
    val name = n.attr("name") ?: ""
    var m = mod
    if (n.attr("width") == null) m = m.fillMaxWidth()
    if (n.attr("height") == null) m = m.height(200.dp)
    val display = LocalContext.current.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
    val fastest = display.supportedModes.filter { it.physicalWidth == display.mode.physicalWidth }.maxOf { it.refreshRate }
    key(name) {
        val devices = Session.devices
        val element = remember { Element() }
        DisposableEffect(Unit) {
            onDispose {
                element.gone = true
                BoinkEngine.gpuSurface(name.toByteArray(), 0, 0, 0, 2)
            }
        }
        AndroidExternalSurface(if (devices == null) m else m.then(remember { devices.surface(name) })) {
            onSurface { surface, w, h ->
                // The system runs a game at 60 Hz when nothing asks for more.
                if (Build.VERSION.SDK_INT >= 30 && BoinkEngine.frameState() and 1 != 0) surface.setFrameRate(fastest, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
                val bytes = name.toByteArray()
                val window = BoinkEngine.gpuWindow(surface)
                BoinkEngine.gpuSurface(bytes, window, w, h, 0)
                // A frame loop of this surface can start now.
                Session.frames?.poke()
                surface.onChanged { nw, nh -> BoinkEngine.gpuSurface(bytes, window, nw, nh, 1) }
                surface.onDestroyed {
                    if (!element.gone) BoinkEngine.gpuSurface(bytes, 0, 0, 0, 0)
                    BoinkEngine.gpuRelease(window)
                }
            }
        }
    }
}

/** `gone`: the page removed the element, and the engine knows it. */
private class Element(var gone: Boolean = false)
