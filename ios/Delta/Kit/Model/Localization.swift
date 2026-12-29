// Copyright 2026 Google LLC
//
// Reactive single-language UI localization for Delta iOS (System Default,
// Simplified Chinese, English, Japanese). Instant live switching with zero app
// restart, independent of system `.lproj` stripping.

import Combine
import Foundation
import SwiftUI

/// Concrete resolved UI language.
public enum ResolvedLanguage: String, Codable, CaseIterable, Hashable, Sendable {
  case zh
  case en
  case ja

  public var locale: Locale {
    switch self {
    case .zh: return Locale(identifier: "zh-Hans")
    case .en: return Locale(identifier: "en")
    case .ja: return Locale(identifier: "ja")
    }
  }
}

/// User-selectable UI language preference persisted in `preferences.json`.
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
  case system
  case zh
  case en
  case ja

  public var id: String { rawValue }

  /// Resolves `choice` against `preferredLanguages` (`zh*` -> `.zh`, `ja*` -> `.ja`, else `.en`).
  public static func resolve(
    _ choice: AppLanguage,
    preferredLanguages: [String] = Locale.preferredLanguages
  ) -> ResolvedLanguage {
    switch choice {
    case .zh: return .zh
    case .en: return .en
    case .ja: return .ja
    case .system:
      guard let first = preferredLanguages.first?.lowercased() else { return .en }
      if first.hasPrefix("zh") { return .zh }
      if first.hasPrefix("ja") { return .ja }
      return .en
    }
  }

  public var resolved: ResolvedLanguage {
    Self.resolve(self)
  }

  /// Display name shown in the Settings language picker. Explicit languages always use their native
  /// autonym; `.system` follows the active language.
  public func displayName(in lang: ResolvedLanguage? = nil) -> String {
    switch self {
    case .system: return L10n.tr(.langSystemDefault, lang: lang)
    case .zh: return "中文"
    case .en: return "English"
    case .ja: return "日本語"
    }
  }
}

/// Observable store notifying SwiftUI views on `@MainActor` whenever the UI language changes.
@MainActor
public final class L10nStore: ObservableObject {
  public static let shared = L10nStore()

  @Published public private(set) var language: AppLanguage
  @Published public private(set) var resolved: ResolvedLanguage

  private init() {
    let choice = L10n.currentChoice
    self.language = choice
    self.resolved = AppLanguage.resolve(choice)
  }

  fileprivate func sync(choice: AppLanguage, resolved: ResolvedLanguage) {
    if self.language != choice { self.language = choice }
    if self.resolved != resolved { self.resolved = resolved }
  }
}

private struct AppLanguageEnvironmentKey: EnvironmentKey {
  static let defaultValue: ResolvedLanguage = L10n.currentLanguage
}

extension EnvironmentValues {
  public var appLanguage: ResolvedLanguage {
    get { self[AppLanguageEnvironmentKey.self] }
    set { self[AppLanguageEnvironmentKey.self] = newValue }
  }
}

/// All localized UI chrome keys.
public enum L10nKey: String, CaseIterable, Sendable {
  // Common
  case ok
  case cancel
  case done
  case close
  case delete
  case copy
  case copied
  case later
  case save
  case load
  case empty
  case synced
  case on
  case off
  case portrait
  case landscape
  case versionBuildFormat

  // App Language Selector
  case settingsLanguage
  case langSystemDefault
  case langSystemDefaultFooter

  // Model Enums (VideoFilter, SyncConflictPolicy, FastForwardMode)
  case filterSharpPixels
  case filterLcdGrid
  case filterCrtScanlines
  case filterSmoothBilinear
  case conflictPolicyAsk
  case conflictPolicyNewestWins
  case conflictPolicyPreferLocal
  case conflictPolicyPreferCloud
  case ffModeHold
  case ffModeToggle

  // Settings Root
  case settingsTitle
  case settingsSectionControls
  case settingsControllers
  case settingsSkins
  case settingsTouchHaptics
  case settingsSectionEmulation
  case settingsAudio
  case settingsVideo
  case settingsCores
  case settingsOnlineMultiplayer
  case settingsSectionDisplay
  case settingsAppIcon
  case settingsConflictBadgeSingle
  case settingsConflictBadgePlural
  case settingsLilSettings
  case settingsAdvanced
  case settingsExperimental
  case settingsSectionFeedback
  case settingsSendFeedback
  case settingsFeedbackEmailNotSet
  case settingsSectionCredits
  case settingsContributors
  case settingsSoftwareLicenses

  // Settings Subviews: Controls
  case controllersConnectedHeader
  case controllersNoneConnected
  case controllersPairFooter
  case controllersShowTouchToggle
  case controllersShowTouchFooter
  case controllersFastForwardHeader
  case controllersFastForwardButton
  case controllersFastForwardSpeed
  case controllersFallbackName

  // Settings Subviews: Skins
  case skinsOpacityTitle
  case skinsOpacityFooter
  case skinsControllerSkinsHeader
  case skinsControllerSkinsFooter
  case skinsRowPortraitFormat
  case skinsRowLandscapeFormat
  case skinsPortraitHeader
  case skinsLandscapeHeader
  case skinsBadgeFormat
  case skinsImportButton
  case skinsResetButton
  case skinsA11yFormat
  case skinsImportNoDocs
  case skinsImportSuccessFormat

  // Settings Subviews: Touch & Haptics
  case hapticsHeader
  case hapticsButtonFeedback
  case hapticsStickFeedback
  case hapticsFooter

  // Settings Subviews: Emulation (Audio, Video, Cores, Online Multiplayer)
  case audioRespectSilent
  case audioRespectSilentFooter
  case audioGameVolume
  case videoFilter
  case videoIntegerScaling
  case videoIntegerScalingFooter
  case coresRegisteredHeader
  case coresExternalCore
  case coresMelonDSRow
  case coresBuiltInFreeBIOS
  case coresMelonDSBIOSTitle
  case multiplayerWFCServer
  case multiplayerWFCFooter

  // Settings Subviews: Delta Sync (Google Drive & WebDAV)
  case syncProviderHeader
  case syncProviderLabel
  case syncConflictsNeedReviewSingle
  case syncConflictsNeedReviewPlural
  case syncChooseDeviceOrDrive
  case syncChooseDeviceOrProviderFormat
  case syncResolve
  case syncConnected
  case syncNotConnected
  case syncSignOut
  case syncSignInWithGoogle
  case syncGoogleDriveFooter
  case syncOAuthClientIdLabel
  case syncRedirectURI
  case syncOAuthSetupHeader
  case syncOAuthSetupFooter
  case syncWebDavServerURL
  case syncWebDavUsername
  case syncWebDavPassword
  case syncWebDavPasswordSavedPlaceholder
  case syncWebDavTestAndSave
  case syncWebDavTesting
  case syncWebDavDisconnect
  case syncWebDavConnectedStatus
  case syncWebDavFooter
  case syncSyncing
  case syncNow
  case syncLastResult
  case syncLastSynced
  case syncAutoSync
  case syncBatterySavesToggle
  case syncSaveStatesToggle
  case syncConflictResolution
  case syncControlsHeader
  case syncControlsFooter
  case syncControlsWebDavFooter

  // Settings Subviews: RetroAchievements, Lil' Settings, Advanced, Credits
  case raUsernamePlaceholder
  case raAccountHeader
  case raHardcoreMode
  case raHardcoreFooter
  case lilAutoResume
  case lilAutoResumeFooter
  case advancedStorageHeader
  case advancedRomsDirectory
  case advancedRomsDirectoryValue
  case advancedTotalGames
  case advancedAboutHeader
  case advancedDeltaVersion
  case advancedGithubFork
  case roleDeveloper
  case rolePauseMenuIcons
  case roleDarkMode
  case roleChrisContributions
  case roleCheatBase
  case roleLocalMultiplayer

  // Experimental Features & Alternate App Icons
  case experimentalTitle
  case experimentalFooter
  case experimentalOptionsHeader
  case altIconsTitle
  case iconSectionGlass
  case iconSectionModern
  case iconSectionClassic
  case iconSectionPatrons
  case iconSectionPatronsButtonPack
  case iconNameDefault
  case iconNamePhotoEditor
  case iconNameBroken
  case iconNameOriginal

  case expAirPlaySkinsName
  case expAirPlaySkinsSummary
  case expShowStatusBarName
  case expShowStatusBarSummary
  case expToastNotificationsName
  case expToastNotificationsSummary
  case expReviewSaveStatesName
  case expReviewSaveStatesSummary
  case expRepairDatabaseName
  case expRepairDatabaseSummary
  case expSkinDebuggingName
  case expSkinDebuggingSummary
  case expReverseScreensName
  case expReverseScreensSummary
  case expShowTouchesName
  case expShowTouchesSummary
  case expMetalName
  case expMetalSummary
  case expLuSummary
  case expLuDetailed
  case expShowWhatsNewName
  case expShowWhatsNewSummary
  case expScreenshotsAlbumName
  case expScreenshotsAlbumSummary
  case expOperatorDeviceSummary
  case expLibraryExportName
  case expLibraryExportSummary
  case expCustomFiltersName
  case expCustomFiltersSummary

  case expOptDuration
  case expOptStateSave
  case expOptStateLoad
  case expOptFastForward
  case expOptShowHitBoxes
  case expOptIgnoreSafeAreas
  case expOptShader

  // DLC Events, WFC Server Details, BIOS Descriptions
  case dlcAuroraTicketName
  case dlcAuroraTicketSummary
  case dlcMysticTicketName
  case dlcMysticTicketSummary
  case dlcOldSeaMapName
  case dlcOldSeaMapSummary
  case dlcEonTicketName
  case dlcEonTicketSummary
  case wfcWiimmfiDetails
  case wfcAltWFCDetails
  case wfcKaeruDetails
  case bios16KBFreeBIOS
  case bios4KBFreeBIOS
  case bios128To512KBOptional
  case bios64KBOptional
  case bios128KBOptional
  case bios240MBOptional

  // Root Alert
  case cannotStartGame

  // Library
  case libraryFavorites
  case libraryExported
  case libraryDeleteConfirmFormat
  case libraryDeleteGame
  case libraryDeleteGameAndSaves
  case librarySettingsConflictsA11y
  case librarySearch
  case libraryImportGamesMenu
  case libraryLinkRomFolder
  case libraryRescan
  case libraryImportGamesA11y
  case libraryContinuePlaying
  case libraryNoResults
  case libraryNoResultsMessageFormat
  case libraryNoGames
  case libraryEmptyFavorites
  case libraryEmptySystem
  case libraryClearSearchA11y
  case ctxPlay
  case ctxResumeAutoSave
  case ctxRemoveFavorite
  case ctxAddFavorite
  case ctxCoverArtworkHeader
  case ctxFetchingCoverToast
  case ctxFetchCoverArtwork
  case ctxChangeCoverArtwork
  case ctxGameSaveHeader
  case ctxImportSaveFile
  case ctxExportSaveFile
  case ctxSaveStatesHeader
  case ctxImportSaveState
  case ctxExportSaveState
  case ctxViewSaveStates
  case toastImportedGames
  case toastSaveImported
  case toastCoverUpdated
  case toastStateImported
  case slotsFilter
  case slotsCompatible
  case slotsIncompatible
  case slotsLoadSaveState
  case slotsExportSvs
  case slotsImportIntoSlot
  case slotsMarkCompatible
  case slotsMarkIncompatible
  case slotsSyncedStatesHeader

  // Pause Menu
  case pauseSaveState
  case pauseLoadState
  case pauseCheatCodes
  case pauseFastForward
  case pauseHoldButtons
  case pauseScreenshot
  case pauseReleasedHeldButtons
  case pauseMoreOptionsA11y
  case pauseHomeA11y
  case pauseResumeA11y
  case pauseSavedToSlotFormat
  case pauseUnableTakeScreenshot
  case pauseScreenshotSavedPhotos
  case pauseScreenshotSavedFiles
  case pauseUnableSaveScreenshot
  case pauseSaveOverwriteFooter
  case pauseLoadCoreTiedFooter
  case pauseUnableSaveState
  case pauseUnableLoadState
  case cheatsNone
  case cheatsNamePlaceholder
  case cheatsCodePlaceholder
  case cheatsFormat
  case cheatsAddButton
  case cheatsDefaultNameFormat
  case cheatsNewSectionHeader
  case holdButtonsInstructions
  case moreLuDefaultTip
  case moreRestartGame
  case moreReverseScreensDS
  case moreButtonMode
  case moreSpeed
  case moreControllerSkinHeaderFormat
  case moreControllerSkinFooterFormat
  case moreFilter
  case moreCoreHeader
  case moreCoreOptions
  case moreCoreOptionsEmpty
  case moreEventsHeader
  case moreAskLuHeader
  case moreAskLuPlaceholderFormat
  case moreAskButton
  case moreAskLuReplyFormat

  // Save Conflict Sheet
  case conflictBackupNote
  case conflictBackupNoteProviderFormat
  case conflictAllResolved
  case conflictTitle
  case conflictCounterA11y
  case conflictDescription
  case conflictDescriptionProviderFormat
  case conflictThisDevice
  case conflictUpdatedByFormat
  case conflictKeepThisDevice
  case conflictUseGoogleDrive
  case conflictUseProviderFormat
  case conflictBatterySaveType
  case conflictSaveStateFallback
  case conflictSaveStateTypeFormat
  case conflictUnknownDate
  case conflictNewerBadge

