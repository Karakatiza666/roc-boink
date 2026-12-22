// `<image src="https://...">`: the load off the main thread, the decoded bitmaps in memory, and the three looks (the placeholder,
// the image, the broken-image mark). The bytes and their disk cache are ImageStore (core).
package dev.boink.host

import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.util.Log
import android.util.LruCache
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A decoded image and the size of the original, which is its natural size (one pixel is one dp, as a point on iOS). */
private class Picture(val bitmap: Bitmap, val width: Int, val height: Int)

private object Images {
    private val memory = object : LruCache<String, Picture>((Runtime.getRuntime().maxMemory() / 8 / 1024).toInt()) {
        override fun sizeOf(key: String, value: Picture) = value.bitmap.allocationByteCount / 1024
    }
    private var store: ImageStore? = null

    @Synchronized
    private fun store(ctx: Context) = store ?: ImageStore(File(ctx.cacheDir, "boink-images")).also { store = it }

    private fun debuggable(ctx: Context) = ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    fun cached(key: String): Picture? = memory.get(key)

    /** Blocks. Null: no image (the reason is in the log). */
    fun load(ctx: Context, key: String, url: String, boxW: Int?, boxH: Int?): Picture? {
        cached(key)?.let { return it }
        return try {
            val store = store(ctx)
            val source = ImageDecoder.createSource(ByteBuffer.wrap(store.bytes(url)))
            var w = 0
            var h = 0
            // ImageDecoder turns a JPEG as its EXIF data says, as UIImage does.
            val bitmap = try {
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    w = info.size.width
                    h = info.size.height
                    decoder.setTargetSampleSize(imageSample(w, h, boxW, boxH))
                }
            } catch (e: Exception) {
                store.drop(url)
                throw e
            }
            imageLogLine(debuggable(ctx), url, "${bitmap.width}x${bitmap.height} of ${w}x$h")?.let { Log.i("Boink", it) }
            Picture(bitmap, w, h).also { memory.put(key, it) }
        } catch (e: Exception) {
            imageLogLine(debuggable(ctx), url, e.message)?.let { Log.w("Boink", it) }
            null
        } catch (e: OutOfMemoryError) {
            imageLogLine(debuggable(ctx), url, e.message)?.let { Log.w("Boink", it) }
            null
        }
    }
}

private class PicturePainter(picture: Picture, density: Float) : Painter() {
    private val image = picture.bitmap.asImageBitmap()
    override val intrinsicSize = Size(picture.width * density, picture.height * density)
    override fun DrawScope.onDraw() {
        drawImage(image, dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()), filterQuality = FilterQuality.Medium)
    }
}

/** The side that `width` or `height` of [n] limits, in pixels. */
private fun side(n: Node, axis: String, density: Float): Int? = when (val l = Props.length(n.prop(axis))) {
    is Props.Fixed -> (l.dp * density).roundToInt().coerceAtLeast(1)
    is Props.AtMost -> (l.dp * density).roundToInt().coerceAtLeast(1)
    else -> null
}

/**
 * The image of `src`. While it loads the image of `placeholder` shows, or nothing; a load that fails shows a broken-image
 * mark in the middle of its room. A new load of a URL that failed asks the server again.
 */
@Composable
internal fun RemoteImage(n: Node, src: String, mod: Modifier) {
    val ctx = LocalContext.current.applicationContext
    val density = LocalDensity.current.density
    var boxW = side(n, "width", density)
    var boxH = side(n, "height", density)
    // No size attribute limits it: the screen does.
    if (boxW == null && boxH == null) {
        boxW = ctx.resources.displayMetrics.widthPixels
        boxH = ctx.resources.displayMetrics.heightPixels
    }
    val key = "${boxW}x$boxH $src"
    var picture by remember(key) { mutableStateOf(Images.cached(key)) }
    var failed by remember(key) { mutableStateOf(false) }
    LaunchedEffect(key) {
        if (picture == null && src.isNotEmpty()) {
            val got = withContext(Dispatchers.IO) { Images.load(ctx, key, src, boxW, boxH) }
            if (got == null) failed = true else picture = got
        }
    }
    val shown = picture
    val label = n.attr("aria-label")
    val placeholder = n.attr("placeholder")
    when {
        shown != null -> androidx.compose.foundation.Image(remember(shown, density) { PicturePainter(shown, density) }, label, mod)
        failed -> Box(mod, contentAlignment = Alignment.Center) { Icon(BROKEN_IMAGE, null, Modifier.size(24.dp)) }
        !placeholder.isNullOrEmpty() -> NamedImage(placeholder, label, mod)
        else -> Spacer(mod)
    }
}
