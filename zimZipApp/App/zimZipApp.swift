import SwiftUI
import SharedSettings

@main
struct zimZipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // A single Window scene (not WindowGroup): the welcome window is a
        // singleton, and WindowGroup would open an extra copy every time the
        // app is reactivated — visible when a Finder service brings zimZip
        // forward. Archive editor windows will be opened programmatically.
        Window("zimZip", id: "welcome") {
            WelcomeView()
        }

        Settings {
            SettingsView()
        }
        .commands {
            ZimMainMenuCommands()
            UpdateCommands()
        }
    }
}

// Menu-bar mirror of the welcome window's actions (§1.1): with an archive or
// package window open the welcome window stays closed, so everything it
// offers must also be reachable from here.
struct ZimMainMenuCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Archive…") {
                WelcomeModel.shared.openArchive()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("New Archive…") {
                let model = WelcomeModel.shared
                model.prepareCreate()
                // The format picker is a sheet on the welcome window; bring it
                // forward when the action is invoked while the window is closed.
                openWindow(id: "welcome")
                model.showCreateSheet = true
            }
            .keyboardShortcut("n", modifiers: .command)
        }

        CommandMenu("Packages") {
            Button("Open Package Project…") {
                WelcomeModel.shared.openPackageProject()
            }
            Button("New Package Project…") {
                WelcomeModel.shared.newPackageProject()
            }
            Button("Explore Package…") {
                WelcomeModel.shared.explorePackage()
            }
            Button("Clone Package…") {
                WelcomeModel.shared.clonePackage()
            }
        }
    }
}

// Receives zimzip-quickaction:// jobs from the Quick Action extension and
// the "zimZip: …" Finder service messages declared via NSServices in the
// app's Info.plist (the BBEdit/Encrypto/Hammerspoon pattern — the only
// mechanism that reaches the Finder context menu on macOS 26+).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Declaring NSServices in Info.plist only makes the menu item appear;
        // the app must also register itself as the services provider so AppKit
        // opens the Mach "Services port" that the system uses to deliver the
        // message. Without this, dispatch fails with "never opened its Services
        // port before the timeout" (this is what Hammerspoon/BBEdit do too).
        NSApp.servicesProvider = self
        AppThemeManager.applyStored()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            QuickActionJobRouter.shared.handle(url: url)
        }
    }

    // MARK: - NSServices handlers
    //
    // macOS invokes each handler by name (the Info.plist NSMessage, no
    // trailing colon) with the classic three-argument service signature;
    // AppKit matches the NSMessage against the first segment of the
    // Objective-C selector, so plain @objc methods suffice. The selected
    // items arrive as file URLs on the pasteboard.

    /// "zimZip: Extract Here" — transient per §1.7: auto-quit only when the
    /// service cold-launched zimZip to perform it.
    @objc
    func zimZipExtractHere(_ pasteboard: NSPasteboard, userData: String?,
                           error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .extractHere, transient: true)
    }

    /// "zimZip: Extract to…" — opens the extract dialog, so not transient.
    @objc
    func zimZipExtractTo(_ pasteboard: NSPasteboard, userData: String?,
                         error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .extractTo, transient: false)
    }

    /// "zimZip: Add to Archive…" — keeps zimZip running (not transient).
    @objc
    func zimZipAddToArchive(_ pasteboard: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .addToArchive, transient: false)
    }

    /// "zimZip: Explore Archive" — opens the explorer window.
    @objc
    func zimZipExploreArchive(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .openArchive, transient: false)
    }

    /// "zimZip: Inspect Package" — read-only package browser (§1.9).
    @objc
    func zimZipInspectPackage(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .inspectPackage, transient: false)
    }

    /// "zimZip: Clone Package" — clone into a new .zimpkg project (§1.9).
    @objc
    func zimZipClonePackage(_ pasteboard: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .clonePackage, transient: false)
    }

    private func runService(_ pasteboard: NSPasteboard,
                            error: AutoreleasingUnsafeMutablePointer<NSString>,
                            kind: QuickActionKind,
                            transient: Bool) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
        guard !urls.isEmpty,
              let url = QuickActionJob(kind: kind, files: urls, transient: transient).url
        else {
            error.pointee = "zimZip received no files to work on." as NSString
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        QuickActionJobRouter.shared.handle(url: url)
    }
}

struct UpdateCommands: Commands {
    @ObservedObject private var updater = SparkleUpdaterViewModel.shared

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                updater.checkForUpdates()
            }
            .disabled(!updater.canCheckForUpdates)
        }
    }
}

