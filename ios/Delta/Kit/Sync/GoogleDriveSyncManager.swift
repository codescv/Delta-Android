// Copyright 2026 Google LLC

import Combine
import Foundation
import UIKit

/// Triggers for background Cloud Save Auto-Sync.
public enum AutoSyncReason: Sendable, Equatable {
  case foregroundResume
  case gameSessionEnded
}

/// `@MainActor` coordinator managing Google Drive and WebDAV cloud sync sessions, Keychain
/// credentials, isolated per-provider sync baselines, manual "Sync Now", conflict resolution, and
/// debounced background Auto-Sync hooks.
@MainActor
public final class GoogleDriveSyncManager: ObservableObject {
  public static let foregroundDebounceSeconds: TimeInterval = 30
  public static let defaultClientId =
    "304560912778-o500d9hlrlisp7ve95pk7m5uujkg919k.apps.googleusercontent.com"

  @Published public private(set) var activeProvider: SyncProvider = .googleDrive

  @Published public var clientId: String {
    didSet {
      let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
      secretStore.set(trimmed.isEmpty ? nil : trimmed, forKey: SyncSecretKey.clientId)
    }
  }

  // Google Drive state
  @Published public private(set) var isSignedIn: Bool = false
  @Published public private(set) var accountEmail: String?
  @Published public private(set) var accountName: String?
  @Published public private(set) var isSigningIn: Bool = false

  // WebDAV state (password persisted strictly in Keychain-backed `secretStore`; never pre-filled
  // into `@Published` UI state so editing URL/username can never leak a saved password to another
  // host or account).
  @Published public var webdavServerURL: String = ""
  @Published public var webdavUsername: String = ""
  @Published public var webdavPassword: String = ""
  @Published public private(set) var hasWebDavPassword: Bool = false
  @Published public private(set) var isWebDavConnected: Bool = false
  @Published public private(set) var isTestingWebDav: Bool = false
  @Published public private(set) var webdavStatusMessage: String?

  // Active-provider sync state
  @Published public private(set) var isSyncing: Bool = false
  @Published public private(set) var lastResult: SyncResult?
  @Published public private(set) var lastSyncedAt: Date?
  @Published public private(set) var lastError: String?
  @Published public private(set) var pendingConflicts: [SyncConflict] = []
  @Published public private(set) var resolvingConflictID: String?
  @Published public var isConflictPromptDismissed: Bool = false
  @Published public private(set) var conflictResolutionError: String?

  public let secretStore: SyncSecretStore
  public let tokenManager: GoogleDriveTokenManager
  public let driveClient: GoogleDriveClient
  public let engine: GoogleDriveSyncEngine
  public private(set) var webdavClient: WebDavClient?
  public private(set) var webdavEngine: GoogleDriveSyncEngine?
  public let stateFileURL: URL
  public let webdavStateFileURL: URL

  private weak var library: LibraryStore?
  private weak var preferences: PreferencesStore?
  private let authorizer: OAuthBrowserAuthorizer
  private let webdavTransport: DriveHTTPTransport
  private let now: @Sendable () -> Date
  private var lastAutoSyncAt: Date?
  private var activeSyncTask: Task<SyncResult?, Never>?
  private var activeResolutionTask: Task<Void, Never>?
  private var sessionGeneration: UInt64 = 0

