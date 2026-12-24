import AppKit
import SharedSettings

/// Applies the stored appearance theme to the whole application.
///
/// `NSApp.appearance` propagates to every window — the SwiftUI scenes and the
/// AppKit-hosted explore/extract windows alike — so a single assignment
/// covers the entire app without touching each window individually.
@MainActor
enum AppThemeManager {
    static func apply(_ theme: AppTheme) {
        NSApp.appearance = switch theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Apply whatever theme is currently stored (called at launch).
    static func applyStored() {
        apply(HoneyBundleSettings().theme)
    }
}