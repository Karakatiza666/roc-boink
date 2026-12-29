// The text engine of core `TextRaster` with the fonts of Android ([TextEngine]).
package dev.boink.host

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.fonts.Font
import android.graphics.fonts.FontFamily
import java.nio.ByteBuffer

object SystemText : TextEngine {
    /** The fonts of the app by their family, in lower case. */
    private val added = HashMap<String, Typeface>()

    /** The last canvas: the glyphs of a sheet have few sizes. */
    private var bitmap: Bitmap? = null

    override fun add(family: String, bytes: ByteArray): Boolean {
        // A Font takes only a direct buffer.
        val data = ByteBuffer.allocateDirect(bytes.size).put(bytes)
        data.rewind()
        val font = FontFamily.Builder(Font.Builder(data).build()).build()
        added[family.lowercase()] = Typeface.CustomFallbackBuilder(font).setSystemFallback("sans-serif").build()
        return true
    }

    override fun metrics(family: String, weight: Int, px: Int): Long {
        val m = paint(family, weight, px).fontMetrics
        return ((-m.ascent).toRawBits().toLong() shl 32) or (m.descent.toRawBits().toLong() and 0xffffffffL)
    }

    override fun measure(family: String, weight: Int, px: Int, text: String): Float {
        val p = paint(family, weight, px)
        val between = text.indexOf('\u0001')
        if (between < 0) return p.measureText(text)
        val pair = text.removeRange(between, between + 1)
        p.fontFeatureSettings = "'kern' 1, 'liga' 0, 'clig' 0"
        val kerned = p.measureText(pair)
        p.fontFeatureSettings = "'kern' 0, 'liga' 0, 'clig' 0"
        return kerned - p.measureText(pair)
    }

    override fun draw(family: String, weight: Int, px: Int, text: String, x: Float, y: Float, rgba: ByteBuffer, w: Int, h: Int): Boolean {
        val b = bitmap?.takeIf { it.width == w && it.height == h }?.also { it.eraseColor(Color.TRANSPARENT) }
            ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { bitmap?.recycle(); bitmap = it }
        Canvas(b).drawText(text, x, y, paint(family, weight, px))
        // The pixels of ARGB_8888 are premultiplied RGBA in memory.
        b.copyPixelsToBuffer(rgba)
        return true
    }

    private fun paint(family: String, weight: Int, px: Int) = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
        color = Color.WHITE
        hinting = Paint.HINTING_OFF
        textSize = px.toFloat()
        typeface = typeface(family, weight.coerceIn(1, 1000))
    }

    /** The first family of the CSS list that is there, else the font of the system. */
    private fun typeface(list: String, weight: Int): Typeface {
        for (word in list.split(',')) {
            val name = word.trim(' ', '\t', '"', '\'').lowercase()
            added[name]?.let { return it }
            val system = when (name) {
                "" -> null
                "sans-serif", "system-ui", "ui-sans-serif", "ui-rounded" -> Typeface.DEFAULT
                "monospace", "ui-monospace" -> Typeface.MONOSPACE
                "serif", "ui-serif" -> Typeface.SERIF
                // Android gives its default font for a family that it has not.
                else -> Typeface.create(name, Typeface.NORMAL).takeIf { it != Typeface.DEFAULT }
            }
            if (system != null) return Typeface.create(system, weight, false)
        }
        return Typeface.create(Typeface.DEFAULT, weight, false)
    }
}
