// The JSON of tests/mobile/parity.py state.jsonl: sorted keys, no spaces, UTF-8 kept (json.dumps ensure_ascii=False).
package dev.boink.host

object Json {
    /** Python's order of str: by code point. */
    val keys: Comparator<String> = Comparator { a, b ->
        val x = a.codePoints().toArray()
        val y = b.codePoints().toArray()
        for (i in 0 until minOf(x.size, y.size)) if (x[i] != y[i]) return@Comparator x[i].compareTo(y[i])
        x.size.compareTo(y.size)
    }

    /** Python's order of lists of numbers and strings: element by element. */
    val order: Comparator<List<Any>> = Comparator { a, b ->
        for (i in 0 until minOf(a.size, b.size)) {
            val c = one(a[i], b[i])
            if (c != 0) return@Comparator c
        }
        a.size.compareTo(b.size)
    }

    private fun one(x: Any, y: Any): Int = when {
        x is String && y is String -> keys.compare(x, y)
        else -> num(x).compareTo(num(y))
    }

    private fun num(x: Any): java.math.BigInteger = when (x) {
        is ULong -> java.math.BigInteger(x.toString())
        is Number -> java.math.BigInteger.valueOf(x.toLong())
        else -> throw IllegalArgumentException("not a number: $x")
    }

    fun write(v: Any?): String = StringBuilder().also { put(it, v) }.toString()

    private fun put(out: StringBuilder, v: Any?) {
        when (v) {
            null -> out.append("null")
            is Boolean -> out.append(v)
            is ULong -> out.append(v.toString())
            is Number -> out.append(v.toLong())
            is String -> str(out, v)
            is Map<*, *> -> {
                out.append('{')
                v.entries.sortedWith { a, b -> keys.compare(a.key as String, b.key as String) }.forEachIndexed { i, e ->
                    if (i > 0) out.append(',')
                    str(out, e.key as String)
                    out.append(':')
                    put(out, e.value)
                }
                out.append('}')
            }
            is List<*> -> {
                out.append('[')
                v.forEachIndexed { i, x ->
                    if (i > 0) out.append(',')
                    put(out, x)
                }
                out.append(']')
            }
            else -> throw IllegalArgumentException("no JSON for ${v::class}")
        }
    }

    private fun str(out: StringBuilder, s: String) {
        out.append('"')
        for (ch in s) {
            when (ch) {
                '"' -> out.append("\\\"")
                '\\' -> out.append("\\\\")
                '\n' -> out.append("\\n")
                '\r' -> out.append("\\r")
                '\t' -> out.append("\\t")
                '\b' -> out.append("\\b")
                '\u000c' -> out.append("\\f")
                else -> if (ch < ' ') out.append("\\u%04x".format(ch.code)) else out.append(ch)
            }
        }
        out.append('"')
    }
}
