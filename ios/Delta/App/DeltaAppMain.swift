// Copyright 2026 Google LLC

import SwiftUI

@main
struct DeltaApp: App {
  init() {
    VibeDiagnosticLog.shared.installCrashHandler(storageSubdir: "Delta")
    let ver =
      Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.2.6"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "226"
    VibeDiagnosticLog.shared.log("APP", "launch version=\(ver) build=\(build)")
  }

  var body: some Scene {
    WindowGroup {
      DeltaRootView()
        .preferredColorScheme(.dark)
    }
  }
}
