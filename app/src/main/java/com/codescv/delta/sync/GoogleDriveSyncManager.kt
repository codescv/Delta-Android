package com.codescv.delta.sync

import com.codescv.delta.BuildConfig
import com.codescv.delta.diag.DeltaDiagLog
import com.codescv.delta.i18n.DeltaI18n
import com.codescv.delta.i18n.StrKey
import com.codescv.delta.library.RomEntry
import com.codescv.delta.saves.SaveFileManager
import com.codescv.delta.settings.PreferencesStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.coroutineContext

/**
 * Coordinates Google Drive OAuth sign-in, token persistence, single-flight coalesced syncing,
 * and debounced auto-sync triggers.
 */
class GoogleDriveSyncManager(
    private val secretStore: SyncSecretStore,
    private val preferences: PreferencesStore,
    private val romsProvider: () -> List<RomEntry>,
    private val saves: SaveFileManager,
    private val filesDir: File,
    private val scope: CoroutineScope,
    private val deviceName: String = "Android",
    private val defaultClientId: String = "",
    private val registeredRedirectScheme: String = BuildConfig.GDRIVE_REDIRECT_SCHEME,
    private val onLocalFilesUpdated: () -> Unit = {},
    private val clock: SyncClock = SyncClock.SYSTEM,
    private val redirectCoordinator: OAuthRedirectCoordinator = OAuthRedirectCoordinator.Default,
    private val tokenEndpoint: String = DEFAULT_OAUTH_TOKEN_ENDPOINT,
    private val authEndpoint: String = DEFAULT_OAUTH_AUTH_ENDPOINT,
    private val revokeEndpoint: String = DEFAULT_OAUTH_REVOKE_ENDPOINT,
    private val apiBase: String = DEFAULT_DRIVE_API_BASE,
    private val uploadBase: String = DEFAULT_DRIVE_UPLOAD_BASE,
    private val driveApiFactory: (DriveTokenProvider) -> DriveApi = { provider ->
        HttpGoogleDriveClient(
            tokenProvider = provider,
            apiBase = apiBase,
            uploadBase = uploadBase,
        )
    },
    private val webDavClientFactory: (baseUrl: String, username: String, password: String) -> WebDavDriveClient = { url, user, pass ->
        WebDavDriveClient(
            baseUrl = url,
            username = user,
            password = pass,
            clock = clock,
        )
    },
) {
    companion object {
        const val AUTO_SYNC_DEBOUNCE_MS = 30_000L
        const val BROWSER_RETURN_CANCEL_GRACE_MS = 1_200L
        internal const val LEGACY_DESKTOP_CLIENT_ID =
            "304560912778-dr91a3ultmqer7155tmc0oevi84k7bd9.apps.googleusercontent.com"
    }

    private val driveBaselineFile: File get() = File(filesDir, SYNC_STATE_FILE_NAME)
    private val webDavBaselineFile: File get() = File(filesDir, WEBDAV_SYNC_STATE_FILE_NAME)

    private fun activeProvider(): SyncProvider = SyncProvider.fromRaw(preferences.value.syncProvider)

    private val _uiState = MutableStateFlow(initialUiState())
    val uiState: StateFlow<SyncUiState> = _uiState.asStateFlow()

    private val flightMutex = Mutex()
    private val engineMutex = Mutex()
    private var activeSync: Deferred<SyncResult>? = null
    private val activeResolutions = HashSet<Deferred<Result<Unit>>>()
    @Volatile
    private var cachedTokenProvider: OAuthTokenProvider? = null
    @Volatile
    private var lastAutoSyncAtMs: Long = 0L

    /** Monotonic generation counter incremented on sign-in and sign-out to fence stale callbacks/writes. */
    private val authGeneration = AtomicLong(0L)

    @Volatile
    private var activeAuthFlow: GoogleOAuthFlow? = null

    private fun initialUiState(): SyncUiState {
        var creds = secretStore.load()
        val seededId = defaultClientId.trim()
        val isLegacyDesktopId = !creds.isSignedIn && creds.clientId.trim() == LEGACY_DESKTOP_CLIENT_ID
        val needId = (creds.clientId.isBlank() || isLegacyDesktopId) && seededId.isNotBlank()
        val clearLegacySecret = !creds.isSignedIn && creds.clientSecret.isNotBlank()
        if (needId || clearLegacySecret) {
            val updated = creds.copy(
                clientId = if (needId) seededId else creds.clientId,
                clientSecret = if (clearLegacySecret) "" else creds.clientSecret,
            )
            runCatching { secretStore.save(updated) }
            creds = updated
        }
        val webDav = secretStore.loadWebDav()
        return SyncUiState(
            provider = activeProvider(),
            isSignedIn = creds.isSignedIn,
            accountEmail = creds.accountEmail,
            accountName = creds.accountName,
            clientId = creds.clientId,
            isWebDavConnected = webDav.isConfigured,
            webDavServerUrl = webDav.serverUrl,
            webDavUsername = webDav.username,
            webDavHasPassword = webDav.password.isNotEmpty(),
        )
    }

    /**
     * Switches the active cloud sync provider without discarding the other provider's credentials
     * or baseline file. Cancels any in-flight sync/resolution for the previous provider.
     */
    suspend fun setProvider(provider: SyncProvider) {
        if (activeProvider() == provider && _uiState.value.provider == provider) return
        authGeneration.incrementAndGet()
        if (provider != SyncProvider.GOOGLE_DRIVE) {
            cancelSignIn()
        }
        val (runningSync, runningResolutions) = flightMutex.withLock {
            val s = activeSync
            activeSync = null
            val res = activeResolutions.toList()
            activeResolutions.clear()
            s to res
        }
        runningSync?.cancel()
        runningResolutions.forEach { it.cancel() }
        preferences.update { it.copy(syncProvider = provider.raw) }
        val creds = secretStore.load()
        val webDav = secretStore.loadWebDav()
        _uiState.update {
            it.copy(
                provider = provider,
                isSignedIn = creds.isSignedIn,
                accountEmail = creds.accountEmail,
                accountName = creds.accountName,
                clientId = creds.clientId,
                isWebDavConnected = webDav.isConfigured,
                webDavServerUrl = webDav.serverUrl,
                webDavUsername = webDav.username,
                webDavHasPassword = webDav.password.isNotEmpty(),
                isTestingWebDav = false,
                isSyncing = false,
                progressMessage = null,
                lastResult = null,
                lastSyncedAtMs = 0L,
                lastError = null,
                pendingConflicts = emptyList(),
                resolvingConflictId = null,
                conflictPromptDismissed = false,
            )
        }
    }

    /**
     * Tests the WebDAV endpoint (`PROPFIND Depth: 0`) and, on success, encrypts and persists the
     * credentials in [SyncSecretStore]. Resets the WebDAV baseline if the normalized server URL changed.
     * Google Drive OAuth credentials and baseline are untouched.
     */
    suspend fun testAndConnectWebDav(
        serverUrl: String,
        username: String,
        password: String,
        reuseStoredPasswordIfBlank: Boolean = false,
    ): Result<Unit> {
        val normalizedUrl = WebDavDriveClient.normalizeBaseUrl(serverUrl)
        val trimmedUser = username.trim()
        if (!WebDavDriveClient.isValidBaseUrl(normalizedUrl)) {
            val err = IllegalArgumentException(DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_INVALID_URL))
            _uiState.update { it.copy(isTestingWebDav = false, lastError = err.message) }
            return Result.failure(err)
        }
        val prev = secretStore.loadWebDav()
        val effectivePassword = when {
            password.isNotEmpty() -> password
            reuseStoredPasswordIfBlank &&
                prev.normalizedUrl == normalizedUrl &&
                prev.username.trim() == trimmedUser &&
                prev.password.isNotEmpty() ->
                prev.password
            else -> ""
        }
        _uiState.update { it.copy(isTestingWebDav = true, lastError = null) }
        return try {
            val client = webDavClientFactory(normalizedUrl, trimmedUser, effectivePassword)
            withContext(Dispatchers.IO) {
                client.testConnection()
            }
            if (activeProvider() == SyncProvider.WEBDAV) {
                authGeneration.incrementAndGet()
                val (runningSync, runningResolutions) = flightMutex.withLock {
                    val s = activeSync
                    activeSync = null
                    val res = activeResolutions.toList()
                    activeResolutions.clear()
                    s to res
                }
                runningSync?.cancel()
                runningResolutions.forEach { it.cancel() }
            }
            val accountChanged = prev.normalizedUrl != normalizedUrl || prev.username.trim() != trimmedUser
            withContext(Dispatchers.IO) {
                if (accountChanged) {
                    runCatching { webDavBaselineFile.delete() }
                }
                secretStore.saveWebDav(
                    StoredWebDavCredentials(
                        serverUrl = normalizedUrl,
                        username = trimmedUser,
                        password = effectivePassword,
                        isConnected = true,
                    ),
                )
            }
            _uiState.update {
                it.copy(
                    isWebDavConnected = true,
                    webDavServerUrl = normalizedUrl,
                    webDavUsername = trimmedUser,
                    webDavHasPassword = effectivePassword.isNotEmpty(),
                    isTestingWebDav = false,
                    lastError = null,
                    pendingConflicts = if (it.provider == SyncProvider.WEBDAV) emptyList() else it.pendingConflicts,
                    resolvingConflictId = if (it.provider == SyncProvider.WEBDAV) null else it.resolvingConflictId,
                    conflictPromptDismissed = if (it.provider == SyncProvider.WEBDAV) false else it.conflictPromptDismissed,
                )
            }
            Result.success(Unit)
        } catch (ce: CancellationException) {
            _uiState.update { it.copy(isTestingWebDav = false) }
            throw ce
        } catch (e: Exception) {
            val msg = redactSecrets(
                e.message ?: DeltaI18n.tr(StrKey.SYNC_WEBDAV_CONNECT_FAILED),
                extraSecrets = listOfNotNull(effectivePassword.takeIf { it.isNotEmpty() }),
            )
            _uiState.update { it.copy(isTestingWebDav = false, lastError = msg) }
            Result.failure(e)
        }
    }

    /**
     * Disconnects WebDAV, wipes the stored WebDAV password, and deletes the WebDAV sync baseline.
     * Google Drive credentials and baseline are never modified.
     */
    suspend fun disconnectWebDav() {
        val isWebDavActive = activeProvider() == SyncProvider.WEBDAV
        if (isWebDavActive) {
            authGeneration.incrementAndGet()
            val (runningSync, runningResolutions) = flightMutex.withLock {
                val s = activeSync
                activeSync = null
                val res = activeResolutions.toList()
                activeResolutions.clear()
                s to res
            }
            runningSync?.cancel()
            runningResolutions.forEach { it.cancel() }
        }
        withContext(Dispatchers.IO) {
            runCatching { secretStore.clearWebDav(preserveEndpoint = true) }
            runCatching { webDavBaselineFile.delete() }
        }
        val cleared = secretStore.loadWebDav()
        _uiState.update { state ->
            state.copy(
                isWebDavConnected = false,
                webDavServerUrl = cleared.serverUrl,
                webDavUsername = cleared.username,
                webDavHasPassword = false,
                isTestingWebDav = false,
                isSyncing = if (isWebDavActive) false else state.isSyncing,
                progressMessage = if (isWebDavActive) null else state.progressMessage,
                lastResult = if (isWebDavActive) null else state.lastResult,
                lastSyncedAtMs = if (isWebDavActive) 0L else state.lastSyncedAtMs,
                lastError = if (isWebDavActive) null else state.lastError,
                pendingConflicts = if (isWebDavActive) emptyList() else state.pendingConflicts,
                resolvingConflictId = if (isWebDavActive) null else state.resolvingConflictId,
                conflictPromptDismissed = if (isWebDavActive) false else state.conflictPromptDismissed,
            )
        }
    }

    fun saveOAuthConfig(clientId: String) {
        val trimmedId = clientId.trim()
        runCatching {
            val current = secretStore.load()
            if (current.isSignedIn) return
            if (current.clientId == trimmedId && current.clientSecret.isEmpty()) return
            secretStore.save(
                current.copy(
                    clientId = trimmedId,
                    clientSecret = "",
                ),
            )
            cachedTokenProvider = null
            _uiState.update { it.copy(clientId = trimmedId) }
        }.onFailure { err ->
            _uiState.update {
                it.copy(
                    lastError = DeltaI18n.tr(
                        StrKey.SYNC_ERR_SAVE_OAUTH_CONFIG,
                        redactSecrets(err.message ?: DeltaI18n.tr(StrKey.SYNC_ERR_KEYSTORE)),
                    ),
                )
            }
        }
    }

    suspend fun signIn(
        timeoutMs: Long = 5 * 60_000L,
        openBrowser: (String) -> Unit,
    ): SyncAccountInfo {
        val creds = secretStore.load()
        val clientId = creds.clientId.trim()
        if (clientId.isEmpty()) {
            val msg = DeltaI18n.tr(StrKey.SYNC_ENTER_CLIENT_ID_FIRST)
            _uiState.update { it.copy(lastError = msg) }
            throw IllegalStateException(msg)
        }
        val derivedScheme = runCatching { GoogleOAuthFlow.deriveRedirectScheme(clientId) }.getOrElse { err ->
            val msg = redactSecrets(err.message ?: DeltaI18n.tr(StrKey.SYNC_ERR_INVALID_CLIENT_ID))
            _uiState.update { it.copy(lastError = msg) }
            throw err
        }
        val expectedScheme = registeredRedirectScheme.trim().lowercase(Locale.US)
        if (expectedScheme.isNotEmpty() && derivedScheme != expectedScheme) {
            val msg = DeltaI18n.tr(StrKey.SYNC_ERR_SCHEME_MISMATCH, expectedScheme)
            _uiState.update { it.copy(lastError = msg) }
            throw IllegalStateException(msg)
        }

        _uiState.update { it.copy(isSigningIn = true, lastError = null) }
        val flow = GoogleOAuthFlow(
            clientId = clientId,
            openBrowser = openBrowser,
            redirectCoordinator = redirectCoordinator,
            tokenEndpoint = tokenEndpoint,
            authEndpoint = authEndpoint,
            clock = clock,
        )
        activeAuthFlow?.cancel(DeltaI18n.tr(StrKey.OAUTH_ERR_SUPERSEDED))
        activeAuthFlow = flow
        val cancelHandle = coroutineContext.job.invokeOnCompletion { cause ->
            if (cause is CancellationException) {
                flow.cancel()
            }
        }
        return try {
            val tokens = flow.authenticate(timeoutMs = timeoutMs)
            val userInfo = withContext(Dispatchers.IO) {
                fetchDriveUserInfo(tokens.accessToken, apiBase = apiBase)
            }
            val fallbackRefresh = if (creds.clientId.trim() == clientId) creds.refreshToken else ""
            val updated = StoredOAuthCredentials(
                clientId = clientId,
                clientSecret = "",
                accessToken = tokens.accessToken,
                refreshToken = tokens.refreshToken.ifBlank { fallbackRefresh },
                expiresAtMs = tokens.expiresAtMs,
                accountEmail = userInfo.email,
                accountName = userInfo.displayName,
            )
            authGeneration.incrementAndGet()
            secretStore.save(updated)
            cachedTokenProvider = null
            _uiState.update {
                it.copy(
                    isSignedIn = true,
                    accountEmail = updated.accountEmail,
                    accountName = updated.accountName,
                    clientId = updated.clientId,
                    isSigningIn = false,
                    lastError = null,
                    pendingConflicts = emptyList(),
                    resolvingConflictId = null,
                    conflictPromptDismissed = false,
                )
            }
            userInfo
        } catch (e: CancellationIOException) {
            if (activeAuthFlow === flow) {
                _uiState.update { it.copy(isSigningIn = false) }
            }
            throw e
        } catch (e: CancellationException) {
            if (activeAuthFlow === flow) {
                _uiState.update { it.copy(isSigningIn = false) }
            }
            throw e
        } catch (e: Exception) {
            val msg = redactSecrets(e.message ?: DeltaI18n.tr(StrKey.SYNC_SIGN_IN_FAILED))
            if (activeAuthFlow === flow) {
                _uiState.update { it.copy(isSigningIn = false, lastError = msg) }
            }
            throw e
        } finally {
            cancelHandle.dispose()
            if (activeAuthFlow === flow) activeAuthFlow = null
            runCatching { flow.close() }
        }
    }

    fun cancelSignIn() {
        activeAuthFlow?.cancel()
        activeAuthFlow = null
        redirectCoordinator.cancelActive()
        _uiState.update { it.copy(isSigningIn = false) }
    }

    /** Called from [MainActivity.onPause] so returning without a redirect can cancel a dangling sign-in. */
    fun onAppPaused() {
        redirectCoordinator.markLeftForBrowser()
    }

    /**
     * Called from [MainActivity.onResume]. If the user left Delta for the OAuth browser and
     * returned without [OAuthRedirectActivity] delivering a callback within [gracePeriodMs],
     * cancels the pending sign-in cleanly so the UI does not remain stuck waiting.
     */
    fun onAppResumed(gracePeriodMs: Long = BROWSER_RETURN_CANCEL_GRACE_MS) {
        val pendingSessionId = redirectCoordinator.consumeReturnedFromBrowserSessionId() ?: return
        scope.launch(Dispatchers.IO) {
            if (gracePeriodMs > 0L) delay(gracePeriodMs)
            redirectCoordinator.cancelSessionIfActive(
                sessionId = pendingSessionId,
                reason = DeltaI18n.tr(StrKey.OAUTH_ERR_CANCELLED),
            )
        }
    }

    suspend fun signOut() {
        authGeneration.incrementAndGet()
        cancelSignIn()
        val (runningSync, runningResolutions) = flightMutex.withLock {
            val s = activeSync
            activeSync = null
            val res = activeResolutions.toList()
            activeResolutions.clear()
            s to res
        }
        runningSync?.cancel()
        runningResolutions.forEach { it.cancel() }
        cachedTokenProvider = null
        val creds = secretStore.load()
        val seededId = defaultClientId.trim()
        val nextClientId = if (creds.clientId.trim() == LEGACY_DESKTOP_CLIENT_ID && seededId.isNotBlank()) {
            seededId
        } else {
            creds.clientId
        }
        withContext(Dispatchers.IO) {
            val tokenToRevoke = creds.refreshToken.ifBlank { creds.accessToken }
            if (tokenToRevoke.isNotBlank()) {
                revokeOAuthTokenBestEffort(tokenToRevoke, revokeEndpoint = revokeEndpoint)
            }
            runCatching {
                secretStore.save(StoredOAuthCredentials(clientId = nextClientId, clientSecret = ""))
            }
            runCatching { driveBaselineFile.delete() }
        }
        _uiState.update {
            it.copy(
                isSignedIn = false,
                accountEmail = "",
                accountName = "",
                clientId = nextClientId,
                isSyncing = false,
                progressMessage = null,
                lastResult = null,
                lastSyncedAtMs = 0L,
                lastError = null,
                pendingConflicts = emptyList(),
                resolvingConflictId = null,
                conflictPromptDismissed = false,
            )
        }
    }

    /** Hides the conflict chooser modal until the next sync or manual reopen from Settings. */
    fun dismissConflictPrompt() {
        _uiState.update { it.copy(conflictPromptDismissed = true) }
    }

    /** Reopens the conflict chooser modal when pending conflicts exist. */
    fun showConflictPrompt() {
        _uiState.update {
            if (it.pendingConflicts.isNotEmpty()) it.copy(conflictPromptDismissed = false) else it
        }
    }

    /**
     * Resolves a single pending [SyncConflict] under [flightMutex] + [engineMutex] + [authGeneration]
     * fencing so it cannot race with [syncNow] or [signOut].
     */
    suspend fun resolveConflict(conflict: SyncConflict, choice: ConflictChoice): Result<Unit> {
        lateinit var deferred: Deferred<Result<Unit>>
        flightMutex.withLock {
            deferred = scope.async(Dispatchers.IO) {
                try {
                    engineMutex.withLock {
                        executeResolveConflict(conflict, choice)
                    }
                } finally {
                    withContext(NonCancellable) {
                        flightMutex.withLock {
                            activeResolutions.remove(deferred)
                        }
                    }
                }
            }
            activeResolutions.add(deferred)
        }
        return deferred.await()
    }

    private suspend fun executeResolveConflict(
        conflict: SyncConflict,
        choice: ConflictChoice,
    ): Result<Unit> {
        val gen = authGeneration.get()
        val provider = activeProvider()
        var extraSecrets: List<String> = emptyList()
        val driveApi: DriveApi
        val activeBaselineFile: File
        val scopeKey: String?

        when (provider) {
            SyncProvider.GOOGLE_DRIVE -> {
                val creds = secretStore.load()
                if (!creds.isSignedIn) {
                    val err = IllegalStateException(DeltaI18n.tr(StrKey.SYNC_ERR_NOT_SIGNED_IN))
                    if (authGeneration.get() == gen) {
                        _uiState.update { it.copy(isSignedIn = false, resolvingConflictId = null, lastError = err.message) }
                    }
                    return Result.failure(err)
                }
                val tokenProvider = getOrCreateTokenProvider(creds, gen)
                driveApi = driveApiFactory(tokenProvider)
                activeBaselineFile = driveBaselineFile
                scopeKey = null
            }
            SyncProvider.WEBDAV -> {
                val webDav = secretStore.loadWebDav()
                if (!webDav.isConfigured) {
                    val err = IllegalStateException(DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_NOT_CONNECTED))
                    if (authGeneration.get() == gen) {
                        _uiState.update { it.copy(isWebDavConnected = false, resolvingConflictId = null, lastError = err.message) }
                    }
                    return Result.failure(err)
                }
                if (webDav.password.isNotEmpty()) {
                    extraSecrets = listOf(webDav.password)
                }
                driveApi = webDavClientFactory(webDav.normalizedUrl, webDav.username, webDav.password)
                activeBaselineFile = webDavBaselineFile
                scopeKey = "${webDav.normalizedUrl}|${webDav.username.trim()}"
            }
        }

        _uiState.update { it.copy(resolvingConflictId = conflict.id, lastError = null) }

        val prefs = preferences.value
        val options = SyncOptions(
            syncBatterySaves = prefs.syncBatterySaves,
            syncSaveStates = prefs.syncSaveStates,
            conflictPolicy = ConflictPolicy.fromRaw(prefs.syncConflictPolicy),
            deviceName = deviceName,
        )

        return try {
            val engine = GoogleDriveSyncEngine(
                driveApi = driveApi,
                saveFileManager = saves,
                baselineFile = activeBaselineFile,
                isGameRunning = { rom -> saves.isRunning(rom) },
                clock = clock,
                shouldPersistBaseline = { authGeneration.get() == gen },
                provider = provider,
                expectedBaselineScope = scopeKey,
            )
            val roms = romsProvider()
            withContext(Dispatchers.IO) {
                engine.resolveConflict(
                    conflict = conflict,
                    choice = choice,
                    roms = roms,
                    options = options,
                )
            }
            if (authGeneration.get() != gen) {
                return Result.failure(IllegalStateException(DeltaI18n.tr(StrKey.SYNC_ERR_SIGNED_OUT_DURING_RESOLVE)))
            }
            if (choice == ConflictChoice.USE_CLOUD) {
                runCatching { onLocalFilesUpdated() }
            }
            val resolvedRom = roms.firstOrNull { it.id == conflict.romId }
                ?: roms.firstOrNull { GameKey.compute(it) == conflict.gameKey }
            _uiState.update { state ->
                val remaining = state.pendingConflicts.filter { item ->
                    if (item.id == conflict.id) return@filter false
                    // If USE_CLOUD on a battery save invalidated stale local auto-states, prune them too.
                    if (conflict.kind == SyncConflictKind.BATTERY_SAVE &&
                        choice == ConflictChoice.USE_CLOUD &&
                        item.gameKey == conflict.gameKey &&
                        item.kind == SyncConflictKind.SAVE_STATE &&
                        item.stateId != null &&
                        resolvedRom != null &&
                        !saves.stateFile(resolvedRom, item.stateId).isFile
                    ) {
                        return@filter false
                    }
                    true
                }
                state.copy(
                    pendingConflicts = remaining,
                    resolvingConflictId = null,
                    conflictPromptDismissed = if (remaining.isEmpty()) false else state.conflictPromptDismissed,
                    lastSyncedAtMs = clock.nowMs(),
                    lastError = null,
                )
            }
            Result.success(Unit)
        } catch (ce: CancellationException) {
            if (authGeneration.get() == gen) {
                _uiState.update { it.copy(resolvingConflictId = null) }
            }
            throw ce
        } catch (stale: StaleConflictException) {
            val fallbackStale = DeltaI18n.tr(
                if (provider == SyncProvider.WEBDAV) StrKey.SYNC_ERR_STALE_CONFLICT_WEBDAV
                else StrKey.SYNC_ERR_STALE_CONFLICT,
            )
            val msg = redactSecrets(stale.message ?: fallbackStale, extraSecrets)
            if (authGeneration.get() == gen) {
                _uiState.update { it.copy(resolvingConflictId = null, lastError = msg) }
                // Refresh pending conflicts asynchronously once engineMutex is released.
                scope.launch(Dispatchers.IO) {
                    if (authGeneration.get() == gen) {
                        runCatching { syncNow() }
                    }
                }
            }
            Result.failure(stale)
        } catch (e: Exception) {
            val msg = redactSecrets(e.message ?: e.javaClass.simpleName, extraSecrets)
            DeltaDiagLog.log("SYNC", "error provider=${provider.name}: $msg")
            if (authGeneration.get() == gen) {
                _uiState.update { it.copy(resolvingConflictId = null, lastError = msg) }
            }
            Result.failure(e)
        }
    }

    /**
     * Triggers a non-blocking background auto-sync if `syncAutoEnabled` and the active provider is connected.
     * When [debounce] is true (e.g. app foreground resume), skips if synced within [AUTO_SYNC_DEBOUNCE_MS].
     */
    fun triggerAutoSync(reason: String, debounce: Boolean = false) {
        val prefs = preferences.value
        if (!prefs.syncAutoEnabled) return
        val ready = when (activeProvider()) {
            SyncProvider.GOOGLE_DRIVE -> secretStore.load().isSignedIn
            SyncProvider.WEBDAV -> secretStore.loadWebDav().isConfigured
        }
        if (!ready) return
        val now = clock.nowMs()
        if (debounce && now - lastAutoSyncAtMs < AUTO_SYNC_DEBOUNCE_MS) return
        lastAutoSyncAtMs = now
        scope.launch(Dispatchers.IO) {
            runCatching { syncNow() }
        }
    }

    /**
     * Runs a full sync. Overlapping calls coalesce onto the single in-flight sync.
     */
    suspend fun syncNow(): SyncResult {
        val deferred = flightMutex.withLock {
            val existing = activeSync
            if (existing != null && existing.isActive) {
                existing
            } else {
                lateinit var created: Deferred<SyncResult>
                created = scope.async(Dispatchers.IO) {
                    try {
                        engineMutex.withLock {
                            executeSync()
                        }
                    } finally {
                        withContext(NonCancellable) {
                            flightMutex.withLock {
                                if (activeSync === created) {
                                    activeSync = null
                                }
                            }
                        }
                    }
                }
                activeSync = created
                created
            }
        }
        return deferred.await()
    }

    private suspend fun executeSync(): SyncResult {
        val gen = authGeneration.get()
        val provider = activeProvider()
        var extraSecrets: List<String> = emptyList()
        val driveApi: DriveApi
        val activeBaselineFile: File
        val scopeKey: String?

        when (provider) {
            SyncProvider.GOOGLE_DRIVE -> {
                val creds = secretStore.load()
                if (!creds.isSignedIn) {
                    val err = DeltaI18n.tr(StrKey.SYNC_ERR_NOT_SIGNED_IN)
                    _uiState.update { it.copy(isSignedIn = false, isSyncing = false, lastError = err) }
                    return SyncResult(errors = listOf(err), syncedAtMs = clock.nowMs())
                }
                val tokenProvider = getOrCreateTokenProvider(creds, gen)
                driveApi = driveApiFactory(tokenProvider)
                activeBaselineFile = driveBaselineFile
                scopeKey = null
            }
            SyncProvider.WEBDAV -> {
                val webDav = secretStore.loadWebDav()
                if (!webDav.isConfigured) {
                    val err = DeltaI18n.tr(StrKey.SYNC_ERR_WEBDAV_NOT_CONNECTED)
                    _uiState.update { it.copy(isWebDavConnected = false, isSyncing = false, lastError = err) }
                    return SyncResult(errors = listOf(err), syncedAtMs = clock.nowMs())
                }
                if (webDav.password.isNotEmpty()) {
                    extraSecrets = listOf(webDav.password)
                }
                driveApi = webDavClientFactory(webDav.normalizedUrl, webDav.username, webDav.password)
                activeBaselineFile = webDavBaselineFile
                scopeKey = "${webDav.normalizedUrl}|${webDav.username.trim()}"
            }
        }

        DeltaDiagLog.log("SYNC", "start provider=${provider.name}")
        _uiState.update {
            it.copy(
                isSyncing = true,
                progressMessage = DeltaI18n.tr(StrKey.SYNC_PROGRESS_STARTING),
                lastError = null,
            )
        }

        val prefs = preferences.value
        val options = SyncOptions(
            syncBatterySaves = prefs.syncBatterySaves,
            syncSaveStates = prefs.syncSaveStates,
            conflictPolicy = ConflictPolicy.fromRaw(prefs.syncConflictPolicy),
            deviceName = deviceName,
        )

        return try {
            val engine = GoogleDriveSyncEngine(
                driveApi = driveApi,
                saveFileManager = saves,
                baselineFile = activeBaselineFile,
                isGameRunning = { rom -> saves.isRunning(rom) },
                clock = clock,
                shouldPersistBaseline = { authGeneration.get() == gen },
                provider = provider,
                expectedBaselineScope = scopeKey,
            )
            val result = withContext(Dispatchers.IO) {
                engine.syncAll(
                    roms = romsProvider(),
                    options = options,
                    onProgress = { msg ->
                        if (authGeneration.get() == gen) {
                            _uiState.update { it.copy(progressMessage = msg) }
                        }
                    },
                )
            }
            if (authGeneration.get() != gen) {
                return SyncResult(syncedAtMs = clock.nowMs())
            }
            if (result.downloaded > 0) {
                runCatching { onLocalFilesUpdated() }
            }
            lastAutoSyncAtMs = clock.nowMs()
            DeltaDiagLog.log(
                "SYNC",
                "done provider=${provider.name} up=${result.uploaded} down=${result.downloaded} " +
                    "conflicts=${result.pendingConflicts.size} errors=${result.errors.size}",
            )
            _uiState.update {
                it.copy(
                    isSyncing = false,
                    progressMessage = null,
                    lastResult = result,
                    lastSyncedAtMs = result.syncedAtMs,
                    lastError = result.errors.firstOrNull(),
                    pendingConflicts = result.pendingConflicts,
                    conflictPromptDismissed = false,
                )
            }
            result
        } catch (ce: CancellationException) {
            if (authGeneration.get() == gen) {
                _uiState.update { it.copy(isSyncing = false, progressMessage = null) }
            }
            throw ce
        } catch (authErr: GDriveAuthException) {
            val msg = redactSecrets(authErr.message ?: DeltaI18n.tr(StrKey.SYNC_ERR_AUTH_REQUIRED), extraSecrets)
            DeltaDiagLog.log("SYNC", "auth error provider=${provider.name}: $msg")
            if (authGeneration.get() == gen) {
                _uiState.update {
                    it.copy(
                        isSyncing = false,
                        progressMessage = null,
                        lastError = msg,
                    )
                }
            }
            SyncResult(errors = listOf(msg), syncedAtMs = clock.nowMs())
        } catch (e: Exception) {
            val msg = redactSecrets(e.message ?: e.javaClass.simpleName, extraSecrets)
            DeltaDiagLog.log("SYNC", "error provider=${provider.name}: $msg")
            if (authGeneration.get() == gen) {
                _uiState.update {
                    it.copy(
                        isSyncing = false,
                        progressMessage = null,
                        lastError = msg,
                    )
                }
            }
            SyncResult(errors = listOf(msg), syncedAtMs = clock.nowMs())
        }
    }

    private fun getOrCreateTokenProvider(creds: StoredOAuthCredentials, generation: Long): OAuthTokenProvider {
        cachedTokenProvider?.let { return it }
        val provider = OAuthTokenProvider(
            clientId = creds.clientId,
            clientSecret = creds.clientSecret,
            initialAccessToken = creds.accessToken,
            initialRefreshToken = creds.refreshToken,
            initialExpiresAtMs = creds.expiresAtMs,
            tokenEndpoint = tokenEndpoint,
            clock = clock,
            onTokensRefreshed = { newAccess, rotatedRefresh, newExpiresAt ->
                if (authGeneration.get() != generation) return@OAuthTokenProvider
                val latest = secretStore.load()
                if (!latest.isSignedIn) return@OAuthTokenProvider
                secretStore.save(
                    latest.copy(
                        accessToken = newAccess,
                        refreshToken = rotatedRefresh ?: latest.refreshToken,
                        expiresAtMs = newExpiresAt,
                    ),
                )
            },
        )
        cachedTokenProvider = provider
        return provider
    }
}
