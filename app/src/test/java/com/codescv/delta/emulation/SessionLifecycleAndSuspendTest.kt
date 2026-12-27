package com.codescv.delta.emulation

import com.codescv.delta.library.RomEntry
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.saves.SaveStateHeader
import com.codescv.delta.saves.SaveStateType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * JVM unit tests for [SessionLifecycleCoordinator] and [EmulatorSession] covering:
 * - stop() -> start() serialization against process-wide single-active-core invariant,
 * - fresh latestAutoState reads after exit via awaitIdle(),
 * - mid-start() cancellation & disposal cleanup (no leaked core, no launchError, writeAutoSave=false),
 * - synchronous ON_STOP suspend fence vs ON_START resume (never stays frozen),
 * - concurrent suspend() + stop() serialization & deduplicated auto-saves,
 * - idempotent stop() and ref-counted SaveFileManager.running protection.
 */
class SessionLifecycleAndSuspendTest {

    @get:Rule
    val tmp = TemporaryFolder()

    /**
     * Enforces the same process-wide singleton invariant as C++ `LibretroHost::active_`:
     * creating a second core before destroying the first throws `"another libretro core is already running"`.
     */
    private class FakeEmulatorBackend(
        var onLoadGame: (() -> Unit)? = null,
        var onSaveState: ((Int) -> ByteArray)? = null,
        var onGetSaveRam: (() -> ByteArray)? = null,
    ) : EmulatorBackend {
        private val nextHandle = AtomicLong(1L)
        val activeHandle = AtomicLong(0L)
        val overlapErrors = AtomicInteger(0)
        val destroyCount = AtomicInteger(0)
        val saveStateCalls = AtomicInteger(0)
        val getSaveRamCalls = AtomicInteger(0)
        val framesRun = AtomicLong(0L)
        val loadedStatePayloads = mutableListOf<ByteArray>()

        override fun ensureLoaded() = Unit

        override fun create(coreId: String, systemDir: String, saveDir: String, cacheDir: String): Long {
            val h = nextHandle.getAndIncrement()
            if (!activeHandle.compareAndSet(0L, h)) {
                overlapErrors.incrementAndGet()
                throw IllegalStateException("another libretro core is already running")
            }
            return h
        }

        override fun destroy(handle: Long) {
            if (!activeHandle.compareAndSet(handle, 0L)) {
                throw IllegalStateException("double destroy or wrong handle=$handle active=${activeHandle.get()}")
            }
            destroyCount.incrementAndGet()
        }

        override fun coreInfo(handle: Long): Array<String?> = arrayOf("FakeCore", "1.0", "gba")
        override fun setOption(handle: Long, key: String, value: String) = Unit
        override fun coreOptionsJson(handle: Long): String = "[]"
        override fun loadGame(handle: Long, path: String): String? {
            onLoadGame?.invoke()
            return null
        }

        override fun reset(handle: Long) = Unit
        override fun runFrames(handle: Long, count: Int, fastForward: Boolean) {
            framesRun.addAndGet(count.toLong())
        }

        override fun videoGeometry(handle: Long): IntArray = intArrayOf(240, 160, 240, 160, 0, 0)
        override fun timing(handle: Long): DoubleArray = doubleArrayOf(1.5, 60.0, 48000.0)
        override fun videoSerial(handle: Long): Long = 0L
        override fun copyFrame(handle: Long, directBuffer: ByteBuffer): Int = 0
        override fun renderAudio(handle: Long, interleaved: ShortArray, frames: Int, outputRate: Double): Int = 0
        override fun setAudioVolume(handle: Long, volume: Float) = Unit
        override fun setAudioMuted(handle: Long, muted: Boolean) = Unit
        override fun setJoypadMask(handle: Long, port: Int, mask: Int) = Unit
        override fun setAnalog(handle: Long, port: Int, index: Int, x: Int, y: Int) = Unit
        override fun setPointer(handle: Long, pressed: Boolean, x: Int, y: Int) = Unit
        override fun clearCheats(handle: Long) = Unit
        override fun setCheat(handle: Long, index: Int, enabled: Boolean, code: String) = Unit

        override fun saveState(handle: Long): ByteArray {
            if (activeHandle.get() != handle) throw IllegalStateException("saveState on inactive handle=$handle")
            val n = saveStateCalls.incrementAndGet()
            return onSaveState?.invoke(n) ?: "STATE-$n".toByteArray()
        }

        override fun loadState(handle: Long, data: ByteArray): String? {
            if (activeHandle.get() != handle) return "inactive handle"
            synchronized(loadedStatePayloads) { loadedStatePayloads.add(data.copyOf()) }
            return null
        }

        override fun getSaveRam(handle: Long): ByteArray {
            if (activeHandle.get() != handle) throw IllegalStateException("getSaveRam on inactive handle=$handle")
            getSaveRamCalls.incrementAndGet()
            return onGetSaveRam?.invoke() ?: "SRAM-DATA".toByteArray()
        }

        override fun loadSaveRam(handle: Long, data: ByteArray): String? = null
    }

