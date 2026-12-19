// The local storage area of the app: the Host writes it, the file `boink/storage.bin` keeps it (ad.md 1).
package dev.boink.host

import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.charset.StandardCharsets.ISO_8859_1
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.util.concurrent.Executor
import java.util.concurrent.Executors

interface Store {
    /** Every stored entry in file order; the main thread, once, before engine.start. It never throws. */
    fun load(): List<Pair<ByteArray, ByteArray>>

    /** The main thread; a null [value] removes the key. */
    fun write(key: ByteArray, value: ByteArray?)

    /** The main thread; returns when the file is written, or after 2 s. */
    fun flush()

    /** The value of [key] now, or null. */
    fun get(key: ByteArray): ByteArray?
}

/** No file: tests, and the default of a Host. */
class MemoryStore(initial: List<Pair<ByteArray, ByteArray>> = emptyList()) : Store {
    private val map = LinkedHashMap<String, ByteArray>().also { m -> for ((k, v) in initial) m[k.toString(ISO_8859_1)] = v }
    override fun load() = map.map { (k, v) -> k.toByteArray(ISO_8859_1) to v }
    override fun write(key: ByteArray, value: ByteArray?) {
        if (value == null) map.remove(key.toString(ISO_8859_1)) else map[key.toString(ISO_8859_1)] = value
    }
    override fun flush() {}
    override fun get(key: ByteArray): ByteArray? = map[key.toString(ISO_8859_1)]
}

/** One file, `BOINKST1`, then for each entry a u32 key length (little endian), the key, a u32 value length and the value. */
class FileStore(
    private val dir: File,
    private val io: Executor = Executors.newSingleThreadExecutor { r -> Thread(r, "boink-store").also { it.isDaemon = true } },
    private val log: (Int, String) -> Unit = { _, _ -> },
) : Store {
    private val file = File(dir, "storage.bin")
    private val tmp = File(dir, "storage.bin.tmp")

    // The map, `dirty` and `queued` change only under `lock`. `queued`: a write job is queued or running.
    private val lock = Object()
    private val map = LinkedHashMap<String, ByteArray>()
    private var dirty = false
    private var queued = false

    /** Tests: called in a write job after the snapshot, before the file is written. */
    internal var beforeSave: () -> Unit = {}

    override fun load(): List<Pair<ByteArray, ByteArray>> {
        val loaded = readFile()
        synchronized(lock) {
            map.clear()
            for ((k, v) in loaded) map[k.toString(ISO_8859_1)] = v
            return map.map { (k, v) -> k.toByteArray(ISO_8859_1) to v }
        }
    }

    // An unreadable file is logged and gives no entries; a damaged one is renamed to storage.bin.bad.
    private fun readFile(): List<Pair<ByteArray, ByteArray>> {
        if (!file.exists()) return emptyList()
        val bytes = try {
            if (file.length() > Int.MAX_VALUE) null else Files.readAllBytes(file.toPath())
        } catch (e: IOException) {
            log(2, "boink: the storage file cannot be read: ${e.message}")
            return emptyList()
        } catch (e: OutOfMemoryError) {
            null
        }
        val entries = if (bytes == null) null else parse(bytes)
        if (entries != null) return entries
        log(2, "boink: the storage file is damaged; it was kept as storage.bin.bad")
        try {
            Files.move(file.toPath(), File(dir, "storage.bin.bad").toPath(), REPLACE_EXISTING)
        } catch (e: IOException) {
            log(2, "boink: the damaged storage file cannot be renamed: ${e.message}")
        }
        return emptyList()
    }

    /** The entries, or null when the bytes are damaged. A length that is negative or past the end of the file allocates nothing. */
    private fun parse(b: ByteArray): List<Pair<ByteArray, ByteArray>>? {
        if (b.size < MAGIC.size) return null
        for (i in MAGIC.indices) if (b[i] != MAGIC[i]) return null
        val out = ArrayList<Pair<ByteArray, ByteArray>>()
        var at = MAGIC.size
        fun field(): ByteArray? {
            if (b.size - at < 4) return null
            val n = (b[at].toInt() and 0xff) or ((b[at + 1].toInt() and 0xff) shl 8) or ((b[at + 2].toInt() and 0xff) shl 16) or ((b[at + 3].toInt() and 0xff) shl 24)
            at += 4
            if (n < 0 || n > b.size - at) return null
            return b.copyOfRange(at, at + n).also { at += n }
        }
        while (at < b.size) {
            val k = field() ?: return null
            val v = field() ?: return null
            out.add(k to v)
        }
        return out
    }

    override fun write(key: ByteArray, value: ByteArray?) {
        var submit = false
        synchronized(lock) {
            if (value == null) map.remove(key.toString(ISO_8859_1)) else map[key.toString(ISO_8859_1)] = value
            dirty = true
            if (!queued) {
                queued = true
                submit = true
            }
        }
        if (!submit) return
        try {
            io.execute(::job)
        } catch (e: RuntimeException) {
            synchronized(lock) {
                queued = false
                lock.notifyAll()
            }
            log(2, "boink: the storage write cannot start: ${e.message}")
        }
    }

    // One job writes the map again while a write came in during its run.
    private fun job() {
        try {
            while (true) {
                val snapshot: List<Pair<String, ByteArray>>
                synchronized(lock) {
                    if (!dirty) return
                    snapshot = map.map { (k, v) -> k to v }
                    dirty = false
                }
                try {
                    beforeSave()
                    save(snapshot)
                } catch (e: IOException) {
                    log(2, "boink: the storage file cannot be written: ${e.message}")
                }
            }
        } finally {
            synchronized(lock) {
                queued = false
                lock.notifyAll()
            }
        }
    }

    private fun save(entries: List<Pair<String, ByteArray>>) {
        if (!dir.isDirectory && !dir.mkdirs() && !dir.isDirectory) throw IOException("no directory ${dir.path}")
        FileOutputStream(tmp).use { fos ->
            val out = BufferedOutputStream(fos)
            out.write(MAGIC)
            for ((k, v) in entries) {
                val kb = k.toByteArray(ISO_8859_1)
                u32(out, kb.size)
                out.write(kb)
                u32(out, v.size)
                out.write(v)
            }
            out.flush()
            fos.fd.sync()
        }
        Files.move(tmp.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
    }

    private fun u32(out: java.io.OutputStream, n: Int) {
        out.write(n and 0xff)
        out.write((n shr 8) and 0xff)
        out.write((n shr 16) and 0xff)
        out.write((n shr 24) and 0xff)
    }

    override fun flush() {
        val end = System.nanoTime() + 2_000_000_000L
        synchronized(lock) {
            while (queued) {
                val left = end - System.nanoTime()
                if (left <= 0) {
                    log(2, "boink: the storage flush timed out")
                    return
                }
                try {
                    lock.wait(left / 1_000_000, (left % 1_000_000).toInt())
                } catch (e: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return
                }
            }
        }
    }

    override fun get(key: ByteArray): ByteArray? = synchronized(lock) { map[key.toString(ISO_8859_1)] }

    private companion object {
        val MAGIC = "BOINKST1".toByteArray(ISO_8859_1)
    }
}
