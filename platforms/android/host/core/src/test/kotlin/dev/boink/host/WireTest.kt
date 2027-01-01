// The Kotlin wire against packages/mobile/boink_mobile.h, boink_engine.h and the vectors of tests/mobile/wire-v1.json.
package dev.boink.host

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Test

class WireTest {
    private val mobile = File(REPO, "packages/mobile/boink_mobile.h").readText()
    private val engine = File(REPO, "platforms/macos/engine/boink_engine.h").readText()

    private fun group(g: String) = Regex("#define BOINK_MOBILE_${g}_\\w+ \"((?:[^\"\\\\]|\\\\.)*)\"").findAll(mobile).map { it.groupValues[1].replace("\\n", "\n") }.toList()

    private fun enum(prefix: String) = Regex("BOINK_${prefix}_(\\w+) = (\\d+)").findAll(engine).associate { it.groupValues[1] to it.groupValues[2].toInt() }

    @Test fun wordGroupsAreTheHeaders() {
        assertEquals(Wire.TAG, group("TAG"))
        assertEquals(Wire.ATTR_NAMES, group("ATTR"))
        assertEquals(Wire.EVENT, group("EVENT"))
        assertEquals(Wire.LENGTH, group("LENGTH"))
        assertEquals(Wire.HALIGN, group("HALIGN"))
        assertEquals(Wire.VALIGN, group("VALIGN"))
        assertEquals(Wire.ANCHOR_WORDS, group("ANCHOR"))
        assertEquals(Wire.COLOR, group("COLOR"))
        assertEquals(Wire.STYLE_WORDS, group("STYLE"))
        assertEquals(Wire.VARIANT, group("VARIANT"))
        assertEquals(Wire.BARSIZE, group("BARSIZE"))
        assertEquals(Wire.PRESENT, group("PRESENT"))
        assertEquals(Wire.ROLE, group("ROLE"))
        assertEquals(Wire.KEYBOARD, group("KEYBOARD"))
        assertEquals(Wire.AUTOFILL, group("AUTOFILL"))
        assertEquals(Wire.BOOL_WORDS, group("BOOL"))
        assertEquals(Wire.SEP, group("SEP"))
        assertEquals(listOf(Wire.CORPUS_MAGIC), group("CORPUS"))
        val num = { n: String -> Regex("#define BOINK_MOBILE_$n (0x[0-9a-f]+|\\d+)u").find(mobile)!!.groupValues[1].let { if (it.startsWith("0x")) it.substring(2).toLong(16) else it.toLong() } }
        assertEquals(Wire.VERSION.toLong(), num("WIRE_VERSION"))
        assertEquals(Wire.RECORD_SIZE.toLong(), num("RECORD_SIZE"))
        assertEquals(Wire.ANIM_DURATION_MS, num("ANIM_DURATION_MS"))
        for ((tok, ld) in Wire.PALETTE_DEFAULT) {
            val t = tok.uppercase().replace('-', '_')
            assertEquals(tok, ld.first.toLong(), num("PALETTE_${t}_LIGHT"))
            assertEquals(tok, ld.second.toLong(), num("PALETTE_${t}_DARK"))
        }
    }

    @Test fun recordCodesAreTheEngineHeaders() {
        val ops = enum("OP")
        val mine = mapOf("TEMPLATE" to Wire.TEMPLATE, "PROTO" to Wire.PROTO, "ATTRDEF" to Wire.ATTRDEF, "HANDLER" to Wire.HANDLER, "SLOT" to Wire.SLOT, "CLONE" to Wire.CLONE,
            "TEXT" to Wire.TEXT, "ATTR" to Wire.ATTR, "PROP" to Wire.PROP, "BOOL" to Wire.BOOL, "STYLE" to Wire.STYLE, "SUB" to Wire.SUB, "UNSUB" to Wire.UNSUB, "MOVE" to Wire.MOVE,
            "REMOVE" to Wire.REMOVE, "INTRO" to Wire.INTRO, "LEAVE" to Wire.LEAVE, "REVIVE" to Wire.REVIVE, "FLIP" to Wire.FLIP, "LAZY" to Wire.LAZY, "TIMER" to Wire.TIMER, "TIMER_CANCEL" to Wire.TIMER_CANCEL)
        assertEquals(ops, mine)
        assertEquals(enum("PROTO"), mapOf("ELEMENT" to Wire.ELEMENT, "TEXT" to Wire.TEXT_NODE, "HOLE_TEXT" to Wire.HOLE_TEXT, "ANCHOR" to Wire.ANCHOR, "SUB" to Wire.SUB_NODE))
        assertEquals(enum("ATTR"), mapOf("STATIC" to Wire.STATIC, "ATTR" to Wire.HOLE_ATTR, "PROP" to Wire.HOLE_PROP, "BOOL" to Wire.HOLE_BOOL, "STYLE" to Wire.HOLE_STYLE))
        assertEquals(Wire.SLOT_KINDS, enum("SLOT").values.toSet())
        assertEquals("0xFFFFFFFFu", Regex("#define BOINK_NONE (\\w+)").find(engine)!!.groupValues[1])
        assertEquals(Wire.TASK_TIMER, Regex("#define BOINK_TASK_TIMER 0x(\\w+)u").find(engine)!!.groupValues[1].toInt(16))
    }

    @Test fun vectorsDecodeAsThePythonReference() {
        val wire = MiniJson(File(REPO, "tests/mobile/wire-v1.json").readText()).parse() as Map<*, *>
        val els = (wire["elements"] as List<*>).map { it as Map<*, *> }
        assertEquals(els.map { it["tag"] }, Wire.ELEMENTS.keys.toList())
        for (e in els) assertEquals(e["tag"].toString(), e["attrs"] to e["events"], Wire.ELEMENTS[e["tag"]]!!.let { it.first to it.second })
        assertEquals(wire["globals"], Wire.GLOBALS)
        for ((k, v) in (wire["vectors"] as List<*>).withIndex()) {
            v as Map<*, *>
            val what = "vector $k (${v["tag"]} ${v["attr"]} ${v["wire"]})"
            val got = try {
                Props.decode(v["tag"] as String, v["attr"] as String, v["wire"] as String)
            } catch (e: WireError) {
                assertEquals(what, v["error"], e.message)
                continue
            }
            assertEquals(what, null, v["error"])
            assertEquals(what, v["value"], got)
        }
    }

    @Test fun sliderValuesAreThePythonReferences() {
        val wire = MiniJson(File(REPO, "tests/mobile/wire-v1.json").readText()).parse() as Map<*, *>
        val rows = (wire["slider"] as List<*>).map { it as Map<*, *> }
        assertEquals(true, rows.size > 15)
        for (r in rows) {
            val range = Props.Range(r["min"] as String?, r["max"] as String?, r["step"] as String?)
            assertEquals("$r", r["sent"], range.text(range.of(r["value"] as String?)))
        }
    }

    @Test fun progressPartIsThePythonReferences() {
        val wire = MiniJson(File(REPO, "tests/mobile/wire-v1.json").readText()).parse() as Map<*, *>
        val rows = (wire["progress"] as List<*>).map { it as Map<*, *> }
        assertEquals(true, rows.size > 20)
        for (r in rows) {
            val got = Props.fraction(r["value"] as String?, r["max"] as String?)
            assertEquals("${r["value"]} of ${r["max"]}", (r["permille"] as Long).toDouble(), got * 1000, 0.5)
        }
    }
}
