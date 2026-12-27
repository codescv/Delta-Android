package com.codescv.delta.emulation

import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import com.codescv.delta.cheats.CheatCode
import com.codescv.delta.diag.DeltaDiagLog
import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.i18n.StrKey
import com.codescv.delta.library.RomEntry
import com.codescv.delta.model.GameSystem
import com.codescv.delta.model.VirtualButton
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.saves.SaveStateHeader
import com.codescv.delta.saves.SaveStateInfo
import com.codescv.delta.saves.SaveStateType
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * Process-wide serializer for [EmulatorSession] start and stop transitions.
 *
 * Guarantees:
 * - Only one session start/stop transition touches the process-wide `LibretroHost::active_`
 *   singleton at a time (`s1.stop()` always completes before `s2.start()` begins).
 * - Callers like `LibraryController.play()` / `resume()` / `menuInfo()` can [awaitIdle]
 *   before reading `SaveFileManager.latestAutoState(rom)` so a background `stop()` auto-save
 *   is never missed.
 * - Mid-`start()` cancellation or disposal stops the newly started session inside the same
 *   serialized critical section (`writeAutoSave = false`) so native resources never leak and
 *   prior auto-saves are never clobbered.
 */
class SessionLifecycleCoordinator(
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) {
    private val lifecycleMutex = Mutex()
    private val pendingStopsLock = Any()
    private val pendingStops = ArrayList<CompletableDeferred<Unit>>()

    /**
     * Suspends until all previously enqueued [stopAsync] operations and any currently running
     * start/stop transition have completely finished.
     */
    suspend fun awaitIdle() {
        awaitPendingStops()
        lifecycleMutex.withLock { /* barrier for any in-flight start/stop */ }
        awaitPendingStops()
    }

    private suspend fun awaitPendingStops() {
        while (true) {
            val snapshot = synchronized(pendingStopsLock) { pendingStops.toList() }
            if (snapshot.isEmpty()) break
            for (stop in snapshot) {
                stop.await()
            }
        }
    }

    /**
     * Serializes a session start behind all pending stops and active transitions.
     *
     * Returns `true` if the session started and was successfully committed via [tryCommitActive];
     * returns `false` if disposed/cancelled before or during start (in which case [onAbortStop]
     * has already run inside the lifecycle mutex before returning).
     */
    suspend fun <T> startSession(
        session: T,
        isDisposed: () -> Boolean = { false },
        onStart: (T) -> Unit,
        tryCommitActive: (T) -> Boolean = { !isDisposed() },
        onAbortStop: (T) -> Unit,
    ): Boolean {
        awaitPendingStops()
        val callerContext = currentCoroutineContext()
        callerContext.ensureActive()
        if (isDisposed()) return false
        return lifecycleMutex.withLock {
            callerContext.ensureActive()
            if (isDisposed()) return@withLock false
            withContext(NonCancellable + ioDispatcher) {
                onStart(session)
                if (!callerContext.isActive || isDisposed() || !tryCommitActive(session)) {
                    runCatching { onAbortStop(session) }
                    false
                } else {
                    true
                }
            }
        }
    }

    /**
     * Synchronously registers a pending stop barrier (before returning to the caller) and
     * launches the serialized stop on [scope].
     */
    fun stopAsync(
        scope: CoroutineScope,
        onStop: () -> Unit,
        onAfterStop: () -> Unit = {},
    ): Job {
        val stopDone = CompletableDeferred<Unit>()
        synchronized(pendingStopsLock) {
            pendingStops.add(stopDone)
        }
        val job = scope.launch(ioDispatcher) {
            try {
                lifecycleMutex.withLock {
                    onStop()
                }
                onAfterStop()
            } finally {
                synchronized(pendingStopsLock) {
                    pendingStops.remove(stopDone)
                }
                stopDone.complete(Unit)
            }
        }
        job.invokeOnCompletion {
            synchronized(pendingStopsLock) {
                pendingStops.remove(stopDone)
            }
            stopDone.complete(Unit)
        }
        return job
    }
}