  public init(
    applicationSupport: URL,
    library: LibraryStore? = nil,
    preferences: PreferencesStore? = nil,
    secretStore: SyncSecretStore = KeychainSyncSecretStore(),
    transport: DriveHTTPTransport? = nil,
    webdavTransport: DriveHTTPTransport? = nil,
    authorizer: OAuthBrowserAuthorizer? = nil,
    defaultClientId: String = GoogleDriveSyncManager.defaultClientId,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.library = library
    self.preferences = preferences
    self.secretStore = secretStore
    self.authorizer = authorizer ?? ASWebAuthBrowserAuthorizer()
    self.now = now

    let effectiveDriveTransport = transport ?? URLSessionDriveTransport()
    let effectiveWebDavTransport =
      webdavTransport
      ?? transport
      ?? URLSessionDriveTransport(session: WebDavClient.makeEphemeralURLSession())
    self.webdavTransport = effectiveWebDavTransport

    let tokenMgr = GoogleDriveTokenManager(
      secretStore: secretStore, transport: effectiveDriveTransport, now: now)
    let client = GoogleDriveClient(tokenProvider: tokenMgr, transport: effectiveDriveTransport)
    let driveStateURL = applicationSupport.appendingPathComponent("Delta/gdrive_sync_state.json")
    let davStateURL = applicationSupport.appendingPathComponent("Delta/sync_state_webdav.json")
    self.stateFileURL = driveStateURL
    self.webdavStateFileURL = davStateURL
    let syncEngine = GoogleDriveSyncEngine(client: client, stateFileURL: driveStateURL, now: now)

    self.tokenManager = tokenMgr
    self.driveClient = client
    self.engine = syncEngine

    let creds = secretStore.loadCredentials()
    let trimmedDefault = defaultClientId.trimmingCharacters(in: .whitespacesAndNewlines)
    if creds.clientId.isEmpty && !trimmedDefault.isEmpty {
      self.clientId = trimmedDefault
      secretStore.set(trimmedDefault, forKey: SyncSecretKey.clientId)
    } else {
      self.clientId = creds.clientId
    }
    self.isSignedIn = creds.isSignedIn
    self.accountEmail = creds.accountEmail
    self.accountName = creds.accountName

    let davCreds = secretStore.loadWebDavCredentials()
    self.webdavServerURL = davCreds.serverURL
    self.webdavUsername = davCreds.username
    self.webdavPassword = ""
    self.hasWebDavPassword = !davCreds.password.isEmpty
    self.isWebDavConnected = davCreds.isConfigured
    if davCreds.isConfigured {
      let davClient = WebDavClient(
        baseURL: davCreds.serverURL,
        username: davCreds.username,
        password: davCreds.password,
        transport: effectiveWebDavTransport,
        now: now)
      self.webdavClient = davClient
      self.webdavEngine = GoogleDriveSyncEngine(
        client: davClient, stateFileURL: davStateURL, now: now)
    }

    let initialProvider = preferences?.preferences.syncProvider ?? .googleDrive
    self.activeProvider = initialProvider
    self.lastSyncedAt = Self.loadLastSyncedDate(
      from: initialProvider == .webdav ? davStateURL : driveStateURL)
  }

  public var isActiveProviderConnected: Bool {
    switch activeProvider {
    case .googleDrive: return isSignedIn
    case .webdav: return isWebDavConnected
    }
  }

  public var activeProviderDisplayName: String {
    activeProvider.displayName
  }

  public var redirectURI: String {
    GoogleDriveOAuthPKCE.redirectURI(clientId: clientId)
  }

  public var canSignIn: Bool {
    !clientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSigningIn
  }

  public var canConnectWebDav: Bool {
    !webdavServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isTestingWebDav
  }

  public var webdavConnectedDisplayURL: String {
    WebDavClient.displayLabel(for: webdavServerURL)
  }

  public var accountDisplayLabel: String {
    if let email = accountEmail, !email.isEmpty {
      if let name = accountName, !name.isEmpty, name != email {
        return "\(name) (\(email))"
      }
      return email
    }
    if let name = accountName, !name.isEmpty {
      return name
    }
    return L10n.tr(.syncConnected)
  }

