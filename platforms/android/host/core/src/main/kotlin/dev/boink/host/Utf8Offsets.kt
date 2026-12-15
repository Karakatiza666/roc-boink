// Caret offsets: UTF-16 index (Compose) <-> UTF-8 byte offset (wire and engine).
package dev.boink.host

object Utf8Offsets {
    /** The UTF-8 byte offset of the UTF-16 index [index] in [s]. */
    fun toByte(s: String, index: Int): Int {
        val end = index.coerceIn(0, s.length)
        var bytes = 0
        var i = 0
        while (i < end) {
            val cp = s.codePointAt(i)
            val n = Character.charCount(cp)
            // A split surrogate pair counts as the whole code point.
            bytes += when {
                cp < 0x80 -> 1
                cp < 0x800 -> 2
                cp < 0x10000 -> 3
                else -> 4
            }
            i += n
        }
        return bytes
    }

    /** The UTF-16 index of the byte offset [offset] in [s]; an offset inside a sequence clamps to the previous code point boundary. */
    fun toIndex(s: String, offset: Int): Int {
        var bytes = 0
        var i = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            val n = when {
                cp < 0x80 -> 1
                cp < 0x800 -> 2
                cp < 0x10000 -> 3
                else -> 4
            }
            if (bytes + n > offset) return i
            bytes += n
            i += Character.charCount(cp)
        }
        return s.length
    }
}