/** Internal seam over [NativeBridge] so [EmulatorSession] lifecycle/suspend logic is JVM-testable. */
internal interface EmulatorBackend {
    fun ensureLoaded()
    fun create(coreId: String, systemDir: String, saveDir: String, cacheDir: String): Long
    fun destroy(handle: Long)
    fun coreInfo(handle: Long): Array<String?>
    fun setOption(handle: Long, key: String, value: String)
    fun coreOptionsJson(handle: Long): String
    fun loadGame(handle: Long, path: String): String?
    fun reset(handle: Long)
    fun runFrames(handle: Long, count: Int, fastForward: Boolean)
    fun videoGeometry(handle: Long): IntArray
    fun timing(handle: Long): DoubleArray
    fun videoSerial(handle: Long): Long
    fun copyFrame(handle: Long, directBuffer: ByteBuffer): Int
    fun renderAudio(handle: Long, interleaved: ShortArray, frames: Int, outputRate: Double): Int
    fun setAudioVolume(handle: Long, volume: Float)
    fun setAudioMuted(handle: Long, muted: Boolean)
    fun setJoypadMask(handle: Long, port: Int, mask: Int)
    fun setAnalog(handle: Long, port: Int, index: Int, x: Int, y: Int)
    fun setPointer(handle: Long, pressed: Boolean, x: Int, y: Int)
    fun clearCheats(handle: Long)
    fun setCheat(handle: Long, index: Int, enabled: Boolean, code: String)
    fun saveState(handle: Long): ByteArray?
    fun loadState(handle: Long, data: ByteArray): String?
    fun getSaveRam(handle: Long): ByteArray?
    fun loadSaveRam(handle: Long, data: ByteArray): String?
}

internal object NativeEmulatorBackend : EmulatorBackend {
    override fun ensureLoaded() = NativeBridge.ensureLoaded()
    override fun create(coreId: String, systemDir: String, saveDir: String, cacheDir: String) =
        NativeBridge.nativeCreate(coreId, systemDir, saveDir, cacheDir)
    override fun destroy(handle: Long) = NativeBridge.nativeDestroy(handle)
    override fun coreInfo(handle: Long) = NativeBridge.nativeCoreInfo(handle)
    override fun setOption(handle: Long, key: String, value: String) = NativeBridge.nativeSetOption(handle, key, value)
    override fun coreOptionsJson(handle: Long) = NativeBridge.nativeCoreOptionsJson(handle)
    override fun loadGame(handle: Long, path: String) = NativeBridge.nativeLoadGame(handle, path)
    override fun reset(handle: Long) = NativeBridge.nativeReset(handle)
    override fun runFrames(handle: Long, count: Int, fastForward: Boolean) = NativeBridge.nativeRunFrames(handle, count, fastForward)
    override fun videoGeometry(handle: Long) = NativeBridge.nativeVideoGeometry(handle)
    override fun timing(handle: Long) = NativeBridge.nativeTiming(handle)
    override fun videoSerial(handle: Long) = NativeBridge.nativeVideoSerial(handle)
    override fun copyFrame(handle: Long, directBuffer: ByteBuffer) = NativeBridge.nativeCopyFrame(handle, directBuffer)
    override fun renderAudio(handle: Long, interleaved: ShortArray, frames: Int, outputRate: Double) =
        NativeBridge.nativeRenderAudio(handle, interleaved, frames, outputRate)
    override fun setAudioVolume(handle: Long, volume: Float) = NativeBridge.nativeSetAudioVolume(handle, volume)
    override fun setAudioMuted(handle: Long, muted: Boolean) = NativeBridge.nativeSetAudioMuted(handle, muted)
    override fun setJoypadMask(handle: Long, port: Int, mask: Int) = NativeBridge.nativeSetJoypadMask(handle, port, mask)
    override fun setAnalog(handle: Long, port: Int, index: Int, x: Int, y: Int) = NativeBridge.nativeSetAnalog(handle, port, index, x, y)
    override fun setPointer(handle: Long, pressed: Boolean, x: Int, y: Int) = NativeBridge.nativeSetPointer(handle, pressed, x, y)
    override fun clearCheats(handle: Long) = NativeBridge.nativeClearCheats(handle)
    override fun setCheat(handle: Long, index: Int, enabled: Boolean, code: String) = NativeBridge.nativeSetCheat(handle, index, enabled, code)
    override fun saveState(handle: Long) = NativeBridge.nativeSaveState(handle)
    override fun loadState(handle: Long, data: ByteArray) = NativeBridge.nativeLoadState(handle, data)
    override fun getSaveRam(handle: Long) = NativeBridge.nativeGetSaveRam(handle)
    override fun loadSaveRam(handle: Long, data: ByteArray) = NativeBridge.nativeLoadSaveRam(handle, data)
}

