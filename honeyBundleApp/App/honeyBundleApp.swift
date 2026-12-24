import SwiftUI
import SharedSettings

@main
struct honeyBundleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // A single Window scene (not WindowGroup): the welcome window is a
        // singleton, and WindowGroup would open an extra copy every time the
        // app is reactivated — visible when a Finder service brings honeyBundle
        // forward. Archive editor windows will be opened programmatically.
        //
        // Launch behavior is suppressed: §1.1 shows the welcome window only
        // when the app is launched *alone*. Double-clicks and Finder service
        // jobs cold-launch the app too, and must never surface it. AppDelegate
        // opens it after a short grace period if no job arrived.
        Window("honeyBundle", id: "welcome") {
            WelcomeView()
        }
        // The welcome window's mockup floats the traffic lights over the
        // hero panel (no titlebar band), same as the explore/package windows.
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)
        // The welcome window is coordinated entirely by the launch policy
        // (§1.1), so window state restoration must not resurrect it: a
        // state-restored welcome window would flash on screen during a
        // quick-action launch only to be closed again by the router's
        // safety net — and closing the last window would terminate the
        // app out from under an in-flight job.
        .restorationBehavior(.disabled)

        Window("About honeyBundle", id: "about") {
            AboutHoneyBundleView()
        }
        .windowResizability(.contentSize)

        Window("Credits", id: "credits") {
            CreditsView()
        }
        .windowResizability(.contentSize)

        // A regular Window scene rather than the Settings scene: the
        // Settings scene ignores `.windowStyle(.hiddenTitleBar)` and sizes
        // the window frame as content + titlebar height, which leaves a
        // dark strip below full-bleed content. A Window scene honors the
        // hidden titlebar exactly like the welcome window does, and the
        // ⌘, menu item is wired up in ZimMainMenuCommands.
        Window("Settings", id: "settings") {
            SettingsView()
        }
        .windowStyle(.hiddenTitleBar)
        // The settings view reports a fixed frame, so the window keeps one
        // size across panes (content-driven sizing honors that frame).
        .windowResizability(.contentSize)
        .commands {
            ZimMainMenuCommands()
            UpdateCommands()
        }
    }
}

// MARK: - About and Credits

struct AboutHoneyBundleView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let version, let build {
            return "Version \(version) (\(build))"
        }
        return version.map { "Version \($0)" } ?? ""
    }

    var body: some View {
        VStack(spacing: 12) {
            if let appIcon = NSApplication.shared.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 96, height: 96)
            }

            Text("honeyBundle")
                .font(.title.weight(.semibold))

            Text(appVersion)
                .foregroundStyle(.secondary)

            Text("Explore and manage archives on macOS.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Credits") {
                    openWindow(id: "credits")
                }
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 360)
    }
}

private struct CreditProject: Identifiable {
    let id = UUID()
    let name: String
    let detail: String
    let url: URL
}

