import AppKit
import SwiftUI
import SharedSettings

/// Owns the package windows (zimpkg-window-plan.md), one per package path.
/// Opening a .pkg that already has a window focuses that window instead.
@MainActor
final class PkgWindowManager {
    static let shared = PkgWindowManager()

    private var windows: [String: NSWindow] = [:]
    private var delegates: [String: PkgWindowCloseDelegate] = [:]

    private init() {}

    func open(url: URL) {
        activateAppAndMaybeCloseWelcome()
        RecentItemsStore.shared.record(url, kind: .pkg)
        presentWindow(key: url.resolvingSymlinksInPath().standardizedFileURL.path,
                      title: url.lastPathComponent,
                      view: PkgWindowView(url: url))
    }

    private func activateAppAndMaybeCloseWelcome() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Same gating as the explore windows: Settings → Behavior lets
        // the user close the welcome window when a package opens, unless
        // "show welcome at launch" marks the window as the user's.
        if ZimZipSettings().hideWelcomeOnArchiveOpen,
           !ZimZipSettings().showWelcomeOnLaunch {
            WelcomeWindowManager.closeIfVisible()
        }
    }

    private func presentWindow<V: View>(key: String, title: String, view: V) {
        if let existing = windows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        // Reuse the explore window's configured size settings so package
        // windows match the rest of the app's chrome.
        let settings = ZimZipSettings()
        let size = NSSize(
            width: min(max(settings.exploreWindowWidth,
                           ZimZipSettings.minExploreWindowWidth),
                       ZimZipSettings.maxExploreWindowWidth),
            height: min(max(settings.exploreWindowHeight,
                            ZimZipSettings.minExploreWindowHeight),
                        ZimZipSettings.maxExploreWindowHeight))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false
        ZimChrome.makeTitlebarLess(window)
        // Capture the saved frame before setting the autosave name.
        // Attaching the hosting controller below transiently collapses the
        // window, and AppKit auto-saves that collapsed frame over the real
        // one — so reading the frame back later (setFrameUsingName) would
        // return garbage. Reassert the captured rect directly instead.
        let autosaveName = "ZimZipPackageWindow-\(key)"
        let savedFrameRect: NSRect? =
            UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)")
                .flatMap { s in
                    let p = s.split(separator: " ").prefix(4).compactMap(Double.init)
                    return p.count == 4
                        ? NSRect(x: p[0], y: p[1], width: p[2], height: p[3])
                        : nil
                }
        window.setFrameAutosaveName(autosaveName)
        window.identifier = NSUserInterfaceItemIdentifier("zimzip.package-window")

        let delegate = PkgWindowCloseDelegate { [weak self] in
            self?.windows.removeValue(forKey: key)
            self?.delegates.removeValue(forKey: key)
        }
        window.delegate = delegate

        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        window.contentViewController = hosting
        // The hosting controller zeroes the window's minSize; restore it.
        window.minSize = NSSize(width: ZimZipSettings.minExploreWindowWidth,
                                height: ZimZipSettings.minExploreWindowHeight)

        windows[key] = window
        delegates[key] = delegate
        window.makeKeyAndOrderFront(nil)

        // Snap back to the intended frame after the hosting controller's
        // transient collapse (same one-shot logic as explore, plus a
        // position reassert). Attaching the hosting controller resizes the
        // window and AppKit auto-saves the collapsed frame over the real
        // one, which drifts a fresh window flush against the top of the
        // screen and pushes a restored frame upward. Reassert the frame
        // captured before autosave was enabled; center() for fresh windows.
        let sizeFlag = OneShotSizeFlag()
        let enforceDefaultSize: @MainActor () -> Void = {
            guard !sizeFlag.isSet else { return }
            if let savedFrameRect {
                window.setFrame(savedFrameRect, display: true)
            } else {
                if window.frame.width <= ZimZipSettings.minExploreWindowWidth {
                    window.setContentSize(size)
                }
                window.center()
            }
            sizeFlag.isSet = true
        }
        enforceDefaultSize()
        DispatchQueue.main.async(execute: enforceDefaultSize)
    }

    /// Closes the package window for the given URL, if one exists.
    func close(url: URL) {
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        if let window = windows[key] {
            window.close()
        }
    }
}

/// One-shot boolean flag safe to capture in a `@Sendable` closure.
private final class OneShotSizeFlag: @unchecked Sendable {
    var isSet = false
}

/// Removes the window from the manager's registry when it closes.
private final class PkgWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}