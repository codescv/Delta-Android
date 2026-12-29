// Copyright 2026 Google LLC

import GameController
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Builds `VibeAgentFeedbackConfig` and diagnostic metadata snapshots for Delta iOS.
public enum DeltaFeedbackSupport {
  public static let appName = "Delta"
  public static let appSlug = "delta"
  public static let projectAlias = "delta"
  public static let fallbackVersion = "2.2.6"
  public static let fallbackBuild = "226"

  public static func feedbackLang(for lang: ResolvedLanguage) -> VibeFeedbackLang {
    switch lang {
    case .zh: return .zh
    case .en: return .en
    case .ja: return .ja
    }
  }

  public static func makeConfig(
    appVersion: String? = nil,
    appBuild: String? = nil,
    lang: ResolvedLanguage,
    romCount: Int = 0,
    syncProviderName: String = "",
    syncConnected: Bool = false,
    pendingConflicts: Int = 0,
    videoFilter: VideoFilter = .sharpPixels,
    controllerDescriptions: [String]? = nil
  ) -> VibeAgentFeedbackConfig {
    let resolvedVersion = appVersion ?? Bundle.main.shortVersion
    let resolvedBuild = appBuild ?? Bundle.main.buildNumber
    var snapshot: [String] = [
      "Library: \(romCount) ROMs",
      "VideoFilter: \(videoFilter.rawValue)",
    ]
    if !syncProviderName.isEmpty {
      snapshot.append(
        "Sync: \(syncProviderName) (connected=\(syncConnected), conflicts=\(pendingConflicts))")
    }
    let controllers =
      controllerDescriptions
      ?? GameControllerMonitor.filterControllers(GCController.controllers()).map(
        GameControllerMonitor.describe)
    if !controllers.isEmpty {
      snapshot.append("Controllers: \(controllers.joined(separator: "; "))")
    }
    let capturedLines = snapshot
    return VibeAgentFeedbackConfig(
      appName: appName,
      appSlug: appSlug,
      projectAlias: projectAlias,
      appVersion: resolvedVersion,
      appBuild: resolvedBuild,
      lang: feedbackLang(for: lang),
      stateLinesProvider: { capturedLines }
    )
  }

  @MainActor
  public static func makeConfig(
    library: LibraryStore,
    preferences: AppPreferences,
    syncManager: GoogleDriveSyncManager,
    lang: ResolvedLanguage
  ) -> VibeAgentFeedbackConfig {
    makeConfig(
      lang: lang,
      romCount: library.entries.count,
      syncProviderName: syncManager.activeProviderDisplayName,
      syncConnected: syncManager.isActiveProviderConnected,
      pendingConflicts: syncManager.pendingConflicts.count,
      videoFilter: preferences.filter
    )
  }
}

/// App Store Delta Settings sheet: circular ✕ close button, large "Settings" title and
/// `SettingsRow` badges grouped like `Delta/Settings/SettingsView.swift`.
struct SettingsView: View {
  @ObservedObject var library: LibraryStore
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject var syncManager: GoogleDriveSyncManager
  @ObservedObject private var l10n = L10nStore.shared
  @Environment(\.dismiss) private var dismiss
  @State private var showFeedback = false