  /// Switches the active cloud sync provider without erasing either provider's saved credentials or
  /// isolated sync baseline file.
  public func selectProvider(_ provider: SyncProvider) {
    guard provider != activeProvider else { return }
    sessionGeneration &+= 1
    activeSyncTask?.cancel()
    activeSyncTask = nil
    activeResolutionTask?.cancel()
    activeResolutionTask = nil
    isSyncing = false
    resolvingConflictID = nil
    pendingConflicts = []
    isConflictPromptDismissed = false
    conflictResolutionError = nil
    lastResult = nil
    lastError = nil
    webdavStatusMessage = nil

    let driveEngine = engine
    let davEngine = webdavEngine
    Task {
      await driveEngine.cancelActiveSync()
      if let davEngine {
        await davEngine.cancelActiveSync()
      }
    }

    activeProvider = provider
    if preferences?.preferences.syncProvider != provider {
      preferences?.preferences.syncProvider = provider
    }
    lastSyncedAt = Self.loadLastSyncedDate(
      from: provider == .webdav ? webdavStateFileURL : stateFileURL)
  }

  // MARK: - Google Drive Auth

  /// Launches the Google OAuth 2.0 PKCE browser sign-in flow (`drive.file` scope) and fetches
  /// account profile metadata via `drive/v3/about`.
  public func signIn() async {
    let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedId.isEmpty else {
      lastError = GoogleDriveSyncError.missingClientId.localizedDescription
      return
    }
    guard !isSigningIn else { return }

    isSigningIn = true
    lastError = nil
    defer { isSigningIn = false }

    do {
      let pkce = GoogleDriveOAuthPKCE()
      let authURL = try pkce.authorizationURL(clientId: trimmedId)
      let scheme = GoogleDriveOAuthPKCE.callbackScheme(clientId: trimmedId)
      let callbackURL = try await authorizer.authorize(url: authURL, callbackScheme: scheme)
      let code = try pkce.extractCode(fromRedirectURL: callbackURL)

      var creds = try await tokenManager.exchangeCode(code, pkce: pkce, clientId: trimmedId)
      if let user = try? await driveClient.fetchAbout() {
        creds.accountEmail = user.emailAddress
        creds.accountName = user.displayName
        secretStore.saveCredentials(creds)
      }

      isSignedIn = creds.isSignedIn
      accountEmail = creds.accountEmail
      accountName = creds.accountName
    } catch let err as GoogleDriveSyncError where err == .cancelled {
      // User dismissed sign-in sheet; do not show a scary error banner.
      lastError = nil
    } catch {
      lastError = error.localizedDescription
    }
  }

  /// Signs out of Google Drive by cancelling active sync/refresh/resolution tasks, clearing stored
  /// OAuth tokens and account metadata (preserving `clientId` and any WebDAV configuration), and
  /// deleting the Google Drive baseline file.
  public func signOut() {
    if activeProvider == .googleDrive {
      sessionGeneration &+= 1
      activeSyncTask?.cancel()
      activeSyncTask = nil
      activeResolutionTask?.cancel()
      activeResolutionTask = nil
      isSyncing = false
      resolvingConflictID = nil
      pendingConflicts = []
      isConflictPromptDismissed = false
      conflictResolutionError = nil
      lastResult = nil
      lastSyncedAt = nil
      lastError = nil
    }
    secretStore.clearSessionTokens()
    try? FileManager.default.removeItem(at: stateFileURL)
    let tokenMgr = tokenManager
    let syncEngine = engine
    Task {
      await tokenMgr.cancelInFlightRefresh()
      await syncEngine.cancelActiveSync()
      await syncEngine.clearBaselineState()
    }
    isSignedIn = false
    accountEmail = nil
    accountName = nil
  }

  // MARK: - WebDAV Auth & Configuration

