// The Android side of the core web APIs (design 0010 web-apis 3.1): the clipboard of kinds 40 and 41 and the upload of a
// file part (`boink-file-range`).
package dev.boink.host

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

class WebApisTest {
    private class FakeClipboard(var held: String? = null, val refuse: Boolean = false) : SystemClipboard {
        override fun text(): String? = if (refuse) throw SecurityException("not in front") else held

        override fun setText(text: String) {
            if (refuse) throw SecurityException("not in front")
            held = text
        }
    }

    private class Rig(clipboard: SystemClipboard?) {
        val engine = ScriptEngine()
        val answers = ArrayList<String>()
        val log = ArrayList<String>()
        val host = Host(object : Engine by engine {
            override fun clipboardDone(id: Int, status: Int, text: ByteArray) {
                answers.add("$id $status ${text.decodeToString()}")
            }
        }, { 0L }, parser = FakeParser, clipboard = clipboard)

        init {
            host.onLog = { _, text -> log.add(text) }
            host.start()
        }

        fun read(id: Long) = host.effect(BoinkEngine.EFFECT_CLIPBOARD_READ, id, ByteArray(0), ByteArray(0))

        fun write(id: Long, text: String) = host.effect(BoinkEngine.EFFECT_CLIPBOARD_WRITE, id, text.toByteArray(), ByteArray(0))
    }

    @Test fun aClipboardEffectIsAnsweredInATurnOfItsOwn() {
        val board = FakeClipboard()
        val r = Rig(board)
        r.read(1)
        r.write(2, "two\nlines")
        r.read(3)
        assertEquals("two\nlines", board.held)
        assertEquals(listOf("1 7 ", "2 200 ", "3 200 two\nlines"), r.answers)
        // The log has no text of the app.
        assertEquals(listOf("clipboard: read, 7", "clipboard: write, 9 chars, 200", "clipboard: read, 200"), r.log)
    }

    @Test fun aRefusedOrMissingClipboardAnswersDeniedOrNotHere() {
        val refused = Rig(FakeClipboard(refuse = true))
        refused.read(1)
        refused.write(2, "x")
        assertEquals(listOf("1 5 the clipboard: not in front", "2 5 the clipboard: not in front"), refused.answers)
        val none = Rig(null)
        none.read(7)
        assertEquals(listOf("7 3 the clipboard: not in this session"), none.answers)
    }

    @Test fun aFileBodyIsTheWholeFileOrAtMostLenBytesFromStart() {
        val f = File.createTempFile("boink-part", ".bin")
        try {
            val bytes = ByteArray(100) { it.toByte() }
            f.writeBytes(bytes)
            assertArrayEquals(bytes, fileBody(f.path, null))
            assertArrayEquals(bytes.copyOfRange(10, 30), fileBody(f.path, 10L to 20L))
            // A part over the end gives the bytes that are there; a start past the end gives none.
            assertArrayEquals(bytes.copyOfRange(90, 100), fileBody(f.path, 90L to 50L))
            assertArrayEquals(ByteArray(0), fileBody(f.path, 200L to 5L))
        } finally {
            f.delete()
        }
        assertNull(fileBody(f.path, null))
    }
}
