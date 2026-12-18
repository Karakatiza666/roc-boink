// One batch as owned bytes: the records and the arena are JVM copies, never native memory (risk 4).
package dev.boink.host

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

class Batch(records: ByteArray, arena: ByteArray) {
    // Own copies: a caller that reuses its buffers after this returns cannot change the batch.
    private val records = records.copyOf()
    private val arena = arena.copyOf()
    private val words = ByteBuffer.wrap(this.records).order(ByteOrder.LITTLE_ENDIAN)

    init {
        need(records.size % Wire.RECORD_SIZE == 0) { "records: ${records.size} bytes, not a multiple of ${Wire.RECORD_SIZE}" }
    }

    val count: Int get() = records.size / Wire.RECORD_SIZE

    /** Field [f] (0 code, 1 a, 2 b, 3 c, 4 d, 5 s1_off, 6 s1_len, 7 s2_off, 8 s2_len, 9 pad) of record [k], as Int bits. */
    fun word(k: Int, f: Int): Int = words.getInt(k * Wire.RECORD_SIZE + f * 4)

    /** The 64-bit block handle of record [k] (byte 40): index in the low 32 bits, generation above. */
    fun block(k: Int): Long = words.getLong(k * Wire.RECORD_SIZE + 40)

    /** The UTF-8 text of a string field pair of record [k] ([f] 5 for s1, 7 for s2). */
    fun str(k: Int, f: Int): String {
        val off = word(k, f).toLong() and 0xffffffffL
        val len = word(k, f + 1).toLong() and 0xffffffffL
        need(off + len <= arena.size) { "record $k: string out of the arena" }
        return try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(arena, off.toInt(), len.toInt())).toString()
        } catch (e: CharacterCodingException) {
            throw WireError("record $k: string is not UTF-8")
        }
    }
}
