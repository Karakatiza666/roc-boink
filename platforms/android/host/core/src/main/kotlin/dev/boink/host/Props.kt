// The attribute words of the V1 vocabulary (boink_mobile.h "Words"): the same decoder as tests/mobile/parity.py.
package dev.boink.host

/** Decoded values: a word String, a Long, a Boolean, a List of titles, or a Map (length, padding, color, palette). */
object Props {
    private val number = Regex("[0-9]+")
    private val hex = Regex("#[0-9a-f]{6}")
    private val hexAlpha = Regex("#[0-9a-f]{8}")

    fun number(w: String): Long {
        need(number.matches(w)) { "not a number" }
        need(w == "0" || w[0] != '0') { "leading zero" }
        need(w.length <= 10 && w.toLong() <= 0xFFFFFFFFL) { "number over 4294967295" }
        return w.toLong()
    }

    private fun hexColor(w: String): String {
        need(hex.matches(w)) { "not a color" }
        return w
    }

    /** The value of attribute [attr] of [tag] with wire text [w]; WireError when the word is not V1. */
    fun decode(tag: String, attr: String, w: String): Any {
        val el = Wire.ELEMENTS[tag] ?: throw WireError("not a tag")
        if (attr in Wire.ANIM_ATTRS) return w
        need(attr in el.first || attr in Wire.GLOBALS) { "attribute not on tag" }
        return when (attr) {
            "width", "height" -> when {
                w == "wrap" || w == "fill" -> w
                else -> {
                    val p = listOf("fixed", "min", "max").firstOrNull { w.startsWith("$it:") } ?: throw WireError("not a length")
                    mapOf(p to number(w.substring(p.length + 1)))
                }
            }
            "pose" -> {
                need(w.isEmpty() || w.startsWith("pose ")) { "not a pose" }
                w
            }
            "spacing", "radius" -> number(w)
            "anchor" -> w.also { need(w in Wire.ANCHOR_WORDS) { "not an anchor" } }
            "data-control" -> number(w).also { need(it < 32) { "not a virtual button" } }
            "padding" -> {
                val parts = w.split(" ")
                need(parts.size == 4) { "padding is four numbers" }
                listOf("start", "top", "end", "bottom").zip(parts.map(::number)).toMap()
            }
            "align" -> {
                if (tag == "row") need(w in Wire.VALIGN) { "not a vertical alignment" } else need(w in Wire.HALIGN) { "not a horizontal alignment" }
                w
            }
            "color", "compose-ripple-color" -> if (w in Wire.COLOR) w else mapOf("hex" to hexColor(w))
            "fill" -> when {
                w in Wire.COLOR -> w
                w.length != 9 -> mapOf("hex" to hexColor(w))
                else -> {
                    need(hexAlpha.matches(w)) { "not a color" }
                    mapOf("hex" to w.substring(0, 7), "alpha" to w.substring(7).toLong(16))
                }
            }
            "palette" -> {
                val out = LinkedHashMap<String, Map<String, String>>()
                var last = -1
                for (entry in if (w.isEmpty()) emptyList() else w.split(";")) {
                    val eq = entry.indexOf('=')
                    need(eq >= 0) { "not a palette entry" }
                    val tok = entry.substring(0, eq)
                    val v = entry.substring(eq + 1)
                    need(tok in Wire.PALETTE_ORDER) { "not a palette token" }
                    val at = Wire.PALETTE_ORDER.indexOf(tok)
                    need(at > last) { "palette tokens out of order" }
                    last = at
                    val slash = v.indexOf('/')
                    val light = if (slash < 0) v else v.substring(0, slash)
                    val dark = if (slash < 0) v else v.substring(slash + 1)
                    out[tok] = mapOf("light" to hexColor(light), "dark" to hexColor(dark))
                }
                out
            }
            "text-style" -> w.also { need(w in Wire.STYLE_WORDS) { "not a text style" } }
            "variant" -> w.also { need(w in Wire.VARIANT) { "not a button variant" } }
            "enabled", "checked" -> {
                need(w in Wire.BOOL_WORDS) { "not true or false" }
                w == "true"
            }
            "size" -> w.also { need(w in Wire.BARSIZE) { "not a bar size" } }
            "present" -> w.also { need(w in Wire.PRESENT) { "not a presentation" } }
            "role" -> w.also { need(w in Wire.ROLE) { "not a button role" } }
            "keyboard" -> w.also { need(w in Wire.KEYBOARD) { "not a keyboard" } }
            "autofill" -> w.also { need(w in Wire.AUTOFILL) { "not an autofill hint" } }
            "lines" -> number(w)
            "submit", "indeterminate", "hidden", "selected", "secure" -> {
                need(w.isEmpty()) { "$attr has no value" }
                true
            }
            "choices" -> {
                need('\r' !in w) { "a title has a CR" }
                if (w.isEmpty()) emptyList<String>() else w.split("\n")
            }
            else -> w
        }
    }

