// The local storage area: order before start, write and remove, the file format, damage, flush (ad.md 1, 4.2).
package dev.boink.host

import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StoreTest {
    private val now = Executor { it.run() }

    private fun temp(): File {
        val root = File(System.getProperty("boink.repo"), ".tmp/store-test")
        root.mkdirs()
        // The directory under it does not exist yet: the first write makes it.
        return File(Files.createTempDirectory(root.toPath(), "t").toFile(), "boink")
    }

    private fun b(s: String) = s.toByteArray(Charsets.ISO_8859_1)
    private fun u32(n: Long) = byteArrayOf(n.toByte(), (n shr 8).toByte(), (n shr 16).toByte(), (n shr 24).toByte())
    private val magic = b("BOINKST1")
    private fun host(e: ScriptEngine, store: Store): Host {
        e.batches.add(Fixture.mount())
        return Host(e, { 1000L }, store = store)
    }

    @Test fun putsComeBeforeStartInFileOrder() {
        val e = ScriptEngine()
        val h = host(e, MemoryStore(listOf(b("b") to b("1"), b("a") to b("2"), b("c") to b("3"))))
        h.start()
        assertEquals(listOf("put 0 b 1", "put 0 a 2", "put 0 c 3", "start"), e.calls)
    }

    @Test fun aFileStoreFeedsTheEngineBeforeStart() {
        val dir = temp()
        val first = FileStore(dir, now)
        first.load()
        first.write(b("z"), b("26"))
        first.write(b("y"), b("25"))
        first.flush()
        val e = ScriptEngine()
        host(e, FileStore(dir, now)).start()
        assertEquals(listOf("put 0 z 26", "put 0 y 25", "start"), e.calls)
    }

    @Test fun writeAndRemoveReachTheStore() {
        val e = ScriptEngine()
        val store = MemoryStore()
        val h = host(e, store)
        h.start()
        h.effect(BoinkEngine.EFFECT_STORAGE_WRITE, 0, b("k"), b("v"))
        assertArrayEquals(b("v"), h.stored("k"))
        assertArrayEquals(b("v"), store.get(b("k")))
        h.effect(BoinkEngine.EFFECT_STORAGE_REMOVE, 0, b("k"), ByteArray(0))
        assertNull(h.stored("k"))
        assertNull(store.get(b("k")))
    }

    @Test fun aReloadGivesTheSameBytes() {
        val dir = temp()
        val s = FileStore(dir, now)
        assertTrue(s.load().isEmpty())
        val odd = byteArrayOf(0, -1, -2, 0x80.toByte(), 0x61, 0)
        s.write(b("k\u0000k"), odd)
        s.write(ByteArray(0), ByteArray(0))
        s.write(byteArrayOf(0xc3.toByte(), 0x28), b("two"))
        s.write(b("gone"), b("x"))
        s.write(b("gone"), null)
        s.flush()
        assertTrue(File(dir, "storage.bin").isFile)
        assertFalse(File(dir, "storage.bin.tmp").exists())
        val back = FileStore(dir, now).load()
        assertEquals(3, back.size)
        assertArrayEquals(b("k\u0000k"), back[0].first)
        assertArrayEquals(odd, back[0].second)
        assertArrayEquals(ByteArray(0), back[1].first)
        assertArrayEquals(ByteArray(0), back[1].second)
        assertArrayEquals(byteArrayOf(0xc3.toByte(), 0x28), back[2].first)
        assertArrayEquals(b("two"), back[2].second)
    }

    private fun damaged(content: ByteArray): Pair<File, List<String>> {
        val dir = temp()
        dir.mkdirs()
        File(dir, "storage.bin").writeBytes(content)
        val logs = ArrayList<String>()
        val got = FileStore(dir, now, log = { _, t -> logs.add(t) }).load()
        assertTrue(got.isEmpty())
        assertFalse(File(dir, "storage.bin").exists())
        assertArrayEquals(content, File(dir, "storage.bin.bad").readBytes())
        assertEquals(listOf("boink: the storage file is damaged; it was kept as storage.bin.bad"), logs)
        return dir to logs
    }

    @Test fun badMagicIsKeptAsBad() {
        damaged(b("NOTMAGIC and some more"))
        damaged(b("BOINK"))
    }

    @Test fun aTruncatedEntryIsDamaged() {
        damaged(magic + u32(1) + b("k") + u32(5) + b("ab"))
        damaged(magic + u32(1) + b("k") + byteArrayOf(1, 0))
        damaged(magic + byteArrayOf(1))
    }

    @Test fun aLengthFieldThatDoesNotFitIsDamagedAndAllocatesNothing() {
        damaged(magic + u32(0x7fffffffL) + b("k"))
        damaged(magic + u32(0xffffffffL) + b("k"))
        damaged(magic + u32(0x80000000L) + b("k"))
        damaged(magic + u32(1) + b("k") + u32(0x7ffffff0L))
        damaged(magic + u32(1) + b("k") + u32(0xfffffff0L))
    }

    @Test fun anEmptyEntryListIsValid() {
        val dir = temp()
        dir.mkdirs()
        File(dir, "storage.bin").writeBytes(magic)
        assertTrue(FileStore(dir, now).load().isEmpty())
        assertFalse(File(dir, "storage.bin.bad").exists())
    }

    @Test fun aStaleTmpFileIsIgnored() {
        val dir = temp()
        dir.mkdirs()
        File(dir, "storage.bin").writeBytes(magic + u32(1) + b("k") + u32(1) + b("v"))
        File(dir, "storage.bin.tmp").writeBytes(b("garbage"))
        val got = FileStore(dir, now).load()
        assertEquals(1, got.size)
        assertArrayEquals(b("v"), got[0].second)
        assertTrue(File(dir, "storage.bin.tmp").exists())
    }

    @Test fun anUnreadableFileIsLoggedAndTheAppStarts() {
        val dir = temp()
        // A directory in place of the file: the read fails.
        File(dir, "storage.bin").mkdirs()
        val logs = ArrayList<String>()
        val s = FileStore(dir, now, log = { _, t -> logs.add(t) })
        assertTrue(s.load().isEmpty())
        assertEquals(1, logs.size)
        val e = ScriptEngine()
        host(e, s).start()
        assertEquals(listOf("start"), e.calls)
    }

    @Test fun aFailedRenameIsLoggedAndTheAppStarts() {
        val dir = temp()
        dir.mkdirs()
        File(dir, "storage.bin").writeBytes(b("junk"))
        File(dir, "storage.bin.bad").mkdirs()
        File(dir, "storage.bin.bad/keep").writeBytes(b("x"))
        val logs = ArrayList<String>()
        assertTrue(FileStore(dir, now, log = { _, t -> logs.add(t) }).load().isEmpty())
        assertEquals(2, logs.size)
    }

    @Test fun aFailedWriteIsLoggedAndTheMapStays() {
        val dir = temp()
        dir.parentFile.mkdirs()
        // A file where the directory should be: the write cannot make it.
        dir.writeBytes(b("not a directory"))
        val logs = ArrayList<String>()
        val s = FileStore(dir, now, log = { _, t -> logs.add(t) })
        s.write(b("k"), b("v"))
        s.flush()
        assertEquals(1, logs.size)
        assertArrayEquals(b("v"), s.get(b("k")))
    }


    @Test fun stopReturnsOnlyAfterTheJobWroteTheFile() {
        val dir = temp()
        val release = CountDownLatch(1)
        val ex = Executor { r -> Thread { release.await(); r.run() }.also { it.isDaemon = true }.start() }
        val e = ScriptEngine()
        val h = host(e, FileStore(dir, ex))
        h.start()
        h.effect(BoinkEngine.EFFECT_STORAGE_WRITE, 0, b("k"), b("v"))
        assertFalse(File(dir, "storage.bin").exists())
        Thread { Thread.sleep(200); release.countDown() }.start()
        val t0 = System.nanoTime()
        h.stop()
        assertTrue("stop waited", System.nanoTime() - t0 >= 150_000_000L)
        assertTrue(File(dir, "storage.bin").isFile)
        assertEquals(1, FileStore(dir, now).load().size)
    }

    @Test fun shutdownFlushesToo() {
        val dir = temp()
        val release = CountDownLatch(1)
        val ex = Executor { r -> Thread { release.await(); r.run() }.also { it.isDaemon = true }.start() }
        val h = host(ScriptEngine(), FileStore(dir, ex))
        h.start()
        h.effect(BoinkEngine.EFFECT_STORAGE_WRITE, 0, b("k"), b("v"))
        Thread { Thread.sleep(100); release.countDown() }.start()
        h.shutdown()
        assertTrue(File(dir, "storage.bin").isFile)
    }

    @Test fun aWriteDuringARunningJobIsNotLost() {
        val dir = temp()
        val inJob = CountDownLatch(1)
        val go = CountDownLatch(1)
        val ex = Executor { r -> Thread(r).also { it.isDaemon = true }.start() }
        val s = FileStore(dir, ex)
        var first = true
        s.beforeSave = {
            if (first) {
                first = false
                inJob.countDown()
                go.await()
            }
        }
        s.write(b("a"), b("1"))
        assertTrue(inJob.await(5, TimeUnit.SECONDS))
        // The job holds the first snapshot and runs: this write must get its own run.
        s.write(b("b"), b("2"))
        go.countDown()
        s.flush()
        val back = FileStore(dir, now).load()
        assertEquals(listOf("a", "b"), back.map { it.first.decodeToString() })
    }

    @Test fun aFlushDuringAStuckJobEndsAfterTwoSeconds() {
        val dir = temp()
        val inJob = CountDownLatch(1)
        val go = CountDownLatch(1)
        val ex = Executor { r -> Thread(r).also { it.isDaemon = true }.start() }
        val logs = ArrayList<String>()
        val s = FileStore(dir, ex, log = { _, t -> synchronized(logs) { logs.add(t) } })
        s.beforeSave = {
            inJob.countDown()
            go.await()
        }
        s.write(b("a"), b("1"))
        assertTrue(inJob.await(5, TimeUnit.SECONDS))
        val t0 = System.nanoTime()
        s.flush()
        val ms = (System.nanoTime() - t0) / 1_000_000
        assertTrue("flush took $ms ms", ms in 1800..4000)
        go.countDown()
        s.flush()
        assertNotNull(FileStore(dir, now).load().firstOrNull())
    }
}
