import AppKit
import ArchiveKit
import Darwin
import SharedSettings
import ToolRegistry

// Hosts jobs handed over from the Quick Action extension via the
// zimzip-quickaction URL scheme (§1.6), with the transient auto-quit
// lifecycle (§1.7).
@MainActor
final class QuickActionJobRouter {
    static let shared = QuickActionJobRouter()

    // Kernel-reported process start time — NOT the router's init time. The
    // router is created lazily, so on an already-running instance the first
    // service job is what initializes it; capturing Date() there made every
    // warm extract look "cold-launched" and quit the app when it finished.
    private let launchedAt = QuickActionJobRouter.processStartDate()
    private var pendingTransientQuit = false

    /// Set once any job (service or double-click URL) has been handled. The
    /// AppDelegate uses this to decide whether the launch was "alone" (§1.1)
    /// and therefore should show the welcome window after its grace period.
    private(set) var hasHandledJob = false

    /// True while an auto-started extraction session is in flight. A
    /// cold double-click can legitimately have zero on-screen windows
    /// (the restored welcome window is closed as a job safety net), and
    /// AppKit's default "last window closed → terminate" heuristic would
    /// kill the app — and the in-flight extraction with it. The AppDelegate
    /// consults this to hold termination until the session finishes.
    private(set) var hasActiveSession = false

    private init() {}

    private static func processStartDate() -> Date {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0,
              size >= MemoryLayout<kinfo_proc>.stride else {
            return Date()
        }
        // p_starttime is seconds since the Unix epoch (1970), not the
        // 2001 reference date Date defaults to.
        let start = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970:
            Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    /// A cold launch is one that happened within a few seconds of process
    /// start; a job arriving in that window was the reason the app launched.
    /// A warm instance keeps running after transient jobs complete.
    ///
    /// The window must stay tight: LaunchServices delivers a service/URL job
    /// to a freshly launched app in well under two seconds, but a user who
    /// opens zimZip manually can invoke a Finder service seconds later. A
    /// generous window (the old 10 s) quit an app the user had deliberately
    /// opened; a tight one risks the opposite miss only on pathologically
    /// slow launches, which merely leaves the app open afterwards.
    private static let coldLaunchWindow: TimeInterval = 3

    private var wasColdLaunched: Bool {
        Date().timeIntervalSince(launchedAt) < Self.coldLaunchWindow
    }

    // §1.7 also requires "no pre-existing windows". The welcome window
    // opens at launch by default, so it doesn't count; an explore window
    // means the user was actively working in zimZip and the job must not
    // close the app under them.
    private var hasPreExistingWorkWindows: Bool {
        NSApp.windows.contains {
            $0.isVisible && $0.identifier?.rawValue == "zimzip.explore"
        }
    }

    func handle(url: URL) {
        hasHandledJob = true
        // Safety net for the welcome window's delayed launch open (§1.1):
        // a service job that lands after the grace period may have found the
        // window on screen already; a job launch must never show it.
        if wasColdLaunched {
            WelcomeWindowManager.closeIfVisible()
        }

        guard let job = QuickActionJob.parse(url) else {
            // Plain file URLs (Finder double-click, "Open With…") follow the
            // §1.5 double-click behavior; everything else is unrecognized.
            if url.isFileURL {
                if ZimZipSettings().doubleClickBehavior == .extract,
                   ArchiveFormat.format(forFileName: url.lastPathComponent) != nil {
                    extractOnDoubleClick(files: [url])
                } else {
                    openExplore(files: [url])
                }
            } else {
                present(title: "zimZip",
                        message: "Received an unrecognized quick-action request.")
            }
            return
        }

        let names = job.files.map(\.lastPathComponent).joined(separator: ", ")
        switch job.kind {
        case .extractHere:
            extractHere(files: job.files, transient: job.transient)
            return
        case .extractPerSettings:
            extractHere(files: job.files, transient: false)
            return
        case .extractTo:
            openExtractDialog(files: job.files)
            return
        case .addToArchive:
            addFilesToNewArchive(files: job.files)
            return
        case .openArchive:
            openExplore(files: job.files)
            return
        case .inspectPackage:
            present(title: "Inspect Package",
                    message: "Inspect \(names). The package browser arrives in Milestone 3.")
        case .clonePackage:
            clonePackage(files: job.files)
            return
        }

        // §1.7: auto-quit only when zimZip was cold-launched to perform a
        // transient job; a warm launch keeps running.
        if job.transient && wasColdLaunched {
            pendingTransientQuit = true
        }
    }

    // §1.6: "Extract Here" batch-extracts into the destination resolved from
    // the §1.5 settings (location + layout), which the session seeds itself.
    private func extractHere(files: [URL], transient: Bool) {
        let session = ExtractSession(archives: files, autoStart: true)
        // Cancelled the destination-collision question (or nothing left to
        // do): stay put instead of opening a window for a job that never
        // started.
        guard session.phase == .running else { return }
        hasActiveSession = true
        ExtractWindowManager.shared.open(session: session, title: "Extracting")
        // §1.7: auto-quit only when zimZip was cold-launched to perform a
        // transient job AND the user has no explore windows of their own.
        // Re-checked at finish time so a window opened mid-extract counts.
        session.onFinished = { _ in
            self.hasActiveSession = false
            if transient && self.wasColdLaunched && !self.hasPreExistingWorkWindows {
                self.terminateSoon()
            }
        }
    }

    // §1.3: "Extract to…" opens only a destination folder picker. The
    // session keeps all extraction choices one-off and inherits the app's
    // named-folder setting without writing the picked folder back to Settings.
    private func openExtractDialog(files: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Extract"
        panel.message = files.count == 1
            ? "Choose a destination folder for \(files[0].lastPathComponent)"
            : "Choose a destination folder for \(files.count) archives"

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let settings = ZimZipSettings()
        let session = ExtractSession(archives: files)
        session.destinationMode = .customFolder
        session.customFolderURL = destination
        session.useNamedFolder = settings.extractLayout == .namedFolder
        session.existingFileMode = .ask
        session.password = ""
        if session.needsPassword {
            let alert = NSAlert()
            alert.messageText = "Password required"
            alert.informativeText = "Enter the archive password to continue."
            alert.alertStyle = .informational
            let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0,
                                                               width: 240, height: 24))
            alert.accessoryView = passwordField
            alert.addButton(withTitle: "Extract")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            session.password = passwordField.stringValue
        }
        session.start()