  // GameScreen / VirtualGamepad / DeltaSkinController
  case gameScreenA11y
  case gameControllerConnected
  case gameDeltaMenu
  case gamepadA11y
  case gamepadFastForwardA11y
  case gamepadPauseMenuA11y

  // Saves, Sync, Emulation, CoreResolver, CoverArt
  case autoSave
  case slotFormat
  case autoSaveWithIdFormat
  case quickSave
  case syncedStateWithIdFormat
  case saveErrGameRunning
  case saveErrEmptyFile
  case saveErrTooLargeFormat
  case saveErrZipArchive
  case saveErrNoSaveYet
  case saveErrVerificationFailed
  case saveErrInvalidStateFormat
  case saveErrWrongSystemFormat
  case saveErrWrongCoreFormat
  case saveErrInvalidSlot
  case saveReasonTruncatedHeader
  case saveReasonBadString
  case saveReasonUnsupportedVersionFormat
  case saveReasonPayloadLengthMismatch

  case syncErrNotSignedIn
  case syncErrMissingClientId
  case syncErrUnauthorized
  case syncErrCancelled
  case syncErrHttpFormat
  case syncErrBadResponseFormat
  case syncErrIoFormat
  case syncErrGameRunningFormat
  case syncErrStaleConflict
  case syncErrFileNotFoundFormat
  case syncErrWebDavNotConfigured
  case syncErrWebDavInvalidURL
  case syncErrWebDavAuthFailedFormat
  case syncErrWebDavHttpFormat
  case syncDetailInvalidWebDavXml
  case syncDetailAuthUrlFailed
  case syncDetailStateMismatch
  case syncDetailMissingAuthCode
  case syncDetailTokenNotJson
  case syncDetailMissingAccessToken
  case syncDetailNonHttpResponse
  case syncDetailAuthSessionFailed
  case syncDetailGameMissingFormat
  case syncDetailLocalBatteryMissing
  case syncDetailInvalidStateId
  case syncDetailLocalStateMissing
  case syncDetailCorruptStatesIndexFormat
  case syncDetailStatesIndexNotArray
  case syncDetailInvalidAbout
  case syncDetailInvalidFolderQuery
  case syncDetailInvalidCreateFolder
  case syncDetailInvalidListChildren
  case syncDetailMissingUploadLocation
  case syncDetailInvalidUploadResponse

  case syncSummaryUploaded
  case syncSummaryDownloaded
  case syncSummaryConflictSingle
  case syncSummaryConflictPlural
  case syncSummaryUpToDate
  case syncSummaryUpToDateCount
  case syncSummarySkipped

  case emuGameReset
  case emuUpdatedCheats
  case emuReversedDSScreens
  case emuStandardDSScreens
  case emuCouldNotWriteSaveFormat
  case emuSavedStateSlotFormat
  case emuSaveFailedFormat
  case emuLoadedStateSlotFormat
  case emuLoadFailedFormat
  case emuLoadedSyncedState

  case coreErrNoCoreFormat
  case coverErrUnreadableImage
}

/// Thread-safe localization lookup and live language switching.
public enum L10n {
  private static let lock = NSLock()
  private static var _choice: AppLanguage = .system
  private static var _resolved: ResolvedLanguage = AppLanguage.resolve(.system)

  public static var currentChoice: AppLanguage {
    lock.withLock { _choice }
  }

  public static var currentLanguage: ResolvedLanguage {
    lock.withLock { _resolved }
  }

