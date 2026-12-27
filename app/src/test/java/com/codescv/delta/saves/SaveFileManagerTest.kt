package com.codescv.delta.saves

import com.codescv.delta.library.RomEntry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class SaveFileManagerTest {
    @get:Rule val tmp = TemporaryFolder()

    private val rom by lazy { RomEntry(File(tmp.root, "ROMs/Advance Wars (USA) (Rev 1).gba").absolutePath, "gba", 4 * 1024 * 1024, 0x26FD0FC9L) }
    private val header = SaveStateHeader("gba", "gba", 0x26FD0FC9L, 1_700_000_000.0)

    @Test
    fun containerRoundTripIsByteCompatible() {
        val payload = ByteArray(1000) { (it * 7).toByte() }
        val encoded = SaveStateContainer.encode(payload, header)
        assertArrayEquals("LMST".toByteArray(), encoded.copyOfRange(0, 4))
        assertEquals(1, encoded[4].toInt())
        val (h, p) = SaveStateContainer.decode(encoded)
        assertEquals(header, h)
        assertArrayEquals(payload, p)
        // Raw core states pass through without a header.
        val (h2, p2) = SaveStateContainer.decode(payload)
        assertNull(h2)
        assertArrayEquals(payload, p2)
    }

    @Test(expected = SaveTransferException::class)
    fun truncatedContainerRejected() {
        val encoded = SaveStateContainer.encode(ByteArray(10), header)
        SaveStateContainer.decode(encoded.copyOf(encoded.size - 3))
    }

    @Test
    fun sectionsAutoQuickGeneralLocked() {
        val m = SaveFileManager(tmp.root)
        val a1 = m.writeState(rom, byteArrayOf(1), header, byteArrayOf(9), SaveStateType.AUTO)
        m.writeState(rom, byteArrayOf(2), header, null, SaveStateType.QUICK)
        val g1 = m.writeState(rom, byteArrayOf(3), header, null, SaveStateType.GENERAL)
        val g2 = m.writeState(rom, byteArrayOf(4), header, null, SaveStateType.GENERAL, name = "Boss")
        m.setLocked(rom, g2.id, true)
        val s = m.sections(rom)
        assertEquals(listOf("auto1"), s[SaveStateType.AUTO]!!.map { it.id })
        assertEquals(listOf("quick"), s[SaveStateType.QUICK]!!.map { it.id })
        assertEquals(listOf(g1.id), s[SaveStateType.GENERAL]!!.map { it.id })
        assertEquals("Save State 1", g1.name)
        assertEquals(listOf("Boss"), s[SaveStateType.LOCKED]!!.map { it.name })
        assertTrue(m.screenshotFile(rom, a1.id).isFile)
        assertTrue(java.io.File(m.stateDirectory(rom), "states.json").isFile)
    }

    @Test
    fun autoSavesRotateBetweenTwoSlots() {
        val m = SaveFileManager(tmp.root)
        val first = m.writeState(rom, byteArrayOf(1), header, null, SaveStateType.AUTO)
        Thread.sleep(5)
        val second = m.writeState(rom, byteArrayOf(2), header, null, SaveStateType.AUTO)
        Thread.sleep(5)
        val third = m.writeState(rom, byteArrayOf(3), header, null, SaveStateType.AUTO)
        assertEquals("auto1", first.id)
        assertEquals("auto2", second.id)
        assertEquals("auto1", third.id) // oldest overwritten
        val autos = m.sections(rom)[SaveStateType.AUTO]!!
        assertEquals(listOf("auto1", "auto2"), autos.map { it.id }) // newest first
        assertEquals("auto1", m.latestAutoState(rom)!!.id)
        assertArrayEquals(byteArrayOf(3), m.readState(rom, "auto1").second)
        // Auto saves are loadable / exportable but cannot be locked.
        assertTrue(m.exportState(rom, "auto2").isNotEmpty())
        assertFalse(m.setLocked(rom, "auto2", true)!!.isLocked)
    }

    @Test
    fun lockedStatesCannotBeOverwrittenOrDeletedWithoutForce() {
        val m = SaveFileManager(tmp.root)
        val g = m.writeState(rom, byteArrayOf(3), header, null, SaveStateType.GENERAL)
        m.setLocked(rom, g.id, true)
        try {
            m.writeState(rom, byteArrayOf(4), header, null, SaveStateType.GENERAL, id = g.id)
            throw AssertionError("expected locked")
        } catch (e: SaveTransferException) {
            assertTrue(e.message!!.contains("locked"))
        }
        try {
            m.deleteState(rom, g.id, force = false)
            throw AssertionError("expected locked")
        } catch (e: SaveTransferException) {
            // expected
        }
        m.setLocked(rom, g.id, false)
        assertTrue(m.deleteState(rom, g.id, force = false))
        assertTrue(m.listStates(rom).isEmpty())
    }

    @Test
    fun renameExportImport() {
        val m = SaveFileManager(tmp.root)
        val g = m.writeState(rom, byteArrayOf(1, 2, 3), header, null, SaveStateType.GENERAL)
        assertEquals("Before Boss", m.rename(rom, g.id, "  Before Boss ")!!.name)
        assertEquals("Advance Wars (USA) (Rev 1).Before Boss.svs", m.suggestedStateFileName(rom, m.state(rom, g.id)!!))
        val exported = m.exportState(rom, g.id)
        val imported = m.importState(exported, rom, expectedCoreId = "gba")
        assertArrayEquals(byteArrayOf(1, 2, 3), m.readState(rom, imported.id).second)
        try {
            m.importState(SaveStateContainer.encode(byteArrayOf(1), header.copy(systemId = "nes")), rom, "gba")
            throw AssertionError("expected wrong system")
        } catch (e: SaveTransferException) {
            assertTrue(e.message!!.contains("nes"))
        }
    }

    @Test
    fun saveRamImportExportValidation() {
        val m = SaveFileManager(tmp.root)
        try {
            m.exportSaveRam(rom)
            throw AssertionError()
        } catch (e: SaveTransferException) {
            assertEquals("This game has no save yet.", e.message)
        }
        val sav = ByteArray(32 * 1024) { 0x5A }
        m.importSaveRam(sav, rom)
        assertArrayEquals(sav, m.exportSaveRam(rom))
        assertEquals("Advance Wars (USA) (Rev 1).sav", m.suggestedSaveRamFileName(rom))
        assertTrue(m.saveRamFile(rom).path.endsWith("Saves/gba/Advance Wars (USA) (Rev 1).srm"))
        for (bad in listOf(ByteArray(0), byteArrayOf(0x50, 0x4B, 0x03, 0x04, 0))) {
            try {
                m.importSaveRam(bad, rom)
                throw AssertionError()
            } catch (e: SaveTransferException) {
                // expected
            }
        }
        m.markRunning(rom, true)
        try {
            m.exportSaveRam(rom)
            throw AssertionError()
        } catch (e: SaveTransferException) {
            assertTrue(e.message!!.startsWith("Close the running game"))
        }
        m.markRunning(rom, false)
        m.deleteAllData(rom)
        assertFalse(m.hasSaveRam(rom))
    }

    @Test
    fun importSaveRamAndDeleteAutoStates_removesIosAutoStateAsWellAsAndroidAutoSlots() {
        val m = SaveFileManager(tmp.root)
        // Seed Android auto1, auto2, iOS-synced "auto" (kind="auto"), plus a general save state.
        m.writeState(rom, byteArrayOf(1), header, byteArrayOf(10), SaveStateType.AUTO, id = "auto1")
        m.writeState(rom, byteArrayOf(2), header, byteArrayOf(20), SaveStateType.AUTO, id = "auto2")
        m.writeState(rom, byteArrayOf(3), header, byteArrayOf(30), SaveStateType.AUTO, id = "auto")
        val general = m.writeState(rom, byteArrayOf(4), header, null, SaveStateType.GENERAL, name = "Keep Me")
        assertTrue(m.stateFile(rom, "auto").isFile)
        assertTrue(m.screenshotFile(rom, "auto").isFile)
        assertEquals(3, m.sections(rom)[SaveStateType.AUTO]!!.size)

        // Importing battery SRAM must invalidate all auto states including iOS "auto", while keeping general states.
        m.importSaveRam(ByteArray(1024) { 0x42 }, rom)
        assertNull("latestAutoState must be null after importSaveRam", m.latestAutoState(rom))
        assertFalse(m.stateFile(rom, "auto").exists())
        assertFalse(m.screenshotFile(rom, "auto").exists())
        assertFalse(m.stateFile(rom, "auto1").exists())
        assertFalse(m.stateFile(rom, "auto2").exists())
        assertTrue("General state must be preserved", m.stateFile(rom, general.id).isFile)
        assertEquals(listOf(general.id), m.readStateIndex(rom).map { it.id })

        // Even an unindexed stray `auto.state` on disk is cleaned up by deleteAutoStates.
        m.stateFile(rom, "auto").writeBytes(byteArrayOf(9, 9))
        m.deleteAutoStates(rom)
        assertFalse(m.stateFile(rom, "auto").exists())
    }

    @Test
    fun markRunningIsRefCountedAndNeverUnderflows() {
        val m = SaveFileManager(tmp.root)
        val rom2 = RomEntry(File(tmp.root, "ROMs/Metroid.gba").absolutePath, "gba", 1024, 0x1234L)

        assertFalse(m.isRunning(rom))
        m.markRunning(rom, true)
        m.markRunning(rom, true)
        m.markRunning(rom2, true)
        assertTrue(m.isRunning(rom))
        assertTrue(m.isRunning(rom2))

        // First release decrements 2 -> 1; rom must still be marked running!
        m.markRunning(rom, false)
        assertTrue("rom must remain running until all claims are released", m.isRunning(rom))
        assertTrue(m.isRunning(rom2))

        // Second release decrements 1 -> 0.
        m.markRunning(rom, false)
        assertFalse(m.isRunning(rom))
        assertTrue(m.isRunning(rom2))

        // Extra release must not underflow into a negative count.
        m.markRunning(rom, false)
        m.markRunning(rom, true)
        assertTrue("markRunning(true) after extra false must immediately report running", m.isRunning(rom))
        m.markRunning(rom, false)
        m.markRunning(rom2, false)
        assertFalse(m.isRunning(rom))
        assertFalse(m.isRunning(rom2))
    }

    @Test
    fun atomicWrite_concurrentStressTest_neverCorruptsDeletesOrLeavesTempFiles() {
        val dir = tmp.newFolder("atomicStress")
        val target = File(dir, "save.srm")
        val payloadSize = 4096
        SaveFileManager.atomicWrite(target, ByteArray(payloadSize) { 0x11 })

        val writerCount = 12
        val readerCount = 4
        val iterationsPerWriter = 40
        val pool = Executors.newFixedThreadPool(writerCount + readerCount)
        val startGate = CountDownLatch(1)
        val writersDone = CountDownLatch(writerCount)
        val stopReaders = AtomicBoolean(false)
        val failure = AtomicReference<Throwable?>(null)

        try {
            for (w in 0 until writerCount) {
                pool.submit {
                    try {
                        startGate.await(5, TimeUnit.SECONDS)
                        for (i in 0 until iterationsPerWriter) {
                            val marker = ((w * 31 + i) and 0x7F).coerceAtLeast(1).toByte()
                            val bytes = ByteArray(payloadSize) { marker }
                            SaveFileManager.atomicWrite(target, bytes)
                        }
                    } catch (t: Throwable) {
                        failure.compareAndSet(null, t)
                    } finally {
                        writersDone.countDown()
                    }
                }
            }
            for (r in 0 until readerCount) {
                pool.submit {
                    try {
                        startGate.await(5, TimeUnit.SECONDS)
                        while (!stopReaders.get() && failure.get() == null) {
                            assertTrue("target disappeared during concurrent atomicWrite", target.isFile)
                            val data = target.readBytes()
                            assertEquals("truncated/corrupted read size", payloadSize, data.size)
                            val first = data[0]
                            for (b in data) {
                                if (b != first) {
                                    throw AssertionError("torn/mixed bytes observed during concurrent atomicWrite")
                                }
                            }
                        }
                    } catch (t: Throwable) {
                        failure.compareAndSet(null, t)
                    }
                }
            }

            startGate.countDown()
            assertTrue("Writers timed out", writersDone.await(30, TimeUnit.SECONDS))
            stopReaders.set(true)
        } finally {
            pool.shutdown()
            assertTrue(pool.awaitTermination(10, TimeUnit.SECONDS))
        }

        failure.get()?.let { throw AssertionError("Concurrent atomicWrite failed", it) }
        assertTrue(target.isFile)
        val leftovers = dir.listFiles { f -> f.name.endsWith(".tmp") }.orEmpty()
        assertEquals("No leftover .tmp files should remain", emptyList<String>(), leftovers.map { it.name })
    }

    @Test
    fun concurrentWriteStateAndSaveRam_neverCorruptsIndexOrPayloads() {
        val m = SaveFileManager(tmp.root)
        val threadCount = 8
        val iterations = 20
        val pool = Executors.newFixedThreadPool(threadCount)
        val startGate = CountDownLatch(1)
        val done = CountDownLatch(threadCount)
        val failure = AtomicReference<Throwable?>(null)

        try {
            for (t in 0 until threadCount) {
                pool.submit {
                    try {
                        startGate.await(5, TimeUnit.SECONDS)
                        for (i in 0 until iterations) {
                            val marker = ((t * 17 + i) and 0x7F).coerceAtLeast(1).toByte()
                            val payload = ByteArray(1024) { marker }
                            m.writeSaveRam(payload, rom)
                            val info = m.writeState(rom, payload, header, byteArrayOf(marker, marker), SaveStateType.AUTO)
                            assertTrue(info.id in SaveFileManager.AUTO_IDS)
                            val states = m.listStates(rom)
                            assertTrue(states.isNotEmpty())
                        }
                    } catch (e: Throwable) {
                        failure.compareAndSet(null, e)
                    } finally {
                        done.countDown()
                    }
                }
            }
            startGate.countDown()
            assertTrue(done.await(30, TimeUnit.SECONDS))
        } finally {
            pool.shutdown()
            assertTrue(pool.awaitTermination(10, TimeUnit.SECONDS))
        }

        failure.get()?.let { throw AssertionError("Concurrent SaveFileManager operations failed", it) }
        val autos = m.sections(rom)[SaveStateType.AUTO]!!
        assertEquals(setOf("auto1", "auto2"), autos.map { it.id }.toSet())
        for (id in SaveFileManager.AUTO_IDS) {
            val (_, decoded) = m.readState(rom, id)
            assertEquals(1024, decoded.size)
            assertTrue("Decoded state $id must be uniform (not torn)", decoded.all { it == decoded[0] })
        }
        val sram = m.readSaveRam(rom)!!
        assertEquals(1024, sram.size)
        assertTrue("SRAM must be uniform (not torn)", sram.all { it == sram[0] })
        val stateDirLeftovers = m.stateDirectory(rom).listFiles { f -> f.name.endsWith(".tmp") }.orEmpty()
        assertEquals(emptyList<String>(), stateDirLeftovers.map { it.name })
    }
}