/**
 * One running game: the native core, a dedicated emulation thread (16 MB stack for melonDS /
 * mupen64plus), a low-latency AudioTrack (MODE_STREAM) pulling from the native resampler,
 * battery-save persistence and save states with live screenshots. Port of iOS
 * `EmulatorSession` + `EmulationLoop` + `AudioOutput`.
 */
class EmulatorSession(
    val rom: RomEntry,
    private val saves: SaveFileManager,
    private val systemDirectory: File,
    private val cacheDirectory: File,
    private val coreOptions: Map<String, String> = emptyMap(),
    fastForwardMode: FastForwardMode = FastForwardMode.TOGGLE,
    fastForwardMultiplier: Int = 2,
) {
    val system: GameSystem = rom.system
    val coreId: String = system.coreId

    interface Listener {
        fun onFrame() {}
        fun onMessage(text: String) {}
        fun onFastForwardChanged(active: Boolean, multiplier: Int) {}
        fun onError(text: String) {}
    }

    private var backend: EmulatorBackend = NativeEmulatorBackend
    private var spawnThreads: Boolean = true

    internal constructor(
        rom: RomEntry,
        saves: SaveFileManager,
        systemDirectory: File,
        cacheDirectory: File,
        backend: EmulatorBackend,
        spawnThreads: Boolean = false,
        coreOptions: Map<String, String> = emptyMap(),
        fastForwardMode: FastForwardMode = FastForwardMode.TOGGLE,
        fastForwardMultiplier: Int = 2,
    ) : this(rom, saves, systemDirectory, cacheDirectory, coreOptions, fastForwardMode, fastForwardMultiplier) {
        this.backend = backend
        this.spawnThreads = spawnThreads
    }

    @Volatile var listener: Listener? = null
    @Volatile var toastsEnabled = true

    @Volatile private var handle = 0L
    private val mainHandler = Handler(Looper.getMainLooper())

    // Threads & lifecycle -----------------------------------------------------------------
    private val running = AtomicBoolean(false)
    private val runningClaimHeld = AtomicBoolean(false)
    @Volatile private var paused = false
    @Volatile private var suspended = false
    @Volatile private var stopped = false
    private val suspendToken = AtomicLong(0L)
    private val stateGeneration = AtomicLong(0L)
    @Volatile private var lastAutoSaveGeneration = -1L
    private var emuThread: Thread? = null
    private var audioThread: Thread? = null
    /** Serializes suspend persistence against [stop] so they never overlap or clobber auto-saves. */
    private val lifecycleLock = Any()
    private val sramLock = Any()
    private val coreLock = ReentrantLock()
    /** Guards `nativeRenderAudio` vs `nativeDestroy` so the audio thread never touches a freed Session. */
    private val audioLock = Any()

    // Video ----------------------------------------------------------------------------------
    private val frameLock = Any()
    private var frameBuffer: ByteBuffer? = null
    private var frameBitmap: Bitmap? = null
    @Volatile var frameWidth = 0
        private set
    @Volatile var frameHeight = 0
        private set
    @Volatile private var lastSerial = 0L
    var baseWidth = 0
        private set
    var baseHeight = 0
        private set
    var aspectRatio = 0.0
        private set
    var coreFps = 60.0
        private set
    var libraryName = ""
        private set
    var libraryVersion = ""
        private set

    // Audio ----------------------------------------------------------------------------------
    @Volatile var volume: Float = 1f
        set(value) {
            field = value.coerceIn(0f, 1f)
            val h = handle
            if (h != 0L) backend.setAudioVolume(h, field)
        }
    @Volatile var muted: Boolean = false
        set(value) {
            field = value
            val h = handle
            if (h != 0L) backend.setAudioMuted(h, value)
        }

    // Input ----------------------------------------------------------------------------------
    @Volatile private var touchMask = 0
    @Volatile private var hardwareMask = 0
    private val held = LinkedHashSet<VirtualButton>()
    val heldButtons: Set<VirtualButton> get() = synchronized(held) { held.toSet() }

    val fastForward = FastForwardController(fastForwardMode, fastForwardMultiplier)
    @Volatile private var speedMultiplier = 1

    // Saves ----------------------------------------------------------------------------------
    private var lastPersistedSram: ByteArray? = null
    private var lastSramCheck = 0L

    val isRunning: Boolean get() = running.get()
    val isPaused: Boolean get() = paused
    val isSuspended: Boolean get() = suspended

    private fun acquireRunningClaim() {
        if (runningClaimHeld.compareAndSet(false, true)) {
            saves.markRunning(rom, true)
        }
    }

    private fun releaseRunningClaim() {
        if (runningClaimHeld.compareAndSet(true, false)) {
            saves.markRunning(rom, false)
        }
    }

    /** Creates the core, loads the ROM / SRAM / optional save state, starts threads. */
    fun start(resumeStateId: String? = null, cheats: List<CheatCode> = emptyList()) {
        stopped = false
        paused = false
        suspended = false
        stateGeneration.set(0L)
        lastAutoSaveGeneration = -1L
        lastPersistedSram = null
        lastSramCheck = 0L
        acquireRunningClaim()
        try {
            backend.ensureLoaded()
            systemDirectory.mkdirs()
            cacheDirectory.mkdirs()
            val saveDir = File(saves.savesDirectory, rom.systemId).apply { mkdirs() }
            // Directories are injected before retro_init (Android has no /tmp).
            val h = backend.create(coreId, systemDirectory.absolutePath, saveDir.absolutePath, cacheDirectory.absolutePath)
            handle = h
            for ((k, v) in defaultCoreOptions(system) + coreOptions) backend.setOption(h, k, v)
            val err = backend.loadGame(h, rom.path)
            if (err != null) {
                DeltaDiagLog.log("CORE", "loadGame failed core=$coreId system=${rom.systemId}: $err")
                backend.destroy(h)
                handle = 0L
                throw IllegalStateException(DeltaI18n.tr(StrKey.EMU_CANNOT_START, rom.title, err))
            }
            val info = backend.coreInfo(h)
            libraryName = info[0] ?: ""
            libraryVersion = info[1] ?: ""
            DeltaDiagLog.log("CORE", "loaded core=$coreId ($libraryName $libraryVersion) system=${rom.systemId}")
            refreshGeometry()
            saves.readSaveRam(rom)?.let { sram ->
                val sramErr = backend.loadSaveRam(h, sram)
                if (sramErr == null) {
                    lastPersistedSram = sram
                } else {
                    DeltaDiagLog.log("SAVE", "loadSaveRam failed system=${rom.systemId}: $sramErr")
                }
            }
            if (resumeStateId != null) loadState(resumeStateId, quiet = true)
            stateGeneration.set(0L)
            lastAutoSaveGeneration = -1L
            applyCheats(cheats, quiet = true)
            backend.setAudioVolume(h, volume)
            backend.setAudioMuted(h, muted)
            applyFastForward(notify = false)
            running.set(true)
            if (spawnThreads) {
                startEmulationThread()
                startAudioThread()
            }
        } catch (t: Throwable) {
            DeltaDiagLog.log("CORE", "start failed core=$coreId system=${rom.systemId}: ${t.javaClass.simpleName}: ${t.message}")
            val h = handle
            if (h != 0L) {
                runCatching { backend.destroy(h) }
                handle = 0L
            }
            running.set(false)
            releaseRunningClaim()
            throw t
        }
    }

    internal fun stepFramesForTest(frames: Int) {
        if (frames <= 0) return
        coreLock.withLock {
            val h = handle
            if (h != 0L && !paused && !suspended) {
                backend.runFrames(h, frames, speedMultiplier > 1)
                stateGeneration.addAndGet(frames.toLong())
            }
        }
    }

    private fun refreshGeometry() {
        val h = handle
        if (h == 0L) return
        val g = backend.videoGeometry(h)
        val t = backend.timing(h)
        baseWidth = g[0]
        baseHeight = g[1]
        aspectRatio = t[0]
        coreFps = t[1]
        val maxW = maxOf(g[2], g[0], 1)
        val maxH = maxOf(g[3], g[1], 1)
        synchronized(frameLock) {
            if (frameBuffer == null || frameBuffer!!.capacity() < maxW * maxH * 4) {
                frameBuffer = ByteBuffer.allocateDirect(maxW * maxH * 4).order(ByteOrder.nativeOrder())
            }
        }
    }

    private fun startEmulationThread() {
        val t = Thread(null, ::emulationLoop, "DeltaEmulation", 16L * 1024 * 1024)
        t.priority = Thread.MAX_PRIORITY
        emuThread = t
        t.start()
    }

    private fun emulationLoop() {
        try {
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        } catch (_: Throwable) {
        }
        val pacer = FramePacer(coreFps)
        var last = System.nanoTime()
        var statsStart = last
        var statsFrames = 0L
        val period = 1.0 / maxOf(coreFps, 1.0)
        while (running.get()) {
            val now = System.nanoTime()
            val elapsed = (now - last) / 1e9
            last = now
            if (paused || suspended) {
                pacer.reset()
                Thread.sleep(16)
                continue
            }
            val speed = speedMultiplier
            if (pacer.speedMultiplier != speed) pacer.speedMultiplier = speed
            val frames = pacer.framesForElapsed(elapsed)
            if (frames > 0) {
                coreLock.withLock {
                    val h = handle
                    if (h != 0L && !paused && !suspended) {
                        backend.runFrames(h, frames, speed > 1)
                        stateGeneration.addAndGet(frames.toLong())
                    }
                }
                publishFrame()
                maybePersistSram(now)
                statsFrames += frames
                if (now - statsStart > 5_000_000_000L) {
                    Log.i(TAG, "emulation %.1f fps (x%d)".format(statsFrames * 1e9 / (now - statsStart), speed))
                    statsStart = now
                    statsFrames = 0
                }
            }
            val spent = (System.nanoTime() - now) / 1e9
            val sleep = maxOf(0.001, period / maxOf(speed, 1) - spent).coerceAtMost(period)
            val ms = (sleep * 1000).toLong()
            val ns = ((sleep * 1e9).toLong() % 1_000_000).toInt()
            Thread.sleep(ms, ns)
        }
    }

    private fun publishFrame() {
        val h = handle
        if (h == 0L) return
        val serial = backend.videoSerial(h)
        if (serial == lastSerial) return
        lastSerial = serial
        synchronized(frameLock) {
            val buf = frameBuffer ?: return
            buf.clear()
            val packed = backend.copyFrame(h, buf)
            if (packed == 0) return
            val w = packed ushr 16
            val hh = packed and 0xFFFF
            var bmp = frameBitmap
            if (bmp == null || bmp.width != w || bmp.height != hh) {
                bmp = Bitmap.createBitmap(w, hh, Bitmap.Config.ARGB_8888)
                frameBitmap = bmp
            }
            buf.position(0)
            buf.limit(w * hh * 4)
            bmp!!.copyPixelsFromBuffer(buf)
            frameWidth = w
            frameHeight = hh
        }
        listener?.onFrame()
    }

    /** Runs [block] under the frame lock with the latest frame bitmap. */
    fun <T> withFrame(block: (Bitmap?) -> T): T = synchronized(frameLock) { block(frameBitmap) }

    /** Copy of the latest frame (for screenshots / save state thumbnails). */
    fun snapshotFrame(): Bitmap? = synchronized(frameLock) { frameBitmap?.copy(Bitmap.Config.ARGB_8888, false) }

    private fun startAudioThread() {
        val t = Thread(null, ::audioLoop, "DeltaAudio", 512L * 1024)
        audioThread = t
        t.start()
    }

    /** Device output rate (AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE), fallback 48 kHz. */
    @Volatile var outputSampleRate: Int = 48000

    private fun audioLoop() {
        try {
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        } catch (_: Throwable) {
        }
        val rate = outputSampleRate.takeIf { it in 8000..192000 } ?: 48000
        val minBuf = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
        val tenMsBytes = rate / 100 * 4
        val track = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_GAME)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(rate)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                        .build(),
                )
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                .setBufferSizeInBytes(maxOf(minBuf, 3 * tenMsBytes))
                .build()
        } catch (e: Throwable) {
            Log.w(TAG, "AudioTrack unavailable", e)
            return
        }
        // 5 ms chunks pulled from the native resampler (+-0.5 % fill-rate control).
        val frames = maxOf(64, rate / 200)
        val buffer = ShortArray(frames * 2)
        val silence = ShortArray(frames * 2)
        try {
            track.play()
            while (running.get()) {
                val h = handle
                if (h == 0L || paused || suspended) {
                    track.write(silence, 0, silence.size, AudioTrack.WRITE_BLOCKING)
                    continue
                }
                val n = synchronized(audioLock) {
                    val live = handle
                    if (live != 0L) backend.renderAudio(live, buffer, frames, rate.toDouble()) else 0
                }
                if (n > 0) track.write(buffer, 0, n * 2, AudioTrack.WRITE_BLOCKING)
                else track.write(silence, 0, silence.size, AudioTrack.WRITE_BLOCKING)
            }
        } catch (e: Throwable) {
            Log.w(TAG, "audio loop failed", e)
        } finally {
            runCatching { track.stop() }
            track.release()
        }
    }

    // Lifecycle ----------------------------------------------------------------------------

    fun pause() {
        paused = true
        persistSramIfChanged()
    }

    fun resume() {
        paused = false
    }

    /**
     * Synchronously marks the session suspended (call on the main thread in `ON_STOP`) and returns
     * a monotonic token for [persistSuspendState] on an I/O thread.
     */
    fun beginSuspend(): Long {
        if (stopped) return suspendToken.incrementAndGet()
        suspended = true
        return suspendToken.incrementAndGet()
    }

    /**
     * Persists SRAM + an auto save for a suspension initiated by [beginSuspend].
     * Never mutates [suspended]; skips stale work if the session was resumed, re-suspended, or stopped.
     */
    fun persistSuspendState(token: Long): Boolean {
        if (stopped || suspendToken.get() != token) return false
        synchronized(lifecycleLock) {
            if (stopped || suspendToken.get() != token || handle == 0L) return false
            val currentGen = coreLock.withLock { stateGeneration.get() }
            persistSramIfChanged(force = true)
            if (stopped || suspendToken.get() != token || handle == 0L) return false
            val alreadySavedCurrentState = lastAutoSaveGeneration == currentGen && saves.latestAutoState(rom) != null
            if (!alreadySavedCurrentState) {
                saveState(SaveStateType.AUTO, quiet = true)
            }
            return true
        }
    }

    /** App went to background: marks suspended and persists SRAM + auto save. */
    fun suspend() {
        val token = beginSuspend()
        persistSuspendState(token)
    }

    fun resumeFromSuspend() {
        suspendToken.incrementAndGet()
        suspended = false
    }

    /** Synchronously pauses emulation and invalidates any queued suspend persistence before [stop]. */
    fun prepareStop() {
        stopped = true
        paused = true
        suspendToken.incrementAndGet()
    }

    /** Stops threads, writes SRAM + auto save, destroys the core. Idempotent and synchronized with suspend persistence. */
    fun stop(writeAutoSave: Boolean = true) {
        stopped = true
        paused = true
        suspended = false
        suspendToken.incrementAndGet()
        synchronized(lifecycleLock) {
            if (handle == 0L) {
                running.set(false)
                releaseRunningClaim()
                return
            }
            val currentGen = coreLock.withLock { stateGeneration.get() }
            if (writeAutoSave) {
                val alreadySavedCurrentState = lastAutoSaveGeneration == currentGen && saves.latestAutoState(rom) != null
                persistSramIfChanged(force = !alreadySavedCurrentState)
                if (!alreadySavedCurrentState) {
                    saveState(SaveStateType.AUTO, quiet = true)
                }
            }
            running.set(false)
            val emu = emuThread
            val audio = audioThread
            emu?.join(1500)
            audio?.join(1500)
            emuThread = null
            audioThread = null
            synchronized(audioLock) {
                coreLock.withLock {
                    val h = handle
                    if (h != 0L) {
                        backend.destroy(h)
                        handle = 0L
                    }
                }
            }
            releaseRunningClaim()
            DeltaDiagLog.log("CORE", "unloaded core=$coreId system=${rom.systemId}")
        }
    }

    fun reset() {
        coreLock.withLock {
            val h = handle
            if (h != 0L) {
                backend.reset(h)
                stateGeneration.incrementAndGet()
            }
        }
        message(DeltaI18n.tr(StrKey.EMU_RESTARTED, rom.title))
    }

    // Input --------------------------------------------------------------------------------

    fun setTouchButtons(buttons: Set<VirtualButton>) {
        touchMask = VirtualButton.mask(buttons)
        pushMask()
    }

    fun setHardwareMask(mask: Int) {
        hardwareMask = mask
        pushMask()
    }

    /** Physical gamepad for [player] (1..4) → libretro port player-1. */
    fun setPlayerMask(player: Int, mask: Int) {
        if (player <= 1) {
            setHardwareMask(mask)
        } else {
            val h = handle
            if (h != 0L && player <= 4) backend.setJoypadMask(h, player - 1, mask)
        }
    }

    fun setPlayerAnalog(player: Int, stick: Int, x: Float, y: Float) {
        val h = handle
        if (h == 0L || player !in 1..4) return
        backend.setAnalog(h, player - 1, stick, (x.coerceIn(-1f, 1f) * 32767).toInt(), (y.coerceIn(-1f, 1f) * 32767).toInt())
    }

    fun toggleHeldButton(button: VirtualButton) {
        synchronized(held) { if (!held.remove(button)) held += button }
        pushMask()
    }

    fun releaseHeldButtons() {
        synchronized(held) { held.clear() }
        pushMask()
    }

    private fun pushMask() {
        val h = handle
        if (h == 0L) return
        val heldMask = synchronized(held) { VirtualButton.mask(held) }
        backend.setJoypadMask(h, 0, touchMask or hardwareMask or heldMask)
    }

    /** Analog stick in -1..1 (x right, y down). */
    fun setAnalog(stick: Int, x: Float, y: Float) {
        val h = handle
        if (h == 0L) return
        backend.setAnalog(h, 0, stick, (x.coerceIn(-1f, 1f) * 32767).toInt(), (y.coerceIn(-1f, 1f) * 32767).toInt())
    }

    /** Touch-screen pointer in normalized -1..1 coordinates; null releases. */
    fun setPointer(x: Float?, y: Float?) {
        val h = handle
        if (h == 0L) return
        if (x == null || y == null) {
            backend.setPointer(h, false, 0, 0)
        } else {
            backend.setPointer(h, true, (x.coerceIn(-1f, 1f) * 32767).toInt(), (y.coerceIn(-1f, 1f) * 32767).toInt())
        }
    }

    // Fast forward -------------------------------------------------------------------------

    fun fastForwardDown() {
        if (fastForward.buttonDown()) applyFastForward()
    }

    fun fastForwardUp() {
        if (fastForward.buttonUp()) applyFastForward()
    }

    fun setFastForwardActive(active: Boolean) {
        fastForward.setActive(active)
        applyFastForward()
    }

    fun configureFastForward(mode: FastForwardMode, multiplier: Int) {
        fastForward.setMode(mode)
        fastForward.setMultiplier(multiplier)
        applyFastForward()
    }

    private fun applyFastForward(notify: Boolean = true) {
        speedMultiplier = fastForward.effectiveMultiplier
        if (notify) {
            val active = fastForward.isActive
            val mult = fastForward.multiplier
            mainHandler.post { listener?.onFastForwardChanged(active, mult) }
        }
    }

    // Cheats -------------------------------------------------------------------------------

    fun applyCheats(cheats: List<CheatCode>, quiet: Boolean = false) {
        coreLock.withLock {
            val h = handle
            if (h == 0L) return
            backend.clearCheats(h)
            cheats.forEachIndexed { index, cheat ->
                if (cheat.isEnabled) backend.setCheat(h, index, true, cheat.code)
            }
        }
        if (!quiet) message(DeltaI18n.tr(StrKey.EMU_UPDATED_CHEATS, cheats.count { it.isEnabled }))
    }

    fun setCoreOption(key: String, value: String) {
        val h = handle
        if (h != 0L) backend.setOption(h, key, value)
    }

    fun coreOptionsJson(): String {
        val h = handle
        return if (h != 0L) backend.coreOptionsJson(h) else "[]"
    }

    fun setReverseScreens(reversed: Boolean) {
        setCoreOption("delta_ds_reverse_screens", if (reversed) "enabled" else "disabled")
        message(DeltaI18n.tr(if (reversed) StrKey.EMU_REVERSED_DS else StrKey.EMU_STANDARD_DS))
    }

    // Saves --------------------------------------------------------------------------------

    private fun maybePersistSram(nowNanos: Long) {
        if (nowNanos - lastSramCheck < SRAM_INTERVAL_NS) return
        lastSramCheck = nowNanos
        persistSramIfChanged()
    }

    fun persistSramIfChanged(force: Boolean = false) {
        synchronized(sramLock) {
            val sram = coreLock.withLock {
                val h = handle
                if (h != 0L) backend.getSaveRam(h) else null
            } ?: return
            if (!force && lastPersistedSram != null && sram.contentEquals(lastPersistedSram)) return
            try {
                saves.writeSaveRam(sram, rom)
                lastPersistedSram = sram
            } catch (e: Exception) {
                DeltaDiagLog.log("SAVE", "writeSaveRam failed system=${rom.systemId}: ${e.javaClass.simpleName}: ${e.message}")
                message(DeltaI18n.tr(StrKey.EMU_COULD_NOT_WRITE_SAVE, e.message ?: e.toString()))
            }
        }
    }

    fun saveState(type: SaveStateType, id: String? = null, name: String? = null, quiet: Boolean = false): SaveStateInfo? {
        return try {
            val (payload, capturedGen) = coreLock.withLock {
                val h = handle
                val bytes = if (h != 0L) backend.saveState(h) else null
                bytes to stateGeneration.get()
            }
            if (payload == null) throw IllegalStateException(DeltaI18n.tr(StrKey.EMU_CORE_NO_STATES))
            val header = SaveStateHeader(coreId, rom.systemId, rom.crc32 ?: 0, System.currentTimeMillis() / 1000.0)
            val info = saves.writeState(rom, payload, header, screenshotPng(320), type, id = id, name = name)
            if (type == SaveStateType.AUTO) {
                lastAutoSaveGeneration = capturedGen
            }
            DeltaDiagLog.log("SAVE", "saveState ok type=${type.name} core=$coreId bytes=${payload.size}")
            if (!quiet) message(DeltaI18n.tr(StrKey.EMU_SAVED_STATE))
            info
        } catch (e: Exception) {
            DeltaDiagLog.log("SAVE", "saveState failed type=${type.name} core=$coreId: ${e.javaClass.simpleName}: ${e.message}")
            if (!quiet) message(DeltaI18n.tr(StrKey.EMU_SAVE_FAILED, e.message ?: e.toString()))
            null
        }
    }

    fun loadState(id: String, quiet: Boolean = false): Boolean {
        return try {
            val (header, payload) = saves.readState(rom, id)
            if (header != null && header.coreId != coreId) {
                throw IllegalStateException(DeltaI18n.tr(StrKey.ERR_SAVE_WRONG_CORE, header.coreId, coreId))
            }
            val err = coreLock.withLock {
                val h = handle
                if (h == 0L) throw IllegalStateException(DeltaI18n.tr(StrKey.EMU_CORE_NO_STATES))
                backend.loadState(h, payload).also { loadErr ->
                    if (loadErr == null) stateGeneration.incrementAndGet()
                }
            }
            if (err != null) throw IllegalStateException(err)
            DeltaDiagLog.log("SAVE", "loadState ok core=$coreId bytes=${payload.size}")
            if (!quiet) message(DeltaI18n.tr(StrKey.EMU_LOADED_STATE))
            true
        } catch (e: Exception) {
            DeltaDiagLog.log("SAVE", "loadState failed core=$coreId: ${e.javaClass.simpleName}: ${e.message}")
            if (!quiet) message(DeltaI18n.tr(StrKey.EMU_LOAD_FAILED, e.message ?: e.toString()))
            false
        }
    }

    fun screenshotPng(minWidth: Int = 0): ByteArray? {
        val frame = snapshotFrame() ?: return null
        val scaled = if (minWidth > frame.width) {
            val scale = (minWidth + frame.width - 1) / frame.width
            Bitmap.createScaledBitmap(frame, frame.width * scale, frame.height * scale, false)
        } else {
            frame
        }
        val out = ByteArrayOutputStream()
        scaled.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    private fun message(text: String) {
        if (!toastsEnabled) return
        mainHandler.post { listener?.onMessage(text) }
    }

    companion object {
        private const val TAG = "DeltaSession"
        private const val SRAM_INTERVAL_NS = 10_000_000_000L

        /** Delta iOS applies no core option overrides; cores run with their own defaults. */
        @Suppress("UNUSED_PARAMETER")
        fun defaultCoreOptions(system: GameSystem): Map<String, String> = emptyMap()
    }
}
