// The UTF-16 index <-> UTF-8 byte offset converters.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class Utf8OffsetsTest {
    private val cases = listOf(
        "abc" to listOf(0 to 0, 1 to 1, 3 to 3),
        "éx" to listOf(1 to 1, 2 to 3, 3 to 4),
        "👍🏽" to listOf(0 to 0, 2 to 4, 4 to 8),
        "a中z" to listOf(1 to 1, 2 to 4, 3 to 5),
        "ab😀" to listOf(2 to 2, 4 to 6),
    )

    @Test fun roundTrip() {
        for ((s, pairs) in cases) for ((idx, byte) in pairs) {
            assertEquals("$s toByte $idx", byte, Utf8Offsets.toByte(s, idx))
            assertEquals("$s toIndex $byte", idx, Utf8Offsets.toIndex(s, byte))
        }
    }

    @Test fun insideSequenceClampsDown() {
        assertEquals(1, Utf8Offsets.toIndex("a中z", 2))
        assertEquals(1, Utf8Offsets.toIndex("a中z", 3))
        assertEquals(0, Utf8Offsets.toIndex("👍", 3))
        assertEquals(2, Utf8Offsets.toIndex("👍🏽", 5))
    }

    @Test fun pastTheEnd() {
        assertEquals(3, Utf8Offsets.toIndex("abc", 99))
        assertEquals(3, Utf8Offsets.toByte("abc", 99))
    }
}
