// The element `gpu-surface` (GPU14, docs/design/gpu-worker-design.md 6.6): an AndroidExternalSurface whose Surface goes
// to the engine as an ANativeWindow. The engine's GPU thread makes a Vulkan surface of it (core GpuDevice.surface!) and
// presents into it at each GpuDevice.frame!; nothing of it is drawn by Compose.
package dev.boink.host

import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * The surface of the element's `name`, with its size in device pixels. Without `width` it fills the width, without
 * `height` it is 200 high. When it goes, the engine lets go of the window first; then the window is released.
 */
@Composable
internal fun GpuSurface(n: Node, mod: Modifier) {
    val name = n.attr("name") ?: ""
    var m = mod
    if (n.attr("width") == null) m = m.fillMaxWidth()
    if (n.attr("height") == null) m = m.height(200.dp)
    key(name) {
        AndroidExternalSurface(m) {
            onSurface { surface, w, h ->
                val bytes = name.toByteArray()
                val window = BoinkEngine.gpuWindow(surface)
                BoinkEngine.gpuSurface(bytes, window, w, h, 0)
                // A frame loop of this surface can start now.
                Session.frames?.poke()
                surface.onChanged { nw, nh ->
                    BoinkEngine.gpuSurface(bytes, window, nw, nh, 1)
                    // An idle frame loop of this surface has a turn in the new size.
                    Session.frames?.poke()
                }
                surface.onDestroyed {
                    BoinkEngine.gpuSurface(bytes, window, 0, 0, 2)
                    BoinkEngine.gpuRelease(window)
                }
            }
        }
    }
}