  /// Tests connectivity (`PROPFIND Depth: 0`) against the user-entered WebDAV server and, on
  /// success, persists credentials to Keychain (`SyncSecretStore`).
  /// - Only reuses a stored Keychain password when both normalized server URL and username are
  ///   unchanged (never sends a saved password to a different host or account).
  /// - Fences and drains any in-flight WebDAV sync before touching the baseline or swapping engines
  ///   so an old flight cannot overwrite `sync_state_webdav.json` or emit stale conflicts.
  /// - Resets the WebDAV baseline whenever `(serverURL, username)` changes.
  @discardableResult
  public func testAndSaveWebDav() async -> Bool {
    guard !isTestingWebDav else { return false }

    let normalizedURL: String
    do {
      normalizedURL = try WebDavClient.validatedBaseURL(webdavServerURL).normalized
    } catch {
      lastError = error.localizedDescription
      webdavStatusMessage = nil
      return false
    }

    let trimmedUser = webdavUsername.trimmingCharacters(in: .whitespacesAndNewlines)
    let storedCreds = secretStore.loadWebDavCredentials()
    let sameStoredAccount =
      WebDavClient.normalizeBaseURL(storedCreds.serverURL) == normalizedURL
      && storedCreds.username.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedUser
    let typedPassword = webdavPassword
    let effectivePassword =
      !typedPassword.isEmpty ? typedPassword : (sameStoredAccount ? storedCreds.password : "")

    isTestingWebDav = true
    lastError = nil
    webdavStatusMessage = nil
    defer { isTestingWebDav = false }

    let candidateClient = WebDavClient(
      baseURL: normalizedURL,
      username: trimmedUser,
      password: effectivePassword,
      transport: webdavTransport,
      now: now)

    do {
      try await candidateClient.testConnection()

      // Fence and drain any in-flight WebDAV sync or conflict resolution BEFORE mutating the
      // baseline file or swapping engines so an old server's flight can never write into the new
      // server's `sync_state_webdav.json` or publish stale conflicts.
      let priorSync: Task<SyncResult?, Never>?
      let priorRes: Task<Void, Never>?
      if activeProvider == .webdav {
        sessionGeneration &+= 1
        priorSync = activeSyncTask
        activeSyncTask?.cancel()
        activeSyncTask = nil
        priorRes = activeResolutionTask
        activeResolutionTask?.cancel()
        activeResolutionTask = nil
        isSyncing = false
        resolvingConflictID = nil
      } else {
        priorSync = nil
        priorRes = nil
      }
      if let existingEngine = webdavEngine {
        await existingEngine.cancelAndDrainActiveSync()
      }
      if let priorSync {
        _ = await priorSync.value
      }
      if let priorRes {
        await priorRes.value
      }

      let newScope = WebDavClient.baselineScope(serverURL: normalizedURL, username: trimmedUser)
      let previousScope =
        secretStore.string(forKey: SyncSecretKey.webdavBaselineScope)
        ?? secretStore.string(forKey: SyncSecretKey.webdavBaselineServerURL)
      let scopeChanged = previousScope != nil && previousScope != newScope
      if scopeChanged {
        try? FileManager.default.removeItem(at: webdavStateFileURL)
        if let existingEngine = webdavEngine {
          await existingEngine.clearBaselineState()
        }
        if activeProvider == .webdav {
          lastSyncedAt = nil
          lastResult = nil
          pendingConflicts = []
          isConflictPromptDismissed = false
          conflictResolutionError = nil
        }
      }

      secretStore.saveWebDavCredentials(
        WebDavCredentials(
          serverURL: normalizedURL,
          username: trimmedUser,
          password: effectivePassword,
          isConnected: true))
      secretStore.set(normalizedURL, forKey: SyncSecretKey.webdavBaselineServerURL)
      secretStore.set(newScope, forKey: SyncSecretKey.webdavBaselineScope)

      webdavServerURL = normalizedURL
      webdavUsername = trimmedUser
      webdavPassword = ""
      hasWebDavPassword = !effectivePassword.isEmpty
      webdavClient = candidateClient
      webdavEngine = GoogleDriveSyncEngine(
        client: candidateClient, stateFileURL: webdavStateFileURL, now: now)
      isWebDavConnected = true
      lastError = nil
      webdavStatusMessage = L10n.tr(.syncWebDavConnectedStatus)
      if activeProvider == .webdav {
        lastSyncedAt = Self.loadLastSyncedDate(from: webdavStateFileURL)
      }
      return true
    } catch is CancellationError {
      return false
    } catch {
      lastError = WebDavClient.redactSecrets(
        in: error.localizedDescription, password: effectivePassword)
      webdavStatusMessage = nil
      return false
    }
  }