private struct CreditsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let projects: [CreditProject] = [
        CreditProject(name: "7-Zip", detail: "Archive engine", url: URL(string: "https://github.com/ip7z/7zip")!),
        CreditProject(name: "The Unarchiver", detail: "unar / lsar and legacy archives", url: URL(string: "https://github.com/MacPaw/unarchiver")!),
        CreditProject(name: "libarchive", detail: "bsdtar, CPIO, and Apple-compatible archive support", url: URL(string: "https://github.com/libarchive/libarchive")!),
        CreditProject(name: "Info-ZIP", detail: "ZIP archive tools", url: URL(string: "https://infozip.sourceforge.net/")!),
        CreditProject(name: "GNU tar", detail: "TAR archive tool", url: URL(string: "https://www.gnu.org/software/tar/")!),
        CreditProject(name: "gzip", detail: "GZip compression", url: URL(string: "https://www.gnu.org/software/gzip/")!),
        CreditProject(name: "bzip2", detail: "BZip2 compression", url: URL(string: "https://sourceware.org/bzip2/")!),
        CreditProject(name: "XZ Utils", detail: "XZ / LZMA", url: URL(string: "https://github.com/tukaani-project/xz")!),
        CreditProject(name: "Zstandard", detail: "Zstandard compression", url: URL(string: "https://github.com/facebook/zstd")!),
        CreditProject(name: "Brotli", detail: "Brotli compression", url: URL(string: "https://github.com/google/brotli")!),
        CreditProject(name: "pigz", detail: "Parallel GZip", url: URL(string: "https://github.com/madler/pigz")!),
        CreditProject(name: "pbzip2", detail: "Parallel BZip2", url: URL(string: "https://launchpad.net/pbzip2")!),
        CreditProject(name: "xorriso", detail: "ISO 9660 / Joliet / UDF authoring", url: URL(string: "https://www.gnu.org/software/xorriso/")!),
        CreditProject(name: "wimlib", detail: "Windows Imaging Format", url: URL(string: "https://github.com/ericap/wimlib")!),
        CreditProject(name: "SquashFS Tools", detail: "SquashFS images", url: URL(string: "https://github.com/plougher/squashfs-tools")!),
        CreditProject(name: "cabextract", detail: "Microsoft Cabinet extraction", url: URL(string: "https://www.cabextract.org.uk/")!),
        CreditProject(name: "RPM", detail: "RPM package tooling", url: URL(string: "https://github.com/rpm-software-management/rpm")!),
        CreditProject(name: "GNU CPIO", detail: "CPIO archive support", url: URL(string: "https://www.gnu.org/software/cpio/")!),
        CreditProject(name: "GNU Binutils", detail: "Unix AR archive tooling", url: URL(string: "https://www.gnu.org/software/binutils/")!),
        CreditProject(name: "Sparkle", detail: "Secure macOS software updates", url: URL(string: "https://github.com/sparkle-project/Sparkle")!),
        CreditProject(name: "Apple macOS tools", detail: "ditto, tar, cpio, ar, pkgutil, aa", url: URL(string: "https://developer.apple.com/")!)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Credits")
                .font(.title2.weight(.semibold))

            Text("honeyBundle uses external open-source tools when they are installed on the user's system. These binaries are not bundled by honeyBundle.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(projects) { project in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                            .font(.headline)
                        Text(project.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        openURL(project.url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help(project.url.absoluteString)
                }
            }
            .frame(height: 420)

            HStack {
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

// Menu-bar mirror of the welcome window's actions (§1.1): with an archive or
// package window open the welcome window stays closed, so everything it
// offers must also be reachable from here.
struct ZimMainMenuCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About honeyBundle") {
                openWindow(id: "about")
            }
        }

        CommandGroup(replacing: .newItem) {
            // Hand the open-window action to WelcomeWindowManager so AppKit
            // code (the AppDelegate's launch policy) can show the welcome
            // window too. Menu construction runs this early in launch.
            // (let _ keeps the ViewBuilder from treating the call as a view.)
            let _ = WelcomeWindowManager.install(openWindow)
            Button("Open Archive…") {
                WelcomeModel.shared.openArchive()
            }
            .keyboardShortcut("o", modifiers: .command)
            .keyboardShortcut("1", modifiers: .command)

            Button("New Archive…") {
                let model = WelcomeModel.shared
                model.prepareCreate()
                // The format picker is a sheet on the welcome window; bring it
                // forward when the action is invoked while the window is closed.
                openWindow(id: "welcome")
                model.showCreateSheet = true
            }
            .keyboardShortcut("n", modifiers: .command)
            .keyboardShortcut("2", modifiers: .command)
        }

        CommandMenu("Packages") {
            Button("Open Package Project…") {
                WelcomeModel.shared.openPackageProject()
            }
            .keyboardShortcut("3", modifiers: .command)
            Button("New Package Project…") {
                WelcomeModel.shared.newPackageProject()
            }
            .keyboardShortcut("4", modifiers: .command)
            Button("Explore Package…") {
                WelcomeModel.shared.explorePackage()
            }
            .keyboardShortcut("5", modifiers: .command)
            Button("Clone Package…") {
                WelcomeModel.shared.clonePackage()
            }
            .keyboardShortcut("6", modifiers: .command)
        }

        CommandGroup(after: .windowArrangement) {
            Button("Show Welcome Screen") {
                WelcomeWindowManager.open()
            }
        }

        // The settings window is a regular Window scene (see honeyBundleApp),
        // so the standard ⌘, item is re-wired here.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: "settings")
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

// Receives honeybundle-quickaction:// jobs from the Quick Action extension and
// the "honeyBundle: …" Finder service messages declared via NSServices in the
// app's Info.plist (the BBEdit/Encrypto/Hammerspoon pattern — the only
// mechanism that reaches the Finder context menu on macOS 26+).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Retained so the focus policy observer lives as long as the delegate.
    private var focusPolicyObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Declaring NSServices in Info.plist only makes the menu item appear;
        // the app must also register itself as the services provider so AppKit
        // opens the Mach "Services port" that the system uses to deliver the
        // message. Without this, dispatch fails with "never opened its Services
        // port before the timeout" (this is what Hammerspoon/BBEdit do too).
        NSApp.servicesProvider = self
        AppThemeManager.applyStored()
        ToolPathManager.configureAtLaunch()
        installNoAutoFocusPolicy()
        scheduleWelcomeWindowIfLaunchedAlone()
    }

    // No window should ambush the user with keyboard focus: AppKit promotes
    // the first focusable control (or a default button) the moment a window
    // becomes key — sheets, popovers, and app reactivation included — and
    // draws the accent-colored focus ring with no user action. Clearing the
    // first responder every time a window takes key status means focus only
    // exists where the user deliberately put it with Tab; the system keeps
    // maintaining focus mechanics, it just never lands anywhere on its own.
    private func installNoAutoFocusPolicy() {
        focusPolicyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            // Pull the window out here, outside any isolation boundary —
            // `Notification` itself is not Sendable, so it cannot be captured
            // into the main-actor closures below. `NSWindow` is Sendable.
            guard let window = notification.object as? NSWindow else { return }
            // The observer queue is the main queue, so the block always runs
            // on the main actor; assumeIsolated tells the concurrency checker
            // what the queue: .main guarantee already ensures.
            MainActor.assumeIsolated {
                Self.clearAmbientFocus(window)
                // AppKit and SwiftUI promote their initial focusable control
                // *after* the become-key notification is delivered, so a
                // single synchronous clear loses the race. A second clear on
                // the next runloop hop runs after that promotion — and still
                // before the user could have pressed Tab.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        Self.clearAmbientFocus(window)
                    }
                }
            }
        }
    }

    /// Drop ambient focus unless the user was genuinely mid-edit. Whitelist
    /// live text editing: if the user was typing in a field when the window
    /// lost key status (app switch, sheet, popover), re-keying must not yank
    /// the caret out from under them. Any other first responder is cleared
    /// so focus never lands anywhere on its own.
    @MainActor
    private static func clearAmbientFocus(_ window: NSWindow) {
        guard window.isKeyWindow else { return }
        if window.firstResponder is NSText { return }
        // Already on the window itself — nothing to clear.
        if window.firstResponder === window { return }
        window.makeFirstResponder(nil)
    }

    // §1.1: the welcome window belongs to launches *alone*. Quick-action and
    // double-click launches are suppressed at the scene level
    // (.defaultLaunchBehavior), so a plain launch opens it here — but only
    // after a grace period, because LaunchServices delivers service/URL jobs
    // to a cold-launched app shortly after this callback and the job may not
    // have arrived yet.
    private func scheduleWelcomeWindowIfLaunchedAlone() {
        // A double-click or "Open With…" launch carries the file in argv, a
        // solid signal available this early; service jobs leave no such trace
        // and are covered by the grace period plus the router's safety net.
        let launchedWithFiles = ProcessInfo.processInfo.arguments.dropFirst().contains { arg in
            !arg.hasPrefix("-") && FileManager.default.fileExists(atPath: arg)
        }
        guard !launchedWithFiles else { return }
        // The footer checkbox on the welcome window turns this off; the
        // user can still open it from Window → Show Welcome Screen.
        guard HoneyBundleSettings().showWelcomeOnLaunch else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard !QuickActionJobRouter.shared.hasHandledJob else { return }
            WelcomeWindowManager.open()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            QuickActionJobRouter.shared.handle(url: url)
        }
    }

    // AppKit's default is to terminate when the last window closes. A
    // cold double-click extraction can legitimately run with zero windows
    // (the router closes any welcome window as a launch-policy safety net),
    // and terminating there would kill the app — and the in-flight
    // extraction — before it finished. Hold off until the session is done;
    // the router then quits explicitly via its own deferred termination.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !QuickActionJobRouter.shared.hasActiveSession
    }

    // MARK: - NSServices handlers
    //
    // macOS invokes each handler by name (the Info.plist NSMessage, no
    // trailing colon) with the classic three-argument service signature;
    // AppKit matches the NSMessage against the first segment of the
    // Objective-C selector, so plain @objc methods suffice. The selected
    // items arrive as file URLs on the pasteboard.

    /// "honeyBundle: Extract Here" — transient per §1.7: auto-quit only when the
    /// service cold-launched honeyBundle to perform it.
    @objc
    func honeyBundleExtractHere(_ pasteboard: NSPasteboard, userData: String?,
                           error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .extractHere, transient: true)
    }

    /// "honeyBundle: Extract per settings" — uses location and named-folder
    /// preferences without opening an extraction options window.
    @objc
    func honeyBundleExtractPerSettings(_ pasteboard: NSPasteboard, userData: String?,
                                  error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .extractPerSettings, transient: false)
    }

    /// "honeyBundle: Extract to…" — opens a destination folder picker, so not transient.
    @objc
    func honeyBundleExtractTo(_ pasteboard: NSPasteboard, userData: String?,
                         error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .extractTo, transient: false)
    }

    /// "honeyBundle: Create Archive" — keeps honeyBundle running (not transient).
    @objc
    func honeyBundleAddToArchive(_ pasteboard: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .addToArchive, transient: false)
    }

    /// "honeyBundle: Quick Create Archive" — builds with the Settings → Quick
    /// Archive defaults; transient per §1.7 (auto-quit only when the
    /// service cold-launched honeyBundle to perform it).
    @objc
    func honeyBundleQuickCreateArchive(_ pasteboard: NSPasteboard, userData: String?,
                                  error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .quickCreateArchive, transient: true)
    }

    /// "honeyBundle: Explore Archive" — opens the explorer window.
    @objc
    func honeyBundleExploreArchive(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .openArchive, transient: false)
    }

    /// "honeyBundle: Inspect Package" — read-only package browser (§1.9).
    @objc
    func honeyBundleInspectPackage(_ pasteboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString>) {
        runService(pasteboard, error: error, kind: .inspectPackage, transient: false)
    }

    /// "honeyBundle: Clone Package" — clone into a new .honeypkg project (§1.9).
    @objc
    func honeyBundleClonePackage(_ pasteboard: NSPasteboard, userData: String?,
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
            error.pointee = "honeyBundle received no files to work on." as NSString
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