        guard session.phase == .running else { return }
        hasActiveSession = true
        ExtractWindowManager.shared.open(session: session,
                                         title: "Extracting")
        session.onFinished = { _ in
            self.hasActiveSession = false
        }
    }

    // §1.5: double-click with "Extract to preferred location" extracts to
    // the settings-resolved destination (location + layout). The session
    // brings the result to the front in Finder on success. No explore
    // window is opened.
    private func extractOnDoubleClick(files: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        let session = ExtractSession(archives: files, autoStart: true)
        // The collision question was cancelled (or nothing to do): don't
        // leave the app hanging after a cold launch.
        guard session.phase == .running else {
            if wasColdLaunched { NSApp.terminate(nil) }
            return
        }
        hasActiveSession = true
        session.onFinished = { success in
            self.hasActiveSession = false
            if !success {
                if case let .failed(message) = session.phase {
                    self.present(title: "Extract", message: message)
                } else if let summary = session.resultSummary, !summary.isEmpty {
                    self.present(title: "Extract", message: summary)
                }
            }
            // §1.7 lifecycle: a cold launch that exists only to perform this
            // extraction quits once it is done, provided the user has not
            // opened windows of their own in the meantime. The quit is
            // deferred slightly so the session's Finder reveal request is
            // delivered before the process goes away.
            if self.wasColdLaunched && !self.hasPreExistingWorkWindows {
                self.terminateSoon()
            }
        }
    }

    // The explorer window (§1.2) keeps one window per archive; re-opening
    // an already-open archive focuses its existing window.
    private func openExplore(files: [URL]) {
        guard let url = files.first else {
            present(title: "Explore Archive", message: "No archive was selected to open.")
            return
        }
        ExploreWindowManager.shared.open(url: url)
    }

    // "Add to Archive": ask which archive type to create, then where to save
    // it, and open the New Archive builder with the selected items already
    // staged so the user can review/tweak before saving. NSAlert (one button
    // per format) rather than a sheet because a service invocation may
    // arrive with no window to attach one to.
    private func addFilesToNewArchive(files: [URL]) {
        guard !files.isEmpty else {
            present(title: "Add to Archive",
                    message: "No items were selected to add.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)

        let found = ToolRegistry().locateAll()
        // Only formats the ArchiveWriter can create — the builder's Save
        // must always be able to finish.
        let formats = CreateFormatOption.allAvailable(in: found)
            .filter { WelcomeModel.writerSupportedCreateIDs.contains($0.id) }
        guard !formats.isEmpty else {
            present(title: "Add to Archive",
                    message: "No supported archive tools were detected. "
                        + "Install 7-Zip with `brew install sevenzip` first.")
            return
        }

        let alert = NSAlert()
        alert.messageText = files.count == 1
            ? "Add \(files[0].lastPathComponent) to a new archive"
            : "Add \(files.count) items to a new archive"
        alert.informativeText = "Pick the archive type:"
        alert.addButton(withTitle: "Cancel")
        for format in formats {
            alert.addButton(withTitle: format.displayName)
        }
        // NSAlert numbers buttons from the right: Cancel (added first) is
        // leftmost; format buttons follow in added order from 1001 up.
        let response = alert.runModal()
        guard response != .alertFirstButtonReturn else { return }
        let index = Int(response.rawValue)
            - Int(NSApplication.ModalResponse.alertSecondButtonReturn.rawValue)
        guard formats.indices.contains(index) else { return }
        let format = formats[index]

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NewArchive.\(format.fileExtension)"
        panel.allowedContentTypes = [format.contentType]
        panel.message = files.count == 1
            ? "Choose where to create the \(format.displayName) archive."
            : "Choose where to create the \(format.displayName) archive containing \(files.count) items."
        panel.prompt = "Create"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        guard let archiveFormat = WelcomeModel.archiveFormat(forCreateID: format.id) else { return }
        // Default the builder's tool to the first installed tool that can
        // handle the format (same rule as the welcome screen).
        let installedIDs = Set(found.values.map { $0.descriptor.id })
        let toolID = FormatToolSupport.tools(for: archiveFormat)
            .first(where: { installedIDs.contains($0.id) })?.id ?? ""

        ExploreWindowManager.shared.openNewArchive(url: destination,
                                                   format: archiveFormat,
                                                   toolID: toolID,
                                                   initialFiles: files)
    }

    // §1.9: cloning always asks where the .zimpkg project folder is stored,
    // whether the job came from a Finder service or the welcome window.
    private func clonePackage(files: [URL]) {
        guard let pkg = files.first else {
            present(title: "Clone Package", message: "No package was selected to clone.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        guard let destination = PackageProjectFlow.askCloneDestination(for: pkg) else { return }
        present(title: "Clone Package",
                message: "Clone \(pkg.lastPathComponent) into \(destination.path). Package cloning arrives in Milestone 3.")
    }

    // Defers auto-quit so in-flight handoffs started just before the quit
    // are delivered to their destination processes first. Must outlast the
    // session's delayed Finder reveal (ExtractSession waits one second
    // before handing the destination folders to Finder).
    private func terminateSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            NSApp.terminate(nil)
        }
    }

    // NSAlert (rather than a SwiftUI .alert) so the confirmation shows
    // regardless of window state — a service invocation may arrive with
    // no key window, or with state-restored windows off-screen.
    private func present(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
        if pendingTransientQuit {
            pendingTransientQuit = false
            NSApp.terminate(nil)
        }
    }
}