  /// Disconnects WebDAV by cancelling any active WebDAV sync, clearing the Keychain password and
  /// connection state, and deleting `sync_state_webdav.json`. Preserves Google Drive OAuth tokens
  /// and `gdrive_sync_state.json`.
  public func disconnectWebDav() {
    if activeProvider == .webdav {
      sessionGeneration &+= 1
      activeSyncTask?.cancel()
      activeSyncTask = nil
      activeResolutionTask?.cancel()
      activeResolutionTask = nil
      isSyncing = false
      resolvingConflictID = nil
      pendingConflicts = []
      isConflictPromptDismissed = false
      conflictResolutionError = nil
      lastResult = nil
      lastSyncedAt = nil
      lastError = nil
    }
    secretStore.clearWebDavSession()
    try? FileManager.default.removeItem(at: webdavStateFileURL)
    let existingEngine = webdavEngine
    Task {
      await existingEngine?.cancelAndDrainActiveSync()
      await existingEngine?.clearBaselineState()
    }
    webdavClient = nil
    webdavEngine = nil
    webdavPassword = ""
    hasWebDavPassword = false
    isWebDavConnected = false
    webdavStatusMessage = nil
  }

  // MARK: - Sync & Conflict Resolution

  private func resolveActiveEngine() -> GoogleDriveSyncEngine? {
    switch activeProvider {
    case .googleDrive:
      return engine
    case .webdav:
      if let existing = webdavEngine {
        return existing
      }
      let creds = secretStore.loadWebDavCredentials()
      guard creds.isConfigured else { return nil }
      let client = WebDavClient(
        baseURL: creds.serverURL,
        username: creds.username,
        password: creds.password,
        transport: webdavTransport,
        now: now)
      let eng = GoogleDriveSyncEngine(client: client, stateFileURL: webdavStateFileURL, now: now)
      webdavClient = client
      webdavEngine = eng
      return eng
    }
  }

