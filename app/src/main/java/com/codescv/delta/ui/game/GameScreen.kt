package com.codescv.delta.ui.game

import android.app.Activity
import android.content.Context
import android.media.AudioManager
import android.os.Build
import android.view.View
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.codescv.delta.DeltaApplication
import com.codescv.delta.emulation.EmulatorSession
import com.codescv.delta.emulation.FastForwardMode
import com.codescv.delta.emulation.GameSurfaceView
import com.codescv.delta.emulation.ScreenQuad
import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.i18n.StrKey
import com.codescv.delta.i18n.findActivity
import com.codescv.delta.i18n.str
import com.codescv.delta.input.GameInputRouter
import com.codescv.delta.input.Gamepads
import com.codescv.delta.input.HapticsController
import com.codescv.delta.input.MultiTouchGamepadSurface
import com.codescv.delta.library.RomEntry
import com.codescv.delta.model.GameSystem
import com.codescv.delta.model.VirtualButton
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.saves.SaveStateType
import com.codescv.delta.settings.AppPreferences
import com.codescv.delta.settings.VideoFilter
import com.codescv.delta.skins.DeltaSkinLayout
import com.codescv.delta.skins.GamepadTouchMapper
import com.codescv.delta.skins.GamepadTouchSample
import com.codescv.delta.skins.GamepadTouchTracker
import com.codescv.delta.skins.LoadedSkin
import com.codescv.delta.skins.ProceduralLayout
import com.codescv.delta.skins.ProceduralSkins
import com.codescv.delta.skins.SizeF
import com.codescv.delta.skins.SkinCatalog
import com.codescv.delta.skins.SkinOption
import com.codescv.delta.skins.procedural.ProceduralSkinArtwork
import com.codescv.delta.ui.DeltaNavigator
import com.codescv.delta.ui.theme.DeltaColors
import com.codescv.delta.ui.theme.DeltaType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToInt
import com.codescv.delta.skins.Box as SkinBox

private const val SESSION_STARTING = 0
private const val SESSION_ACTIVE = 1
private const val SESSION_DISPOSED = 2

/** The controller skin active for the current orientation. */
sealed interface ActiveSkin {
    val mapper: GamepadTouchMapper
    val quads: List<ScreenQuad>
    val optionId: String?

    data class Official(val loaded: LoadedSkin, val layout: DeltaSkinLayout, override val optionId: String) : ActiveSkin {
        override val mapper: GamepadTouchMapper get() = layout
        override val quads: List<ScreenQuad> get() = layout.screens.map { ScreenQuad(it.frame, it.inputFrame) }
    }

    data class Procedural(override val optionId: String, val layout: ProceduralLayout, val system: GameSystem) : ActiveSkin {
        override val mapper: GamepadTouchMapper get() = layout
        override val quads: List<ScreenQuad>
            get() {
                // Each screen's core-pixel source (NDS halves, swapped when screens are reversed).
                val sources = (layout as? com.codescv.delta.skins.procedural.ProceduralSkinLayout)?.screenSources
                return layout.screens.mapIndexed { i, dest ->
                    val src = sources?.getOrNull(i)
                    ScreenQuad(dest, if (system == GameSystem.NDS) src else null)
                }
            }
    }

    /** No skin available: game aspect-fit, no controls. */
    data class None(override val quads: List<ScreenQuad>) : ActiveSkin {
        override val optionId: String? get() = null
        override val mapper: GamepadTouchMapper = object : GamepadTouchMapper {
            override fun lockTarget(x: Float, y: Float): Int? = null
            override fun sample(x: Float, y: Float, locked: Int?) = GamepadTouchSample()
            override fun claims(x: Float, y: Float) = false
        }
    }
}

