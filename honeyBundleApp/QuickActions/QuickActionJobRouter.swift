import AppKit
import ArchiveKit
import Darwin
import SharedSettings
import SwiftUI
import ToolRegistry

// Hosts jobs handed over from the Quick Action extension via the
// honeybundle-quickaction URL scheme (§1.6), with the transient auto-quit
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

    // Latched synchronously when a quick job claims a cold launch, so the
    // auto-quit decision survives a slow password prompt: evaluating
    // wasColdLaunched at finish time read false once the user spent more
    // than the cold window typing, and the app never closed.
    private var ownsQuickLaunch = false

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
    /// opens honeyBundle manually can invoke a Finder service seconds later.
    /// The decision is latched once at job time (ownsQuickLaunch), so a slow
    /// interaction afterwards cannot flip it; the tradeoff is that a user
    /// who manually opens the app and runs a service within this window has
    /// the app closed after the job finishes.
    private static let coldLaunchWindow: TimeInterval = 5

    private var wasColdLaunched: Bool {
        Date().timeIntervalSince(launchedAt) < Self.coldLaunchWindow
    }

    // §1.7 also requires "no windows of the user's own". The welcome window
    // opens at launch by default, so it doesn't count, and neither does the
    // job's own extraction window. Any other visible or miniaturized window
    // means the user is actively working in honeyBundle and the job must not
    // close the app under them.
    private var hasBlockingWindows: Bool {
        NSApp.windows.contains { window in
            guard window.isVisible || window.isMiniaturized else { return false }
            if window.identifier?.rawValue == "welcome"
                || window.title == "honeyBundle" { return false }
            if window.identifier?.rawValue == "honeybundle.extract" { return false }
            return true
        }
    }

    /// Mirrors the §1.5 plain-URL dispatch: a file double-click that the
    /// settings turn into an automatic extraction session.
    private func isDoubleClickAutoExtract(url: URL, job: QuickActionJob?) -> Bool {
        guard job == nil, url.isFileURL else { return false }
        guard url.pathExtension.lowercased() != "pkg" else { return false }
        return HoneyBundleSettings().doubleClickBehavior == .extract
            && ArchiveFormat.format(forFileName: url.lastPathComponent) != nil
    }

    func handle(url: URL) {
        hasHandledJob = true
        let job = QuickActionJob.parse(url)
        // Safety net for the welcome window's delayed launch open (§1.1):
        // a service job that lands after the grace period may have found the
        // window on screen already; a job launch must never show it.
        // "Create Archive" is the exception — it deliberately shows the
        // welcome window, and closing it here would race the open and
        // terminate the app when the last window goes away.
        if wasColdLaunched, job?.kind != .addToArchive {
            // When the user opted into "show welcome at launch" (§1.1), a
            // job launch keeps the welcome window; the exception is the cold
            // double-click auto-extract flow, where the extraction session
            // takes over the screen (§1.5).
            let keepWelcome = HoneyBundleSettings().showWelcomeOnLaunch
                && !isDoubleClickAutoExtract(url: url, job: job)
            if !keepWelcome {
                WelcomeWindowManager.closeIfVisible()
            }
        }

        guard let job else {
            // Plain file URLs (Finder double-click, "Open With…") follow the
            // §1.5 double-click behavior; everything else is unrecognized.
            if url.isFileURL {
                if url.pathExtension.lowercased() == "pkg" {
                    // §1.9: .pkg files are not archives; they open in the
                    // read-only package viewer.
                    PkgViewerWindowManager.shared.open(url: url)
                } else if url.pathExtension.lowercased() == "honeypkg" {
                    // .honeypkg projects open in the editable builder
                    // window, never the archive explorer.
                    PkgEditorWindowManager.shared.open(url: url)
                } else if HoneyBundleSettings().doubleClickBehavior == .extract,
                   ArchiveFormat.format(forFileName: url.lastPathComponent) != nil {
                    extractOnDoubleClick(files: [url])
                } else {
                    openExplore(files: [url])
                }
            } else {
                present(title: "honeyBundle",
                        message: "Received an unrecognized quick-action request.")
            }
            return
        }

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
            openPackageBrowser(files: job.files)
            return
        case .clonePackage:
            clonePackage(files: job.files)
            return
        case .quickCreateArchive:
            quickCreateArchive(files: job.files)
            return
        }
    }

    // §1.6: "Extract Here" batch-extracts into the destination resolved from
    // the §1.5 settings (location + layout), which the session seeds itself.
    // No autoStart: an encrypted archive must be prompted up front — the
    // session's async encryption scan cannot finish before init returns,
    // and a failed first run with no password is the only fallback.
    private func extractHere(files: [URL], transient: Bool) {
        // Latch synchronously while the job is still within the cold window.
        if transient && wasColdLaunched { ownsQuickLaunch = true }
        // Claim the no-terminate flag synchronously: a cold launch may
        // have closed the welcome window above, and AppKit's "last window
        // closed → terminate" heuristic would kill the app before the
        // password prompt or the extraction window ever appears.
        hasActiveSession = true
        let session = ExtractSession(archives: files,
                                     autoResolveFolderCollisions: true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A wrong password drops the run back to .configuring; the
            // session calls this hook so we can prompt and restart it.
            self.armPasswordRetry(on: session)
            if await session.archivesEncrypted() {
                guard let password = self.promptForExtractPassword() else {
                    self.hasActiveSession = false
                    if self.ownsQuickLaunch { NSApp.terminate(nil) }
                    return
                }
                session.password = password
            }
            session.start()
            // Nothing to do (defensive — collisions now renumber silently):
            // don't leave the app hanging after a cold launch.
            guard session.phase == .preparing || session.phase == .running else {
                self.hasActiveSession = false
                if self.ownsQuickLaunch { NSApp.terminate(nil) }
                return
            }
            ExtractWindowManager.shared.open(session: session,
                                             title: "Extracting")
            // §1.7: auto-quit only when honeyBundle was cold-launched to
            // perform a transient job AND the user has no explore windows
            // of their own. Re-checked at finish time so a window opened
            // mid-extract counts.
            session.onFinished = { _ in
                self.hasActiveSession = false
                if transient && self.ownsQuickLaunch && !self.hasBlockingWindows {
                    self.terminateSoon()
                }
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

        let settings = HoneyBundleSettings()
        let session = ExtractSession(archives: files)
        session.destinationMode = .customFolder
        session.customFolderURL = destination
        session.useNamedFolder = settings.extractLayout == .namedFolder
        session.existingFileMode = .ask
        session.autoResolveFolderCollisions = true
        session.password = ""
        // The encryption scan is async, so `needsPassword` is still false
        // here; ask directly and prompt up front instead of letting the
        // first run fail with no password.
        hasActiveSession = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.armPasswordRetry(on: session)
            if await session.archivesEncrypted() {
                guard let password = self.promptForExtractPassword() else {
                    self.hasActiveSession = false
                    return
                }
                session.password = password
            }
            session.start()
            guard session.phase == .preparing || session.phase == .running else {
                self.hasActiveSession = false
                return
            }
            ExtractWindowManager.shared.open(session: session,
                                             title: "Extracting")
            session.onFinished = { _ in
                self.hasActiveSession = false
            }
        }
    }

    // §1.5: double-click with "Extract to preferred location" extracts to
    // the settings-resolved destination (location + layout). The session
    // brings the result to the front in Finder on success. No explore
    // window is opened.
    private func extractOnDoubleClick(files: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        // Latch synchronously while the job is still within the cold window.
        if wasColdLaunched { ownsQuickLaunch = true }
        // Claim the no-terminate flag synchronously: a cold launch closed
        // the welcome window above, and AppKit would otherwise run its
        // "last window closed → terminate" heuristic during the await
        // below — killing the app before the password prompt or the
        // extraction window ever appears. Every early exit releases it.
        hasActiveSession = true
        // No autoStart: an encrypted archive must be prompted up front —
        // this flow has no window to host the config-form password field a
        // failed run falls back to.
        let session = ExtractSession(archives: files,
                                     autoResolveFolderCollisions: true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A wrong password drops the run back to .configuring; the
            // session calls this hook so we can prompt and restart it.
            self.armPasswordRetry(on: session)
            if await session.archivesEncrypted() {
                guard let password = self.promptForExtractPassword() else {
                    self.hasActiveSession = false
                    if self.ownsQuickLaunch { NSApp.terminate(nil) }
                    return
                }
                session.password = password
            }
            session.start()
            // Nothing to do (defensive — collisions now renumber silently):
            // don't leave the app hanging after a cold launch.
            guard session.phase == .preparing || session.phase == .running else {
                self.hasActiveSession = false
                if self.ownsQuickLaunch { NSApp.terminate(nil) }
                return
            }
            session.onFinished = { success in
                self.hasActiveSession = false
                if !success {
                    if case let .failed(message) = session.phase {
                        self.present(title: "Extract", message: message)
                    } else if let summary = session.resultSummary,
                              !summary.isEmpty {
                        self.present(title: "Extract", message: summary)
                    }
                }
                // §1.7 lifecycle: a launch claimed by this extraction quits
                // once it is done, provided the user has not opened windows
                // of their own in the meantime. The quit is deferred
                // slightly so the session's Finder reveal request is
                // delivered before the process goes away.
                if self.ownsQuickLaunch && !self.hasBlockingWindows {
                    self.terminateSoon()
                }
            }
        }
    }

    /// The Extract-To flow's password prompt, shared by the headless
    /// double-click flow. Returns nil when the user cancels.
    /// Wires the wrong-password retry hook on a headless extract session.
    /// The closure holds the session weakly — the session owns the closure.
    private func armPasswordRetry(on session: ExtractSession) {
        session.onPasswordRequired = { [weak session] in
            guard let session,
                  let password = self.promptForExtractPassword() else {
                self.hasActiveSession = false
                if self.ownsQuickLaunch { NSApp.terminate(nil) }
                return
            }
            session.password = password
            session.passwordHint = nil
            session.start()
        }
    }

    private func promptForExtractPassword() -> String? {
        let alert = NSAlert()
        alert.messageText = "Password required"
        alert.informativeText = "Enter the archive password to continue."
        alert.alertStyle = .informational
        // Keep the prompt above other windows (e.g. the welcome or
        // explorer window) while it waits for input.
        alert.window.level = .floating
        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0,
                                                           width: 240, height: 24))
        alert.accessoryView = passwordField
        alert.window.initialFirstResponder = passwordField
        alert.addButton(withTitle: "Extract")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return passwordField.stringValue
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

    // §1.9: the read-only .pkg browser keeps one window per package path.
    private func openPackageBrowser(files: [URL]) {
        guard let url = files.first else {
            present(title: "Inspect Package", message: "No package was selected to inspect.")
            return
        }
        guard url.pathExtension.lowercased() == "pkg" else {
            present(title: "Inspect Package",
                    message: "\(url.lastPathComponent) is not a .pkg package.")
            return
        }
        PkgViewerWindowManager.shared.open(url: url)
    }

    // "honeyBundle: Create Archive": stage the selected items and present the
    // welcome window's create sheet, so the quick action reuses the same
    // popup as the welcome screen instead of a bespoke picker.
    private func addFilesToNewArchive(files: [URL]) {
        guard !files.isEmpty else {
            present(title: "Create Archive",
                    message: "No items were selected to add.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        WelcomeModel.shared.stageFilesForCreate(files)
    }

    // "honeyBundle: Quick Create Archive": build directly from the Settings →
    // Quick Archive defaults — no save panel, no options window. Runs off
    // the main thread behind a small progress panel (the Archive Utility
    // school: one bar, elapsed time, cancel), then reveals the finished
    // archive in Finder. Transient per §1.7: a cold launch claimed by this
    // job quits once it finishes, unless the user has windows of their own.
    private func quickCreateArchive(files: [URL]) {
        guard !files.isEmpty else {
            present(title: "Quick Create Archive",
                    message: "No items were selected to compress.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        // Latch synchronously while the job is still within the cold window.
        if wasColdLaunched { ownsQuickLaunch = true }

        let format = QuickArchiveDefaults.resolvedFormat()
        // Existence-only scan: version probes spawn a subprocess per tool
        // and would stall the Settings pane's refresh loop.
        guard let tool = FormatToolSupport.tools(for: format).first,
              ToolRegistry().installedToolIDs().contains(tool.id) else {
            present(title: "Quick Create Archive",
                    message: "No installed tool can create \(format.displayName) archives. Pick another format in Settings → Quick Archive.")
            return
        }

        let mutations: [ArchiveMutation] = files
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { .add(sourceURL: $0, targetPath: $0.lastPathComponent) }
        guard !mutations.isEmpty else {
            present(title: "Quick Create Archive",
                    message: "There is nothing to compress.")
            return
        }

        let folder = QuickArchiveDefaults.resolvedFolder()
        let destination = QuickArchiveDefaults.destinationURL(for: files,
                                                              format: format,
                                                              in: folder)
        // Quick Archive deliberately offers no password option; restrict
        // the stored blob to what this format×tool pair actually offers.
        let options = QuickArchiveDefaults.loadOptions()
            .restricted(to: OptionSchema.schemas(for: format).map(\.key))

        let cancel = CancelFlag()
        let stripMacOSFiles = HoneyBundleSettings().stripMacOSFiles
        hasActiveSession = true
        let progress = CreateProgressModel()
        QuickCreateWindowManager.shared.open(cancel: cancel,
                                             progress: progress,
                                             startedAt: Date())

        Task { @MainActor [weak self] in
            // Pre-create scan: symlinks get the settings' automatic policy
            // (Quick Create never prompts), and the file count becomes the
            // progress bar's denominator.
            let sources = mutations.compactMap { mutation -> URL? in
                if case .add(let sourceURL, _) = mutation { return sourceURL }
                return nil
            }
            let scan = await Task.detached(priority: .userInitiated) {
                try? SymlinkScanner.scan(sources: sources,
                                         shouldCancel: { cancel.isCancelled })
            }.value
            guard let self else { return }
            if cancel.isCancelled {
                self.hasActiveSession = false
                QuickCreateWindowManager.shared.close()
                return
            }
            var symlinkPolicies: [String: SymlinkPolicy]?
            if let scan, !scan.liveSymlinks.isEmpty {
                var autoPolicy = SymlinkPolicy(
                    rawValue: HoneyBundleSettings().quickArchiveSymlinkPolicy)
                    ?? .retainAsFile
                // A stored `.keepAsSymlink` for a stream format (picker
                // now gates it) would keep links the writer dereferences.
                if autoPolicy == .keepAsSymlink && !format.supportsStoredSymlinks {
                    autoPolicy = .retainAsFile
                }
                var stamped: [String: SymlinkPolicy] = [:]
                for link in scan.liveSymlinks {
                    stamped[link.path] = autoPolicy
                }
                symlinkPolicies = stamped
                // Seed after stamping: pulled-in directory links count
                // as their target's contents, broken links drop out.
                progress.reset(total: scan.archivedFileCount(
                    policies: stamped, defaultPolicy: autoPolicy))
            } else if let scan, !scan.symlinks.isEmpty {
                // Broken-only: staging drops them, so keep the
                // policy path instead of the plain fast path.
                symlinkPolicies = [:]
                progress.reset(total: scan.archivedFileCount(
                    policies: [:], defaultPolicy: .retainAsFile))
            } else {
                progress.reset(total: scan?.fileCount ?? 0)
            }

            let warnings = WarningBox()
            let throttler = ProgressThrottler { event in
                Task { @MainActor in progress.update(event) }
            }
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try ArchiveWriter(stripMacOSFiles: stripMacOSFiles)
                        .apply(mutations: mutations,
                               to: destination,
                               rebuildPlan: ArchiveRebuildPlan(
                                   targetFormat: format,
                                   tool: tool,
                                   options: options),
                               symlinkPolicies: symlinkPolicies,
                               onProgress: throttler.emit,
                               onWarning: warnings.add,
                               shouldCancel: { cancel.isCancelled })
                }
            }.value
            self.hasActiveSession = false
            QuickCreateWindowManager.shared.close()
            switch result {
            case .success(let url):
                if let warning = warnings.all.first {
                    self.present(title: "Quick Create Archive",
                                 message: "Archive created with a warning: \(warning)")
                }
                // The `open -R` completion signal: Finder brings the
                // finished archive to the front, selected.
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .failure(let error):
                if case ArchiveWriteError.cancelled = error {
                    // Cancelling is a deliberate outcome — no alert.
                } else {
                    self.present(title: "Quick Create Archive",
                                 message: error.localizedDescription)
                }
            }
            // §1.7 lifecycle: same rules as the transient extract flows —
            // deferred so the Finder reveal lands before the quit.
            if self.ownsQuickLaunch && !self.hasBlockingWindows {
                self.terminateSoon()
            }
        }
    }

    // §1.9: cloning always asks where the .honeypkg project folder is stored,
    // whether the job came from a Finder service or the welcome window.
    private func clonePackage(files: [URL]) {
        guard let pkg = files.first else {
            present(title: "Clone Package", message: "No package was selected to clone.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        guard let destination = PackageProjectFlow.askCloneDestination(for: pkg) else { return }
        present(title: "Clone Package",
                message: "Clone \(pkg.lastPathComponent) into \(destination.path). Package cloning arrives in Milestone 5.")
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