  /// Performs a single-flight sync now using the active provider. Concurrent callers share the
  /// active sync task, and sync waits for any in-flight conflict resolution so they cannot race.
  @discardableResult
  public func syncNow() async -> SyncResult? {
    if let existing = activeSyncTask {
      return await existing.value
    }
    guard isActiveProviderConnected else {
      lastError =
        activeProvider == .webdav
        ? GoogleDriveSyncError.webdavNotConfigured.localizedDescription
        : GoogleDriveSyncError.notSignedIn.localizedDescription
      return nil
    }
    guard let library, let preferences else { return nil }
    guard let targetEngine = resolveActiveEngine() else {
      lastError = GoogleDriveSyncError.webdavNotConfigured.localizedDescription
      return nil
    }

    let capturedProvider = activeProvider
    if capturedProvider == .webdav, let currentClient = webdavClient {
      let currentScope = WebDavClient.baselineScope(
        serverURL: currentClient.baseURL, username: currentClient.username)
      let storedScope =
        secretStore.string(forKey: SyncSecretKey.webdavBaselineScope)
        ?? secretStore.string(forKey: SyncSecretKey.webdavBaselineServerURL)
      if let storedScope, storedScope != currentScope {
        try? FileManager.default.removeItem(at: webdavStateFileURL)
        await targetEngine.clearBaselineState()
      }
      secretStore.set(currentClient.baseURL, forKey: SyncSecretKey.webdavBaselineServerURL)
      secretStore.set(currentScope, forKey: SyncSecretKey.webdavBaselineScope)
    }

    let gen = sessionGeneration
    let priorResolution = activeResolutionTask
    isSyncing = true
    lastError = nil
    VibeDiagnosticLog.shared.log("SYNC", "start provider=\(capturedProvider.rawValue)")

    let task = Task<SyncResult?, Never> {
      if let priorResolution {
        await priorResolution.value
      }
      guard !Task.isCancelled, self.sessionGeneration == gen,
        self.activeProvider == capturedProvider, self.isActiveProviderConnected
      else { return nil }

      let roms = library.entries
      let saves = library.saves
      let prefs = preferences.preferences
      let options = SyncOptions(
        syncBatterySaves: prefs.googleDriveSyncBatterySaves,
        syncSaveStates: prefs.googleDriveSyncSaveStates,
        conflictPolicy: prefs.googleDriveConflictPolicy,
        deviceName: UIDevice.current.name)

      do {
        let syncResult = try await targetEngine.sync(
          roms: roms,
          saves: saves,
          options: options,
          isGameRunning: { rom in saves.isRunning(rom) })
        guard self.sessionGeneration == gen,
          self.activeProvider == capturedProvider,
          self.isActiveProviderConnected
        else { return nil }
        let previousConflicts = self.pendingConflicts
        self.lastResult = syncResult
        self.lastSyncedAt = syncResult.completedAt
        self.pendingConflicts = syncResult.pendingConflicts
        VibeDiagnosticLog.shared.log(
          "SYNC",
          "done provider=\(capturedProvider.rawValue) up=\(syncResult.uploaded) down=\(syncResult.downloaded) conflicts=\(syncResult.pendingConflicts.count) errors=\(syncResult.errors.count)"
        )
        if syncResult.pendingConflicts.isEmpty {
          self.isConflictPromptDismissed = false
          self.conflictResolutionError = nil
        } else if !syncResult.pendingConflicts.allSatisfy({ previousConflicts.contains($0) }) {
          self.isConflictPromptDismissed = false
        }
        if !syncResult.errors.isEmpty {
          self.lastError = syncResult.errors.joined(separator: "\n")
        }
        return syncResult
      } catch let err as GoogleDriveSyncError where err.isAuthFailure {
        VibeDiagnosticLog.shared.log(
          "SYNC",
          "auth failure provider=\(capturedProvider.rawValue) err=\(err.localizedDescription)"
        )
        guard self.sessionGeneration == gen,
          self.activeProvider == capturedProvider,
          self.isActiveProviderConnected
        else { return nil }
        self.lastError = err.localizedDescription
        return nil
      } catch is CancellationError {
        return nil
      } catch {
        guard self.sessionGeneration == gen,
          self.activeProvider == capturedProvider,
          self.isActiveProviderConnected
        else { return nil }
        let safeErr = WebDavClient.redactSecrets(
          in: error.localizedDescription,
          password: self.secretStore.loadWebDavCredentials().password)
        VibeDiagnosticLog.shared.log(
          "SYNC", "error provider=\(capturedProvider.rawValue) err=\(safeErr)")
        self.lastError = safeErr
        return nil
      }
    }

    activeSyncTask = task
    let result = await task.value
    if sessionGeneration == gen && activeSyncTask == task {
      activeSyncTask = nil
      isSyncing = false
    }
    return result
  }