/** UI state of a running game (pressed/held buttons, FF, toasts, menu). */
class GameUiState {
    var pressed by mutableStateOf<Set<VirtualButton>>(emptySet())
    var held by mutableStateOf<Set<VirtualButton>>(emptySet())
    var fastForwardActive by mutableStateOf(false)
    var fastForwardMultiplier by mutableIntStateOf(2)
    var fastForwardHeld by mutableStateOf(false)
    var analog by mutableStateOf(0f to 0f)
    var touches by mutableStateOf<List<Pair<Float, Float>>>(emptyList())
    var message by mutableStateOf<String?>(null)
    var messageSerial by mutableIntStateOf(0)
    var menuVisible by mutableStateOf(false)
    var frozenFrame by mutableStateOf<ImageBitmap?>(null)
    var reverseScreens by mutableStateOf(false)
    var gamepadConnected by mutableStateOf(false)
    var gamepadName by mutableStateOf<String?>(null)
    /** Incremented per published frame when the software renderer is active. */
    var frameTick by mutableIntStateOf(0)
    @Volatile var useGpu = true

    fun toast(text: String) {
        message = text
        messageSerial++
    }
}

/** Resolves the skin for [system] in the given orientation from preferences. */
fun resolveSkin(
    system: GameSystem,
    prefs: AppPreferences,
    portrait: Boolean,
    width: Float,
    height: Float,
    sourceW: Float,
    sourceH: Float,
    topInset: Float,
    controllerVisible: Boolean,
    thumbRadius: Float,
    reverseScreens: Boolean,
): ActiveSkin {
    val repo = DeltaApplication.container.skins
    val family = system.skinSystem ?: "chip8"
    val chosenId = (if (portrait) prefs.portraitSkinsBySystem else prefs.landscapeSkinsBySystem)[family]
    val option: SkinOption? = runCatching { SkinCatalog.options(family).firstOrNull { it.id == chosenId } }.getOrNull()

    if (option?.kind == SkinOption.Kind.VARIANT || system.skinSystem == null) {
        val id = option?.id ?: ProceduralSkins.options(family).firstOrNull()?.id
        if (id != null) {
            ProceduralSkins.layout(id, system, width, height, sourceW, sourceH, reverseScreens = reverseScreens)
                ?.let { return ActiveSkin.Procedural(id, it, system) }
        }
    }
    val candidates = buildList {
        if (option?.kind == SkinOption.Kind.IMPORTED) repo.find(family, option.id)?.let { add(it to option.id) }
        repo.bundled(family)?.let { add(it to SkinOption.OFFICIAL_ID) }
    }
    for ((loaded, id) in candidates) {
        val layout = DeltaSkinLayout.compute(
            loaded.skin, system, width, height, sourceW, sourceH,
            topInset = topInset, controllerVisible = controllerVisible,
            thumbRadius = thumbRadius, reverseScreens = reverseScreens,
        ) ?: continue // an imported skin lacking this orientation falls back to Standard
        return ActiveSkin.Official(loaded, layout, id)
    }
    val fit = DeltaSkinLayout.aspectFit(SizeF(sourceW, sourceH), SkinBox(0f, 0f, width, height))
    return ActiveSkin.None(listOf(ScreenQuad(fit, null)))
}

/** Places this element centered on (x, y) in the parent's pixel space. */
private fun Modifier.centeredAt(x: Float, y: Float): Modifier = layout { measurable, constraints ->
    val p = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0))
    layout(constraints.maxWidth, constraints.maxHeight) {
        p.place((x - p.width / 2f).toInt(), (y - p.height / 2f).toInt())
    }
}

