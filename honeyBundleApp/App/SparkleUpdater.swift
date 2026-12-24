import Sparkle
import Combine
import SwiftUI
import SharedSettings

@MainActor
final class HoneyBundleSparkleUpdaterDelegate: NSObject, SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        HoneyBundleSettings().includeBetaUpdates ? Set(["beta"]) : Set()
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        // Raw GitHub URLs are edge-cached. A short-lived nonce makes each
        // update-check cycle request the current appcast rather than a stale
        // copy containing malformed XML from an earlier failed build.
        let cacheSlot = Int(Date().timeIntervalSince1970 / 300)
        return "https://github.com/k0nker/honeybundle/raw/refs/heads/main/appcast.xml?x=\(cacheSlot)"
    }
}

// Manages Sparkle's updater and publishes its state for SwiftUI.
// Ported from ss_chatmix_macOS's SSChatMixApp/SparkleUpdater.swift.
@MainActor
final class SparkleUpdaterViewModel: ObservableObject {
    static let shared = SparkleUpdaterViewModel()

    private let updaterController: SPUStandardUpdaterController
    private let updaterDelegate: HoneyBundleSparkleUpdaterDelegate

    @Published var canCheckForUpdates = false
    @Published var automaticallyChecksForUpdates = true
    @Published var includeBetaUpdates: Bool

    private init() {
        includeBetaUpdates = HoneyBundleSettings().includeBetaUpdates
        let updaterDelegate = HoneyBundleSparkleUpdaterDelegate()
        self.updaterDelegate = updaterDelegate
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: updaterDelegate,
            userDriverDelegate: nil)

        updaterController.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)

        updaterController.updater.publisher(for: \.automaticallyChecksForUpdates)
            .assign(to: &$automaticallyChecksForUpdates)
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        updaterController.updater.automaticallyChecksForUpdates = enabled
    }

    func setIncludeBetaUpdates(_ enabled: Bool) {
        includeBetaUpdates = enabled
        var settings = HoneyBundleSettings()
        settings.includeBetaUpdates = enabled
        // Allowed channels are read from the live delegate. Prompt immediately
        // only after the user made an explicit channel change.
        if updaterController.updater.canCheckForUpdates {
            updaterController.updater.checkForUpdatesInBackground()
        }
    }
}