// The default palette of boink_mobile.h as a Material 3 ColorScheme; a `palette` attribute overrides it for a subtree.
package dev.boink.host

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle

/** The palette in effect: token to (light, dark) RGB, the nearest ancestor's value first. */
val LocalBoinkPalette = compositionLocalOf { Wire.PALETTE_DEFAULT }
val LocalBoinkDark = compositionLocalOf { false }

private fun rgb(v: Int, alpha: Int = 255) = Color(alpha shl 24 or v)

fun boinkScheme(dark: Boolean, p: Map<String, Pair<Int, Int>>): ColorScheme {
    fun c(t: String) = rgb(p.getValue(t).let { if (dark) it.second else it.first })
    val base = if (dark) darkColorScheme() else lightColorScheme()
    return base.copy(primary = c("primary"), onPrimary = c("on-primary"), surface = c("surface"), onSurface = c("on-surface"), secondary = c("secondary"), error = c("error"), outline = c("outline"))
}

/** A subtree with its own `palette` (column, row, list, form). */
@Composable
fun PaletteScope(node: Node, content: @Composable () -> Unit) {
    val own = Props.palette(node.prop("palette"))
    if (own.isEmpty()) return content()
    val merged = LocalBoinkPalette.current + own
    CompositionLocalProvider(LocalBoinkPalette provides merged) {
        MaterialTheme(colorScheme = boinkScheme(LocalBoinkDark.current, merged)) {
            // A text with no `color` has the `on-surface` of the nearest palette, as on iOS.
            if ("on-surface" in own) CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurface, content = content) else content()
        }
    }
}

/** A color word through the palette in effect; transparent is always clear. */
@Composable
fun ink(v: Props.Ink?): Color? = when (v) {
    null -> null
    is Props.Rgb -> rgb(v.rgb, v.alpha)
    is Props.Token -> when (v.name) {
        "transparent" -> Color.Transparent
        "primary" -> MaterialTheme.colorScheme.primary
        "on-primary" -> MaterialTheme.colorScheme.onPrimary
        "surface" -> MaterialTheme.colorScheme.surface
        "secondary" -> MaterialTheme.colorScheme.secondary
        "error" -> MaterialTheme.colorScheme.error
        "outline" -> MaterialTheme.colorScheme.outline
        else -> MaterialTheme.colorScheme.onSurface
    }
}

@Composable
fun textStyle(word: Any?): TextStyle = MaterialTheme.typography.let {
    when (word) {
        "display-large" -> it.displayLarge
        "headline-medium" -> it.headlineMedium
        "title-large" -> it.titleLarge
        "body-medium" -> it.bodyMedium
        "label-large" -> it.labelLarge
        "label-small" -> it.labelSmall
        else -> it.bodyLarge
    }
}