    private fun makeRom(root: File, name: String = "Advance Wars.gba"): RomEntry {
        val f = File(File(root, "ROMs").apply { mkdirs() }, name)
        f.writeBytes(byteArrayOf(1, 2, 3, 4))
        return RomEntry(f.absolutePath, "gba", f.length(), 0x11223344L)
    }

    private fun newSession(
        rom: RomEntry,
        saves: SaveFileManager,
        root: File,
        backend: FakeEmulatorBackend,
        spawnThreads: Boolean = false,
    ) = EmulatorSession(
        rom = rom,
        saves = saves,
        systemDirectory = File(root, "System"),
        cacheDirectory = File(root, "Cache"),
        backend = backend,
        spawnThreads = spawnThreads,
    )

    @Test
    fun stopThenStart_serializedThroughCoordinator_awaitsFreshAutoSaveAndNeverOverlapsNativeCore() = runBlocking {
        val root = tmp.newFolder("stopStartRace")
        val saves = SaveFileManager(root)
        val rom = makeRom(root)
        val coordinator = SessionLifecycleCoordinator()
        val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        val stopSavingEntered = CountDownLatch(1)
        val allowStopFinish = CountDownLatch(1)
        val backend = FakeEmulatorBackend(
            onSaveState = { n ->
                if (n == 1) {
                    stopSavingEntered.countDown()
                    assertTrue(allowStopFinish.await(5, TimeUnit.SECONDS))
                }
                "FRESH-AUTO-FROM-S1-$n".toByteArray()
            },
        )

        try {
            val s1 = newSession(rom, saves, root, backend)
            val started1 = coordinator.startSession(
                session = s1,
                onStart = { it.start() },
                onAbortStop = { it.stop(writeAutoSave = false) },
            )
            assertTrue(started1)
            assertTrue(saves.isRunning(rom))
            assertNull("No auto-save exists yet before s1 stops", saves.latestAutoState(rom))

            // Simulate GameScreen onDispose: synchronously registers pending stop before returning.
            val afterStopCalled = AtomicBoolean(false)
            coordinator.stopAsync(
                scope = ioScope,
                onStop = { s1.stop(writeAutoSave = true) },
                onAfterStop = { afterStopCalled.set(true) },
            )
            assertTrue("s1.stop() should enter saveState", stopSavingEntered.await(5, TimeUnit.SECONDS))

            // Immediately simulate LibraryController.play() -> awaitIdle() -> read latestAutoState -> launch s2!
            val s2 = newSession(rom, saves, root, backend)
            val relaunchJob = async(Dispatchers.IO) {
                coordinator.awaitIdle()
                val freshAutoId = saves.latestAutoState(rom)?.id
                val ok = coordinator.startSession(
                    session = s2,
                    onStart = { it.start(resumeStateId = freshAutoId) },
                    onAbortStop = { it.stop(writeAutoSave = false) },
                )
                freshAutoId to ok
            }

            // Release s1.stop(); s2 must wait for s1 to finish completely before reading latestAutoState & starting!
            allowStopFinish.countDown()
            val (resumedAutoId, started2) = withTimeout(5_000L) { relaunchJob.await() }

            assertEquals("auto1", resumedAutoId)
            assertTrue("s2 must start cleanly after s1 finishes", started2)
            assertEquals("LibretroHost::active_ overlap must never occur", 0, backend.overlapErrors.get())
            assertTrue("s1 onAfterStop should have run", afterStopCalled.get())
            assertTrue("s2 must keep ROM marked running", saves.isRunning(rom))
            assertEquals(1, backend.loadedStatePayloads.size)
            assertArrayEquals("FRESH-AUTO-FROM-S1-1".toByteArray(), backend.loadedStatePayloads.single())

            coordinator.stopAsync(ioScope, onStop = { s2.stop(writeAutoSave = true) })
            coordinator.awaitIdle()
            assertFalse(saves.isRunning(rom))
            assertEquals(0L, backend.activeHandle.get())
        } finally {
            ioScope.cancel()
        }
    }

