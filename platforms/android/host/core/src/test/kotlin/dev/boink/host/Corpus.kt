// The P1 corpus files (packages/mobile/boink_mobile.h "Conformance corpus") for the JVM tests.
package dev.boink.host

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

val REPO = File(System.getProperty("boink.repo") ?: "../../../..").canonicalFile
val CASES = listOf("counter", "controls", "rows", "fade", "motion", "tasks")

fun caseDir(name: String) = File(REPO, "tests/mobile/parity/$name")

/** One turn of turns.bin: the record bytes and the arena bytes. */
class CorpusTurn(val records: ByteArray, val arena: ByteArray)

fun readTurns(data: ByteArray): List<CorpusTurn> {
    val bb = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
    check(data.size >= 12 && String(data, 0, 4, Charsets.US_ASCII) == Wire.CORPUS_MAGIC) { "turns.bin: no BMOB magic" }
    check(bb.getInt(4) == Wire.VERSION) { "turns.bin: wire version ${bb.getInt(4)}" }
    val n = bb.getInt(8)
    var at = 12
    val out = ArrayList<CorpusTurn>()
    repeat(n) {
        val count = bb.getInt(at)
        val alen = bb.getInt(at + 4)
        at += 8
        val rec = data.copyOfRange(at, at + count * Wire.RECORD_SIZE)
        at += count * Wire.RECORD_SIZE
        out.add(CorpusTurn(rec, data.copyOfRange(at, at + alen)))
        at += alen
    }
    check(at == data.size) { "turns.bin: ${data.size - at} bytes after the last turn" }
    return out
}

/** A quoted intent value to bytes (\" \\ \xNN). */
fun unquote(q: String): ByteArray {
    require(q.length >= 2 && q.first() == '"' && q.last() == '"') { "not a quoted value: $q" }
    val out = java.io.ByteArrayOutputStream()
    val b = q.substring(1, q.length - 1)
    var i = 0
    while (i < b.length) {
        if (b[i] == '\\') {
            if (b[i + 1] == 'x') {
                out.write(b.substring(i + 2, i + 4).toInt(16))
                i += 4
            } else {
                out.write(b[i + 1].code)
                i += 2
            }
        } else {
            out.write(b[i].code)
            i += 1
        }
    }
    return out.toByteArray()
}

/** Bare words and quoted values of an intent line (quotes kept). */
fun intentWords(line: String): List<String> {
    val out = ArrayList<String>()
    var i = 0
    while (i < line.length) {
        when {
            line[i] == ' ' -> i += 1
            line[i] == '"' -> {
                var j = i + 1
                while (line[j] != '"') j += if (line[j] == '\\') 2 else 1
                out.add(line.substring(i, j + 1))
                i = j + 1
            }
            else -> {
                val j = line.indexOf(' ', i).let { if (it < 0) line.length else it }
                out.add(line.substring(i, j))
                i = j
            }
        }
    }
    return out
}

/** The words of a step line, as the sink reads them: quoted words keep a leading quote, escapes undone. */
fun stepWords(line: String): List<String> {
    val out = ArrayList<String>()
    var i = 0
    while (i < line.length) {
        when {
            line[i] == ' ' || line[i] == '\t' -> i += 1
            line[i] == '"' -> {
                val w = StringBuilder("\"")
                i += 1
                while (i < line.length && line[i] != '"') {
                    if (line[i] == '\\' && i + 1 < line.length) {
                        i += 1
                        w.append(if (line[i] == 'n') '\n' else line[i])
                    } else w.append(line[i])
                    i += 1
                }
                i += 1
                out.add(w.toString())
            }
            else -> {
                var j = i
                while (j < line.length && line[j] != ' ' && line[j] != '\t') j += 1
                out.add(line.substring(i, j))
                i = j
            }
        }
    }
    return out
}

/** The sink transcript as (step line, output lines) blocks, in order. */
fun transcriptBlocks(text: String): List<Pair<String, List<String>>> {
    val out = ArrayList<Pair<String, MutableList<String>>>()
    for (line in text.split("\n")) {
        if (line.startsWith("> ")) out.add(line.substring(2) to ArrayList()) else if (out.isNotEmpty()) out.last().second.add(line)
    }
    return out.map { (s, l) -> s to l.dropLastWhile { it.isEmpty() } }
}

/** A small JSON reader for wire-v1.json and state.jsonl (objects keep their order). */
class MiniJson(private val s: String) {
    private var i = 0

    fun parse(): Any? = value().also { ws(); check(i == s.length) { "JSON: text after the value" } }

    private fun ws() {
        while (i < s.length && s[i].isWhitespace()) i++
    }

    private fun value(): Any? {
        ws()
        return when (s[i]) {
            '{' -> {
                i++
                val m = LinkedHashMap<String, Any?>()
                ws()
                if (s[i] == '}') { i++; return m }
                while (true) {
                    ws()
                    val k = str()
                    ws(); check(s[i++] == ':')
                    m[k] = value()
                    ws()
                    if (s[i++] == '}') return m
                }
                @Suppress("UNREACHABLE_CODE") m
            }
            '[' -> {
                i++
                val l = ArrayList<Any?>()
                ws()
                if (s[i] == ']') { i++; return l }
                while (true) {
                    l.add(value())
                    ws()
                    if (s[i++] == ']') return l
                }
                @Suppress("UNREACHABLE_CODE") l
            }
            '"' -> str()
            't' -> { i += 4; true }
            'f' -> { i += 5; false }
            'n' -> { i += 4; null }
            else -> {
                val j = i
                while (i < s.length && (s[i].isDigit() || s[i] in "-+.eE")) i++
                val t = s.substring(j, i)
                if (t.any { it in ".eE" }) t.toDouble() else t.toLong()
            }
        }
    }

    private fun str(): String {
        check(s[i++] == '"')
        val out = StringBuilder()
        while (s[i] != '"') {
            if (s[i] == '\\') {
                i++
                when (val c = s[i++]) {
                    'n' -> out.append('\n'); 't' -> out.append('\t'); 'r' -> out.append('\r'); 'b' -> out.append('\b'); 'f' -> out.append('\u000c')
                    'u' -> { out.append(s.substring(i, i + 4).toInt(16).toChar()); i += 4 }
                    else -> out.append(c)
                }
            } else out.append(s[i++])
        }
        i++
        return out.toString()
    }
}