@Composable
fun GameScreen(rom: RomEntry, resumeStateId: String?, navigator: DeltaNavigator) {
    val container = DeltaApplication.container
    val prefs by container.preferences.state.collectAsState()
    val context = LocalContext.current
    val density = LocalDensity.current
    val ui = remember(rom.id) { GameUiState() }
    var session by remember(rom.id) { mutableStateOf<EmulatorSession?>(null) }
    val sessionHolder = remember(rom.id) { AtomicReference<EmulatorSession?>(null) }
    val sessionLifecycleState = remember(rom.id) { AtomicInteger(SESSION_STARTING) }
    val sessionPublished = remember(rom.id) { AtomicBoolean(false) }
    val glView = remember(rom.id) { arrayOfNulls<GameSurfaceView>(1) }
    var sourceSize by remember(rom.id) { mutableStateOf(defaultSource(rom.system)) }

    // Immersive full-screen gameplay (status bar only with the experimental feature).
    val activity = context.findActivity()
    val showStatusBar = prefs.isExperimentalEnabled("showStatusBar")
    DisposableEffect(showStatusBar) {
        val window = activity?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        controller?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (showStatusBar) {
            controller?.hide(WindowInsetsCompat.Type.navigationBars())
            controller?.show(WindowInsetsCompat.Type.statusBars())
        } else {
            controller?.hide(WindowInsetsCompat.Type.systemBars())
        }
        window?.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            controller?.show(WindowInsetsCompat.Type.systemBars())
            window?.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    // Start the emulator session.
    LaunchedEffect(rom.id) {
        val p = container.preferences.value
        val s = EmulatorSession(
            rom = rom,
            saves = container.saves,
            // melonDS picks up bios7/bios9/firmware from the system dir when present; "Built-in
            // BIOS" mode hands it an empty directory so the built-in BIOS is always used.
            systemDirectory = if (rom.system == GameSystem.NDS && p.ndsBiosMode != "external") {
                java.io.File(container.systemDir, "builtin").apply { mkdirs() }
            } else {
                container.systemDir
            },
            cacheDirectory = container.coreCacheDir,
            coreOptions = p.coreOptions[rom.system.coreId].orEmpty(),
            fastForwardMode = FastForwardMode.fromRaw(p.fastForwardMode),
            fastForwardMultiplier = p.fastForwardMultiplier,
        )
        s.outputSampleRate = (context.getSystemService(Context.AUDIO_SERVICE) as AudioManager)
            .getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() ?: 48000
        s.volume = p.volume.toFloat()
        s.muted = p.muteAudio || isSilenced(context, p)
        s.toastsEnabled = p.isExperimentalEnabled("toastNotifications")
        s.listener = object : EmulatorSession.Listener {
            override fun onFrame() {
                if (ui.useGpu) glView[0]?.requestRender() else ui.frameTick++
            }
            override fun onMessage(text: String) = ui.toast(text)
            override fun onFastForwardChanged(active: Boolean, multiplier: Int) {
                ui.fastForwardActive = active
                ui.fastForwardMultiplier = multiplier
            }
        }
        try {
            val started = container.sessionLifecycle.startSession(
                session = s,
                isDisposed = { sessionLifecycleState.get() == SESSION_DISPOSED },
                onStart = { it.start(resumeStateId, p.cheatsByROM[rom.id].orEmpty()) },
                tryCommitActive = {
                    sessionHolder.set(it)
                    if (sessionLifecycleState.compareAndSet(SESSION_STARTING, SESSION_ACTIVE)) {
                        true
                    } else {
                        sessionHolder.set(null)
                        false
                    }
                },
                onAbortStop = { it.stop(writeAutoSave = false) },
            )
            if (!started) return@LaunchedEffect
            session = s
            sessionPublished.set(true)
            ui.fastForwardMultiplier = s.fastForward.multiplier
            if (s.baseWidth > 0 && s.baseHeight > 0) sourceSize = s.baseWidth.toFloat() to s.baseHeight.toFloat()
            glView[0]?.renderer?.session = s
            container.library.markPlayed(rom)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            if (sessionLifecycleState.get() != SESSION_DISPOSED && isActive) {
                navigator.launchError = e.message ?: e.toString()
                navigator.exitGame()
            }
        }
    }
    DisposableEffect(rom.id) {
        onDispose {
            GameInputRouter.handler = null
            glView[0]?.renderer?.session = null
            val prevState = sessionLifecycleState.getAndSet(SESSION_DISPOSED)
            val s = sessionHolder.getAndSet(null)
            if (prevState == SESSION_ACTIVE && s != null) {
                val writeAutoSave = sessionPublished.get()
                s.prepareStop()
                container.sessionLifecycle.stopAsync(
                    scope = container.ioScope,
                    onStop = { s.stop(writeAutoSave = writeAutoSave) },
                    onAfterStop = {
                        if (writeAutoSave) {
                            // The auto save (and its screenshot) now exist: refresh Continue Playing.
                            container.library.bumpCovers()
                            container.sync.triggerAutoSync("game_closed", debounce = false)
                        }
                    },
                )
            }
        }
    }

    // Live preference changes.
    LaunchedEffect(session, prefs.volume, prefs.muteAudio, prefs.respectSilentMode) {
        session?.volume = prefs.volume.toFloat()
        session?.muted = prefs.muteAudio || isSilenced(context, prefs)
    }
    // Respect Silent Mode: react to ringer changes while playing (design §2.4).
    DisposableEffect(session, prefs.respectSilentMode, prefs.muteAudio) {
        val receiver = object : android.content.BroadcastReceiver() {
            override fun onReceive(c: Context?, i: android.content.Intent?) {
                val p = container.preferences.value
                session?.muted = p.muteAudio || isSilenced(context, p)
            }
        }
        val filter = android.content.IntentFilter(AudioManager.RINGER_MODE_CHANGED_ACTION)
        androidx.core.content.ContextCompat.registerReceiver(
            context, receiver, filter, androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        onDispose { runCatching { context.unregisterReceiver(receiver) } }
    }
    LaunchedEffect(session, prefs.isExperimentalEnabled("toastNotifications")) {
        session?.toastsEnabled = prefs.isExperimentalEnabled("toastNotifications")
    }
    LaunchedEffect(ui.messageSerial) {
        if (ui.message != null) {
            delay(2000)
            ui.message = null
        }
    }

    fun openMenu() {
        val s = session ?: return
        if (ui.menuVisible) return
        s.pause()
        ui.frozenFrame = s.snapshotFrame()?.asImageBitmap()
        ui.menuVisible = true
    }

    fun closeMenu() {
        ui.menuVisible = false
        ui.frozenFrame = null
        session?.resume()
    }

    // Lifecycle: background → SRAM + auto save; foreground → resume unless the menu is open.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, session) {
        val observer = LifecycleEventObserver { _, event ->
            val s = session ?: return@LifecycleEventObserver
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    val token = s.beginSuspend()
                    if (ui.frozenFrame == null) ui.frozenFrame = s.snapshotFrame()?.asImageBitmap()
                    container.ioScope.launch { s.persistSuspendState(token) }
                    glView[0]?.onPause()
                }
                Lifecycle.Event.ON_START -> {
                    glView[0]?.onResume()
                    s.resumeFromSuspend()
                    if (!ui.menuVisible) {
                        ui.frozenFrame = null
                        s.resume()
                    }
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Physical gamepads (players 1–4).
    LaunchedEffect(session, prefs.playerAssignments, prefs.gamepadMappings) {
        GameInputRouter.assignments = prefs.playerAssignments
        GameInputRouter.mappings = prefs.gamepadMappings
        fun refreshControllers() {
            val list = Gamepads.connected(context, prefs.playerAssignments)
            ui.gamepadConnected = list.isNotEmpty()
            ui.gamepadName = list.firstOrNull()?.name
        }
        refreshControllers()
        val s = session ?: return@LaunchedEffect
        GameInputRouter.reset()
        GameInputRouter.handler = object : GameInputRouter.Handler {
            override fun onGamepadMask(player: Int, mask: Int) = s.setPlayerMask(player, mask)
            override fun onGamepadAnalog(player: Int, stick: Int, x: Float, y: Float) = s.setPlayerAnalog(player, stick, x, y)
            override fun onGamepadMenu() {
                if (ui.menuVisible) closeMenu() else openMenu()
            }
            override fun onGamepadConnectionChanged() = refreshControllers()
        }
    }

    BackHandler(enabled = !ui.menuVisible) { openMenu() }
    BackHandler(enabled = ui.menuVisible) { closeMenu() }

    val haptics = remember(rom.id) { arrayOfNulls<HapticsController>(1) }
    DisposableEffect(rom.id) { onDispose { haptics[0]?.release() } }

    BoxWithConstraints(Modifier.fillMaxSize().background(DeltaColors.GameBackground)) {
        val widthPx = constraints.maxWidth.toFloat()
        val heightPx = constraints.maxHeight.toFloat()
        val portrait = widthPx <= heightPx
        val topInset = if (Build.VERSION.SDK_INT >= 28) {
            (activity?.window?.decorView?.rootWindowInsets?.displayCutout?.safeInsetTop ?: 0).toFloat()
        } else {
            0f
        }
        val controllerVisible = !ui.gamepadConnected || prefs.alwaysShowTouchControls
        val thumbRadius = with(density) { 8.dp.toPx() }
        // More-sheet toggle XOR the experimental "Reverse Controller Skin Screens".
        val reverse = ui.reverseScreens xor prefs.isExperimentalEnabled("reverseScreens")
        val skin = remember(
            rom.system, prefs.portraitSkinsBySystem, prefs.landscapeSkinsBySystem, portrait, widthPx, heightPx,
            sourceSize, topInset, controllerVisible, reverse,
        ) {
            resolveSkin(
                rom.system, prefs, portrait, widthPx, heightPx, sourceSize.first, sourceSize.second,
                topInset, controllerVisible, thumbRadius, reverse,
            )
        }
        // Landscape + physical controller: Menu button in a left rail that never covers the game.
        val layoutDirection = LocalLayoutDirection.current
        val safeDrawing = WindowInsets.safeDrawing
        val safeInsets = SafeInsets(
            left = safeDrawing.getLeft(density, layoutDirection).toFloat(),
            top = safeDrawing.getTop(density).toFloat(),
            right = safeDrawing.getRight(density, layoutDirection).toFloat(),
            bottom = safeDrawing.getBottom(density).toFloat(),
        )
        val menuLayout = remember(skin, widthPx, heightPx, controllerVisible, safeInsets, density.density) {
            with(density) {
                ControllerMenuLayout.compute(
                    widthPx, heightPx, controllerVisible, skin.quads.map { it.dest }, safeInsets,
                    menuWidth = ControllerMenuLayout.MENU_WIDTH_DP.dp.toPx(),
                    menuHeight = ControllerMenuLayout.MENU_HEIGHT_DP.dp.toPx(),
                    gap = ControllerMenuLayout.GAP_DP.dp.toPx(),
                )
            }
        }
        val quads = remember(skin, menuLayout) {
            if (menuLayout.transform.isIdentity) skin.quads else skin.quads.map { it.copy(dest = menuLayout.transform.apply(it.dest)) }
        }
        val touchMapper = remember(skin, menuLayout) {
            if (menuLayout.transform.isIdentity) skin.mapper else TransformedTouchMapper(skin.mapper, menuLayout.transform)
        }
        val filter = VideoFilter.fromRaw(prefs.filter)
        // Skin Debugging (experimental) draws item hit boxes, like iOS showHitBoxes.
        val showHitBoxes = prefs.isExperimentalEnabled("skinDebugging")
        val showTouches = prefs.isExperimentalEnabled("showTouches")

        // Everything the pause menu blurs: game screens (GL or frozen frame) + skin artwork.
        val blurModifier = if (ui.menuVisible && Build.VERSION.SDK_INT >= 31) Modifier.blur(24.dp) else Modifier
        val gpu = prefs.isExperimentalEnabled("metal")
        ui.useGpu = gpu
        if (!gpu) glView[0] = null
        Box(Modifier.fillMaxSize().then(blurModifier)) {
            if (!gpu && ui.frozenFrame == null) {
                SoftwareGameScreens(session, quads, filter, ui.frameTick)
            }
            if (gpu) AndroidView(
                factory = { ctx ->
                    GameSurfaceView(ctx).also { v ->
                        glView[0] = v
                        v.renderer.session = sessionHolder.get()
                    }
                },
                modifier = Modifier.fillMaxSize(),
                update = { v ->
                    v.renderer.quads = quads
                    v.renderer.filter = filter
                    v.renderer.integerScaling = prefs.integerScaling
                    v.renderer.session = session
                    v.visibility = if (ui.frozenFrame != null) View.INVISIBLE else View.VISIBLE
                    v.requestRender()
                },
            )
            ui.frozenFrame?.let { frame -> FrozenScreens(frame, quads, filter) }

            when (skin) {
                is ActiveSkin.Official -> DeltaSkinArtwork(
                    repo = container.skins,
                    loaded = skin.loaded,
                    layout = skin.layout,
                    pressed = ui.pressed,
                    held = ui.held,
                    fastForwardHeld = ui.fastForwardHeld,
                    analog = ui.analog,
                    opacity = prefs.controllerOpacity.toFloat(),
                    showHitBoxes = showHitBoxes,
                    touches = if (showTouches) ui.touches else emptyList(),
                )
                // Landscape procedural skins only draw translucent controls; hide them (like
                // official skins) while a controller has the touch surface turned off.
                is ActiveSkin.Procedural -> if (controllerVisible || portrait) ProceduralSkinArtwork(
                    layout = skin.layout,
                    optionId = skin.optionId,
                    system = rom.system,
                    pressed = ui.pressed,
                    held = ui.held,
                    fastForwardActive = ui.fastForwardActive,
                    fastForwardMultiplier = ui.fastForwardMultiplier,
                    fastForwardHeld = ui.fastForwardHeld,
                    opacity = prefs.controllerOpacity.toFloat(),
                    showHitBoxes = showHitBoxes,
                    touches = if (showTouches) ui.touches else emptyList(),
                )
                is ActiveSkin.None -> Unit
            }
        }

        // Multi-touch controller surface (transparent, on top of the artwork).
        if (!ui.menuVisible && controllerVisible) {
            AndroidView(
                factory = { ctx ->
                    MultiTouchGamepadSurface(ctx).also { surface ->
                        val h = HapticsController(ctx, surface)
                        haptics[0] = h
                        surface.tracker.listener = object : GamepadTouchTracker.Listener {
                            override fun onButtonsChanged(buttons: Set<VirtualButton>) {
                                sessionHolder.get()?.setTouchButtons(buttons)
                                ui.pressed = buttons
                            }
                            override fun onFastForwardHold(held: Boolean) {
                                ui.fastForwardHeld = held
                                val s = sessionHolder.get() ?: return
                                if (held) s.fastForwardDown() else s.fastForwardUp()
                            }
                            override fun onToggleFastForward() {
                                val s = sessionHolder.get() ?: return
                                s.setFastForwardActive(!s.fastForward.isActive)
                            }
                            override fun onMenu() = openMenu()
                            override fun onQuickSave() {
                                container.ioScope.launch {
                                    val ok = sessionHolder.get()?.saveState(SaveStateType.QUICK, quiet = true) != null
                                    withContext(Dispatchers.Main) {
                                        ui.toast(DeltaI18n.tr(if (ok) StrKey.GAME_QUICK_SAVED else StrKey.GAME_UNABLE_TO_SAVE_STATE))
                                    }
                                }
                            }
                            override fun onQuickLoad() {
                                container.ioScope.launch {
                                    val ok = sessionHolder.get()?.loadState(SaveFileManager.QUICK_ID, quiet = true) == true
                                    withContext(Dispatchers.Main) {
                                        ui.toast(DeltaI18n.tr(if (ok) StrKey.GAME_QUICK_LOADED else StrKey.GAME_UNABLE_TO_LOAD_STATE))
                                    }
                                }
                            }
                            override fun onAnalog(x: Float, y: Float) {
                                ui.analog = x to y
                                sessionHolder.get()?.setAnalog(0, x, y)
                            }
                            override fun onRightAnalog(x: Float, y: Float) {
                                sessionHolder.get()?.setAnalog(1, x, y)
                            }
                            override fun onPointer(x: Float?, y: Float?) {
                                sessionHolder.get()?.setPointer(x, y)
                            }
                            override fun onTouchPoints(points: List<Pair<Float, Float>>) {
                                if (ui.touches.isNotEmpty() || points.isNotEmpty()) ui.touches = points
                            }
                            override fun onHaptic(kind: GamepadTouchTracker.HapticKind) = h.perform(kind)
                        }
                    }
                },
                modifier = Modifier.fillMaxSize(),
                update = { surface ->
                    surface.mapper = touchMapper
                    surface.tracker.hasStartSelect = rom.system.gamepadLayout.hasStartSelect
                    haptics[0]?.apply {
                        enabled = prefs.haptics
                        thumbstickEnabled = prefs.thumbstickHaptics
                        clickSound = prefs.buttonClickSound
                        strength = prefs.hapticStrength
                    }
                },
            )
        }

        val screen = quads.firstOrNull()?.dest ?: SkinBox(0f, 0f, widthPx, heightPx)

        // Fast-forward HUD "▶▶ 2×" centered at (screen.maxX − 34, screen.minY + 16).
        if (ui.fastForwardActive && !ui.menuVisible) {
            val cx = screen.maxX - with(density) { 34.dp.toPx() }
            val cy = screen.minY + with(density) { 16.dp.toPx() }
            Text(
                "▶▶ ${ui.fastForwardMultiplier}×",
                style = DeltaType.Caption.copy(fontWeight = FontWeight.Bold),
                color = Color.White,
                modifier = Modifier
                    .centeredAt(cx, cy)
                    .clip(CircleShape)
                    .background(DeltaColors.Purple)
                    .padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }

        // Session toast capsule centered at (midX, screen.maxY − 22).
        val message = ui.message
        // Follow the viewport when the left rail shifted it; otherwise centered as before.
        val toastX = if (menuLayout.placement == ControllerMenuLayout.Placement.LEFT_RAIL) screen.midX else widthPx / 2f
        if (message != null && !ui.menuVisible) {
            Text(
                message,
                style = DeltaType.Footnote.copy(fontWeight = FontWeight.SemiBold),
                color = Color.White,
                modifier = Modifier
                    .centeredAt(toastX, screen.maxY - with(density) { 22.dp.toPx() })
                    .clip(CircleShape)
                    .background(Color(0xD92B2B2B))
                    .padding(horizontal = 12.dp, vertical = 6.dp),
            )
        }

        // Controller badge when touch controls are hidden by a connected gamepad.
        val menuBounds = menuLayout.menuBounds
        if (!controllerVisible && !ui.menuVisible && menuBounds != null) {
            // Landscape: compact controller badge + Menu button in the left rail.
            LandscapeControllerMenu(
                bounds = menuBounds,
                compact = menuLayout.compact,
                controllerName = ui.gamepadName ?: str(StrKey.GAME_CONTROLLER_CONNECTED),
                menuLabel = str(StrKey.GAME_DELTA_MENU),
                onClick = { openMenu() },
            )
        } else if (!controllerVisible && !ui.menuVisible) {
            Column(
                Modifier.centeredAt(widthPx / 2f, heightPx * 0.85f),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Icon(Icons.Filled.SportsEsports, null, tint = DeltaColors.Purple, modifier = Modifier.size(34.dp))
                Text(
                    ui.gamepadName ?: str(StrKey.GAME_CONTROLLER_CONNECTED),
                    style = DeltaType.Footnote.copy(fontWeight = FontWeight.SemiBold),
                    color = Color.White,
                )
                Button(
                    onClick = { openMenu() },
                    colors = ButtonDefaults.buttonColors(containerColor = DeltaColors.Purple),
                ) { Text(str(StrKey.GAME_DELTA_MENU), fontSize = 15.sp) }
            }
        }

        if (ui.menuVisible) {
            PauseMenu(
                rom = rom,
                session = session,
                ui = ui,
                portrait = portrait,
                activeSkinId = skin.optionId,
                onResume = { closeMenu() },
                onExit = {
                    ui.menuVisible = false
                    navigator.exitGame()
                },
            )
        }
    }
}

/** Frozen last frame drawn at the screen rects while paused, so the whole box can blur. */
@Composable
private fun FrozenScreens(frame: ImageBitmap, quads: List<ScreenQuad>, filter: VideoFilter) {
    val density = LocalDensity.current
    for (q in quads) {
        val src = q.source
        val d = q.dest
        Box(
            Modifier
                .absoluteOffset { IntOffset(d.x.toInt(), d.y.toInt()) }
                .size(with(density) { d.width.toDp() }, with(density) { d.height.toDp() })
                .clip(RectangleShape),
        ) {
            if (src == null) {
                Image(
                    frame, null,
                    modifier = Modifier.fillMaxSize(),
                    contentScale = ContentScale.FillBounds,
                    filterQuality = if (filter == VideoFilter.SMOOTH_BILINEAR) FilterQuality.Low else FilterQuality.None,
                )
            } else {
                Canvas(Modifier.fillMaxSize()) {
                    drawImage(
                        frame,
                        srcOffset = IntOffset(src.x.toInt(), src.y.toInt()),
                        srcSize = IntSize(src.width.toInt(), src.height.toInt()),
                        dstSize = IntSize(size.width.toInt(), size.height.toInt()),
                        filterQuality = FilterQuality.None,
                    )
                }
            }
        }
    }
}

private fun defaultSource(system: GameSystem): Pair<Float, Float> = when (system) {
    GameSystem.GBA -> 240f to 160f
    GameSystem.GB, GameSystem.GBC, GameSystem.GAME_GEAR -> 160f to 144f
    GameSystem.NDS -> 256f to 384f
    GameSystem.NES -> 256f to 240f
    GameSystem.SNES -> 256f to 224f
    GameSystem.N64 -> 320f to 240f
    GameSystem.GENESIS, GameSystem.MASTER_SYSTEM -> 320f to 224f
    GameSystem.CHIP8 -> 128f to 64f
}

private fun isSilenced(context: Context, prefs: AppPreferences): Boolean {
    if (!prefs.respectSilentMode) return false
    val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    return am.ringerMode != AudioManager.RINGER_MODE_NORMAL
}

/**
 * Landscape controller overlay: gamepad badge above a round purple Menu button (pause-menu
 * circle-button style), filling [bounds] (absolute view pixels, never RTL-mirrored) from
 * [ControllerMenuLayout]; [compact] shows only the button.
 */
@Composable
private fun LandscapeControllerMenu(
    bounds: SkinBox,
    compact: Boolean,
    controllerName: String,
    menuLabel: String,
    onClick: () -> Unit,
) {
    val density = LocalDensity.current
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    Column(
        Modifier
            .absoluteOffset { IntOffset(bounds.x.roundToInt(), bounds.y.roundToInt()) }
            .size(with(density) { bounds.width.toDp() }, with(density) { bounds.height.toDp() }),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        if (!compact) {
            Icon(
                Icons.Filled.SportsEsports,
                contentDescription = controllerName,
                tint = DeltaColors.Purple,
                modifier = Modifier.size(24.dp),
            )
            Spacer(Modifier.height(8.dp))
        }
        Box(
            Modifier
                .size(52.dp)
                .scale(if (pressed) 0.94f else 1f)
                .shadow(8.dp, CircleShape)
                .clip(CircleShape)
                .background(DeltaColors.PlayPurple)
                .clickable(interactionSource = interaction, indication = null, onClick = onClick)
                .semantics { contentDescription = menuLabel },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Menu, contentDescription = null, tint = Color.White, modifier = Modifier.size(26.dp))
        }
    }
}
