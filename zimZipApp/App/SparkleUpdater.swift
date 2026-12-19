import Sparkle
import Combine
import SwiftUI

// Manages Sparkle's updater and publishes its state for SwiftUI.
// Ported from ss_chatmix_macOS's SSChatMixApp/SparkleUpdater.swift.
@MainActor
final class SparkleUpdaterViewModel: ObservableObject {
    static let shared = SparkleUpdaterViewModel()

    private let updaterController: SPUStandardUpdaterController

    @Published var canCheckForUpdates = false
    @Published var automaticallyChecksForUpdates = true

    private init() {
        updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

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
}