    @Test
    fun midStartCancellation_stopsWithoutAutoSaveLeavesNoLeakAndDoesNotSetLaunchError() = runBlocking {
        val root = tmp.newFolder("midStartCancel")
        val saves = SaveFileManager(root)
        val rom = makeRom(root)
        val header = SaveStateHeader("gba", "gba", rom.crc32 ?: 0L, 1000.0)
        saves.writeState(rom, "PRIOR-AUTO-SAFE".toByteArray(), header, null, SaveStateType.AUTO, id = "auto1")

        val coordinator = SessionLifecycleCoordinator()
        val loadEntered = CountDownLatch(1)
        val allowLoadFinish = CountDownLatch(1)
        val backend = FakeEmulatorBackend(
            onLoadGame = {
                loadEntered.countDown()
                assertTrue(allowLoadFinish.await(5, TimeUnit.SECONDS))
            },
        )

        val disposed = AtomicBoolean(false)
        val launchError = AtomicReference<String?>(null)
        val s1 = newSession(rom, saves, root, backend)

        // Mirrors GameScreen LaunchedEffect + DisposableEffect cancellation during s.start().
        val launchJob = launch(Dispatchers.Default) {
            try {
                val started = coordinator.startSession(
                    session = s1,
                    isDisposed = { disposed.get() },
                    onStart = { it.start(resumeStateId = "auto1") },
                    onAbortStop = { it.stop(writeAutoSave = false) },
                )
                if (!started) return@launch
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (!disposed.get()) launchError.set(e.message ?: e.toString())
            }
        }

        assertTrue("Expected s1.start() to enter loadGame", loadEntered.await(5, TimeUnit.SECONDS))

        // Dispose/cancel while s1.start() is actively executing on Dispatchers.IO!
        disposed.set(true)
        val cancelTask = async { launchJob.cancelAndJoin() }
        allowLoadFinish.countDown()
        withTimeout(5_000L) { cancelTask.await() }
        coordinator.awaitIdle()

        assertNull("Cancellation must never populate launchError", launchError.get())
        assertEquals("Aborted start must destroy native handle cleanly", 0L, backend.activeHandle.get())
        assertEquals(1, backend.destroyCount.get())
        assertEquals("Aborted start must NOT write an auto-save", 0, backend.saveStateCalls.get())
        assertFalse("ROM must not stay stuck as running", saves.isRunning(rom))
        assertArrayEquals("Prior auto1 must remain untouched", "PRIOR-AUTO-SAFE".toByteArray(), saves.readState(rom, "auto1").second)

        // Immediately starting a new session succeeds with zero overlap!
        backend.onLoadGame = null
        val s2 = newSession(rom, saves, root, backend)
        assertTrue(
            coordinator.startSession(
                session = s2,
                onStart = { it.start() },
                onAbortStop = { it.stop(writeAutoSave = false) },
            ),
        )
        assertEquals(0, backend.overlapErrors.get())
        s2.stop(writeAutoSave = false)
        assertEquals(0L, backend.activeHandle.get())
    }

