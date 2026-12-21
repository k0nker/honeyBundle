import AppKit
import SwiftUI
import ArchiveKit
import SharedSettings

/// Owns the explore windows (§1.2), one per archive path. Opening an
/// archive that already has a window focuses that window instead.
@MainActor
final class ExploreWindowManager {
    static let shared = ExploreWindowManager()

    static let minExploreWidth: CGFloat = ZimZipSettings.minExploreWindowWidth
    static let minExploreHeight: CGFloat = ZimZipSettings.minExploreWindowHeight

    /// Default content size for newly opened explore windows, from settings
    /// (the user can change it in Settings → General).
    private var defaultSize: NSSize {
        let settings = ZimZipSettings()
        return NSSize(
            width: min(max(settings.exploreWindowWidth, Self.minExploreWidth),
                       ZimZipSettings.maxExploreWindowWidth),
            height: min(max(settings.exploreWindowHeight, Self.minExploreHeight),
                        ZimZipSettings.maxExploreWindowHeight))
    }

    private var windows: [String: NSWindow] = [:]
    private var delegates: [String: ExploreWindowCloseDelegate] = [:]

    private init() {}

    func open(url: URL) {
        activateAppAndMaybeCloseWelcome()

        // Any member of a multi-volume set opens the set's first volume, so
        // the window key and title are stable regardless of which part the
        // user double-clicked.
        let url = ArchiveVolume.canonicalFirstURL(for: url)
        presentWindow(key: url.resolvingSymlinksInPath().standardizedFileURL.path,
                      title: url.lastPathComponent,
                      view: ExploreView(url: url))
    }

    /// Opens the builder window for a brand-new archive — no file on disk
    /// yet. The New Archive sheet picked the location; the user builds the
    /// contents up there and the first Save writes the archive.
    func openNewArchive(url: URL, format: ArchiveFormat, toolID: String,
                        initialFiles: [URL] = []) {
        activateAppAndMaybeCloseWelcome()
        presentWindow(key: url.resolvingSymlinksInPath().standardizedFileURL.path,
                      title: url.lastPathComponent,
                      view: ExploreView(newArchiveAt: url,
                                        format: format,
                                        toolID: toolID,
                                        initialFiles: initialFiles))
    }

    private func activateAppAndMaybeCloseWelcome() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // The welcome window stays put by default; Settings → Behavior lets
        // the user close it on archive open. (The launch policy in
        // QuickActionJobRouter stays unconditional — a job launch must never
        // surface the welcome window regardless.)
        if ZimZipSettings().hideWelcomeOnArchiveOpen {
            Self.closeWelcomeWindow()
        }
    }

    /// Builds and shows the explore window for `key`; an existing window
    /// for the same key is focused instead of opening a second one.
    private func presentWindow<V: View>(key: String, title: String,
                                        view: V) {
        if let existing = windows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let size = defaultSize
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0,
                                width: size.width,
                                height: size.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("ZimZipExplore-\(key)")
        window.identifier = NSUserInterfaceItemIdentifier("zimzip.explore")

        let delegate = ExploreWindowCloseDelegate { [weak self] in
            self?.windows.removeValue(forKey: key)
            self?.delegates.removeValue(forKey: key)
        }
        window.delegate = delegate

        // NSHostingController (not a bare NSHostingView) is required for the
        // SwiftUI `.toolbar` content to bridge into the window's NSToolbar —
        // a plain hosting view silently drops toolbar items and leaves only
        // the system sidebar toggle.
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        window.contentViewController = hosting
        // The hosting controller zeroes the window's minSize; restore it.
        window.minSize = NSSize(width: Self.minExploreWidth,
                                height: Self.minExploreHeight)

        windows[key] = window
        delegates[key] = delegate
        window.makeKeyAndOrderFront(nil)

        // Assigning a hosting controller resizes the window to SwiftUI's
        // ideal content size — asynchronously, sometimes after the next
        // runloop tick. A frame autosave saved by an older build may also
        // have captured that collapsed size. If the restored width is
        // at/below our minimum, snap back to the default content size
        // (one-shot, so a later deliberate resize to the minimum is kept).
        // (Compare against the intended-minimum constant: the hosting
        // controller resets window.minSize to zero, so it can't be used
        // for the check.)
        let sizeFlag = OneShotFlag()
        let enforceDefaultSize: @MainActor () -> Void = {
            guard !sizeFlag.isSet else { return }
            if window.frame.width <= Self.minExploreWidth {
                window.setContentSize(size)
                sizeFlag.isSet = true
            }
        }
        enforceDefaultSize()
        DispatchQueue.main.async(execute: enforceDefaultSize)

        delegate.onWindowUpdate = {
            enforceDefaultSize()
        }
    }

    /// Closes the explore window for the given archive URL, if one exists.
    /// Used by the Save As flow to retire the window that was editing the
    /// pre-Save-As file once the new window for the saved copy is open.
    func close(url: URL) {
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        if let window = windows[key] {
            window.close()
        }
    }

    /// Closes the welcome window when an archive opens — its actions live on
    /// in the menu bar. Gated by the "Hide Welcome" behavior setting. The
    /// two-pass close lives in WelcomeWindowManager.
    private static func closeWelcomeWindow() {
        WelcomeWindowManager.closeIfVisible()
    }
}

/// One-shot boolean flag safe to capture in a `@Sendable` closure.
private final class OneShotFlag: @unchecked Sendable {
    var isSet = false
}

/// Removes the window from the manager's registry when it closes.
private final class ExploreWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void
    /// Invoked on every window update; used to keep re-stripping the
    /// system sidebar toggle that SwiftUI keeps re-adding.
    /// `windowDidUpdate` always fires on the main thread, so the handler
    /// may be main-actor isolated.
    var onWindowUpdate: (@MainActor () -> Void)?

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }

    func windowDidUpdate(_ notification: Notification) {
        guard let onWindowUpdate else { return }
        MainActor.assumeIsolated {
            onWindowUpdate()
        }
    }
}