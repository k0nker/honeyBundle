import AppKit
import SwiftUI

/// Opens and closes the singleton welcome window scene from AppKit code.
///
/// The scene's launch behavior is suppressed (§1.1: the welcome window is
/// for launches *alone*, not for quick-action or double-click jobs), so
/// showing it on a plain launch is coordinated here:
/// - `ZimMainMenuCommands` captures the SwiftUI `openWindow` action when
///   the menu is built, since that action only exists inside the SwiftUI
///   environment.
/// - `AppDelegate` calls `open()` after a launch grace period during which
///   a quick-action job could still have arrived.
/// - `QuickActionJobRouter` calls `closeIfVisible()` as a safety net when a
///   job beats the delayed open.
@MainActor
enum WelcomeWindowManager {
    private static var opener: OpenWindowAction?
    private static var openRetries = 0

    /// Captured from the menu commands' environment during menu construction.
    static func install(_ action: OpenWindowAction) {
        opener = action
    }

    /// Shows the welcome window, retrying on the next runloop turns until the
    /// menu has been built and the open action captured (bounded so a
    /// preview/test environment cannot spin forever).
    static func open() {
        if let opener {
            opener(id: "welcome")
            return
        }
        guard openRetries < 20 else { return }
        openRetries += 1
        Task { @MainActor in Self.open() }
    }

    /// Closes the welcome window when it is on screen. Two passes because on
    /// a cold launch the window may not have been built yet when this runs
    /// (same pattern as ExploreWindowManager.closeWelcomeWindow).
    static func closeIfVisible() {
        let close: () -> Void = {
            for window in NSApp.windows
            where window.isVisible
                && (window.identifier?.rawValue == "welcome" || window.title == "honeyBundle") {
                window.close()
            }
        }
        close()
        DispatchQueue.main.async { close() }
    }
}