    @Test
    fun disposalRightAfterCommitBeforeUiPublish_stopsWithWriteAutoSaveFalse() = runBlocking {
        val root = tmp.newFolder("disposeAfterCommit")
        val saves = SaveFileManager(root)
        val rom = makeRom(root)
        val header = SaveStateHeader("gba", "gba", rom.crc32 ?: 0L, 1000.0)
        saves.writeState(rom, "EXISTING-AUTO".toByteArray(), header, null, SaveStateType.AUTO, id = "auto1")

        val coordinator = SessionLifecycleCoordinator()
        val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val backend = FakeEmulatorBackend()
        val s = newSession(rom, saves, root, backend)

        val sessionHolder = AtomicReference<EmulatorSession?>(null)
        val lifecycleState = AtomicInteger(0) // 0=STARTING, 1=ACTIVE, 2=DISPOSED
        val sessionPublished = AtomicBoolean(false)

        try {
            val committed = coordinator.startSession(
                session = s,
                isDisposed = { lifecycleState.get() == 2 },
                onStart = { it.start() },
                tryCommitActive = {
                    sessionHolder.set(it)
                    if (lifecycleState.compareAndSet(0, 1)) true else {
                        sessionHolder.set(null)
                        false
                    }
                },
                onAbortStop = { it.stop(writeAutoSave = false) },
            )
            assertTrue(committed)
            // Dispose happens BEFORE Main runs `session = s; sessionPublished.set(true)`:
            val prev = lifecycleState.getAndSet(2)
            val held = sessionHolder.getAndSet(null)
            assertEquals(1, prev)
            assertNotNull(held)
            val writeAuto = sessionPublished.get()
            assertFalse(writeAuto)
            held!!.prepareStop()
            coordinator.stopAsync(ioScope, onStop = { held.stop(writeAutoSave = writeAuto) })
            coordinator.awaitIdle()

            assertEquals(0L, backend.activeHandle.get())
            assertEquals(0, backend.saveStateCalls.get())
            assertArrayEquals("EXISTING-AUTO".toByteArray(), saves.readState(rom, "auto1").second)
        } finally {
            ioScope.cancel()
        }
    }

    @Test
    fun onStopThenImmediateOnStart_latePersistNeverFreezesGameplayAndSkipsStaleWrite() = runBlocking {
        val root = tmp.newFolder("suspendResumeFreeze")
        val saves = SaveFileManager(root)
        val rom = makeRom(root)
        val backend = FakeEmulatorBackend()
        // Use real emulationLoop thread (spawnThreads = true) to prove frames keep advancing!
        val session = newSession(rom, saves, root, backend, spawnThreads = true)
        session.start()
        try {
            // Wait for at least 1 frame to run on the real emulation thread.
            val deadline1 = System.currentTimeMillis() + 3_000L
            while (backend.framesRun.get() == 0L && System.currentTimeMillis() < deadline1) {
                Thread.sleep(10L)
            }
            assertTrue("Expected emulationLoop to run frames", backend.framesRun.get() > 0L)

            // Main thread ON_STOP -> synchronous beginSuspend() sets suspended=true & captures token.
            val token = session.beginSuspend()
            assertTrue(session.isSuspended)

            // Main thread ON_START arrives BEFORE the async IO coroutine executes persistSuspendState(token)!
            session.resumeFromSuspend()
            assertFalse(session.isSuspended)

            // Late IO coroutine finally executes persistSuspendState(token):
            // MUST return false, MUST NOT set suspended=true, MUST NOT write a stale auto-save!
            val persisted = session.persistSuspendState(token)
            assertFalse("Stale suspend persistence must be skipped after ON_START", persisted)
            assertFalse("Late suspend persistence must NEVER re-freeze gameplay", session.isSuspended)
            assertEquals("Stale suspend must skip saveState", 0, backend.saveStateCalls.get())

            // Prove emulation thread continues advancing frames (not frozen)!
            val framesAfterResume = backend.framesRun.get()
            val deadline2 = System.currentTimeMillis() + 3_000L
            while (backend.framesRun.get() <= framesAfterResume && System.currentTimeMillis() < deadline2) {
                Thread.sleep(10L)
            }
            assertTrue(
                "Emulation must continue running after ON_STOP -> ON_START -> late persistSuspendState",
                backend.framesRun.get() > framesAfterResume,
            )
        } finally {
            session.stop(writeAutoSave = false)
        }
    }