    private val real = Regex("-?[0-9]+(\\.[0-9]+)?([eE][+-]?[0-9]+)?")

    private fun finite(w: String): Double? = if (real.matches(w)) w.toDouble().takeIf { it.isFinite() } else null

    /** The part of a `progress` bar that is drawn, 0 to 1 (null: not given); the rules are in boink_mobile.h. */
    fun fraction(value: String?, max: String?): Double {
        val v = finite(value ?: "0")
        val m = finite(max ?: "100")
        return if (v != null && m != null && v > 0 && m > 0) minOf(v / m, 1.0) else 0.0
    }

    /** The range of a `slider` and the steps of its value (the rules are in boink_mobile.h). */
    class Range(min: String?, max: String?, step: String?) {
        val min: Double = finite(min ?: "0") ?: 0.0
        val max: Double = maxOf(finite(max ?: "100") ?: 100.0, this.min)
        val step: Double = finite(step ?: "1") ?: 1.0
        private val digits = if (this.step > 0) maxOf(places(this.step), places(this.min)) else 10

        /** [v] in the range, at a whole number of steps from [min]. */
        fun snap(v: Double): Double {
            val x = v.coerceIn(min, max)
            if (step <= 0) return x
            val at = min + kotlin.math.floor((x - min) / step + 0.5) * step
            return if (at > max + step * 1e-9) at - step else at
        }

        /** The snapped value of the wire text [value] (absent or no number: [min]). */
        fun of(value: String?): Double = snap(value?.let(::finite) ?: min)

        /** The text of a drawn value: as many decimals as the step and the minimum have. */
        fun text(v: Double): String {
            val t = trim(String.format(java.util.Locale.ROOT, "%.${digits}f", v))
            return if (t == "-0") "0" else t
        }

        private fun trim(t: String) = if ('.' in t) t.trimEnd('0').trimEnd('.') else t
        private fun places(n: Double): Int = trim(String.format(java.util.Locale.ROOT, "%.10f", n)).let { if ('.' in it) it.length - it.indexOf('.') - 1 else 0 }
    }

    // Typed views for the Compose factory; absent means the default of boink_mobile.h.

    sealed interface Length
    data object Wrap : Length
    data object Fill : Length
    data class Fixed(val dp: Long) : Length
    data class AtLeast(val dp: Long) : Length
    data class AtMost(val dp: Long) : Length

    fun length(v: Any?): Length = when (v) {
        "fill" -> Fill
        is Map<*, *> -> when (val k = v.keys.single()) {
            "fixed" -> Fixed(v[k] as Long)
            "min" -> AtLeast(v[k] as Long)
            else -> AtMost(v[k] as Long)
        }
        else -> Wrap
    }

    data class Insets(val start: Long, val top: Long, val end: Long, val bottom: Long)

    fun insets(v: Any?): Insets = (v as? Map<*, *>)?.let { Insets(it["start"] as Long, it["top"] as Long, it["end"] as Long, it["bottom"] as Long) } ?: Insets(0, 0, 0, 0)

    /** A color: a palette token, or RGB. Malformed is on-surface (the release rule). */
    sealed interface Ink
    data class Token(val name: String) : Ink
    data class Rgb(val rgb: Int, val alpha: Int = 255) : Ink

    fun ink(v: Any?): Ink? = when (v) {
        null -> null
        is String -> Token(v)
        is Map<*, *> -> Rgb((v["hex"] as String).substring(1).toInt(16), (v["alpha"] as Long? ?: 255L).toInt())
        else -> Token("on-surface")
    }

    /** A subtree palette: token to (light, dark) RGB. */
    @Suppress("UNCHECKED_CAST")
    fun palette(v: Any?): Map<String, Pair<Int, Int>> = (v as? Map<String, Map<String, String>>)?.mapValues { (_, m) ->
        m.getValue("light").substring(1).toInt(16) to m.getValue("dark").substring(1).toInt(16)
    } ?: emptyMap()
}