  static func versionString(lang: ResolvedLanguage? = nil) -> String {
    L10n.tr(.versionBuildFormat, lang: lang, Bundle.main.shortVersion, Bundle.main.buildNumber)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section(L10n.tr(.settingsSectionControls, lang: l10n.resolved)) {
          NavigationLink {
            ControllersSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsControllers, lang: l10n.resolved),
              systemImage: "gamecontroller", color: .purple)
          }
          NavigationLink {
            SkinsSettingsView(library: library, preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsSkins, lang: l10n.resolved),
              systemImage: "paintpalette", color: .pink)
          }
          NavigationLink {
            TouchHapticsSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsTouchHaptics, lang: l10n.resolved),
              systemImage: "hand.tap", color: .red)
          }
        }

        Section(L10n.tr(.settingsSectionEmulation, lang: l10n.resolved)) {
          NavigationLink {
            AudioSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsAudio, lang: l10n.resolved),
              systemImage: "speaker.wave.2", color: .green)
          }
          NavigationLink {
            VideoSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsVideo, lang: l10n.resolved),
              systemImage: "display", color: .teal)
          }
          NavigationLink {
            CoresSettingsView(library: library)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsCores, lang: l10n.resolved),
              systemImage: "cpu", color: .cyan)
          }
        }

        Section {
          NavigationLink {
            OnlineMultiplayerSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsOnlineMultiplayer, lang: l10n.resolved),
              systemImage: "globe", color: .orange)
          }
        }

        Section(L10n.tr(.settingsSectionDisplay, lang: l10n.resolved)) {
          NavigationLink {
            AltAppIconsView(selectedIconName: $preferences.preferences.selectedAppIconName)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsAppIcon, lang: l10n.resolved),
              systemImage: "square.grid.2x2", color: .blue)
          }
          NavigationLink {
            LanguageSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsLanguage, lang: l10n.resolved),
              systemImage: "globe", color: .blue,
              value: preferences.preferences.appLanguage.displayName(in: l10n.resolved))
          }
        }

        Section {
          NavigationLink {
            DeltaSyncSettingsView(syncManager: syncManager, preferences: preferences)
          } label: {
            let conflictCount = syncManager.pendingConflicts.count
            SettingsRow(
              title: "Delta Sync", systemImage: "arrow.triangle.2.circlepath", color: .indigo,
              value: conflictCount > 0
                ? L10n.tr(
                  conflictCount == 1 ? .settingsConflictBadgeSingle : .settingsConflictBadgePlural,
                  lang: l10n.resolved, conflictCount)
                : (syncManager.isActiveProviderConnected
                  ? syncManager.activeProviderDisplayName : nil))
          }
          NavigationLink {
            RetroAchievementsSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: "RetroAchievements", systemImage: "medal", color: .indigo,
              value: preferences.preferences.retroAchievementsUsername.isEmpty
                ? nil : preferences.preferences.retroAchievementsUsername)
          }
        }

        Section {
          NavigationLink {
            LilSettingsView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsLilSettings, lang: l10n.resolved),
              systemImage: "slider.horizontal.3", color: .gray)
          }
          NavigationLink {
            AdvancedSettingsView(library: library)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsAdvanced, lang: l10n.resolved),
              systemImage: "gearshape", color: .gray)
          }
          NavigationLink {
            ExperimentalFeaturesListView(preferences: preferences)
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsExperimental, lang: l10n.resolved),
              systemImage: "flask", color: .gray)
          }
        }

        Section(L10n.tr(.settingsSectionFeedback, lang: l10n.resolved)) {
          Button {
            showFeedback = true
          } label: {
            SettingsRow(
              title: L10n.tr(.settingsSendFeedback, lang: l10n.resolved),
              systemImage: "paperplane.fill",
              color: .deltaPurple,
              value: preferences.preferences.agentFeedbackEmail.isEmpty
                ? L10n.tr(.settingsFeedbackEmailNotSet, lang: l10n.resolved)
                : preferences.preferences.agentFeedbackEmail)
          }
          .foregroundStyle(.primary)
        }

        Section {
          NavigationLink {
            ContributorsSettingsView()
          } label: {
            Text(L10n.tr(.settingsContributors, lang: l10n.resolved))
          }
          NavigationLink {
            SoftwareLicensesSettingsView()
          } label: {
            Text(L10n.tr(.settingsSoftwareLicenses, lang: l10n.resolved))
          }
        } header: {
          Text(L10n.tr(.settingsSectionCredits, lang: l10n.resolved))
        } footer: {
          Text("Delta \(Self.versionString(lang: l10n.resolved))")
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
        }
      }
      .navigationTitle(L10n.tr(.settingsTitle, lang: l10n.resolved))
      .navigationBarTitleDisplayMode(.large)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          SettingsCloseButton { dismiss() }
        }
      }
      .sheet(isPresented: $showFeedback) {
        VibeAgentFeedbackSheet(
          config: DeltaFeedbackSupport.makeConfig(
            library: library,
            preferences: preferences.preferences,
            syncManager: syncManager,
            lang: l10n.resolved
          ),
          initialEmail: preferences.preferences.agentFeedbackEmail,
          accentColor: .deltaPurple,
          onSaveEmail: { email in
            preferences.preferences.agentFeedbackEmail = email
          }
        )
      }
    }
    .environment(\.appLanguage, l10n.resolved)
    .environment(\.locale, l10n.resolved.locale)
    .tint(.deltaPurple)
  }
}

struct LanguageSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        ForEach(AppLanguage.allCases) { option in
          Button {
            preferences.preferences.appLanguage = option
          } label: {
            HStack {
              Text(option.displayName(in: l10n.resolved))
                .foregroundStyle(.primary)
              Spacer()
              if preferences.preferences.appLanguage == option {
                Image(systemName: "checkmark")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(Color.deltaPurple)
              }
            }
          }
        }
      } footer: {
        Text(L10n.tr(.langSystemDefaultFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsLanguage, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Settings row with a 29×29 rounded-square colored SF Symbol badge, a title and an optional
/// trailing value (port of Delta's `SettingsRow`).
struct SettingsRow: View {
  let title: String
  let systemImage: String
  let color: Color
  var value: String? = nil

  @ScaledMetric private var badgeSize: CGFloat = 29

  var body: some View {
    LabeledContent {
      if let value {
        Text(value).foregroundStyle(.secondary)
      }
    } label: {
      Label {
        Text(title)
      } icon: {
        Image(systemName: systemImage)
          .imageScale(.medium)
          .foregroundStyle(.white)
          .frame(width: badgeSize, height: badgeSize)
          .background(
            color.gradient, in: RoundedRectangle(cornerRadius: badgeSize / 4, style: .continuous))
      }
    }
  }
}

/// Circular ✕ close button used in the Settings navigation bar.
struct SettingsCloseButton: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "xmark")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(width: 36, height: 36)
        .background(.regularMaterial, in: Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(L10n.tr(.close))
  }
}

// MARK: - Controls

struct ControllersSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  @State private var controllerNames: [String] = []

  var body: some View {
    Form {
      Section {
        if controllerNames.isEmpty {
          Text(L10n.tr(.controllersNoneConnected, lang: l10n.resolved)).foregroundStyle(.secondary)
        }
        ForEach(Array(controllerNames.enumerated()), id: \.offset) { _, name in
          Label(name, systemImage: "gamecontroller.fill")
        }
      } header: {
        Text(L10n.tr(.controllersConnectedHeader, lang: l10n.resolved))
      } footer: {
        Text(L10n.tr(.controllersPairFooter, lang: l10n.resolved))
      }

      Section {
        Toggle(
          L10n.tr(.controllersShowTouchToggle, lang: l10n.resolved),
          isOn: $preferences.preferences.alwaysShowTouchControls)
      } footer: {
        Text(L10n.tr(.controllersShowTouchFooter, lang: l10n.resolved))
      }

      Section(L10n.tr(.controllersFastForwardHeader, lang: l10n.resolved)) {
        Picker(
          L10n.tr(.controllersFastForwardButton, lang: l10n.resolved),
          selection: $preferences.preferences.fastForwardMode
        ) {
          ForEach(FastForwardMode.allCases) { Text($0.title).tag($0) }
        }
        Picker(
          L10n.tr(.controllersFastForwardSpeed, lang: l10n.resolved),
          selection: $preferences.preferences.fastForwardMultiplier
        ) {
          ForEach(FastForwardController.supportedMultipliers, id: \.self) {
            Text("\($0)×").tag($0)
          }
        }
        .pickerStyle(.segmented)
      }
    }
    .navigationTitle(L10n.tr(.settingsControllers, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: refresh)
    .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in
      refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
      refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidBecomeCurrent)) { _ in
      refresh()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .GCControllerUserCustomizationsDidChange)
    ) { _ in
      refresh()
    }
  }

  /// Lists the same controllers `GameControllerMonitor` drives in-game.
  private func refresh() {
    controllerNames = GameControllerMonitor.filterControllers(GCController.controllers()).map {
      GameControllerMonitor.displayName($0)
        ?? L10n.tr(.controllersFallbackName, lang: l10n.resolved)
    }
  }
}