    @Test
    fun concurrentSuspendAndStop_serializedAndWritesExactlyOneAutoSaveAcrossBothOrderings() = runBlocking {
        // Ordering A: persistSuspendState enters first; concurrent stop() waits and skips redundant auto-save.
        run {
            val root = tmp.newFolder("suspendThenStop")
            val saves = SaveFileManager(root)
            val rom = makeRom(root)
            val inSuspendSave = CountDownLatch(1)
            val allowSuspendFinish = CountDownLatch(1)
            val backend = FakeEmulatorBackend(
                onSaveState = { n ->
                    if (n == 1) {
                        inSuspendSave.countDown()
                        assertTrue(allowSuspendFinish.await(5, TimeUnit.SECONDS))
                    }
                    "SUSPEND-STATE-$n".toByteArray()
                },
            )
            val session = newSession(rom, saves, root, backend)
            session.start()
            session.stepFramesForTest(15)

            val token = session.beginSuspend()
            val suspendJob = async(Dispatchers.IO) { session.persistSuspendState(token) }
            assertTrue(inSuspendSave.await(5, TimeUnit.SECONDS))

            // stop() arrives concurrently while persistSuspendState is mid-save!
            val stopJob = async(Dispatchers.IO) { session.stop(writeAutoSave = true) }
            Thread.sleep(30L)
            // Native handle MUST NOT be destroyed while persistSuspendState is still inside lifecycleLock!
            assertTrue("Handle must remain alive while suspend is saving", backend.activeHandle.get() != 0L)

            allowSuspendFinish.countDown()
            assertTrue(withTimeout(5_000L) { suspendJob.await() })
            withTimeout(5_000L) { stopJob.await() }

            assertEquals("Must write exactly ONE auto-save when no new frames ran", 1, backend.saveStateCalls.get())
            assertEquals(listOf("auto1"), saves.sections(rom)[SaveStateType.AUTO]!!.map { it.id })
            assertArrayEquals("SUSPEND-STATE-1".toByteArray(), saves.readState(rom, "auto1").second)
            assertEquals(0L, backend.activeHandle.get())
        }

        // Ordering B: stop() enters first (or prepareStop runs before persistSuspendState); late suspend skips cleanly.
        run {
            val root = tmp.newFolder("stopThenLateSuspend")
            val saves = SaveFileManager(root)
            val rom = makeRom(root)
            val backend = FakeEmulatorBackend()
            val session = newSession(rom, saves, root, backend)
            session.start()
            session.stepFramesForTest(20)

            val token = session.beginSuspend()
            session.prepareStop()
            session.stop(writeAutoSave = true)
            assertFalse("Late persistSuspendState after stop must return false", session.persistSuspendState(token))

            assertEquals("Must write exactly ONE auto-save", 1, backend.saveStateCalls.get())
            assertEquals(listOf("auto1"), saves.sections(rom)[SaveStateType.AUTO]!!.map { it.id })
            assertEquals(0L, backend.activeHandle.get())
        }

        // Ordering C: suspend saves auto1 -> resume -> new frames run -> stop saves auto2!
        run {
            val root = tmp.newFolder("suspendResumePlayStop")
            val saves = SaveFileManager(root)
            val rom = makeRom(root)
            val backend = FakeEmulatorBackend()
            val session = newSession(rom, saves, root, backend)
            session.start()
            session.stepFramesForTest(10)

            val token = session.beginSuspend()
            assertTrue(session.persistSuspendState(token))
            assertEquals(1, backend.saveStateCalls.get())

            session.resumeFromSuspend()
            session.stepFramesForTest(5)
            Thread.sleep(5L) // distinct timestamp for auto2
            session.stop(writeAutoSave = true)

            assertEquals("New frames after suspend must trigger a fresh auto-save on stop", 2, backend.saveStateCalls.get())
            assertEquals(setOf("auto1", "auto2"), saves.sections(rom)[SaveStateType.AUTO]!!.map { it.id }.toSet())
        }
    }

    @Test
    fun stopIsIdempotentAndDoesNotDecrementAnotherSessionsRunningCount() {
        val root = tmp.newFolder("idempotentStop")
        val saves = SaveFileManager(root)
        val rom = makeRom(root)
        val backend = FakeEmulatorBackend()
        val s1 = newSession(rom, saves, root, backend)
        s1.start()
        assertTrue(saves.isRunning(rom))

        // Simulate a second concurrent holder (e.g. another reference) and verify double s1.stop() only releases once.
        saves.markRunning(rom, true)
        s1.stop(writeAutoSave = false)
        s1.stop(writeAutoSave = false)
        assertEquals(1, backend.destroyCount.get())
        assertTrue("Second running claim must stay intact after double s1.stop()", saves.isRunning(rom))

        saves.markRunning(rom, false)
        assertFalse(saves.isRunning(rom))
    }
}
