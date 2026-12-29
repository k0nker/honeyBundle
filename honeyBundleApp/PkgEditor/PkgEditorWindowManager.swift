import AppKit
import SwiftUI
import SharedSettings

/// Owns the .honeypkg builder windows (honeypkg-window-plan.md),
/// one per project path. Opening a project that already has a window
/// focuses that window instead.
@MainActor
final class PkgEditorWindowManager {
    static let shared = PkgEditorWindowManager()

    private var windows: [String: NSWindow] = [:]
    private var delegates: [String: PkgWindowCloseDelegate] = [:]
    /// The model behind each open window, keyed by standardized
    /// project path — File-menu commands act on the frontmost one.
    private var models: [String: PkgEditorModel] = [:]

    private init() {}

    /// Models with unsaved changes, ordered by project path — the
    /// quit prompt walks these so every dirty window gets a chance
    /// to save before termination.
    var dirtyModels: [PkgEditorModel] {
        models.filter { $0.value.isDirty }
              .sorted { $0.key < $1.key }
              .map(\.value)
    }

    /// The model of the frontmost builder window, if one is key.
    var activeModel: PkgEditorModel? {
        guard let window = NSApp.keyWindow else { return nil }
        guard let entry = windows.first(where: { $0.value === window }) else { return nil }
        return models[entry.key]
    }

    func open(url: URL) {
        activateAppAndMaybeCloseWelcome()
        RecentItemsStore.shared.record(url, kind: .honeypkg)
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        if windows[key] != nil {
            windows[key]?.makeKeyAndOrderFront(nil)
            return
        }
        let model = PkgEditorModel(url: url)
        models[key] = model
        presentWindow(key: key, title: url.lastPathComponent,
                      view: PkgEditorView(model: model),
                      shouldClose: { model.promptSaveIfDirty(action: "closing") })
    }

    private func activateAppAndMaybeCloseWelcome() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Same gating as the explore windows: Settings → Archives lets
        // the user close the welcome window when a package opens, unless
        // "show welcome at launch" marks the window as the user's.
        if HoneyBundleSettings().hideWelcomeOnArchiveOpen,
           !HoneyBundleSettings().showWelcomeOnLaunch {
            WelcomeWindowManager.closeIfVisible()
        }
    }

    private func presentWindow<V: View>(key: String, title: String, view: V,
                                        shouldClose: @escaping () -> Bool) {
        if let existing = windows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        // Package windows carry their own configured default size
        // (Settings → Packages); bounds are shared with the explore
        // window settings.
        let settings = HoneyBundleSettings()
        let size = NSSize(
            width: min(max(settings.packageWindowWidth,
                           HoneyBundleSettings.minExploreWindowWidth),
                       HoneyBundleSettings.maxExploreWindowWidth),
            height: min(max(settings.packageWindowHeight,
                            HoneyBundleSettings.minExploreWindowHeight),
                        HoneyBundleSettings.maxExploreWindowHeight))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        ZimChrome.makeTitlebarLess(window)
        // No frame autosave: window state persistence kept resurrecting
        // collapsed frames captured mid-attach of the hosting controller.
        window.identifier = NSUserInterfaceItemIdentifier("honeybundle.package-window")

        let delegate = PkgWindowCloseDelegate(
            shouldClose: shouldClose,
            onClose: { [weak self] in
                self?.windows.removeValue(forKey: key)
                self?.delegates.removeValue(forKey: key)
                self?.models.removeValue(forKey: key)
            })
        window.delegate = delegate

        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        window.contentViewController = hosting
        // The hosting controller zeroes the window's minSize; restore it.
        window.minSize = NSSize(width: HoneyBundleSettings.minExploreWindowWidth,
                                height: HoneyBundleSettings.minExploreWindowHeight)

        windows[key] = window
        delegates[key] = delegate
        window.makeKeyAndOrderFront(nil)

        // Snap back to the intended size after the hosting controller's
        // transient collapse (same one-shot logic as explore). Attaching
        // the hosting controller can resize the window to SwiftUI's ideal
        // content size, which drifts a fresh window flush against the top
        // of the screen.
        let sizeFlag = OneShotSizeFlag()
        let enforceDefaultSize: @MainActor () -> Void = {
            guard !sizeFlag.isSet else { return }
            if window.frame.width <= HoneyBundleSettings.minExploreWindowWidth {
                window.setContentSize(size)
            }
            window.center()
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
    private let shouldClose: () -> Bool
    private let onClose: () -> Void

    init(shouldClose: @escaping () -> Bool, onClose: @escaping () -> Void) {
        self.shouldClose = shouldClose
        self.onClose = onClose
    }

    /// Prompt for unsaved changes before the window actually closes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shouldClose()
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}