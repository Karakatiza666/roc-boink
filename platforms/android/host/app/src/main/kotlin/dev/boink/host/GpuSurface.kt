// The element `gpu-surface` (GPU14, docs/design/gpu-worker-design.md 6.6): an AndroidExternalSurface whose Surface goes
// to the engine as an ANativeWindow. The engine's GPU thread makes a Vulkan surface of it (core GpuDevice.surface!) and
// presents into it at each GpuDevice.frame!; nothing of it is drawn by Compose.
package dev.boink.host

import android.hardware.display.DisplayManager
import android.os.Build
import android.view.Display
import android.view.Surface
import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.union
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

/** `apk.sh` with FULLSCREEN=1. */
internal val LocalFullScreen = staticCompositionLocalOf { false }

/**
 * What the page stays clear of. The bars of a full screen app slide away at each start and return: a page that follows
 * them gives a game a new size, with a new swapchain, in each frame of that.
 */
@Composable
internal fun safeInsets(): WindowInsets =
    if (LocalFullScreen.current) WindowInsets.displayCutout.union(WindowInsets.ime) else WindowInsets.safeDrawing

/**
 * The surface of the element's `name`, with its size in device pixels. Without `width` it fills the width, without
 * `height` it is 200 high. The system takes the window of a hidden app: the engine keeps the surface for the next
 * window. When the window or the element goes, the engine lets go of the window first; then the window is released.
 *
 * In a full screen app, a surface that touches the edge of the safe area goes on to the edge of the window (`SafeArea`),
 * also under the camera. The other elements stay in the safe area.
 */
@Composable
internal fun GpuSurface(host: Host, n: Node, mod: Modifier) {
    val name = n.attr("name") ?: ""
    var m = mod
    if (n.attr("width") == null) m = m.fillMaxWidth()
    if (n.attr("height") == null) m = m.height(200.dp)
    val display = LocalContext.current.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
    val fastest = display.supportedModes.filter { it.physicalWidth == display.mode.physicalWidth }.maxOf { it.refreshRate }
    key(name) {
        val devices = Session.devices
        DisposableEffect(Unit) {
            // The element has another name now. The host knows the elements that the page removes (`Host.onSurfaceGone`), and
            // the views of a destroyed Activity go while the element stays.
            onDispose { if (host.mirror.live(n.key) != null && (n.attr("name") ?: "") != name) Session.surfaces.gone(name) }
        }
        val input = if (devices == null) Modifier else remember { devices.surface(name) }
        Grown(m) { place ->
            AndroidExternalSurface(place.then(input)) {
                onSurface { surface, w, h ->
                    // The system runs a game at 60 Hz when nothing asks for more.
                    if (Build.VERSION.SDK_INT >= 30 && BoinkEngine.frameState() and 1 != 0) surface.setFrameRate(fastest, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
                    val window = BoinkEngine.gpuWindow(surface)
                    Session.surfaces.made(name, window, w, h)
                    // A frame loop of this surface can start now.
                    Session.frames?.poke()
                    surface.onChanged { nw, nh ->
                        Session.surfaces.sized(name, window, nw, nh)
                        // An idle frame loop of this surface has a turn in the new size.
                        Session.frames?.poke()
                    }
                    surface.onDestroyed {
                        Session.surfaces.lost(name, window)
                        BoinkEngine.gpuRelease(window)
                    }
                }
            }
        }
    }
}

/** [content] gets the modifier that fills the box of [mod], in a full screen app with what the box grows by. */
@Composable
private fun Grown(mod: Modifier, content: @Composable (Modifier) -> Unit) {
    if (!LocalFullScreen.current) return content(mod)
    val safe = safeInsets()
    val density = LocalDensity.current
    // Null until the box has its place: the surface then starts with its last size.
    var grow by remember { mutableStateOf<List<Int>?>(null) }
    Box(mod.onGloballyPositioned {
        val b = it.boundsInRoot()
        val root = it.findRootCoordinates().size
        val insets = intArrayOf(safe.getLeft(density, LayoutDirection.Ltr), safe.getTop(density), safe.getRight(density, LayoutDirection.Ltr), safe.getBottom(density))
        grow = SafeArea.grow(intArrayOf(b.left.toInt(), b.top.toInt(), b.right.toInt(), b.bottom.toInt()), insets, root.width, root.height).asList()
    }) {
        val (l, t, r, b) = grow ?: return@Box
        content(Modifier.layout { measurable, c ->
            val p = measurable.measure(Constraints.fixed(c.maxWidth + l + r, c.maxHeight + t + b))
            layout(c.maxWidth, c.maxHeight) { p.place(-l, -t) }
        })
    }
}