  /// Resolves a single pending conflict by uploading local (`.keepLocal`) or applying the cloud
  /// copy (`.useCloud`). Serialized cleanly against `syncNow()`, other resolutions, and
  /// sign-out/provider-switch via FIFO task chaining (no polling loop).
  public func resolveConflict(_ conflict: SyncConflict, choice: SyncConflictChoice) async {
    guard isActiveProviderConnected, let library, let targetEngine = resolveActiveEngine() else {
      conflictResolutionError =
        activeProvider == .webdav
        ? GoogleDriveSyncError.webdavNotConfigured.localizedDescription
        : GoogleDriveSyncError.notSignedIn.localizedDescription
      return
    }
    guard pendingConflicts.contains(where: { $0.id == conflict.id }) else { return }

    let capturedProvider = activeProvider
    let gen = sessionGeneration
    let priorSync = activeSyncTask
    let priorResolution = activeResolutionTask

    resolvingConflictID = conflict.id
    conflictResolutionError = nil

    var needsRefreshAfterStale = false
    let task = Task<Void, Never> {
      if let priorSync {
        _ = await priorSync.value
      }
      if let priorResolution {
        await priorResolution.value
      }
      guard !Task.isCancelled, self.sessionGeneration == gen,
        self.activeProvider == capturedProvider, self.isActiveProviderConnected
      else { return }
      guard self.pendingConflicts.contains(where: { $0.id == conflict.id }) else { return }

      self.resolvingConflictID = conflict.id
      let roms = library.entries
      let saves = library.saves
      let deviceName = UIDevice.current.name

      do {
        try await targetEngine.resolveConflict(
          conflict,
          choice: choice,
          roms: roms,
          saves: saves,
          deviceName: deviceName,
          isGameRunning: { rom in saves.isRunning(rom) })
        guard !Task.isCancelled, self.sessionGeneration == gen,
          self.activeProvider == capturedProvider, self.isActiveProviderConnected
        else { return }
        self.pendingConflicts.removeAll { $0.id == conflict.id }
        if choice == .useCloud && conflict.kind == .batterySave,
          let resolvedROM = roms.first(where: { $0.id == conflict.romID })
            ?? roms.first(where: { SyncGameKey.gameKey(for: $0) == conflict.gameKey })
        {
          // Applying cloud battery SRAM invalidates stale local auto-states; prune any now-absent
          // auto-state conflicts for this game so the user is not prompted for deleted local files.
          self.pendingConflicts.removeAll { pending in
            guard pending.gameKey == conflict.gameKey,
              pending.kind == .saveState,
              let sid = pending.stateId,
              GoogleDriveSyncEngine.isSafeStateId(sid)
            else { return false }
            return !FileManager.default.fileExists(
              atPath: saves.stateURL(for: resolvedROM, stateID: sid).path)
          }
        }
        self.conflictResolutionError = nil
        if self.pendingConflicts.isEmpty {
          self.isConflictPromptDismissed = false
        }
      } catch is CancellationError {
        return
      } catch let err as GoogleDriveSyncError where err == .staleConflict {
        guard self.sessionGeneration == gen,
          self.activeProvider == capturedProvider,
          self.isActiveProviderConnected
        else { return }
        self.conflictResolutionError = err.localizedDescription
        needsRefreshAfterStale = true
      } catch {
        guard self.sessionGeneration == gen,
          self.activeProvider == capturedProvider,
          self.isActiveProviderConnected
        else { return }
        self.conflictResolutionError = WebDavClient.redactSecrets(
          in: error.localizedDescription,
          password: self.secretStore.loadWebDavCredentials().password)
      }
    }

    activeResolutionTask = task
    await task.value
    if sessionGeneration == gen {
      if activeResolutionTask == task {
        activeResolutionTask = nil
      }
      if resolvingConflictID == conflict.id {
        resolvingConflictID = nil
      }
      if needsRefreshAfterStale && isActiveProviderConnected && activeProvider == capturedProvider {
        _ = await syncNow()
      }
    }
  }

  public func clearConflictResolutionError() {
    conflictResolutionError = nil
  }

  /// Non-blocking background Auto-Sync hook for foreground resume (debounced >= 30s) and after
  /// closing a game session. Works for both Google Drive and WebDAV when connected.
  public func triggerAutoSync(reason: AutoSyncReason) {
    guard isActiveProviderConnected, let preferences, preferences.preferences.googleDriveAutoSync
    else {
      return
    }
    let current = now()
    if reason == .foregroundResume, let last = lastAutoSyncAt,
      current.timeIntervalSince(last) < Self.foregroundDebounceSeconds
    {
      return
    }
    lastAutoSyncAt = current
    Task { [weak self] in
      _ = await self?.syncNow()
    }
  }

  private static func loadLastSyncedDate(from url: URL) -> Date? {
    guard let data = try? Data(contentsOf: url),
      let baseline = try? JSONDecoder().decode(SyncBaselineState.self, from: data),
      let ms = baseline.lastSyncedAtMs, ms > 0
    else { return nil }
    return Date(timeIntervalSince1970: Double(ms) / 1000.0)
  }
}