  public static func setLanguage(
    _ choice: AppLanguage,
    preferredLanguages: [String] = Locale.preferredLanguages
  ) {
    let resolved = AppLanguage.resolve(choice, preferredLanguages: preferredLanguages)
    lock.withLock {
      _choice = choice
      _resolved = resolved
    }
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        L10nStore.shared.sync(choice: choice, resolved: resolved)
      }
    } else {
      DispatchQueue.main.async {
        L10nStore.shared.sync(choice: choice, resolved: resolved)
      }
    }
  }

  public static func tr(_ key: L10nKey, lang: ResolvedLanguage? = nil) -> String {
    let active = lang ?? currentLanguage
    switch active {
    case .zh: return zhString(key)
    case .en: return enString(key)
    case .ja: return jaString(key)
    }
  }

  public static func tr(
    _ key: L10nKey, lang: ResolvedLanguage? = nil, _ args: CVarArg...
  ) -> String {
    let active = lang ?? currentLanguage
    let format = tr(key, lang: active)
    return String(format: format, locale: active.locale, arguments: args)
  }

  // MARK: - Simplified Chinese (zh)

  private static func zhString(_ key: L10nKey) -> String {
    switch key {
    case .ok: return "确定"
    case .cancel: return "取消"
    case .done: return "完成"
    case .close: return "关闭"
    case .delete: return "删除"
    case .copy: return "复制"
    case .copied: return "已复制"
    case .later: return "稍后"
    case .save: return "保存"
    case .load: return "读取"
    case .empty: return "空"
    case .synced: return "已同步"
    case .on: return "开启"
    case .off: return "关闭"
    case .portrait: return "竖屏"
    case .landscape: return "横屏"
    case .versionBuildFormat: return "%@（内部版本 %@）"

    case .settingsLanguage: return "语言"
    case .langSystemDefault: return "跟随系统"
    case .langSystemDefaultFooter:
      return "“跟随系统”将根据您的 iOS 首选语言自动选择简体中文、日语或英语。"

    case .filterSharpPixels: return "锐利像素"
    case .filterLcdGrid: return "LCD 网格"
    case .filterCrtScanlines: return "CRT 扫描线"
    case .filterSmoothBilinear: return "平滑双线性"
    case .conflictPolicyAsk: return "每次询问"
    case .conflictPolicyNewestWins: return "保留较新版本"
    case .conflictPolicyPreferLocal: return "优先本设备"
    case .conflictPolicyPreferCloud: return "优先云端"
    case .ffModeHold: return "按住快进"
    case .ffModeToggle: return "点击切换"

    case .settingsTitle: return "设置"
    case .settingsSectionControls: return "控制"
    case .settingsControllers: return "手柄"
    case .settingsSkins: return "皮肤"
    case .settingsTouchHaptics: return "触控与触感"
    case .settingsSectionEmulation: return "模拟"
    case .settingsAudio: return "音频"
    case .settingsVideo: return "视频"
    case .settingsCores: return "核心"
    case .settingsOnlineMultiplayer: return "在线多人游戏"
    case .settingsSectionDisplay: return "显示"
    case .settingsAppIcon: return "应用图标"
    case .settingsConflictBadgeSingle: return "%d 个冲突"
    case .settingsConflictBadgePlural: return "%d 个冲突"
    case .settingsLilSettings: return "小设置"
    case .settingsAdvanced: return "高级"
    case .settingsExperimental: return "实验性功能"
    case .settingsSectionFeedback: return "反馈"
    case .settingsSendFeedback: return "发送反馈给 Agent"
    case .settingsFeedbackEmailNotSet: return "未配置"
    case .settingsSectionCredits: return "致谢"
    case .settingsContributors: return "贡献者"
    case .settingsSoftwareLicenses: return "软件许可"

    case .controllersConnectedHeader: return "已连接的手柄"
    case .controllersNoneConnected: return "未连接手柄"
    case .controllersPairFooter:
      return "请在系统“设置”应用中配对 MFi、Xbox、PlayStation 或 Switch 手柄。"
    case .controllersShowTouchToggle: return "连接手柄时显示触控按键"
    case .controllersShowTouchFooter: return "在连接外部手柄时保持手柄皮肤可见。"
    case .controllersFastForwardHeader: return "快进"
    case .controllersFastForwardButton: return "快进按键"
    case .controllersFastForwardSpeed: return "快进速度"
    case .controllersFallbackName: return "游戏手柄"

    case .skinsOpacityTitle: return "手柄皮肤不透明度"
    case .skinsOpacityFooter: return "适用于叠加在游戏画面上的手柄皮肤。"
    case .skinsControllerSkinsHeader: return "手柄皮肤"
    case .skinsControllerSkinsFooter: return "每个主机平台均可单独设置竖屏和横屏手柄皮肤。"
    case .skinsRowPortraitFormat: return "竖屏：%@"
    case .skinsRowLandscapeFormat: return "横屏：%@"
    case .skinsPortraitHeader: return "竖屏皮肤"
    case .skinsLandscapeHeader: return "横屏皮肤"
    case .skinsBadgeFormat: return "铭牌：DELTA · %@"
    case .skinsImportButton: return "导入 .deltaskin…"
    case .skinsResetButton: return "恢复默认皮肤"
    case .skinsA11yFormat: return "%@，%@"
    case .skinsImportNoDocs: return "无法定位 Delta 文档目录。"
    case .skinsImportSuccessFormat: return "已将 %@ 导入至 Skins/%@（%@）。"

    case .hapticsHeader: return "触感反馈"
    case .hapticsButtonFeedback: return "按键反馈"
    case .hapticsStickFeedback: return "摇杆反馈"
    case .hapticsFooter: return "开启后，点击屏幕按键时设备将提供振动反馈。"

    case .audioRespectSilent: return "遵循静音模式"
    case .audioRespectSilentFooter: return "开启后，仅在设备未处于静音状态时播放游戏声音。"
    case .audioGameVolume: return "游戏音量"
    case .videoFilter: return "视频滤镜"
    case .videoIntegerScaling: return "整数倍缩放"
    case .videoIntegerScalingFooter: return "整数倍缩放按整数倍率放大画面，保持像素完全方正。"
    case .coresRegisteredHeader: return "已注册的 Delta 核心"
    case .coresExternalCore: return "外部核心"
    case .coresMelonDSRow: return "Nintendo DS 与 DSi 核心 (melonDS)"
    case .coresBuiltInFreeBIOS: return "内置 FreeBIOS"
    case .coresMelonDSBIOSTitle: return "melonDS BIOS 设置"
    case .multiplayerWFCServer: return "WFC 服务器"
    case .multiplayerWFCFooter:
      return "选择 Delta 在 Nintendo DS 游戏在线联机时使用的第三方 Nintendo WFC 服务器。"

    case .syncProviderHeader: return "同步服务"
    case .syncProviderLabel: return "云存储服务"
    case .syncConflictsNeedReviewSingle: return "%d 个存档冲突需要处理"
    case .syncConflictsNeedReviewPlural: return "%d 个存档冲突需要处理"
    case .syncChooseDeviceOrDrive: return "选择保留本设备版本还是 Google Drive 版本。"
    case .syncChooseDeviceOrProviderFormat: return "选择保留本设备版本还是 %@ 版本。"
    case .syncResolve: return "解决"
    case .syncConnected: return "已连接"
    case .syncNotConnected: return "未连接"
    case .syncSignOut: return "退出登录"
    case .syncSignInWithGoogle: return "使用 Google 登录"
    case .syncGoogleDriveFooter:
      return
        "使用 drive.file 权限将卡带存档 (.srm) 和即时存档 (.svs) 同步到“我的云端硬盘 › Delta Sync”，支持 iOS 与 Android 互通。"
    case .syncOAuthClientIdLabel: return "OAuth 客户端 ID (iOS)"
    case .syncRedirectURI: return "重定向 URI"
    case .syncOAuthSetupHeader: return "GCP OAuth 配置"
    case .syncOAuthSetupFooter:
      return
        "请在 Google Cloud Console 中启用 Google Drive API 并创建 iOS OAuth 2.0 客户端 ID。Delta 使用 PKCE (S256) 与上方显示的反向 DNS 重定向 URI。由于使用 drive.file 权限，您的 iOS 和 Android OAuth 客户端必须位于同一 Google Cloud 项目中，双方设备才能访问彼此的文件。"
    case .syncWebDavServerURL: return "服务器地址"
    case .syncWebDavUsername: return "用户名"
    case .syncWebDavPassword: return "密码"
    case .syncWebDavPasswordSavedPlaceholder: return "留空以保留已保存的密码"
    case .syncWebDavTestAndSave: return "测试并保存"
    case .syncWebDavTesting: return "正在测试连接…"
    case .syncWebDavDisconnect: return "断开连接"
    case .syncWebDavConnectedStatus: return "WebDAV 连接测试成功并已保存。"
    case .syncWebDavFooter:
      return
        "通过 RFC 4918 WebDAV（支持 Cloudflare R2、Nextcloud 等）同步卡带存档 (.srm) 和即时存档 (.svs) 到 Delta Sync 目录，支持 iOS 与 Android 互通。密码仅安全存储在系统钥匙串中。"
    case .syncSyncing: return "正在同步…"
    case .syncNow: return "立即同步"
    case .syncLastResult: return "上次同步结果"
    case .syncLastSynced: return "上次同步时间"
    case .syncAutoSync: return "自动同步"
    case .syncBatterySavesToggle: return "同步卡带存档 (.srm)"
    case .syncSaveStatesToggle: return "同步即时存档 (.svs)"
    case .syncConflictResolution: return "冲突处理方式"
    case .syncControlsHeader: return "同步控制"
    case .syncControlsFooter:
      return
        "选择“每次询问”时，冲突存档会等待您在“本设备”和 Google Drive 之间做出选择。当云端存档覆盖本地已修改的文件时，Delta 会自动在设备上保留 .conflict-*.bak 备份，且绝不会覆盖正在运行中的游戏。"
    case .syncControlsWebDavFooter:
      return
        "选择“每次询问”时，冲突存档会等待您在“本设备”和 WebDAV 之间做出选择。当云端存档覆盖本地已修改的文件时，Delta 会自动在设备上保留 .conflict-*.bak 备份，且绝不会覆盖正在运行中的游戏。"

    case .raUsernamePlaceholder: return "RetroAchievements 用户名"
    case .raAccountHeader: return "账号"
    case .raHardcoreMode: return "硬核模式"
    case .raHardcoreFooter: return "硬核模式会在获取成就时禁用即时存档、金手指和快进功能。"
    case .lilAutoResume: return "从上次离开处继续"
    case .lilAutoResumeFooter: return "启动游戏时自动从自动存档恢复进度。"
    case .advancedStorageHeader: return "存储"
    case .advancedRomsDirectory: return "ROM 目录"
    case .advancedRomsDirectoryValue: return "文件 › Delta › ROMs"
    case .advancedTotalGames: return "游戏总数"
    case .advancedAboutHeader: return "关于"
    case .advancedDeltaVersion: return "Delta 版本"
    case .advancedGithubFork: return "GitHub 分支"
    case .roleDeveloper: return "开发者"
    case .rolePauseMenuIcons: return "暂停菜单图标"
    case .roleDarkMode: return "深色模式"
    case .roleChrisContributions: return "Genesis 皮肤、显示状态栏、游戏截图、轻提示通知"
    case .roleCheatBase: return "金手指数据库"
    case .roleLocalMultiplayer: return "本地多人联机"

    case .experimentalTitle: return "实验性功能"
    case .experimentalFooter: return "实验性功能可能不稳定或尚未完善。"
    case .experimentalOptionsHeader: return "选项"
    case .altIconsTitle: return "更改应用图标"
    case .iconSectionGlass: return "玻璃质感"
    case .iconSectionModern: return "现代"
    case .iconSectionClassic: return "经典"
    case .iconSectionPatrons: return "赞助者专属"
    case .iconSectionPatronsButtonPack: return "赞助者专属 - 按键包"
    case .iconNameDefault: return "默认"
    case .iconNamePhotoEditor: return "照片编辑器"
    case .iconNameBroken: return "破碎"
    case .iconNameOriginal: return "初代"

    case .expAirPlaySkinsName: return "AirPlay 皮肤"
    case .expAirPlaySkinsSummary: return "自定义使用 AirPlay 投屏到电视时的游戏外观。"
    case .expShowStatusBarName: return "显示状态栏"
    case .expShowStatusBarSummary: return "开启后将在游戏过程中显示系统状态栏。"
    case .expToastNotificationsName: return "轻提示通知"
    case .expToastNotificationsSummary: return "在保存游戏或读取即时存档等操作时显示轻提示确认。"
    case .expReviewSaveStatesName: return "检查即时存档"
    case .expReviewSaveStatesSummary: return "检查最近的即时存档，确保它们关联到了正确的游戏。"
    case .expRepairDatabaseName: return "修复数据库"
    case .expRepairDatabaseSummary: return "下次启动应用时修复 Delta 游戏数据库中的无效关联。"
    case .expSkinDebuggingName: return "皮肤调试"
    case .expSkinDebuggingSummary: return "启用便于制作和映射手柄皮肤的调试功能。"
    case .expReverseScreensName: return "翻转手柄皮肤屏幕"
    case .expReverseScreensSummary: return "动态互换手柄皮肤中屏幕的排列顺序，可用于切换 DS 上下屏。"
    case .expShowTouchesName: return "显示触控点"
    case .expShowTouchesSummary: return "在屏幕上可视化显示触摸点，便于录屏和制作教程。"
    case .expMetalName: return "Metal 渲染器"
    case .expMetalSummary: return "使用 Metal 而非 OpenGL ES 渲染游戏。不适用于 N64 游戏。"
    case .expLuSummary: return "向 Lu 提问，获取针对您当前所玩游戏的实用技巧、攻略和趣味知识。"
    case .expLuDetailed: return "Lu 会根据您的问题与偏好学习，为您正在游玩的游戏提供个性化建议。"
    case .expShowWhatsNewName: return "显示更新内容"
    case .expShowWhatsNewSummary: return "开启后将在下次启动时显示“更新内容”页面。"
    case .expScreenshotsAlbumName: return "Delta 截图相簿"
    case .expScreenshotsAlbumSummary: return "将游戏截图保存到专用的“Delta Screenshots”相簿。"
    case .expOperatorDeviceSummary:
      return "启用对 Epilogue Operator 设备的支持，直接从实体卡带游玩游戏。需要重启应用生效。"
    case .expLibraryExportName: return "导出游戏库接口"
    case .expLibraryExportSummary:
      return "允许其他应用通过“delta://gameInfo?scheme=<callerScheme>”URL 请求获取您的游戏库。"
    case .expCustomFiltersName: return "自定义滤镜"
    case .expCustomFiltersSummary: return "使用 Core Image 着色器还原经典 CRT 电视和掌机屏幕质感，或导入自定义着色器文件。"

    case .expOptDuration: return "显示时长"
    case .expOptStateSave: return "保存存档提示"
    case .expOptStateLoad: return "读取存档提示"
    case .expOptFastForward: return "快进提示"
    case .expOptShowHitBoxes: return "显示热区"
    case .expOptIgnoreSafeAreas: return "忽略安全区域"
    case .expOptShader: return "着色器"

    case .dlcAuroraTicketName: return "极光船票（诞生之岛）"
    case .dlcAuroraTicketSummary: return "解锁前往诞生之岛的渡轮，邂逅代欧奇希斯。"
    case .dlcMysticTicketName: return "神秘船票（肚脐岩）"
    case .dlcMysticTicketSummary: return "解锁前往肚脐岩的渡轮，邂逅洛奇亚与凤王。"
    case .dlcOldSeaMapName: return "古航海图（边境孤岛）"
    case .dlcOldSeaMapSummary: return "解锁前往边境孤岛的航程，邂逅梦幻。"
    case .dlcEonTicketName: return "无限船票（南方孤岛）"
    case .dlcEonTicketSummary: return "解锁南方孤岛，捕捉拉帝欧斯或拉帝亚斯。"
    case .wfcWiimmfiDetails: return "最受欢迎的 Nintendo WFC 替代服务器。"
    case .wfcAltWFCDetails: return "由社区维护的 Nintendo DS WFC 服务器。"
    case .wfcKaeruDetails: return "支持 Flipnote Hatena 及经典 DS 联机游戏。"
    case .bios16KBFreeBIOS: return "16 KB（可选 — 已启用内置 FreeBIOS）"
    case .bios4KBFreeBIOS: return "4 KB（可选 — 已启用内置 FreeBIOS）"
    case .bios128To512KBOptional: return "128/256/512 KB（可选）"
    case .bios64KBOptional: return "64 KB（可选）"
    case .bios128KBOptional: return "128 KB（可选）"
    case .bios240MBOptional: return "240 MB（可选）"

    case .cannotStartGame: return "无法启动游戏"

    case .libraryFavorites: return "收藏夹"
    case .libraryExported: return "已导出"
    case .libraryDeleteConfirmFormat: return "删除 %@？"
    case .libraryDeleteGame: return "删除游戏"
    case .libraryDeleteGameAndSaves: return "删除游戏与存档"
    case .librarySettingsConflictsA11y: return "设置，有 %d 个存档冲突需要处理"
    case .librarySearch: return "搜索"
    case .libraryImportGamesMenu: return "导入游戏 (.zip/.gba/.nes/.sfc/.gbc/.nds/.z64)…"
    case .libraryLinkRomFolder: return "关联 ROM 文件夹…"
    case .libraryRescan: return "重新扫描游戏库"
    case .libraryImportGamesA11y: return "导入游戏"
    case .libraryContinuePlaying: return "继续游玩"
    case .libraryNoResults: return "无搜索结果"
    case .libraryNoResultsMessageFormat: return "未找到与“%@”匹配的游戏。"
    case .libraryNoGames: return "暂无游戏"
    case .libraryEmptyFavorites: return "长按任意游戏并选择“添加到收藏夹”。"
    case .libraryEmptySystem:
      return "点击 + 号导入 .zip、.gba、.gb、.gbc、.nes、.sfc、.n64、.nds 或 .md 游戏。"
    case .libraryClearSearchA11y: return "清除搜索"
    case .ctxPlay: return "游玩"
    case .ctxResumeAutoSave: return "从自动存档继续"
    case .ctxRemoveFavorite: return "从收藏夹移除"
    case .ctxAddFavorite: return "添加到收藏夹"
    case .ctxCoverArtworkHeader: return "封面图"
    case .ctxFetchingCoverToast: return "正在获取《%@》的封面…"
    case .ctxFetchCoverArtwork: return "获取封面图"
    case .ctxChangeCoverArtwork: return "更换封面图…"
    case .ctxGameSaveHeader: return "游戏存档 (.sav / .srm)"
    case .ctxImportSaveFile: return "导入存档文件 (.sav/.srm)…"
    case .ctxExportSaveFile: return "导出存档文件 (.sav)…"
    case .ctxSaveStatesHeader: return "即时存档 (.svs / .state)"
    case .ctxImportSaveState: return "导入即时存档…"
    case .ctxExportSaveState: return "导出即时存档…"
    case .ctxViewSaveStates: return "查看即时存档…"
    case .toastImportedGames: return "已导入 %d 款游戏"
    case .toastSaveImported: return "已导入《%@》的存档"
    case .toastCoverUpdated: return "已更新《%@》的封面"
    case .toastStateImported: return "已将即时存档导入至存档槽 %d"
    case .slotsFilter: return "筛选"
    case .slotsCompatible: return "兼容"
    case .slotsIncompatible: return "不兼容"
    case .slotsLoadSaveState: return "读取即时存档"
    case .slotsExportSvs: return "导出 (.svs)…"
    case .slotsImportIntoSlot: return "导入至此存档槽…"
    case .slotsMarkCompatible: return "标记为兼容"
    case .slotsMarkIncompatible: return "标记为不兼容"
    case .slotsSyncedStatesHeader: return "已同步存档"

    case .pauseSaveState: return "保存即时存档"
    case .pauseLoadState: return "读取即时存档"
    case .pauseCheatCodes: return "金手指"
    case .pauseFastForward: return "快进"
    case .pauseHoldButtons: return "按住按键"
    case .pauseScreenshot: return "截屏"
    case .pauseReleasedHeldButtons: return "已松开按住的按键"
    case .pauseMoreOptionsA11y: return "更多选项"
    case .pauseHomeA11y: return "返回主界面"
    case .pauseResumeA11y: return "继续游戏"
    case .pauseSavedToSlotFormat: return "已保存至存档槽 %d"
    case .pauseUnableTakeScreenshot: return "无法截取画面"
    case .pauseScreenshotSavedPhotos: return "截图已保存到“照片”"
    case .pauseScreenshotSavedFiles: return "截图已保存到“文件 › Screenshots”"
    case .pauseUnableSaveScreenshot: return "无法保存截图"
    case .pauseSaveOverwriteFooter: return "保存将覆盖所选存档槽。"
    case .pauseLoadCoreTiedFooter: return "即时存档与创建它的模拟器核心绑定。"
    case .pauseUnableSaveState: return "无法保存即时存档"
    case .pauseUnableLoadState: return "无法读取即时存档"
    case .cheatsNone: return "暂无金手指"
    case .cheatsNamePlaceholder: return "金手指名称（例如：最高分数）"
    case .cheatsCodePlaceholder: return "代码（例如：F008:63）"
    case .cheatsFormat: return "格式"
    case .cheatsAddButton: return "添加金手指"
    case .cheatsDefaultNameFormat: return "金手指 %d"
    case .cheatsNewSectionHeader: return "新建金手指 (Game Genie / GameShark / Action Replay)"
    case .holdButtonsInstructions:
      return "选择需要保持按住的按键。它们将持续处于按下状态，直到您再次点击“按住按键”。"
    case .moreLuDefaultTip:
      return "提示：在暂停菜单中使用“按住按键”，可自动按住 B 键奔跑或按住 A 键连发！"
    case .moreRestartGame: return "重启游戏"
    case .moreReverseScreensDS: return "翻转手柄皮肤屏幕 (DS)"
    case .moreButtonMode: return "按键模式"
    case .moreSpeed: return "速度"
    case .moreControllerSkinHeaderFormat: return "手柄皮肤 (%@)"
    case .moreControllerSkinFooterFormat: return "仅显示 %@ 皮肤，其他主机将保留各自独立的皮肤。"
    case .moreFilter: return "滤镜"
    case .moreCoreHeader: return "核心"
    case .moreCoreOptions: return "核心选项"
    case .moreCoreOptionsEmpty: return "此核心没有可配置选项。"
    case .moreEventsHeader: return "活动"
    case .moreAskLuHeader: return "询问 Lu（实验性 AI 游戏助手）"
    case .moreAskLuPlaceholderFormat: return "向 Lu 询问关于《%@》的问题…"
    case .moreAskButton: return "询问"
    case .moreAskLuReplyFormat:
      return "Lu (%@)：关于《%@》中的“%@”，建议在 Boss 战前保存即时存档，并开启快进（2×–4×）高效练级！"

    case .conflictBackupNote:
      return "选择 Google Drive 时，覆盖前会自动在本地保存 .conflict-*.bak 备份。"
    case .conflictBackupNoteProviderFormat:
      return "选择 %@ 时，覆盖前会自动在本地保存 .conflict-*.bak 备份。"
    case .conflictAllResolved: return "所有冲突已解决"
    case .conflictTitle: return "存档冲突"
    case .conflictCounterA11y: return "第 %d 个冲突，共 %d 个"
    case .conflictDescription: return "本设备与 Google Drive 上存在不同版本的存档。请选择要保留的版本。"
    case .conflictDescriptionProviderFormat: return "本设备与 %@ 上存在不同版本的存档。请选择要保留的版本。"
    case .conflictThisDevice: return "本设备"
    case .conflictUpdatedByFormat: return "更新自 %@"
    case .conflictKeepThisDevice: return "保留本设备版本"
    case .conflictUseGoogleDrive: return "使用 Google Drive 版本"
    case .conflictUseProviderFormat: return "使用 %@ 版本"
    case .conflictBatterySaveType: return "卡带存档 (.srm)"
    case .conflictSaveStateFallback: return "即时存档"
    case .conflictSaveStateTypeFormat: return "即时存档 · %@"
    case .conflictUnknownDate: return "未知日期"
    case .conflictNewerBadge: return "较新"

    case .gameScreenA11y: return "游戏画面"
    case .gameControllerConnected: return "手柄已连接"
    case .gameDeltaMenu: return "Delta 菜单"
    case .gamepadA11y: return "游戏手柄"
    case .gamepadFastForwardA11y: return "快进"
    case .gamepadPauseMenuA11y: return "Delta 暂停菜单"

    case .autoSave: return "自动存档"
    case .slotFormat: return "存档槽 %d"
    case .autoSaveWithIdFormat: return "自动存档 (%@)"
    case .quickSave: return "快速存档"
    case .syncedStateWithIdFormat: return "已同步存档 (%@)"
    case .saveErrGameRunning: return "传输存档前请先关闭正在运行的游戏。"
    case .saveErrEmptyFile: return "所选文件为空。"
    case .saveErrTooLargeFormat: return "所选文件过大（%d 字节，最大 16 MiB）。"
    case .saveErrZipArchive: return "该文件是 ZIP 压缩包，不是原始存档。请先解压 .srm/.sav 文件。"
    case .saveErrNoSaveYet: return "该游戏尚无存档。"
    case .saveErrVerificationFailed: return "写入后无法校验该存档。"
    case .saveErrInvalidStateFormat: return "无效的即时存档：%@。"
    case .saveErrWrongSystemFormat: return "此即时存档属于 %@，而非 %@。"
    case .saveErrWrongCoreFormat: return "此即时存档由 %@ 核心创建，但当前游戏使用 %@。"
    case .saveErrInvalidSlot: return "无效的存档槽。"
    case .saveReasonTruncatedHeader: return "文件头不完整"
    case .saveReasonBadString: return "字符串格式错误"
    case .saveReasonUnsupportedVersionFormat: return "不支持的版本 %u"
    case .saveReasonPayloadLengthMismatch: return "数据长度不匹配"

    case .syncErrNotSignedIn: return "Google Drive 未连接。"
    case .syncErrMissingClientId: return "请先输入您的 Google iOS OAuth 客户端 ID。"
    case .syncErrUnauthorized: return "Google Drive 授权已过期或被撤销，请重新登录。"
    case .syncErrCancelled: return "已取消 Google 登录。"
    case .syncErrHttpFormat: return "Google Drive 错误 (%d)：%@"
    case .syncErrBadResponseFormat: return "Google Drive 返回异常响应：%@"
    case .syncErrIoFormat: return "本地文件错误：%@"
    case .syncErrGameRunningFormat: return "应用 Google Drive 存档前请先关闭《%@》。"
    case .syncErrStaleConflict: return "自检测到此冲突以来，Google Drive 上的副本已发生变化。请重新同步以查看最新版本。"
    case .syncErrFileNotFoundFormat: return "云端文件未找到：%@"
    case .syncErrWebDavNotConfigured: return "WebDAV 尚未配置或未连接。"
    case .syncErrWebDavInvalidURL: return "请输入有效的 http:// 或 https:// WebDAV 服务器地址。"
    case .syncErrWebDavAuthFailedFormat: return "WebDAV 身份验证失败 (HTTP %d)，请检查用户名和密码。"
    case .syncErrWebDavHttpFormat: return "WebDAV 错误 (HTTP %d)：%@"
    case .syncDetailInvalidWebDavXml: return "无效的 WebDAV XML 响应"
    case .syncDetailAuthUrlFailed: return "无法构造 OAuth 授权链接"
    case .syncDetailStateMismatch: return "OAuth state 不匹配"
    case .syncDetailMissingAuthCode: return "重定向中缺少授权码"
    case .syncDetailTokenNotJson: return "令牌响应不是有效的 JSON 对象"
    case .syncDetailMissingAccessToken: return "令牌响应缺少 access_token"
    case .syncDetailNonHttpResponse: return "非 HTTP 响应"
    case .syncDetailAuthSessionFailed: return "无法启动身份验证会话"
    case .syncDetailGameMissingFormat: return "游戏“%@”已不在您的游戏库中。"
    case .syncDetailLocalBatteryMissing: return "本地卡带存档文件缺失。"
    case .syncDetailInvalidStateId: return "无效的即时存档标识符。"
    case .syncDetailLocalStateMissing: return "本地即时存档文件缺失。"
    case .syncDetailCorruptStatesIndexFormat: return "states_index.json 已损坏：%@"
    case .syncDetailStatesIndexNotArray: return "states_index.json 不是 JSON 数组"
    case .syncDetailInvalidAbout: return "无效的账号信息响应"
    case .syncDetailInvalidFolderQuery: return "无效的文件夹查询响应"
    case .syncDetailInvalidCreateFolder: return "无效的创建文件夹响应"
    case .syncDetailInvalidListChildren: return "无效的目录列表响应"
    case .syncDetailMissingUploadLocation: return "缺少断点续传 Location 响应头"
    case .syncDetailInvalidUploadResponse: return "无效的上传响应"

    case .syncSummaryUploaded: return "已上传 %d"
    case .syncSummaryDownloaded: return "已下载 %d"
    case .syncSummaryConflictSingle: return "%d 个冲突"
    case .syncSummaryConflictPlural: return "%d 个冲突"
    case .syncSummaryUpToDate: return "已是最新"
    case .syncSummaryUpToDateCount: return "%d 项已是最新"
    case .syncSummarySkipped: return "已跳过 %d"

    case .emuGameReset: return "游戏已重置"
    case .emuUpdatedCheats: return "已更新 %d 条启用中的金手指"
    case .emuReversedDSScreens: return "已翻转 DS 屏幕"
    case .emuStandardDSScreens: return "已恢复标准 DS 屏幕"
    case .emuCouldNotWriteSaveFormat: return "无法写入存档：%@"
    case .emuSavedStateSlotFormat: return "已将即时存档保存至存档槽 %d"
    case .emuSaveFailedFormat: return "保存失败：%@"
    case .emuLoadedStateSlotFormat: return "已从存档槽 %d 读取即时存档"
    case .emuLoadFailedFormat: return "读取失败：%@"
    case .emuLoadedSyncedState: return "已读取同步存档"

    case .coreErrNoCoreFormat:
      return "未安装 %@ 的核心。请将已签名的 libretro 核心 (%@) 添加至应用的 Frameworks 或 Documents/Cores 文件夹。"
    case .coverErrUnreadableImage: return "所选文件不是受支持的图片格式。"
    }
  }

  // MARK: - English (en)

  private static func enString(_ key: L10nKey) -> String {
    switch key {
    case .ok: return "OK"
    case .cancel: return "Cancel"
    case .done: return "Done"
    case .close: return "Close"
    case .delete: return "Delete"
    case .copy: return "Copy"
    case .copied: return "Copied"
    case .later: return "Later"
    case .save: return "Save"
    case .load: return "Load"
    case .empty: return "Empty"
    case .synced: return "Synced"
    case .on: return "On"
    case .off: return "Off"
    case .portrait: return "Portrait"
    case .landscape: return "Landscape"
    case .versionBuildFormat: return "%@ (Build %@)"

    case .settingsLanguage: return "Language"
    case .langSystemDefault: return "System Default"
    case .langSystemDefaultFooter:
      return
        "System Default follows your iOS preferred language (Simplified Chinese, Japanese, or English)."

    case .filterSharpPixels: return "Sharp Pixels"
    case .filterLcdGrid: return "LCD Grid"
    case .filterCrtScanlines: return "CRT Scanlines"
    case .filterSmoothBilinear: return "Smooth Bilinear"
    case .conflictPolicyAsk: return "Ask Every Time"
    case .conflictPolicyNewestWins: return "Newest Wins"
    case .conflictPolicyPreferLocal: return "Prefer Device"
    case .conflictPolicyPreferCloud: return "Prefer Cloud"
    case .ffModeHold: return "Hold to Fast-Forward"
    case .ffModeToggle: return "Tap to Toggle"

    case .settingsTitle: return "Settings"
    case .settingsSectionControls: return "Controls"
    case .settingsControllers: return "Controllers"
    case .settingsSkins: return "Skins"
    case .settingsTouchHaptics: return "Touch & Haptics"
    case .settingsSectionEmulation: return "Emulation"
    case .settingsAudio: return "Audio"
    case .settingsVideo: return "Video"
    case .settingsCores: return "Cores"
    case .settingsOnlineMultiplayer: return "Online Multiplayer"
    case .settingsSectionDisplay: return "Display"
    case .settingsAppIcon: return "App Icon"
    case .settingsConflictBadgeSingle: return "%d Conflict"
    case .settingsConflictBadgePlural: return "%d Conflicts"
    case .settingsLilSettings: return "Lil’ Settings"
    case .settingsAdvanced: return "Advanced"
    case .settingsExperimental: return "Experimental"
    case .settingsSectionFeedback: return "Feedback"
    case .settingsSendFeedback: return "Send Feedback to Agent"
    case .settingsFeedbackEmailNotSet: return "Not Set"
    case .settingsSectionCredits: return "Credits"
    case .settingsContributors: return "Contributors"
    case .settingsSoftwareLicenses: return "Software Licenses"

    case .controllersConnectedHeader: return "Connected Controllers"
    case .controllersNoneConnected: return "No Controllers Connected"
    case .controllersPairFooter:
      return "Pair MFi, Xbox, PlayStation or Switch controllers in the Settings app."
    case .controllersShowTouchToggle: return "Show Touch Controls with Controller"
    case .controllersShowTouchFooter:
      return "Keep the controller skin visible while an external controller is connected."
    case .controllersFastForwardHeader: return "Fast Forward"
    case .controllersFastForwardButton: return "Fast-Forward Button"
    case .controllersFastForwardSpeed: return "Fast-Forward Speed"
    case .controllersFallbackName: return "Game Controller"

    case .skinsOpacityTitle: return "Controller Skin Opacity"
    case .skinsOpacityFooter: return "Applies to controller skins shown over the game screen."
    case .skinsControllerSkinsHeader: return "Controller Skins"
    case .skinsControllerSkinsFooter:
      return "Each system has its own portrait and landscape controller skin."
    case .skinsRowPortraitFormat: return "Portrait: %@"
    case .skinsRowLandscapeFormat: return "Landscape: %@"
    case .skinsPortraitHeader: return "Portrait Skin"
    case .skinsLandscapeHeader: return "Landscape Skin"
    case .skinsBadgeFormat: return "Badge: DELTA · %@"
    case .skinsImportButton: return "Import .deltaskin…"
    case .skinsResetButton: return "Reset to Default Skin"
    case .skinsA11yFormat: return "%@, %@"
    case .skinsImportNoDocs: return "Unable to locate the Delta documents folder."
    case .skinsImportSuccessFormat: return "Imported %@ into Skins/%@ for %@."

    case .hapticsHeader: return "Haptics"
    case .hapticsButtonFeedback: return "Button Feedback"
    case .hapticsStickFeedback: return "Control Stick Feedback"
    case .hapticsFooter:
      return "When enabled, your device will vibrate in response to touch screen controls."

    case .audioRespectSilent: return "Respect Silent Mode"
    case .audioRespectSilentFooter:
      return "When enabled, Delta will only play game audio if your device isn't silenced."
    case .audioGameVolume: return "Game Volume"
    case .videoFilter: return "Video Filter"
    case .videoIntegerScaling: return "Integer Scaling"
    case .videoIntegerScalingFooter:
      return "Integer scaling keeps pixels perfectly square by scaling the game in whole steps."
    case .coresRegisteredHeader: return "Registered Delta Cores"
    case .coresExternalCore: return "External Core"
    case .coresMelonDSRow: return "Nintendo DS & DSi Core (melonDS)"
    case .coresBuiltInFreeBIOS: return "Built-in FreeBIOS"
    case .coresMelonDSBIOSTitle: return "melonDS BIOS Settings"
    case .multiplayerWFCServer: return "WFC Server"
    case .multiplayerWFCFooter:
      return
        "Choose the 3rd-party Nintendo WFC server Delta should use for online play in Nintendo DS games."

    case .syncProviderHeader: return "Sync Provider"
    case .syncProviderLabel: return "Cloud Provider"
    case .syncConflictsNeedReviewSingle: return "%d save conflict needs review"
    case .syncConflictsNeedReviewPlural: return "%d save conflicts need review"
    case .syncChooseDeviceOrDrive: return "Choose whether to keep this device or Google Drive."
    case .syncChooseDeviceOrProviderFormat: return "Choose whether to keep this device or %@."
    case .syncResolve: return "Resolve"
    case .syncConnected: return "Connected"
    case .syncNotConnected: return "Not Connected"
    case .syncSignOut: return "Sign Out"
    case .syncSignInWithGoogle: return "Sign In with Google"
    case .syncGoogleDriveFooter:
      return
        "Syncs battery saves (.srm) and save states (.svs) to My Drive › Delta Sync across iOS and Android using the drive.file scope."
    case .syncOAuthClientIdLabel: return "OAuth Client ID (iOS)"
    case .syncRedirectURI: return "Redirect URI"
    case .syncOAuthSetupHeader: return "GCP OAuth Setup"
    case .syncOAuthSetupFooter:
      return
        "Create an iOS OAuth 2.0 Client ID in Google Cloud Console with the Google Drive API enabled. Delta uses PKCE (S256) with the reverse-DNS Redirect URI shown above. Because of the drive.file scope, your iOS and Android OAuth clients must be in the same Google Cloud project so both devices can see each other’s files."
    case .syncWebDavServerURL: return "Server URL"
    case .syncWebDavUsername: return "Username"
    case .syncWebDavPassword: return "Password"
    case .syncWebDavPasswordSavedPlaceholder: return "Leave blank to keep saved password"
    case .syncWebDavTestAndSave: return "Test & Save"
    case .syncWebDavTesting: return "Testing Connection…"
    case .syncWebDavDisconnect: return "Disconnect"
    case .syncWebDavConnectedStatus: return "WebDAV connection verified and saved."
    case .syncWebDavFooter:
      return
        "Syncs battery saves (.srm) and save states (.svs) to Delta Sync over RFC 4918 WebDAV (Cloudflare R2, Nextcloud, etc.) across iOS and Android. Your password is stored securely in the Keychain."
    case .syncSyncing: return "Syncing…"
    case .syncNow: return "Sync Now"
    case .syncLastResult: return "Last Result"
    case .syncLastSynced: return "Last Synced"
    case .syncAutoSync: return "Auto-Sync"
    case .syncBatterySavesToggle: return "Sync Battery Saves (.srm)"
    case .syncSaveStatesToggle: return "Sync Save States (.svs)"
    case .syncConflictResolution: return "Conflict Resolution"
    case .syncControlsHeader: return "Sync Controls"
    case .syncControlsFooter:
      return
        "With Ask Every Time, conflicting saves wait for you to choose between this device and Google Drive. Whenever cloud saves overwrite modified local files, Delta automatically keeps a .conflict-*.bak backup on device and never overwrites a currently running game."
    case .syncControlsWebDavFooter:
      return
        "With Ask Every Time, conflicting saves wait for you to choose between this device and WebDAV. Whenever cloud saves overwrite modified local files, Delta automatically keeps a .conflict-*.bak backup on device and never overwrites a currently running game."

    case .raUsernamePlaceholder: return "RetroAchievements Username"
    case .raAccountHeader: return "Account"
    case .raHardcoreMode: return "Hardcore Mode"
    case .raHardcoreFooter:
      return
        "Hardcore mode disables save states, cheats and fast forward while earning achievements."
    case .lilAutoResume: return "Resume Where I Left Off"
    case .lilAutoResumeFooter:
      return "Automatically resume from the auto save when launching a game."
    case .advancedStorageHeader: return "Storage"
    case .advancedRomsDirectory: return "ROMs Directory"
    case .advancedRomsDirectoryValue: return "Files › Delta › ROMs"
    case .advancedTotalGames: return "Total Games"
    case .advancedAboutHeader: return "About"
    case .advancedDeltaVersion: return "Delta Version"
    case .advancedGithubFork: return "GitHub Fork"
    case .roleDeveloper: return "Developer"
    case .rolePauseMenuIcons: return "Pause Menu Icons"
    case .roleDarkMode: return "Dark Mode"
    case .roleChrisContributions:
      return "Genesis Skin, Show Status Bar, Game Screenshots, Toast Notifications"
    case .roleCheatBase: return "CheatBase"
    case .roleLocalMultiplayer: return "Local Multiplayer"

    case .experimentalTitle: return "Experimental Features"
    case .experimentalFooter: return "Experimental features may be unstable or incomplete."
    case .experimentalOptionsHeader: return "Options"
    case .altIconsTitle: return "Change App Icon"
    case .iconSectionGlass: return "Glass"
    case .iconSectionModern: return "Modern"
    case .iconSectionClassic: return "Classic"
    case .iconSectionPatrons: return "Patrons"
    case .iconSectionPatronsButtonPack: return "Patrons - Button Pack"
    case .iconNameDefault: return "Default"
    case .iconNamePhotoEditor: return "Photo Editor"
    case .iconNameBroken: return "Broken"
    case .iconNameOriginal: return "Original"

    case .expAirPlaySkinsName: return "AirPlay Skins"
    case .expAirPlaySkinsSummary:
      return "Customize the appearance of games when AirPlaying to your TV."
    case .expShowStatusBarName: return "Show Status Bar"
    case .expShowStatusBarSummary: return "Enable to show the Status Bar during gameplay."
    case .expToastNotificationsName: return "Toast Notifications"
    case .expToastNotificationsSummary:
      return
        "Show toast notifications as a confirmation for various actions, such as saving your game or loading a save state."
    case .expReviewSaveStatesName: return "Review Save States"
    case .expReviewSaveStatesSummary:
      return "Review recent Save States to make sure they are associated with the correct game."
    case .expRepairDatabaseName: return "Repair Database"
    case .expRepairDatabaseSummary:
      return "Repair invalid relationships in Delta's game database on next app launch."
    case .expSkinDebuggingName: return "Skin Debugging"
    case .expSkinDebuggingSummary: return "Enable features useful for mapping controller skins."
    case .expReverseScreensName: return "Reverse Controller Skin Screens"
    case .expReverseScreensSummary:
      return
        "Dynamically reverse the order of screen inputFrames in controller skins. Can be used to “flip” between DS screens."
    case .expShowTouchesName: return "Show Touches"
    case .expShowTouchesSummary:
      return "Visually show touches. Useful for screen recordings and tutorials."
    case .expMetalName: return "Metal Renderer"
    case .expMetalSummary:
      return "Use Metal to render games instead of OpenGL ES. Does not apply to N64 games."
    case .expLuSummary:
      return
        "Ask Lu questions about your games to receive helpful tips, strategies, and interesting facts tailored to the games you're playing."
    case .expLuDetailed:
      return
        "Lu learns from your questions and preferences to provide personalized advice for the games you're playing."
    case .expShowWhatsNewName: return "Show What’s New"
    case .expShowWhatsNewSummary: return "Enable this to show What’s New on next launch."
    case .expScreenshotsAlbumName: return "Delta Screenshots Album"
    case .expScreenshotsAlbumSummary:
      return "Save game screenshots to dedicated “Delta Screenshots” album."
    case .expOperatorDeviceSummary:
      return
        "Enable support for Epilogue Operator devices to play games directly from cartridges. Requires an app restart to take effect."
    case .expLibraryExportName: return "Library Export"
    case .expLibraryExportSummary:
      return
        "Allow other apps to fetch your game library via the “delta://gameInfo?scheme=<callerScheme>” URL request."
    case .expCustomFiltersName: return "Custom Filters"
    case .expCustomFiltersSummary:
      return
        "Recreate the look of original CRT TVs and handheld screens with Core Image shaders, or import your own shader files."

    case .expOptDuration: return "Duration"
    case .expOptStateSave: return "State Save"
    case .expOptStateLoad: return "State Load"
    case .expOptFastForward: return "Fast Forward"
    case .expOptShowHitBoxes: return "Show Hit Boxes"
    case .expOptIgnoreSafeAreas: return "Ignore Safe Areas"
    case .expOptShader: return "Shader"

    case .dlcAuroraTicketName: return "Aurora Ticket (Birth Island)"
    case .dlcAuroraTicketSummary: return "Unlocks the ferry to Birth Island to encounter Deoxys."
    case .dlcMysticTicketName: return "Mystic Ticket (Navel Rock)"
    case .dlcMysticTicketSummary:
      return "Unlocks the ferry to Navel Rock to encounter Lugia and Ho-Oh."
    case .dlcOldSeaMapName: return "Old Sea Map (Faraway Island)"
    case .dlcOldSeaMapSummary: return "Unlocks travel to Faraway Island to encounter Mew."
    case .dlcEonTicketName: return "Eon Ticket (Southern Island)"
    case .dlcEonTicketSummary: return "Unlocks Southern Island to catch Latios or Latias."
    case .wfcWiimmfiDetails: return "Most popular Nintendo WFC replacement server."
    case .wfcAltWFCDetails: return "Community-hosted Nintendo DS WFC server."
    case .wfcKaeruDetails: return "Supports Flipnote Hatena and classic DS Wi-Fi games."
    case .bios16KBFreeBIOS: return "16 KB (Optional — Built-in FreeBIOS active)"
    case .bios4KBFreeBIOS: return "4 KB (Optional — Built-in FreeBIOS active)"
    case .bios128To512KBOptional: return "128/256/512 KB (Optional)"
    case .bios64KBOptional: return "64 KB (Optional)"
    case .bios128KBOptional: return "128 KB (Optional)"
    case .bios240MBOptional: return "240 MB (Optional)"

    case .cannotStartGame: return "Cannot Start Game"

    case .libraryFavorites: return "Favorites"
    case .libraryExported: return "Exported"
    case .libraryDeleteConfirmFormat: return "Delete %@?"
    case .libraryDeleteGame: return "Delete Game"
    case .libraryDeleteGameAndSaves: return "Delete Game and Saves"
    case .librarySettingsConflictsA11y: return "Settings, %d save conflicts need review"
    case .librarySearch: return "Search"
    case .libraryImportGamesMenu: return "Import Games (.zip/.gba/.nes/.sfc/.gbc/.nds/.z64)…"
    case .libraryLinkRomFolder: return "Link ROM Folder…"
    case .libraryRescan: return "Rescan Library"
    case .libraryImportGamesA11y: return "Import Games"
    case .libraryContinuePlaying: return "Continue Playing"
    case .libraryNoResults: return "No Results"
    case .libraryNoResultsMessageFormat: return "No games match “%@”."
    case .libraryNoGames: return "No Games"
    case .libraryEmptyFavorites: return "Long-press a game and choose Add to Favorites."
    case .libraryEmptySystem:
      return "Tap + to import .zip, .gba, .gb, .gbc, .nes, .sfc, .n64, .nds or .md games."
    case .libraryClearSearchA11y: return "Clear Search"
    case .ctxPlay: return "Play"
    case .ctxResumeAutoSave: return "Resume Auto Save"
    case .ctxRemoveFavorite: return "Remove from Favorites"
    case .ctxAddFavorite: return "Add to Favorites"
    case .ctxCoverArtworkHeader: return "Cover Artwork"
    case .ctxFetchingCoverToast: return "Fetching cover for %@…"
    case .ctxFetchCoverArtwork: return "Fetch Cover Artwork"
    case .ctxChangeCoverArtwork: return "Change Cover Artwork…"
    case .ctxGameSaveHeader: return "Game Save (.sav / .srm)"
    case .ctxImportSaveFile: return "Import Save File (.sav/.srm)…"
    case .ctxExportSaveFile: return "Export Save File (.sav)…"
    case .ctxSaveStatesHeader: return "Save States (.svs / .state)"
    case .ctxImportSaveState: return "Import Save State…"
    case .ctxExportSaveState: return "Export Save State…"
    case .ctxViewSaveStates: return "View Save States…"
    case .toastImportedGames: return "Imported %d game(s)"
    case .toastSaveImported: return "Save imported for %@"
    case .toastCoverUpdated: return "Cover updated for %@"
    case .toastStateImported: return "Save State imported into Slot %d"
    case .slotsFilter: return "Filter"
    case .slotsCompatible: return "Compatible"
    case .slotsIncompatible: return "Incompatible"
    case .slotsLoadSaveState: return "Load Save State"
    case .slotsExportSvs: return "Export (.svs)…"
    case .slotsImportIntoSlot: return "Import into Slot…"
    case .slotsMarkCompatible: return "Mark as Compatible"
    case .slotsMarkIncompatible: return "Mark as Incompatible"
    case .slotsSyncedStatesHeader: return "Synced States"

    case .pauseSaveState: return "Save State"
    case .pauseLoadState: return "Load State"
    case .pauseCheatCodes: return "Cheat Codes"
    case .pauseFastForward: return "Fast Forward"
    case .pauseHoldButtons: return "Hold Buttons"
    case .pauseScreenshot: return "Screenshot"
    case .pauseReleasedHeldButtons: return "Released Held Buttons"
    case .pauseMoreOptionsA11y: return "More Options"
    case .pauseHomeA11y: return "Home"
    case .pauseResumeA11y: return "Resume"
    case .pauseSavedToSlotFormat: return "Saved to Slot %d"
    case .pauseUnableTakeScreenshot: return "Unable to Take Screenshot"
    case .pauseScreenshotSavedPhotos: return "Screenshot Saved to Photos"
    case .pauseScreenshotSavedFiles: return "Screenshot Saved to Files › Screenshots"
    case .pauseUnableSaveScreenshot: return "Unable to Save Screenshot"
    case .pauseSaveOverwriteFooter: return "Saving overwrites the selected slot."
    case .pauseLoadCoreTiedFooter: return "Save states are tied to the core that created them."
    case .pauseUnableSaveState: return "Unable to Save State"
    case .pauseUnableLoadState: return "Unable to Load State"
    case .cheatsNone: return "No Cheats"
    case .cheatsNamePlaceholder: return "Cheat Name (e.g. Max Score)"
    case .cheatsCodePlaceholder: return "Code (e.g. F008:63)"
    case .cheatsFormat: return "Format"
    case .cheatsAddButton: return "Add Cheat"
    case .cheatsDefaultNameFormat: return "Cheat %d"
    case .cheatsNewSectionHeader: return "New Cheat (Game Genie / GameShark / Action Replay)"
    case .holdButtonsInstructions:
      return "Select the buttons to hold. They stay pressed until you tap Hold Buttons again."
    case .moreLuDefaultTip:
      return
        "Tip: Use Hold Buttons in the Pause Menu to auto-hold B for running or A for rapid fire!"
    case .moreRestartGame: return "Restart Game"
    case .moreReverseScreensDS: return "Reverse Controller Skin Screens (DS)"
    case .moreButtonMode: return "Button Mode"
    case .moreSpeed: return "Speed"
    case .moreControllerSkinHeaderFormat: return "Controller Skin (%@)"
    case .moreControllerSkinFooterFormat:
      return "Only %@ skins are shown. Other systems keep their own skins."
    case .moreFilter: return "Filter"
    case .moreCoreHeader: return "Core"
    case .moreCoreOptions: return "Core Options"
    case .moreCoreOptionsEmpty: return "This core has no options."
    case .moreEventsHeader: return "Events"
    case .moreAskLuHeader: return "Ask Lu (Experimental AI Game Assistant)"
    case .moreAskLuPlaceholderFormat: return "Ask Lu about %@…"
    case .moreAskButton: return "Ask"
    case .moreAskLuReplyFormat:
      return
        "Lu (%@): In %@, for “%@”, use Save States before boss rooms and toggle Fast Forward (2×–4×) to grind quickly!"

    case .conflictBackupNote:
      return
        "Choosing Google Drive automatically saves a local .conflict-*.bak backup before overwriting."
    case .conflictBackupNoteProviderFormat:
      return
        "Choosing %@ automatically saves a local .conflict-*.bak backup before overwriting."
    case .conflictAllResolved: return "All Conflicts Resolved"
    case .conflictTitle: return "Save Conflict"
    case .conflictCounterA11y: return "Conflict %d of %d"
    case .conflictDescription:
      return
        "Both this device and Google Drive have different versions of this save. Choose which version to keep."
    case .conflictDescriptionProviderFormat:
      return
        "Both this device and %@ have different versions of this save. Choose which version to keep."
    case .conflictThisDevice: return "This Device"
    case .conflictUpdatedByFormat: return "Updated by %@"
    case .conflictKeepThisDevice: return "Keep This Device"
    case .conflictUseGoogleDrive: return "Use Google Drive"
    case .conflictUseProviderFormat: return "Use %@"
    case .conflictBatterySaveType: return "Battery Save (.srm)"
    case .conflictSaveStateFallback: return "Save State"
    case .conflictSaveStateTypeFormat: return "Save State · %@"
    case .conflictUnknownDate: return "Unknown date"
    case .conflictNewerBadge: return "Newer"

    case .gameScreenA11y: return "Game screen"
    case .gameControllerConnected: return "Controller connected"
    case .gameDeltaMenu: return "Delta Menu"
    case .gamepadA11y: return "Game controller"
    case .gamepadFastForwardA11y: return "Fast forward"
    case .gamepadPauseMenuA11y: return "Delta Pause Menu"

    case .autoSave: return "Auto Save"
    case .slotFormat: return "Slot %d"
    case .autoSaveWithIdFormat: return "Auto Save (%@)"
    case .quickSave: return "Quick Save"
    case .syncedStateWithIdFormat: return "Synced State (%@)"
    case .saveErrGameRunning: return "Close the running game before transferring saves."
    case .saveErrEmptyFile: return "The selected file is empty."
    case .saveErrTooLargeFormat: return "The selected file is too large (%d bytes, max 16 MiB)."
    case .saveErrZipArchive:
      return "That file is a ZIP archive, not a raw save. Extract the .srm/.sav first."
    case .saveErrNoSaveYet: return "This game has no save yet."
    case .saveErrVerificationFailed: return "The save could not be verified after writing."
    case .saveErrInvalidStateFormat: return "Not a valid save state: %@."
    case .saveErrWrongSystemFormat: return "This save state is for %@, not %@."
    case .saveErrWrongCoreFormat:
      return "This save state was made with core %@, but this game uses %@."
    case .saveErrInvalidSlot: return "Invalid save slot."
    case .saveReasonTruncatedHeader: return "truncated header"
    case .saveReasonBadString: return "bad string"
    case .saveReasonUnsupportedVersionFormat: return "unsupported version %u"
    case .saveReasonPayloadLengthMismatch: return "payload length mismatch"

    case .syncErrNotSignedIn: return "Google Drive is not connected."
    case .syncErrMissingClientId: return "Enter your Google iOS OAuth Client ID first."
    case .syncErrUnauthorized:
      return "Google Drive authorization expired or was revoked. Please sign in again."
    case .syncErrCancelled: return "Google Sign-In was cancelled."
    case .syncErrHttpFormat: return "Google Drive error (%d): %@"
    case .syncErrBadResponseFormat: return "Unexpected Google Drive response: %@"
    case .syncErrIoFormat: return "Local file error: %@"
    case .syncErrGameRunningFormat: return "Close %@ before applying the Google Drive save."
    case .syncErrStaleConflict:
      return
        "The Google Drive copy changed since this conflict was detected. Sync again to review the latest version."
    case .syncErrFileNotFoundFormat: return "Cloud file not found: %@"
    case .syncErrWebDavNotConfigured: return "WebDAV is not connected."
    case .syncErrWebDavInvalidURL: return "Enter a valid http:// or https:// WebDAV server URL."
    case .syncErrWebDavAuthFailedFormat:
      return "WebDAV authentication failed (HTTP %d). Check your username and password."
    case .syncErrWebDavHttpFormat: return "WebDAV error (HTTP %d): %@"
    case .syncDetailInvalidWebDavXml: return "Invalid WebDAV XML response"
    case .syncDetailAuthUrlFailed: return "Failed to construct OAuth authorization URL"
    case .syncDetailStateMismatch: return "OAuth state mismatch"
    case .syncDetailMissingAuthCode: return "Missing authorization code in redirect"
    case .syncDetailTokenNotJson: return "Token response is not a JSON object"
    case .syncDetailMissingAccessToken: return "Token response missing access_token"
    case .syncDetailNonHttpResponse: return "Non-HTTP response"
    case .syncDetailAuthSessionFailed: return "Failed to start authentication session"
    case .syncDetailGameMissingFormat: return "Game \"%@\" is no longer in your library."
    case .syncDetailLocalBatteryMissing: return "Local battery save file is missing."
    case .syncDetailInvalidStateId: return "Invalid save state identifier."
    case .syncDetailLocalStateMissing: return "Local save state file is missing."
    case .syncDetailCorruptStatesIndexFormat: return "Corrupt states_index.json: %@"
    case .syncDetailStatesIndexNotArray: return "states_index.json is not a JSON array"
    case .syncDetailInvalidAbout: return "Invalid about response"
    case .syncDetailInvalidFolderQuery: return "Invalid folder query response"
    case .syncDetailInvalidCreateFolder: return "Invalid createFolder response"
    case .syncDetailInvalidListChildren: return "Invalid listChildren response"
    case .syncDetailMissingUploadLocation: return "Missing resumable upload Location header"
    case .syncDetailInvalidUploadResponse: return "Invalid upload response"

    case .syncSummaryUploaded: return "Uploaded %d"
    case .syncSummaryDownloaded: return "Downloaded %d"
    case .syncSummaryConflictSingle: return "%d conflict"
    case .syncSummaryConflictPlural: return "%d conflicts"
    case .syncSummaryUpToDate: return "Up to date"
    case .syncSummaryUpToDateCount: return "%d up to date"
    case .syncSummarySkipped: return "Skipped %d"

    case .emuGameReset: return "Game reset"
    case .emuUpdatedCheats: return "Updated %d active cheat(s)"
    case .emuReversedDSScreens: return "Reversed DS screens"
    case .emuStandardDSScreens: return "Standard DS screens"
    case .emuCouldNotWriteSaveFormat: return "Could not write save: %@"
    case .emuSavedStateSlotFormat: return "Saved State to Slot %d"
    case .emuSaveFailedFormat: return "Save failed: %@"
    case .emuLoadedStateSlotFormat: return "Loaded State from Slot %d"
    case .emuLoadFailedFormat: return "Load failed: %@"
    case .emuLoadedSyncedState: return "Loaded Synced State"

    case .coreErrNoCoreFormat:
      return
        "No core installed for %@. Add a signed libretro core (%@) to the app's Frameworks or Documents/Cores folder."
    case .coverErrUnreadableImage: return "The selected file is not a supported image."
    }
  }

  // MARK: - Japanese (ja)

  private static func jaString(_ key: L10nKey) -> String {
    switch key {
    case .ok: return "OK"
    case .cancel: return "キャンセル"
    case .done: return "完了"
    case .close: return "閉じる"
    case .delete: return "削除"
    case .copy: return "コピー"
    case .copied: return "コピー済み"
    case .later: return "後で"
    case .save: return "保存"
    case .load: return "読み込み"
    case .empty: return "空き"
    case .synced: return "同期済み"
    case .on: return "オン"
    case .off: return "オフ"
    case .portrait: return "縦向き"
    case .landscape: return "横向き"
    case .versionBuildFormat: return "%@（ビルド %@）"

    case .settingsLanguage: return "言語"
    case .langSystemDefault: return "システムに従う"
    case .langSystemDefaultFooter:
      return "「システムに従う」は、iOS の優先言語に応じて簡体字中国語、日本語、英語を自動で選択します。"

    case .filterSharpPixels: return "シャープピクセル"
    case .filterLcdGrid: return "LCD グリッド"
    case .filterCrtScanlines: return "CRT スキャンライン"
    case .filterSmoothBilinear: return "スムーズバイリニア"
    case .conflictPolicyAsk: return "毎回確認"
    case .conflictPolicyNewestWins: return "新しい方を優先"
    case .conflictPolicyPreferLocal: return "このデバイスを優先"
    case .conflictPolicyPreferCloud: return "クラウドを優先"
    case .ffModeHold: return "長押しで早送り"
    case .ffModeToggle: return "タップで切替"

    case .settingsTitle: return "設定"
    case .settingsSectionControls: return "コントロール"
    case .settingsControllers: return "コントローラー"
    case .settingsSkins: return "スキン"
    case .settingsTouchHaptics: return "タッチと触覚"
    case .settingsSectionEmulation: return "エミュレーション"
    case .settingsAudio: return "オーディオ"
    case .settingsVideo: return "ビデオ"
    case .settingsCores: return "コア"
    case .settingsOnlineMultiplayer: return "オンラインマルチプレイ"
    case .settingsSectionDisplay: return "表示"
    case .settingsAppIcon: return "アプリアイコン"
    case .settingsConflictBadgeSingle: return "%d 件の競合"
    case .settingsConflictBadgePlural: return "%d 件の競合"
    case .settingsLilSettings: return "ちょっとした設定"
    case .settingsAdvanced: return "詳細設定"
    case .settingsExperimental: return "実験的機能"
    case .settingsSectionFeedback: return "フィードバック"
    case .settingsSendFeedback: return "Agent へフィードバックを送信"
    case .settingsFeedbackEmailNotSet: return "未設定"
    case .settingsSectionCredits: return "クレジット"
    case .settingsContributors: return "貢献者"
    case .settingsSoftwareLicenses: return "ソフトウェアライセンス"

    case .controllersConnectedHeader: return "接続済みコントローラー"
    case .controllersNoneConnected: return "コントローラー未接続"
    case .controllersPairFooter:
      return "MFi、Xbox、PlayStation、または Switch コントローラーは iOS の「設定」アプリでペアリングしてください。"
    case .controllersShowTouchToggle: return "コントローラー接続時もタッチ操作を表示"
    case .controllersShowTouchFooter: return "外部コントローラーの接続中もコントローラースキンを表示したままにします。"
    case .controllersFastForwardHeader: return "早送り"
    case .controllersFastForwardButton: return "早送りボタン"
    case .controllersFastForwardSpeed: return "早送り速度"
    case .controllersFallbackName: return "ゲームコントローラー"

    case .skinsOpacityTitle: return "コントローラースキンの不透明度"
    case .skinsOpacityFooter: return "ゲーム画面の上に表示されるコントローラースキンに適用されます。"
    case .skinsControllerSkinsHeader: return "コントローラースキン"
    case .skinsControllerSkinsFooter: return "各機種ごとに縦向き・横向きのコントローラースキンを設定できます。"
    case .skinsRowPortraitFormat: return "縦向き：%@"
    case .skinsRowLandscapeFormat: return "横向き：%@"
    case .skinsPortraitHeader: return "縦向きスキン"
    case .skinsLandscapeHeader: return "横向きスキン"
    case .skinsBadgeFormat: return "バッジ：DELTA · %@"
    case .skinsImportButton: return ".deltaskin をインポート…"
    case .skinsResetButton: return "デフォルトスキンに戻す"
    case .skinsA11yFormat: return "%@、%@"
    case .skinsImportNoDocs: return "Delta の書類フォルダが見つかりません。"
    case .skinsImportSuccessFormat: return "%@ を Skins/%@（%@ 用）にインポートしました。"

    case .hapticsHeader: return "触覚フィードバック"
    case .hapticsButtonFeedback: return "ボタンフィードバック"
    case .hapticsStickFeedback: return "コントロールスティックフィードバック"
    case .hapticsFooter: return "オンにすると、タッチ操作に応じてデバイスが振動します。"

    case .audioRespectSilent: return "消音モードに従う"
    case .audioRespectSilentFooter: return "オンにすると、デバイスが消音モードでない場合のみゲーム音声を再生します。"
    case .audioGameVolume: return "ゲーム音量"
    case .videoFilter: return "ビデオフィルター"
    case .videoIntegerScaling: return "整数スケーリング"
    case .videoIntegerScalingFooter: return "整数スケーリングは画面を整数倍で拡大し、ピクセルを正確な正方形に保ちます。"
    case .coresRegisteredHeader: return "登録済み Delta コア"
    case .coresExternalCore: return "外部コア"
    case .coresMelonDSRow: return "Nintendo DS & DSi コア (melonDS)"
    case .coresBuiltInFreeBIOS: return "内蔵 FreeBIOS"
    case .coresMelonDSBIOSTitle: return "melonDS BIOS 設定"
    case .multiplayerWFCServer: return "WFC サーバー"
    case .multiplayerWFCFooter:
      return "Nintendo DS ゲームのオンラインプレイで Delta が使用するサードパーティ製 Nintendo WFC サーバーを選択します。"

    case .syncProviderHeader: return "同期プロバイダー"
    case .syncProviderLabel: return "クラウドサービス"
    case .syncConflictsNeedReviewSingle: return "%d 件のセーブ競合の確認が必要です"
    case .syncConflictsNeedReviewPlural: return "%d 件のセーブ競合の確認が必要です"
    case .syncChooseDeviceOrDrive: return "このデバイスと Google Drive のどちらを保持するか選択してください。"
    case .syncChooseDeviceOrProviderFormat: return "このデバイスと %@ のどちらを保持するか選択してください。"
    case .syncResolve: return "解決"
    case .syncConnected: return "接続済み"
    case .syncNotConnected: return "未接続"
    case .syncSignOut: return "サインアウト"
    case .syncSignInWithGoogle: return "Google でサインイン"
    case .syncGoogleDriveFooter:
      return
        "drive.file スコープを使用して、バッテリーセーブ (.srm) とステートセーブ (.svs) をマイドライブ › Delta Sync に iOS / Android 間で同期します。"
    case .syncOAuthClientIdLabel: return "OAuth クライアント ID (iOS)"
    case .syncRedirectURI: return "リダイレクト URI"
    case .syncOAuthSetupHeader: return "GCP OAuth 設定"
    case .syncOAuthSetupFooter:
      return
        "Google Cloud Console で Google Drive API を有効にし、iOS 用 OAuth 2.0 クライアント ID を作成してください。Delta は PKCE (S256) と上記のリバース DNS リダイレクト URI を使用します。drive.file スコープの制約により、両端末で互いのファイルを参照するには iOS と Android の OAuth クライアントを同じ Google Cloud プロジェクトに配置する必要があります。"
    case .syncWebDavServerURL: return "サーバー URL"
    case .syncWebDavUsername: return "ユーザー名"
    case .syncWebDavPassword: return "パスワード"
    case .syncWebDavPasswordSavedPlaceholder: return "空欄のままにすると保存済みのパスワードを維持"
    case .syncWebDavTestAndSave: return "接続テストして保存"
    case .syncWebDavTesting: return "接続をテスト中…"
    case .syncWebDavDisconnect: return "接続を解除"
    case .syncWebDavConnectedStatus: return "WebDAV の接続を確認し、設定を保存しました。"
    case .syncWebDavFooter:
      return
        "RFC 4918 WebDAV（Cloudflare R2、Nextcloud など）経由で、バッテリーセーブ (.srm) とステートセーブ (.svs) を Delta Sync フォルダに iOS / Android 間で同期します。パスワードはキーチェーンに安全に保存されます。"
    case .syncSyncing: return "同期中…"
    case .syncNow: return "今すぐ同期"
    case .syncLastResult: return "前回の結果"
    case .syncLastSynced: return "前回の同期"
    case .syncAutoSync: return "自動同期"
    case .syncBatterySavesToggle: return "バッテリーセーブを同期 (.srm)"
    case .syncSaveStatesToggle: return "ステートセーブを同期 (.svs)"
    case .syncConflictResolution: return "競合の解決方法"
    case .syncControlsHeader: return "同期コントロール"
    case .syncControlsFooter:
      return
        "「毎回確認」では、競合が発生した際にこのデバイスと Google Drive のどちらを保持するか選択できます。クラウドセーブで変更済みのローカルファイルを上書きする際は .conflict-*.bak バックアップを自動保存し、実行中のゲームを上書きすることはありません。"
    case .syncControlsWebDavFooter:
      return
        "「毎回確認」では、競合が発生した際にこのデバイスと WebDAV のどちらを保持するか選択できます。クラウドセーブで変更済みのローカルファイルを上書きする際は .conflict-*.bak バックアップを自動保存し、実行中のゲームを上書きすることはありません。"

    case .raUsernamePlaceholder: return "RetroAchievements ユーザー名"
    case .raAccountHeader: return "アカウント"
    case .raHardcoreMode: return "ハードコアモード"
    case .raHardcoreFooter: return "ハードコアモードでは、実績の獲得中にステートセーブ、チート、早送りが無効になります。"
    case .lilAutoResume: return "前回の続きから再開"
    case .lilAutoResumeFooter: return "ゲーム起動時にオートセーブから自動で再開します。"
    case .advancedStorageHeader: return "ストレージ"
    case .advancedRomsDirectory: return "ROM フォルダ"
    case .advancedRomsDirectoryValue: return "ファイル › Delta › ROMs"
    case .advancedTotalGames: return "ゲーム総数"
    case .advancedAboutHeader: return "このアプリについて"
    case .advancedDeltaVersion: return "Delta バージョン"
    case .advancedGithubFork: return "GitHub フォーク"
    case .roleDeveloper: return "開発者"
    case .rolePauseMenuIcons: return "ポーズメニューアイコン"
    case .roleDarkMode: return "ダークモード"
    case .roleChrisContributions: return "Genesis スキン、ステータスバー表示、ゲームスクリーンショット、トースト通知"
    case .roleCheatBase: return "CheatBase"
    case .roleLocalMultiplayer: return "ローカルマルチプレイ"

    case .experimentalTitle: return "実験的機能"
    case .experimentalFooter: return "実験的機能は不安定または未完成の場合があります。"
    case .experimentalOptionsHeader: return "オプション"
    case .altIconsTitle: return "アプリアイコンを変更"
    case .iconSectionGlass: return "グラス"
    case .iconSectionModern: return "モダン"
    case .iconSectionClassic: return "クラシック"
    case .iconSectionPatrons: return "パトロン"
    case .iconSectionPatronsButtonPack: return "パトロン - ボタンパック"
    case .iconNameDefault: return "デフォルト"
    case .iconNamePhotoEditor: return "写真エディタ"
    case .iconNameBroken: return "ブロークン"
    case .iconNameOriginal: return "オリジナル"

    case .expAirPlaySkinsName: return "AirPlay スキン"
    case .expAirPlaySkinsSummary: return "テレビへ AirPlay 出力する際のゲーム表示をカスタマイズします。"
    case .expShowStatusBarName: return "ステータスバーを表示"
    case .expShowStatusBarSummary: return "オンにするとプレイ中にステータスバーを表示します。"
    case .expToastNotificationsName: return "トースト通知"
    case .expToastNotificationsSummary: return "ゲームの保存やステート読込などの操作時に確認用トースト通知を表示します。"
    case .expReviewSaveStatesName: return "ステートセーブを確認"
    case .expReviewSaveStatesSummary: return "最近のステートセーブが正しいゲームに紐付いているか確認します。"
    case .expRepairDatabaseName: return "データベースを修復"
    case .expRepairDatabaseSummary: return "次回起動時に Delta のゲームデータベース内の不正な関連を修復します。"
    case .expSkinDebuggingName: return "スキンデバッグ"
    case .expSkinDebuggingSummary: return "コントローラースキンのマッピング作業に役立つ機能を有効にします。"
    case .expReverseScreensName: return "コントローラースキン画面を反転"
    case .expReverseScreensSummary: return "コントローラースキンの画面順序を動的に入れ替えます。DS の上下画面切替に使えます。"
    case .expShowTouchesName: return "タッチを表示"
    case .expShowTouchesSummary: return "タッチ位置を視覚的に表示します。画面録画やチュートリアルに便利です。"
    case .expMetalName: return "Metal レンダラー"
    case .expMetalSummary: return "OpenGL ES の代わりに Metal でゲームを描画します。N64 ゲームには適用されません。"
    case .expLuSummary: return "プレイ中のゲームに合わせて、攻略のヒントや豆知識を Lu に質問できます。"
    case .expLuDetailed: return "Lu はあなたの質問や好みを学習し、プレイ中のゲームに合ったアドバイスを提供します。"
    case .expShowWhatsNewName: return "新機能を表示"
    case .expShowWhatsNewSummary: return "オンにすると次回起動時に新機能画面を表示します。"
    case .expScreenshotsAlbumName: return "Delta スクリーンショットアルバム"
    case .expScreenshotsAlbumSummary: return "ゲームのスクリーンショットを専用の「Delta Screenshots」アルバムに保存します。"
    case .expOperatorDeviceSummary:
      return "Epilogue Operator デバイスを有効にし、カートリッジから直接ゲームをプレイします。反映にはアプリの再起動が必要です。"
    case .expLibraryExportName: return "ライブラリエクスポート"
    case .expLibraryExportSummary:
      return "他アプリが「delta://gameInfo?scheme=<callerScheme>」URL リクエストでゲームライブラリを取得できるようにします。"
    case .expCustomFiltersName: return "カスタムフィルター"
    case .expCustomFiltersSummary:
      return "Core Image シェーダーで CRT テレビや携帯ゲーム機の画面を再現したり、独自のシェーダーファイルをインポートします。"

    case .expOptDuration: return "表示時間"
    case .expOptStateSave: return "ステート保存"
    case .expOptStateLoad: return "ステート読込"
    case .expOptFastForward: return "早送り"
    case .expOptShowHitBoxes: return "ヒットボックス表示"
    case .expOptIgnoreSafeAreas: return "セーフエリアを無視"
    case .expOptShader: return "シェーダー"

    case .dlcAuroraTicketName: return "オーロラチケット（たんじょうのしま）"
    case .dlcAuroraTicketSummary: return "たんじょうのしま行きの船を解放し、デオキシスと出会えます。"
    case .dlcMysticTicketName: return "しんぴのチケット（へそのいわ）"
    case .dlcMysticTicketSummary: return "へそのいわ行きの船を解放し、ルギアとホウオウと出会えます。"
    case .dlcOldSeaMapName: return "ふるびたかいず（さいはてのことう）"
    case .dlcOldSeaMapSummary: return "さいはてのことうへの航路を解放し、ミュウと出会えます。"
    case .dlcEonTicketName: return "むげんのチケット（みなみのことう）"
    case .dlcEonTicketSummary: return "みなみのことうを解放し、ラティオスまたはラティアスを捕まえられます。"
    case .wfcWiimmfiDetails: return "最も利用者の多い Nintendo WFC 代替サーバーです。"
    case .wfcAltWFCDetails: return "コミュニティ運営の Nintendo DS WFC サーバーです。"
    case .wfcKaeruDetails: return "うごくメモ帳シアターや定番 DS Wi-Fi ゲームに対応しています。"
    case .bios16KBFreeBIOS: return "16 KB（任意 — 内蔵 FreeBIOS が有効）"
    case .bios4KBFreeBIOS: return "4 KB（任意 — 内蔵 FreeBIOS が有効）"
    case .bios128To512KBOptional: return "128/256/512 KB（任意）"
    case .bios64KBOptional: return "64 KB（任意）"
    case .bios128KBOptional: return "128 KB（任意）"
    case .bios240MBOptional: return "240 MB（任意）"

    case .cannotStartGame: return "ゲームを起動できません"

    case .libraryFavorites: return "お気に入り"
    case .libraryExported: return "エクスポートしました"
    case .libraryDeleteConfirmFormat: return "%@ を削除しますか？"
    case .libraryDeleteGame: return "ゲームを削除"
    case .libraryDeleteGameAndSaves: return "ゲームとセーブデータを削除"
    case .librarySettingsConflictsA11y: return "設定、%d 件のセーブ競合の確認が必要です"
    case .librarySearch: return "検索"
    case .libraryImportGamesMenu: return "ゲームをインポート (.zip/.gba/.nes/.sfc/.gbc/.nds/.z64)…"
    case .libraryLinkRomFolder: return "ROM フォルダをリンク…"
    case .libraryRescan: return "ライブラリを再スキャン"
    case .libraryImportGamesA11y: return "ゲームをインポート"
    case .libraryContinuePlaying: return "プレイを再開"
    case .libraryNoResults: return "結果なし"
    case .libraryNoResultsMessageFormat: return "「%@」に一致するゲームはありません。"
    case .libraryNoGames: return "ゲームがありません"
    case .libraryEmptyFavorites: return "ゲームを長押しして「お気に入りに追加」を選択してください。"
    case .libraryEmptySystem:
      return "+ をタップして .zip、.gba、.gb、.gbc、.nes、.sfc、.n64、.nds、または .md のゲームをインポートしてください。"
    case .libraryClearSearchA11y: return "検索をクリア"
    case .ctxPlay: return "プレイ"
    case .ctxResumeAutoSave: return "オートセーブから再開"
    case .ctxRemoveFavorite: return "お気に入りから削除"
    case .ctxAddFavorite: return "お気に入りに追加"
    case .ctxCoverArtworkHeader: return "カバーアート"
    case .ctxFetchingCoverToast: return "「%@」のカバーを取得中…"
    case .ctxFetchCoverArtwork: return "カバーアートを取得"
    case .ctxChangeCoverArtwork: return "カバーアートを変更…"
    case .ctxGameSaveHeader: return "ゲームセーブ (.sav / .srm)"
    case .ctxImportSaveFile: return "セーブファイルをインポート (.sav/.srm)…"
    case .ctxExportSaveFile: return "セーブファイルをエクスポート (.sav)…"
    case .ctxSaveStatesHeader: return "ステートセーブ (.svs / .state)"
    case .ctxImportSaveState: return "ステートセーブをインポート…"
    case .ctxExportSaveState: return "ステートセーブをエクスポート…"
    case .ctxViewSaveStates: return "ステートセーブを表示…"
    case .toastImportedGames: return "%d 件のゲームをインポートしました"
    case .toastSaveImported: return "「%@」のセーブをインポートしました"
    case .toastCoverUpdated: return "「%@」のカバーを更新しました"
    case .toastStateImported: return "ステートセーブをスロット %d にインポートしました"
    case .slotsFilter: return "フィルター"
    case .slotsCompatible: return "互換あり"
    case .slotsIncompatible: return "互換なし"
    case .slotsLoadSaveState: return "ステートセーブを読み込む"
    case .slotsExportSvs: return "エクスポート (.svs)…"
    case .slotsImportIntoSlot: return "スロットにインポート…"
    case .slotsMarkCompatible: return "互換ありとしてマーク"
    case .slotsMarkIncompatible: return "互換なしとしてマーク"
    case .slotsSyncedStatesHeader: return "同期済みステート"

    case .pauseSaveState: return "ステート保存"
    case .pauseLoadState: return "ステート読込"
    case .pauseCheatCodes: return "チートコード"
    case .pauseFastForward: return "早送り"
    case .pauseHoldButtons: return "ボタン長押し"
    case .pauseScreenshot: return "スクリーンショット"
    case .pauseReleasedHeldButtons: return "長押しボタンを解除しました"
    case .pauseMoreOptionsA11y: return "その他のオプション"
    case .pauseHomeA11y: return "ホーム"
    case .pauseResumeA11y: return "再開"
    case .pauseSavedToSlotFormat: return "スロット %d に保存しました"
    case .pauseUnableTakeScreenshot: return "スクリーンショットを撮影できません"
    case .pauseScreenshotSavedPhotos: return "スクリーンショットを「写真」に保存しました"
    case .pauseScreenshotSavedFiles: return "スクリーンショットを「ファイル › Screenshots」に保存しました"
    case .pauseUnableSaveScreenshot: return "スクリーンショットを保存できません"
    case .pauseSaveOverwriteFooter: return "保存すると選択したスロットが上書きされます。"
    case .pauseLoadCoreTiedFooter: return "ステートセーブは作成したコアに紐付いています。"
    case .pauseUnableSaveState: return "ステートを保存できません"
    case .pauseUnableLoadState: return "ステートを読み込めません"
    case .cheatsNone: return "チートはありません"
    case .cheatsNamePlaceholder: return "チート名（例：最大スコア）"
    case .cheatsCodePlaceholder: return "コード（例：F008:63）"
    case .cheatsFormat: return "形式"
    case .cheatsAddButton: return "チートを追加"
    case .cheatsDefaultNameFormat: return "チート %d"
    case .cheatsNewSectionHeader: return "新規チート (Game Genie / GameShark / Action Replay)"
    case .holdButtonsInstructions:
      return "長押しするボタンを選択してください。もう一度「ボタン長押し」をタップするまで押された状態が維持されます。"
    case .moreLuDefaultTip:
      return "ヒント：ポーズメニューの「ボタン長押し」を使うと、B ボタンのダッシュや A ボタンの連射を自動で維持できます！"
    case .moreRestartGame: return "ゲームを再起動"
    case .moreReverseScreensDS: return "コントローラースキン画面を反転 (DS)"
    case .moreButtonMode: return "ボタンモード"
    case .moreSpeed: return "速度"
    case .moreControllerSkinHeaderFormat: return "コントローラースキン (%@)"
    case .moreControllerSkinFooterFormat: return "%@ のスキンのみ表示されます。他の機種のスキンはそのまま維持されます。"
    case .moreFilter: return "フィルター"
    case .moreCoreHeader: return "コア"
    case .moreCoreOptions: return "コアオプション"
    case .moreCoreOptionsEmpty: return "このコアに設定可能なオプションはありません。"
    case .moreEventsHeader: return "イベント"
    case .moreAskLuHeader: return "Lu に質問（実験的 AI ゲームアシスタント）"
    case .moreAskLuPlaceholderFormat: return "「%@」について Lu に質問…"
    case .moreAskButton: return "質問"
    case .moreAskLuReplyFormat:
      return "Lu (%@)：「%@」での「%@」については、ボス戦の前にステート保存を使い、早送り（2×〜4×）で効率よく進めましょう！"

    case .conflictBackupNote:
      return "Google Drive を選択すると、上書き前に自動でローカルに .conflict-*.bak バックアップを保存します。"
    case .conflictBackupNoteProviderFormat:
      return "%@ を選択すると、上書き前に自動でローカルに .conflict-*.bak バックアップを保存します。"
    case .conflictAllResolved: return "すべての競合を解決しました"
    case .conflictTitle: return "セーブの競合"
    case .conflictCounterA11y: return "競合 %d / %d 件"
    case .conflictDescription:
      return "このデバイスと Google Drive に異なるバージョンのセーブがあります。保持するバージョンを選択してください。"
    case .conflictDescriptionProviderFormat:
      return "このデバイスと %@ に異なるバージョンのセーブがあります。保持するバージョンを選択してください。"
    case .conflictThisDevice: return "このデバイス"
    case .conflictUpdatedByFormat: return "%@ で更新"
    case .conflictKeepThisDevice: return "このデバイスを保持"
    case .conflictUseGoogleDrive: return "Google Drive を使用"
    case .conflictUseProviderFormat: return "%@ を使用"
    case .conflictBatterySaveType: return "バッテリーセーブ (.srm)"
    case .conflictSaveStateFallback: return "ステートセーブ"
    case .conflictSaveStateTypeFormat: return "ステートセーブ · %@"
    case .conflictUnknownDate: return "日時不明"
    case .conflictNewerBadge: return "新しい"

    case .gameScreenA11y: return "ゲーム画面"
    case .gameControllerConnected: return "コントローラー接続済み"
    case .gameDeltaMenu: return "Delta メニュー"
    case .gamepadA11y: return "ゲームコントローラー"
    case .gamepadFastForwardA11y: return "早送り"
    case .gamepadPauseMenuA11y: return "Delta ポーズメニュー"

    case .autoSave: return "オートセーブ"
    case .slotFormat: return "スロット %d"
    case .autoSaveWithIdFormat: return "オートセーブ (%@)"
    case .quickSave: return "クイックセーブ"
    case .syncedStateWithIdFormat: return "同期済みステート (%@)"
    case .saveErrGameRunning: return "セーブを転送する前に実行中のゲームを終了してください。"
    case .saveErrEmptyFile: return "選択したファイルは空です。"
    case .saveErrTooLargeFormat: return "選択したファイルが大きすぎます（%d バイト、上限 16 MiB）。"
    case .saveErrZipArchive: return "このファイルは生セーブではなく ZIP アーカイブです。先に .srm/.sav を展開してください。"
    case .saveErrNoSaveYet: return "このゲームにはまだセーブがありません。"
    case .saveErrVerificationFailed: return "書き込み後のセーブ検証に失敗しました。"
    case .saveErrInvalidStateFormat: return "有効なステートセーブではありません：%@。"
    case .saveErrWrongSystemFormat: return "このステートセーブは %@ 用であり、%@ 用ではありません。"
    case .saveErrWrongCoreFormat: return "このステートセーブはコア %@ で作成されましたが、現在のゲームは %@ を使用しています。"
    case .saveErrInvalidSlot: return "無効なセーブスロットです。"
    case .saveReasonTruncatedHeader: return "ヘッダーが不完全です"
    case .saveReasonBadString: return "不正な文字列"
    case .saveReasonUnsupportedVersionFormat: return "未対応のバージョン %u"
    case .saveReasonPayloadLengthMismatch: return "データ長が一致しません"

    case .syncErrNotSignedIn: return "Google Drive に接続されていません。"
    case .syncErrMissingClientId: return "先に Google iOS OAuth クライアント ID を入力してください。"
    case .syncErrUnauthorized: return "Google Drive の認証が期限切れまたは取り消されました。再度サインインしてください。"
    case .syncErrCancelled: return "Google サインインがキャンセルされました。"
    case .syncErrHttpFormat: return "Google Drive エラー (%d)：%@"
    case .syncErrBadResponseFormat: return "予期しない Google Drive 応答：%@"
    case .syncErrIoFormat: return "ローカルファイルエラー：%@"
    case .syncErrGameRunningFormat: return "Google Drive のセーブを適用する前に「%@」を終了してください。"
    case .syncErrStaleConflict:
      return "競合の検出後に Google Drive 側のファイルが更新されました。最新バージョンを確認するため再度同期してください。"
    case .syncErrFileNotFoundFormat: return "クラウドファイルが見つかりません：%@"
    case .syncErrWebDavNotConfigured: return "WebDAV に接続されていません。"
    case .syncErrWebDavInvalidURL: return "有効な http:// または https:// の WebDAV サーバー URL を入力してください。"
    case .syncErrWebDavAuthFailedFormat:
      return "WebDAV の認証に失敗しました (HTTP %d)。ユーザー名とパスワードを確認してください。"
    case .syncErrWebDavHttpFormat: return "WebDAV エラー (HTTP %d)：%@"
    case .syncDetailInvalidWebDavXml: return "無効な WebDAV XML 応答"
    case .syncDetailAuthUrlFailed: return "OAuth 認証 URL の生成に失敗しました"
    case .syncDetailStateMismatch: return "OAuth state が一致しません"
    case .syncDetailMissingAuthCode: return "リダイレクトに認証コードが含まれていません"
    case .syncDetailTokenNotJson: return "トークン応答が有効な JSON オブジェクトではありません"
    case .syncDetailMissingAccessToken: return "トークン応答に access_token がありません"
    case .syncDetailNonHttpResponse: return "非 HTTP 応答"
    case .syncDetailAuthSessionFailed: return "認証セッションを開始できませんでした"
    case .syncDetailGameMissingFormat: return "ゲーム「%@」はライブラリに存在しません。"
    case .syncDetailLocalBatteryMissing: return "ローカルのバッテリーセーブファイルが見つかりません。"
    case .syncDetailInvalidStateId: return "無効なステートセーブ識別子です。"
    case .syncDetailLocalStateMissing: return "ローカルのステートセーブファイルが見つかりません。"
    case .syncDetailCorruptStatesIndexFormat: return "states_index.json が破損しています：%@"
    case .syncDetailStatesIndexNotArray: return "states_index.json が JSON 配列ではありません"
    case .syncDetailInvalidAbout: return "アカウント情報の応答が無効です"
    case .syncDetailInvalidFolderQuery: return "フォルダ検索の応答が無効です"
    case .syncDetailInvalidCreateFolder: return "フォルダ作成の応答が無効です"
    case .syncDetailInvalidListChildren: return "一覧取得の応答が無効です"
    case .syncDetailMissingUploadLocation: return "再開可能アップロードの Location ヘッダーがありません"
    case .syncDetailInvalidUploadResponse: return "アップロード応答が無効です"

    case .syncSummaryUploaded: return "アップロード %d"
    case .syncSummaryDownloaded: return "ダウンロード %d"
    case .syncSummaryConflictSingle: return "%d 件の競合"
    case .syncSummaryConflictPlural: return "%d 件の競合"
    case .syncSummaryUpToDate: return "最新です"
    case .syncSummaryUpToDateCount: return "%d 件最新"
    case .syncSummarySkipped: return "スキップ %d"

    case .emuGameReset: return "ゲームをリセットしました"
    case .emuUpdatedCheats: return "%d 件の有効なチートを更新しました"
    case .emuReversedDSScreens: return "DS 画面を反転しました"
    case .emuStandardDSScreens: return "標準の DS 画面に戻しました"
    case .emuCouldNotWriteSaveFormat: return "セーブを書き込めませんでした：%@"
    case .emuSavedStateSlotFormat: return "スロット %d にステートを保存しました"
    case .emuSaveFailedFormat: return "保存に失敗しました：%@"
    case .emuLoadedStateSlotFormat: return "スロット %d からステートを読み込みました"
    case .emuLoadFailedFormat: return "読み込みに失敗しました：%@"
    case .emuLoadedSyncedState: return "同期済みステートを読み込みました"

    case .coreErrNoCoreFormat:
      return
        "%@ 用のコアがインストールされていません。署名済みの libretro コア (%@) をアプリの Frameworks または Documents/Cores フォルダに追加してください。"
    case .coverErrUnreadableImage: return "選択したファイルは対応していない画像形式です。"
    }
  }
}
