// Copyright 2026 Google LLC

import SwiftUI
import UIKit

/// Interactive two-choice save conflict resolver presented when Google Drive sync detects
/// conflicting local and cloud saves under the `.ask` ("Ask Every Time") policy.
struct SaveConflictSheet: View {
  @ObservedObject var syncManager: GoogleDriveSyncManager
  @ObservedObject private var l10n = L10nStore.shared
  @Environment(\.dismiss) private var dismiss

  @State private var resolvedInSession: Int = 0
  @State private var activeChoice: SyncConflictChoice?

  private var currentConflict: SyncConflict? {
    syncManager.pendingConflicts.first
  }

  private var totalCount: Int {
    resolvedInSession + syncManager.pendingConflicts.count
  }

  private var currentNumber: Int {
    min(resolvedInSession + 1, max(totalCount, 1))
  }

  private var isResolving: Bool {
    syncManager.resolvingConflictID != nil || activeChoice != nil
  }

  var body: some View {
    NavigationStack {
      Group {
        if let conflict = currentConflict {
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              headerSection(for: conflict)
              comparisonCards(for: conflict)

              if let error = syncManager.conflictResolutionError, !error.isEmpty {
                errorBanner(error)
              }

              actionButtons(for: conflict)

              Text(
                L10n.tr(
                  .conflictBackupNoteProviderFormat, lang: l10n.resolved,
                  syncManager.activeProviderDisplayName)
              )
              .font(.caption)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
              .frame(maxWidth: .infinity)
              .padding(.top, 2)
            }
            .padding(20)
          }
        } else {
          VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 44))
              .foregroundStyle(.green)
            Text(L10n.tr(.conflictAllResolved, lang: l10n.resolved))
              .font(.headline)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle(L10n.tr(.conflictTitle, lang: l10n.resolved))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          if totalCount > 0 && currentConflict != nil {
            Text("\(currentNumber) / \(totalCount)")
              .font(.caption.weight(.semibold).monospacedDigit())
              .foregroundStyle(.secondary)
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(Color.secondary.opacity(0.16), in: Capsule())
              .accessibilityLabel(
                L10n.tr(.conflictCounterA11y, lang: l10n.resolved, currentNumber, totalCount))
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button(L10n.tr(.later, lang: l10n.resolved)) {
            syncManager.isConflictPromptDismissed = true
            dismiss()
          }
          .disabled(isResolving)
        }
      }
    }
    .interactiveDismissDisabled(isResolving)
    .tint(.deltaPurple)
    .onChange(of: syncManager.pendingConflicts.isEmpty) { _, isEmpty in
      if isEmpty {
        dismiss()
      }
    }
  }

  // MARK: - Subviews

  private func headerSection(for conflict: SyncConflict) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.title2)
          .foregroundStyle(.orange)
        VStack(alignment: .leading, spacing: 2) {
          Text(conflict.gameName)
            .font(.title3.bold())
            .foregroundStyle(.primary)
            .lineLimit(2)
          Text(fileTypeLabel(for: conflict))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
      }
      Text(
        L10n.tr(
          .conflictDescriptionProviderFormat, lang: l10n.resolved,
          syncManager.activeProviderDisplayName)
      )
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
  }

  private func comparisonCards(for conflict: SyncConflict) -> some View {
    let localIsNewer = conflict.localMtimeMs >= conflict.remoteMtimeMs
    let cloudIsNewer = conflict.remoteMtimeMs > conflict.localMtimeMs

    return VStack(spacing: 12) {
      SaveVersionCard(
        title: L10n.tr(.conflictThisDevice, lang: l10n.resolved),
        systemImage: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone",
        accentColor: .deltaPurple,
        dateText: Self.formatTimestamp(ms: conflict.localMtimeMs, lang: l10n.resolved),
        sizeText: Self.formatByteSize(conflict.localSizeBytes),
        deviceLine: nil,
        isNewer: localIsNewer,
        newerLabel: L10n.tr(.conflictNewerBadge, lang: l10n.resolved))

      SaveVersionCard(
        title: syncManager.activeProviderDisplayName,
        systemImage: syncManager.activeProvider == .webdav ? "server.rack" : "icloud.fill",
        accentColor: .blue,
        dateText: Self.formatTimestamp(ms: conflict.remoteMtimeMs, lang: l10n.resolved),
        sizeText: Self.formatByteSize(conflict.remoteSizeBytes),
        deviceLine: conflict.remoteDeviceName.flatMap { name in
          let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
          return trimmed.isEmpty
            ? nil : L10n.tr(.conflictUpdatedByFormat, lang: l10n.resolved, trimmed)
        },
        isNewer: cloudIsNewer,
        newerLabel: L10n.tr(.conflictNewerBadge, lang: l10n.resolved))
    }
  }

  private func errorBanner(_ message: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: "exclamationmark.octagon.fill")
        .foregroundStyle(.red)
        .padding(.top, 1)
      Text(message)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(Color.red.opacity(0.3), lineWidth: 1)
    )
  }

  private func actionButtons(for conflict: SyncConflict) -> some View {
    VStack(spacing: 10) {
      Button {
        choose(.keepLocal, for: conflict)
      } label: {
        HStack(spacing: 8) {
          if isResolving && activeChoice == .keepLocal {
            ProgressView()
              .tint(.white)
          } else {
            Image(systemName: "arrow.up.circle.fill")
          }
          Text(L10n.tr(.conflictKeepThisDevice, lang: l10n.resolved))
            .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
      }
      .buttonStyle(.borderedProminent)
      .tint(.deltaPurple)
      .disabled(isResolving)

      Button {
        choose(.useCloud, for: conflict)
      } label: {
        HStack(spacing: 8) {
          if isResolving && activeChoice == .useCloud {
            ProgressView()
              .tint(.white)
          } else {
            Image(systemName: "icloud.and.arrow.down.fill")
          }
          Text(
            L10n.tr(
              .conflictUseProviderFormat, lang: l10n.resolved,
              syncManager.activeProviderDisplayName)
          )
            .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
      }
      .buttonStyle(.borderedProminent)
      .tint(.blue)
      .disabled(isResolving)
    }
  }

  private func choose(_ choice: SyncConflictChoice, for conflict: SyncConflict) {
    let targetID = conflict.id
    activeChoice = choice
    Task {
      await syncManager.resolveConflict(conflict, choice: choice)
      let resolved = !syncManager.pendingConflicts.contains(where: { $0.id == targetID })
      if resolved {
        resolvedInSession += 1
      }
      activeChoice = nil
    }
  }

  // MARK: - Formatting

  private func fileTypeLabel(for conflict: SyncConflict) -> String {
    switch conflict.kind {
    case .batterySave:
      return L10n.tr(.conflictBatterySaveType, lang: l10n.resolved)
    case .saveState:
      let label: String
      if let stateId = conflict.stateId {
        if stateId == "auto" {
          label = L10n.tr(.autoSave, lang: l10n.resolved)
        } else if stateId.hasPrefix("slot"), let num = Int(stateId.dropFirst(4)) {
          label = L10n.tr(.slotFormat, lang: l10n.resolved, num)
        } else {
          label = conflict.stateLabel ?? stateId
        }
      } else {
        label = conflict.stateLabel ?? L10n.tr(.conflictSaveStateFallback, lang: l10n.resolved)
      }
      return L10n.tr(.conflictSaveStateTypeFormat, lang: l10n.resolved, label)
    }
  }

  private static func formatTimestamp(ms: Int64, lang: ResolvedLanguage) -> String {
    guard ms > 0 else { return L10n.tr(.conflictUnknownDate, lang: lang) }
    let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
    return date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened, locale: lang.locale))
  }

  private static func formatByteSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
  }
}

private struct SaveVersionCard: View {
  let title: String
  let systemImage: String
  let accentColor: Color
  let dateText: String
  let sizeText: String
  let deviceLine: String?
  let isNewer: Bool
  let newerLabel: String

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: systemImage)
          .font(.body.weight(.semibold))
          .foregroundStyle(accentColor)
        Text(title)
          .font(.headline)
          .foregroundStyle(.primary)
        Spacer()
        if isNewer {
          Text(newerLabel)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.green, in: Capsule())
        }
      }

      HStack(spacing: 14) {
        Label(dateText, systemImage: "clock")
          .font(.subheadline)
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        Text(sizeText)
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
      }

      if let deviceLine {
        Label(deviceLine, systemImage: "laptopcomputer.and.iphone")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color(UIColor.secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 14, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(
          isNewer ? Color.green.opacity(0.45) : Color.primary.opacity(0.1),
          lineWidth: isNewer ? 1.25 : 0.75)
    )
  }
}