struct SkinsSettingsView: View {
  @ObservedObject var library: LibraryStore
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        HStack {
          Text(L10n.tr(.skinsOpacityTitle, lang: l10n.resolved))
          Spacer()
          Text("\(Int(preferences.preferences.controllerOpacity * 100))%")
            .foregroundStyle(.secondary)
        }
        Slider(value: $preferences.preferences.controllerOpacity, in: 0.15...1.0, step: 0.05)
      } footer: {
        Text(L10n.tr(.skinsOpacityFooter, lang: l10n.resolved))
      }

      Section {
        ForEach(AppPreferences.configurableSkinSystems) { system in
          NavigationLink {
            SystemControllerSkinDetailView(
              system: system, preferencesStore: preferences, documents: library.documents)
          } label: {
            SystemControllerSkinRow(
              system: system,
              portrait: preferences.preferences.skin(for: system, orientation: .portrait),
              landscape: preferences.preferences.skin(for: system, orientation: .landscape))
          }
        }
      } header: {
        Text(L10n.tr(.skinsControllerSkinsHeader, lang: l10n.resolved))
      } footer: {
        Text(L10n.tr(.skinsControllerSkinsFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsSkins, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct TouchHapticsSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Toggle(
          L10n.tr(.hapticsButtonFeedback, lang: l10n.resolved),
          isOn: $preferences.preferences.haptics)
        Toggle(
          L10n.tr(.hapticsStickFeedback, lang: l10n.resolved),
          isOn: $preferences.preferences.thumbstickHaptics)
      } header: {
        Text(L10n.tr(.hapticsHeader, lang: l10n.resolved))
      } footer: {
        Text(L10n.tr(.hapticsFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsTouchHaptics, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - Emulation

struct AudioSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Toggle(
          L10n.tr(.audioRespectSilent, lang: l10n.resolved),
          isOn: $preferences.preferences.respectSilentMode)
      } footer: {
        Text(L10n.tr(.audioRespectSilentFooter, lang: l10n.resolved))
      }
      Section(L10n.tr(.audioGameVolume, lang: l10n.resolved)) {
        Slider(value: $preferences.preferences.volume, in: 0...1) {
          Text(L10n.tr(.audioGameVolume, lang: l10n.resolved))
        } minimumValueLabel: {
          Image(systemName: "speaker.fill")
        } maximumValueLabel: {
          Image(systemName: "speaker.wave.3.fill")
        }
      }
    }
    .navigationTitle(L10n.tr(.settingsAudio, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct VideoSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Picker(
          L10n.tr(.videoFilter, lang: l10n.resolved),
          selection: $preferences.preferences.filter
        ) {
          ForEach(VideoFilter.allCases) { Text($0.title).tag($0) }
        }
        Toggle(
          L10n.tr(.videoIntegerScaling, lang: l10n.resolved),
          isOn: $preferences.preferences.integerScaling)
      } footer: {
        Text(L10n.tr(.videoIntegerScalingFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsVideo, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct CoresSettingsView: View {
  @ObservedObject var library: LibraryStore
  @ObservedObject private var l10n = L10nStore.shared

  private static let systems: [GameSystem] = GameSystem.allCases.filter {
    [.nes, .snes, .n64, .gbc, .gba, .nds, .genesis, .chip8].contains($0)
  }

  var body: some View {
    Form {
      Section(L10n.tr(.coresRegisteredHeader, lang: l10n.resolved)) {
        ForEach(Self.systems) { system in
          let resolved = try? CoreResolver.standard(documents: library.documents).resolve(system)
          LabeledContent(
            system.displayName,
            value: resolved?.identifier.uppercased()
              ?? L10n.tr(.coresExternalCore, lang: l10n.resolved))
        }
      }
      Section("Nintendo DS") {
        NavigationLink {
          MelonDSBIOSView()
        } label: {
          LabeledContent(
            L10n.tr(.coresMelonDSRow, lang: l10n.resolved),
            value: L10n.tr(.coresBuiltInFreeBIOS, lang: l10n.resolved))
        }
      }
    }
    .navigationTitle(L10n.tr(.settingsCores, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct OnlineMultiplayerSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Picker(
          L10n.tr(.multiplayerWFCServer, lang: l10n.resolved),
          selection: $preferences.preferences.preferredWFCServer
        ) {
          ForEach(DeltaWFCServer.knownServers) { server in
            Text("\(server.name) (\(server.dns))").tag(server.dns)
          }
        }
      } header: {
        Text("Nintendo DS")
      } footer: {
        Text(L10n.tr(.multiplayerWFCFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsOnlineMultiplayer, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - Services

struct DeltaSyncSettingsView: View {
  @ObservedObject var syncManager: GoogleDriveSyncManager
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared
  @State private var copiedRedirectURI = false
  @State private var showConflictSheet = false

  var body: some View {
    Form {
      if !syncManager.pendingConflicts.isEmpty {
        Section {
          Button {
            showConflictSheet = true
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
              VStack(alignment: .leading, spacing: 2) {
                let count = syncManager.pendingConflicts.count
                Text(
                  L10n.tr(
                    count == 1 ? .syncConflictsNeedReviewSingle : .syncConflictsNeedReviewPlural,
                    lang: l10n.resolved, count)
                )
                  .font(.body.weight(.semibold))
                  .foregroundStyle(.primary)
                Text(
                  L10n.tr(
                    .syncChooseDeviceOrProviderFormat, lang: l10n.resolved,
                    syncManager.activeProviderDisplayName)
                )
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer(minLength: 8)
              Text(L10n.tr(.syncResolve, lang: l10n.resolved))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.deltaPurple, in: Capsule())
            }
            .padding(.vertical, 4)
          }
          .buttonStyle(.plain)
        }
      }

      Section {
        Picker(
          L10n.tr(.syncProviderLabel, lang: l10n.resolved),
          selection: Binding(
            get: { syncManager.activeProvider },
            set: { syncManager.selectProvider($0) }
          )
        ) {
          ForEach(SyncProvider.allCases) { provider in
            Text(provider.displayName).tag(provider)
          }
        }
        .pickerStyle(.segmented)
      } header: {
        Text(L10n.tr(.syncProviderHeader, lang: l10n.resolved))
      }

      if syncManager.activeProvider == .googleDrive {
        googleDriveSections
      } else {
        webdavSection
      }

      if syncManager.isActiveProviderConnected {
        Section {
          Button {
            Task { _ = await syncManager.syncNow() }
          } label: {
            HStack {
              if syncManager.isSyncing {
                ProgressView()
                  .padding(.trailing, 4)
                Text(L10n.tr(.syncSyncing, lang: l10n.resolved))
              } else {
                Label(
                  L10n.tr(.syncNow, lang: l10n.resolved),
                  systemImage: "arrow.triangle.2.circlepath")
              }
            }
          }
          .disabled(syncManager.isSyncing || syncManager.resolvingConflictID != nil)

          if let result = syncManager.lastResult {
            LabeledContent(L10n.tr(.syncLastResult, lang: l10n.resolved), value: result.summaryText)
          }

          if let lastSyncedAt = syncManager.lastSyncedAt {
            LabeledContent(L10n.tr(.syncLastSynced, lang: l10n.resolved)) {
              Text(
                lastSyncedAt.formatted(
                  Date.FormatStyle(
                    date: .abbreviated, time: .shortened, locale: l10n.resolved.locale))
              )
                .foregroundStyle(.secondary)
            }
          }

          if let error = syncManager.lastError, !error.isEmpty {
            Text(error)
              .font(.footnote)
              .foregroundStyle(.red)
          }

          Toggle(
            L10n.tr(.syncAutoSync, lang: l10n.resolved),
            isOn: $preferences.preferences.googleDriveAutoSync)
          Toggle(
            L10n.tr(.syncBatterySavesToggle, lang: l10n.resolved),
            isOn: $preferences.preferences.googleDriveSyncBatterySaves)
          Toggle(
            L10n.tr(.syncSaveStatesToggle, lang: l10n.resolved),
            isOn: $preferences.preferences.googleDriveSyncSaveStates)

          Picker(
            L10n.tr(.syncConflictResolution, lang: l10n.resolved),
            selection: $preferences.preferences.googleDriveConflictPolicy
          ) {
            ForEach(SyncConflictPolicy.allCases) { policy in
              Text(policy.title).tag(policy)
            }
          }
        } header: {
          Text(L10n.tr(.syncControlsHeader, lang: l10n.resolved))
        } footer: {
          Text(
            L10n.tr(
              syncManager.activeProvider == .webdav
                ? .syncControlsWebDavFooter : .syncControlsFooter,
              lang: l10n.resolved))
        }
      }
    }
    .navigationTitle("Delta Sync")
    .navigationBarTitleDisplayMode(.inline)
    .sheet(isPresented: $showConflictSheet) {
      SaveConflictSheet(syncManager: syncManager)
    }
  }

  @ViewBuilder
  private var googleDriveSections: some View {
    Section {
      HStack(spacing: 10) {
        Circle()
          .fill(syncManager.isSignedIn ? Color.green : Color.secondary.opacity(0.4))
          .frame(width: 10, height: 10)
        VStack(alignment: .leading, spacing: 2) {
          Text(
            syncManager.isSignedIn
              ? L10n.tr(.syncConnected, lang: l10n.resolved)
              : L10n.tr(.syncNotConnected, lang: l10n.resolved)
          )
          .font(.body.weight(.medium))
          if syncManager.isSignedIn {
            if let name = syncManager.accountName, !name.isEmpty {
              Text(name)
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            if let email = syncManager.accountEmail, !email.isEmpty {
              Text(email)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
        Spacer()
      }

      if syncManager.isSignedIn {
        Button(role: .destructive) {
          syncManager.signOut()
        } label: {
          Label(
            L10n.tr(.syncSignOut, lang: l10n.resolved),
            systemImage: "rectangle.portrait.and.arrow.right")
        }
      } else {
        Button {
          Task { await syncManager.signIn() }
        } label: {
          HStack {
            if syncManager.isSigningIn {
              ProgressView()
                .padding(.trailing, 4)
            }
            Label(
              L10n.tr(.syncSignInWithGoogle, lang: l10n.resolved),
              systemImage: "person.badge.key")
          }
        }
        .disabled(!syncManager.canSignIn)
      }

      if !syncManager.isSignedIn, let error = syncManager.lastError, !error.isEmpty {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    } header: {
      Text("Google Drive")
    } footer: {
      Text(L10n.tr(.syncGoogleDriveFooter, lang: l10n.resolved))
    }

    Section {
      TextField(
        L10n.tr(.syncOAuthClientIdLabel, lang: l10n.resolved),
        text: $syncManager.clientId,
        prompt: Text("1234567890-abc.apps.googleusercontent.com")
      )
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .keyboardType(.URL)

      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(L10n.tr(.syncRedirectURI, lang: l10n.resolved))
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          if !syncManager.redirectURI.isEmpty {
            Button(
              copiedRedirectURI
                ? L10n.tr(.copied, lang: l10n.resolved) : L10n.tr(.copy, lang: l10n.resolved)
            ) {
              UIPasteboard.general.string = syncManager.redirectURI
              copiedRedirectURI = true
              DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                copiedRedirectURI = false
              }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderless)
          }
        }
        Text(
          syncManager.redirectURI.isEmpty
            ? "com.googleusercontent.apps.<prefix>:/oauth2redirect"
            : syncManager.redirectURI
        )
        .font(.caption.monospaced())
        .foregroundStyle(syncManager.redirectURI.isEmpty ? .tertiary : .primary)
        .textSelection(.enabled)
      }
      .padding(.vertical, 2)
    } header: {
      Text(L10n.tr(.syncOAuthSetupHeader, lang: l10n.resolved))
    } footer: {
      Text(L10n.tr(.syncOAuthSetupFooter, lang: l10n.resolved))
    }
  }

  @ViewBuilder
  private var webdavSection: some View {
    Section {
      HStack(spacing: 10) {
        Circle()
          .fill(syncManager.isWebDavConnected ? Color.green : Color.secondary.opacity(0.4))
          .frame(width: 10, height: 10)
        VStack(alignment: .leading, spacing: 2) {
          Text(
            syncManager.isWebDavConnected
              ? L10n.tr(.syncConnected, lang: l10n.resolved)
              : L10n.tr(.syncNotConnected, lang: l10n.resolved)
          )
          .font(.body.weight(.medium))
          if syncManager.isWebDavConnected {
            if !syncManager.webdavConnectedDisplayURL.isEmpty {
              Text(syncManager.webdavConnectedDisplayURL)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            if !syncManager.webdavUsername.isEmpty {
              Text(syncManager.webdavUsername)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
        Spacer()
      }

      TextField(
        L10n.tr(.syncWebDavServerURL, lang: l10n.resolved),
        text: $syncManager.webdavServerURL,
        prompt: Text("https://dav.example.com")
      )
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .keyboardType(.URL)
      .textContentType(.URL)

      TextField(
        L10n.tr(.syncWebDavUsername, lang: l10n.resolved),
        text: $syncManager.webdavUsername
      )
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .textContentType(.username)

      SecureField(
        L10n.tr(.syncWebDavPassword, lang: l10n.resolved),
        text: $syncManager.webdavPassword,
        prompt: syncManager.hasWebDavPassword
          ? Text(L10n.tr(.syncWebDavPasswordSavedPlaceholder, lang: l10n.resolved))
          : nil
      )
      .textContentType(.password)

      Button {
        Task { _ = await syncManager.testAndSaveWebDav() }
      } label: {
        HStack {
          if syncManager.isTestingWebDav {
            ProgressView()
              .padding(.trailing, 4)
            Text(L10n.tr(.syncWebDavTesting, lang: l10n.resolved))
          } else {
            Label(
              L10n.tr(.syncWebDavTestAndSave, lang: l10n.resolved),
              systemImage: "checkmark.shield")
          }
        }
      }
      .disabled(!syncManager.canConnectWebDav)

      if syncManager.isWebDavConnected {
        Button(role: .destructive) {
          syncManager.disconnectWebDav()
        } label: {
          Label(
            L10n.tr(.syncWebDavDisconnect, lang: l10n.resolved),
            systemImage: "rectangle.portrait.and.arrow.right")
        }
      }

      if let status = syncManager.webdavStatusMessage, !status.isEmpty {
        Text(status)
          .font(.footnote)
          .foregroundStyle(.green)
      }

      if !syncManager.isWebDavConnected, let error = syncManager.lastError, !error.isEmpty {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    } header: {
      Text("WebDAV")
    } footer: {
      Text(L10n.tr(.syncWebDavFooter, lang: l10n.resolved))
    }
  }
}

struct RetroAchievementsSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        TextField(
          L10n.tr(.raUsernamePlaceholder, lang: l10n.resolved),
          text: $preferences.preferences.retroAchievementsUsername
        )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      } header: {
        Text(L10n.tr(.raAccountHeader, lang: l10n.resolved))
      }
      Section {
        Toggle(
          L10n.tr(.raHardcoreMode, lang: l10n.resolved),
          isOn: $preferences.preferences.retroAchievementsHardcore)
      } footer: {
        Text(L10n.tr(.raHardcoreFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle("RetroAchievements")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - Miscellaneous

struct LilSettingsView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Toggle(
          L10n.tr(.lilAutoResume, lang: l10n.resolved),
          isOn: $preferences.preferences.autoResume)
      } footer: {
        Text(L10n.tr(.lilAutoResumeFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.settingsLilSettings, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct AdvancedSettingsView: View {
  @ObservedObject var library: LibraryStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section(L10n.tr(.advancedStorageHeader, lang: l10n.resolved)) {
        LabeledContent(
          L10n.tr(.advancedRomsDirectory, lang: l10n.resolved),
          value: L10n.tr(.advancedRomsDirectoryValue, lang: l10n.resolved))
        LabeledContent(
          L10n.tr(.advancedTotalGames, lang: l10n.resolved), value: "\(library.entries.count)")
      }
      Section(L10n.tr(.advancedAboutHeader, lang: l10n.resolved)) {
        LabeledContent(
          L10n.tr(.advancedDeltaVersion, lang: l10n.resolved),
          value: SettingsView.versionString(lang: l10n.resolved))
        LabeledContent(
          L10n.tr(.advancedGithubFork, lang: l10n.resolved), value: "github.com/codescv/Delta")
      }
    }
    .navigationTitle(L10n.tr(.settingsAdvanced, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - Credits

struct ContributorsSettingsView: View {
  @ObservedObject private var l10n = L10nStore.shared

  private static let contributors: [(name: String, role: L10nKey)] = [
    ("Riley Testut", .roleDeveloper),
    ("Caroline Moore", .roleDeveloper),
    ("Shane Gill", .roleDeveloper),
    ("Grant Gliner", .rolePauseMenuIcons),
    ("Eric Lewis", .roleDarkMode),
    ("Chris Rittenhouse", .roleChrisContributions),
    ("Noah Keck", .roleCheatBase),
    ("Ian Clawson", .roleLocalMultiplayer),
  ]

  var body: some View {
    List {
      ForEach(Self.contributors, id: \.name) { contributor in
        VStack(alignment: .leading, spacing: 2) {
          Text(contributor.name).font(.body.weight(.semibold))
          Text(L10n.tr(contributor.role, lang: l10n.resolved)).font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .navigationTitle(L10n.tr(.settingsContributors, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct SoftwareLicensesSettingsView: View {
  @ObservedObject private var l10n = L10nStore.shared

  private static let licenses: [(name: String, license: String)] = [
    ("Delta / DeltaCore", "AGPLv3"),
    ("melonDS", "GPLv3"),
    ("VBA-Next", "GPLv2"),
    ("Gambatte", "GPLv2"),
    ("QuickNES", "LGPLv2.1"),
    ("Snes9x 2005", "Snes9x License (non-commercial)"),
    ("ParaLLEl N64 / Mupen64Plus", "GPLv2"),
    ("Genesis Plus GX", "Genesis Plus GX License (non-commercial)"),
    ("libretro-common", "MIT"),
  ]

  var body: some View {
    List {
      ForEach(Self.licenses, id: \.name) { item in
        LabeledContent(item.name, value: item.license)
      }
    }
    .navigationTitle(L10n.tr(.settingsSoftwareLicenses, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct ExperimentalFeaturesListView: View {
  @ObservedObject var preferences: PreferencesStore
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    List {
      Section {
        ForEach($preferences.preferences.experimentalFeatures) { $feature in
          NavigationLink {
            ExperimentalFeatureDetailView(feature: $feature)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(feature.localizedName).font(.body.weight(.semibold))
                Text(feature.localizedSummary).font(.caption).foregroundStyle(.secondary)
                  .lineLimit(2)
              }
              Spacer()
              Toggle("", isOn: $feature.isEnabled)
                .labelsHidden()
            }
          }
        }
      } header: {
        Text(L10n.tr(.experimentalTitle, lang: l10n.resolved))
      } footer: {
        Text(L10n.tr(.experimentalFooter, lang: l10n.resolved))
      }
    }
    .navigationTitle(L10n.tr(.experimentalTitle, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct ExperimentalFeatureDetailView: View {
  @Binding var feature: ExperimentalFeatureItem
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    Form {
      Section {
        Toggle(isOn: $feature.isEnabled) {
          Text(feature.localizedName).bold()
        }
      } footer: {
        if let detailed = feature.localizedDetailedDescription {
          Text(feature.localizedSummary + "\n\n" + detailed)
        } else {
          Text(feature.localizedSummary)
        }
      }

      if feature.isEnabled && !feature.options.isEmpty {
        Section(L10n.tr(.experimentalOptionsHeader, lang: l10n.resolved)) {
          ForEach(feature.options.keys.sorted(), id: \.self) { key in
            LabeledContent(
              ExperimentalFeatureItem.localizedOptionKey(key),
              value: ExperimentalFeatureItem.localizedOptionValue(feature.options[key] ?? ""))
          }
        }
      }
    }
    .navigationTitle(feature.localizedName)
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct AltAppIconsView: View {
  @Binding var selectedIconName: String
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    List {
      ForEach(DeltaIconSection.allCases) { section in
        Section(section.localizedName) {
          let icons = DeltaAppIcon.allIcons.filter { $0.section == section }
          ForEach(icons) { icon in
            Button {
              selectedIconName = icon.imageName
            } label: {
              HStack(spacing: 12) {
                ZStack {
                  RoundedRectangle(cornerRadius: 10)
                    .fill(SkinColor(argb: 0xFF00_0000 | icon.accentHex).color)
                    .frame(width: 44, height: 44)
                  Text("Δ")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                  Text(icon.localizedName).font(.body.weight(.medium)).foregroundStyle(.primary)
                  if let credit = icon.credit {
                    Text(credit).font(.caption).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                if selectedIconName == icon.imageName {
                  Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.deltaPurple)
                }
              }
            }
          }
        }
      }
    }
    .navigationTitle(L10n.tr(.altIconsTitle, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct MelonDSBIOSView: View {
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    List {
      Section("Nintendo DS BIOS") {
        ForEach(DeltaBIOSFile.allBIOSFiles.filter { !$0.isDSi }) { bios in
          LabeledContent(bios.filename, value: bios.localizedExpectedSizeDescription)
        }
      }
      Section("Nintendo DSi BIOS") {
        ForEach(DeltaBIOSFile.allBIOSFiles.filter { $0.isDSi }) { bios in
          LabeledContent(bios.filename, value: bios.localizedExpectedSizeDescription)
        }
      }
    }
    .navigationTitle(L10n.tr(.coresMelonDSBIOSTitle, lang: l10n.resolved))
    .navigationBarTitleDisplayMode(.inline)
  }
}

extension Bundle {
  var shortVersion: String {
    (infoDictionary?["CFBundleShortVersionString"] as? String)
      ?? DeltaFeedbackSupport.fallbackVersion
  }

  var buildNumber: String {
    (infoDictionary?["CFBundleVersion"] as? String) ?? DeltaFeedbackSupport.fallbackBuild
  }
}

public struct DeltaRootView: View {
  @StateObject private var library: LibraryStore
  @StateObject private var preferences: PreferencesStore
  @StateObject private var syncManager: GoogleDriveSyncManager
  @ObservedObject private var l10n = L10nStore.shared
  @Environment(\.scenePhase) private var scenePhase
  @State private var session: EmulatorSession?
  @State private var showSettings = false
  @State private var launchError: String?

  public init() {
    let fm = FileManager.default
    let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let libraryStore = LibraryStore(documents: documents, applicationSupport: support)
    let preferencesStore = PreferencesStore(
      url: support.appendingPathComponent("Delta/preferences.json"))
    let driveSyncManager = GoogleDriveSyncManager(
      applicationSupport: support, library: libraryStore, preferences: preferencesStore)
    _library = StateObject(wrappedValue: libraryStore)
    _preferences = StateObject(wrappedValue: preferencesStore)
    _syncManager = StateObject(wrappedValue: driveSyncManager)
  }

  private var conflictPromptPresented: Binding<Bool> {
    Binding(
      get: {
        !syncManager.pendingConflicts.isEmpty
          && !syncManager.isConflictPromptDismissed
          && session == nil
          && !showSettings
      },
      set: { isPresented in
        if !isPresented && !syncManager.pendingConflicts.isEmpty && session == nil && !showSettings
        {
          syncManager.isConflictPromptDismissed = true
        }
      })
  }

  public var body: some View {
    LibraryView(
      library: library,
      preferences: preferences,
      syncManager: syncManager,
      showSettings: $showSettings
    ) {
      rom, slot, stateID in
      launch(rom, slot: slot, stateID: stateID)
    }
    .environment(\.appLanguage, l10n.resolved)
    .environment(\.locale, l10n.resolved.locale)
    .fullScreenCover(item: $session) { session in
      GameScreen(session: session, preferences: preferences) {
        session.stop()
        self.session = nil
        library.rescan()
        syncManager.triggerAutoSync(reason: .gameSessionEnded)
      }
      .environment(\.appLanguage, l10n.resolved)
      .environment(\.locale, l10n.resolved.locale)
    }
    .sheet(isPresented: conflictPromptPresented) {
      SaveConflictSheet(syncManager: syncManager)
        .environment(\.appLanguage, l10n.resolved)
        .environment(\.locale, l10n.resolved.locale)
    }
    .alert(
      L10n.tr(.cannotStartGame, lang: l10n.resolved),
      isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })
    ) {
      Button(L10n.tr(.ok, lang: l10n.resolved), role: .cancel) {}
    } message: {
      Text(launchError ?? "")
    }
    .onAppear {
      L10n.setLanguage(preferences.preferences.appLanguage)
      library.rescan()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        syncManager.triggerAutoSync(reason: .foregroundResume)
      }
    }
    .onOpenURL { url in
      library.handleOpenURL(url)
    }
  }

  private func launch(_ rom: ROMEntry, slot: Int?, stateID: String? = nil) {
    guard session == nil else { return }
    let prefs = preferences.preferences
    do {
      let resolver = CoreResolver.standard(documents: library.documents)
      let coreID = try resolver.resolve(rom.system).identifier
      let newSession = try EmulatorSession(
        rom: rom, saves: library.saves, resolver: resolver,
        fastForward: FastForwardController(
          mode: prefs.fastForwardMode, multiplier: prefs.fastForwardMultiplier),
        coreOptions: prefs.coreOptions[coreID] ?? [:])
      let resumeSlot =
        slot.flatMap { library.saves.slotInfo(for: rom, slot: $0).exists ? $0 : nil }
      let resumeStateID: String? = stateID.flatMap { id in
        guard GoogleDriveSyncEngine.isSafeStateId(id),
          FileManager.default.fileExists(
            atPath: library.saves.stateURL(for: rom, stateID: id).path)
        else { return nil }
        return id
      }
      newSession.start(resumeSlot: resumeSlot, resumeStateID: resumeStateID)
      library.markPlayed(rom)
      session = newSession
    } catch {
      launchError = error.localizedDescription
    }
  }
}

/// Settings › Controller Skins row: system name, current skins, and a mini badge pill.
struct SystemControllerSkinRow: View {
  let system: GameSystem
  let portrait: DeltaControllerSkin
  let landscape: DeltaControllerSkin
  @ObservedObject private var l10n = L10nStore.shared

  var body: some View {
    let p = portrait.palette
    HStack(spacing: 12) {
      RoundedRectangle(cornerRadius: 6)
        .fill(
          LinearGradient(
            colors: [p.shellTop.color, p.shellBottom.color], startPoint: .top, endPoint: .bottom)
        )
        .overlay(
          Text(system.shortName).font(.system(size: 9, weight: .black, design: .rounded))
            .foregroundStyle(p.accent.color)
        )
        .frame(width: 36, height: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text(system.displayName).font(.body.weight(.semibold))
        Text(L10n.tr(.skinsRowPortraitFormat, lang: l10n.resolved, portrait.displayName))
          .font(.caption).foregroundStyle(.secondary)
        Text(L10n.tr(.skinsRowLandscapeFormat, lang: l10n.resolved, landscape.displayName))
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 4)
      Text(portrait.badge)
        .font(.system(size: 8, weight: .heavy, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(p.bezel.color, in: Capsule())
        .foregroundStyle(p.bezelText.color)
        .frame(maxWidth: 110, alignment: .trailing)
    }
  }
}

/// Per-system controller skin settings: portrait / landscape skin, `.deltaskin` import, reset.
struct SystemControllerSkinDetailView: View {
  let system: GameSystem
  @ObservedObject var preferencesStore: PreferencesStore
  var documents: URL?
  @ObservedObject private var l10n = L10nStore.shared

  @State private var showImporter = false
  @State private var importMessage: String?

  private var skins: [DeltaControllerSkin] { SystemSkinCatalog.skins(for: system) }

  var body: some View {
    List {
      Section {
        skinGrid(orientation: .portrait)
      } header: {
        Text(L10n.tr(.skinsPortraitHeader, lang: l10n.resolved))
      } footer: {
        Text(
          L10n.tr(
            .skinsBadgeFormat, lang: l10n.resolved,
            preferencesStore.preferences.skin(for: system, orientation: .portrait).badge)
        )
      }

      Section {
        skinGrid(orientation: .landscape)
      } header: {
        Text(L10n.tr(.skinsLandscapeHeader, lang: l10n.resolved))
      } footer: {
        Text(
          L10n.tr(
            .skinsBadgeFormat, lang: l10n.resolved,
            preferencesStore.preferences.skin(for: system, orientation: .landscape).badge)
        )
      }

      Section {
        Button {
          showImporter = true
        } label: {
          Label(
            L10n.tr(.skinsImportButton, lang: l10n.resolved), systemImage: "square.and.arrow.down")
        }
        if let importMessage {
          Text(importMessage).font(.caption).foregroundStyle(.secondary)
        }
        Button(role: .destructive) {
          preferencesStore.preferences.resetSkin(for: system)
        } label: {
          Label(
            L10n.tr(.skinsResetButton, lang: l10n.resolved), systemImage: "arrow.counterclockwise")
        }
      }
    }
    .navigationTitle(system.displayName)
    .navigationBarTitleDisplayMode(.inline)
    .fileImporter(
      isPresented: $showImporter,
      allowedContentTypes: [UTType(filenameExtension: "deltaskin") ?? .data],
      allowsMultipleSelection: false
    ) { result in
      handleImport(result)
    }
  }

  private func skinGrid(orientation: ViewportLayout.Orientation) -> some View {
    let selected = preferencesStore.preferences.skin(for: system, orientation: orientation)
    return LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
      ForEach(skins) { skin in
        Button {
          preferencesStore.preferences.setSkin(skin, for: system, orientation: orientation)
        } label: {
          DeltaSkinPreview(skin: skin, selected: skin.id == selected.id)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          L10n.tr(
            .skinsA11yFormat, lang: l10n.resolved, skin.displayName,
            orientation == .portrait
              ? L10n.tr(.portrait, lang: l10n.resolved)
              : L10n.tr(.landscape, lang: l10n.resolved)))
      }
    }
    .padding(.vertical, 6)
  }

  private func handleImport(_ result: Result<[URL], Error>) {
    switch result {
    case .failure(let error):
      importMessage = error.localizedDescription
    case .success(let urls):
      guard let url = urls.first else { return }
      guard let documents else {
        importMessage = L10n.tr(.skinsImportNoDocs, lang: l10n.resolved)
        return
      }
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      let folder = documents.appendingPathComponent("Skins", isDirectory: true)
        .appendingPathComponent(system.skinSystem.rawValue, isDirectory: true)
      let destination = folder.appendingPathComponent(url.lastPathComponent)
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
          try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: url, to: destination)
        importMessage = L10n.tr(
          .skinsImportSuccessFormat, lang: l10n.resolved, url.lastPathComponent,
          system.skinSystem.rawValue, system.displayName)
      } catch {
        importMessage = error.localizedDescription
      }
    }
  }
}
