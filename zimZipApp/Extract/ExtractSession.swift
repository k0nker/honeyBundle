import AppKit
import SwiftUI
import ArchiveKit
import SharedSettings
import ToolRegistry

/// One extract job: one or more archives extracted with the dialog's current
/// settings (§1.3). "Extract to…" opens the configuration form; "Extract
/// Here" creates a session with `autoStart` seeded from Settings (§1.5) and
/// shows progress directly.
@MainActor
final class ExtractSession: ObservableObject {
    enum Phase: Equatable {
        case configuring
        case running
        case finished
        case failed(String)
    }

    let archives: [URL]

    @Published private(set) var phase: Phase = .configuring
    @Published var destinationMode: ExtractLocationMode
    @Published var customFolderURL: URL?
    @Published var useNamedFolder: Bool
    @Published var existingFileMode: FileExistsMode = .ask
    @Published var password: String = ""
    @Published private(set) var needsPassword = false
    /// Set when extraction failed because of a missing or wrong password;
    /// shown above the password field so the user knows why they are being
    /// prompted. Cleared when the run restarts.
    @Published var passwordHint: String?
    @Published private(set) var progress = ExtractProgress()
    @Published private(set) var logLines: [String] = []
    @Published private(set) var resultSummary: String?

    /// Invoked once when the session reaches a terminal phase (finished or
    /// failed), with success as the argument. Used by the transient-launch
    /// lifecycle (§1.7) to auto-quit after a cold-launched service extract.
    var onFinished: ((Bool) -> Void)?

    private let engine = ExtractEngine()
    private let lister = ArchiveLister()
    private let cancelFlag = CancelFlag()
    private var workTask: Task<Void, Never>?

    init(archives: [URL],
         autoStart: Bool = false,
         settings: ZimZipSettings = ZimZipSettings()) {
        self.archives = archives
        // Seed defaults from Settings (§1.5); a custom folder that no longer
        // resolves falls back to "same as archive".
        if settings.extractLocationMode == .customFolder,
           let folder = settings.extractFolder {
            destinationMode = .customFolder
            customFolderURL = folder
        } else {
            destinationMode = .sameAsArchive
        }
        useNamedFolder = settings.extractLayout == .namedFolder
        scanForEncryption()
        if autoStart {
            start()
        }
    }

    // MARK: - Destination resolution

    /// Applies the location/layout choices to one archive. Pure of the
    /// engine: the engine extracts into exactly the returned directory.
    func resolveDestination(for archiveURL: URL) -> URL {
        let base: URL
        switch destinationMode {
        case .sameAsArchive:
            base = archiveURL.deletingLastPathComponent()
        case .customFolder:
            base = customFolderURL ?? archiveURL.deletingLastPathComponent()
        }
        if useNamedFolder {
            return base.appendingPathComponent(
                ArchiveFormat.subfolderName(forPath: archiveURL.lastPathComponent))
        }
        return URL(fileURLWithPath: base.path)
    }

    // MARK: - Lifecycle

    func start() {
        guard phase == .configuring else { return }

        // Resolve destinations up front — configuration is frozen once the
        // run starts.
        var jobs: [(archive: URL, destination: URL, replaceExisting: Bool)] =
            archives.map { ($0, resolveDestination(for: $0), false) }

        // A named destination folder that already exists would otherwise be
        // silently merged into. Ask once per run whether to replace it or
        // extract alongside it with a counter suffix.
        if useNamedFolder {
            let collisions = jobs.map(\.destination).filter {
                FileManager.default.fileExists(atPath: $0.path)
            }
            if !collisions.isEmpty {
                guard let decision = askCollisionDecision(for: collisions) else {
                    return // cancelled — stay in the configuring phase
                }
                applyCollisionDecision(decision, to: &jobs)
            }
        }

        phase = .running
        cancelFlag.reset()
        logLines = []
        progress = ExtractProgress()
        passwordHint = nil

        let engine = self.engine
        let cancelFlag = self.cancelFlag
        let mode = existingFileMode
        let passwordValue = password.isEmpty ? nil : password

        workTask = Task.detached(priority: .utility) { [weak self] in
            var totalFiles = 0
            var lastDestination: URL?
            var failureMessage: String?
            var failureIsPasswordRelated = false

            for (archive, destination, replaceExisting) in jobs {
                if cancelFlag.isCancelled { break }
                let scoped = destination.startAccessingSecurityScopedResource()
                // Deferred to the end of this loop iteration (the previous
                // placement made the defer the last statement of the `if`,
                // so it ran immediately).
                defer {
                    if scoped { destination.stopAccessingSecurityScopedResource() }
                }
                do {
                    // "Replace" choice: clear the colliding folder first so
                    // the extraction lands in a clean directory.
                    if replaceExisting {
                        try FileManager.default.removeItem(at: destination)
                    }
                    let report = try engine.extract(
                        ExtractRequest(archiveURL: archive,
                                       destinationURL: destination,
                                       existingFileMode: mode,
                                       password: passwordValue),
                        progress: { update in
                            Task { @MainActor [weak self] in
                                self?.record(update)
                            }
                        },
                        shouldCancel: { cancelFlag.isCancelled })
                    totalFiles += report.filesExtracted
                    lastDestination = destination
                } catch let error as ExtractError {
                    if case .cancelled = error { break }
                    failureMessage = error.errorDescription
                    // A password-related failure is recoverable: show the
                    // password field instead of dead-ending in .failed.
                    failureIsPasswordRelated = error.isPasswordRelated
                } catch {
                    failureMessage = error.localizedDescription
                }
                if failureMessage != nil { break }
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                if let failureMessage {
                    if failureIsPasswordRelated {
                        // The archive needs a password (missing or wrong).
                        // Flip back to configuration so the user can type
                        // one and retry instead of hitting a dead end.
                        self.needsPassword = true
                        self.passwordHint = failureMessage
                        self.phase = .configuring
                    } else {
                        self.phase = .failed(failureMessage)
                        self.onFinished?(false)
                    }
                } else if cancelFlag.isCancelled {
                    self.phase = .finished
                    self.resultSummary = "Extraction cancelled."
                    self.onFinished?(false)
                } else {
                    self.phase = .finished
                    let noun = totalFiles == 1 ? "file" : "files"
                    let destinationPath = lastDestination?.path ?? ""
                    self.resultSummary =
                        "Extracted \(totalFiles) \(noun) to \(destinationPath)"
                    // Every successful extract, however it was triggered,
                    // brings its destination folders to the front in Finder.
                    // The hand-off is delayed a beat: opening the folder the
                    // instant extraction ends races the window manager and
                    // the reveal can land on the parent folder instead.
                    let destinations = jobs.map(\.destination)
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        self?.revealDestinations(destinations)
                    }
                    self.onFinished?(true)
                }
            }
        }
    }

    func cancel() {
        cancelFlag.cancel()
    }

    // MARK: - Destination collisions

    enum CollisionDecision {
        /// Extract alongside the existing folder under a `_2`, `_3`, … name.
        case keepBoth
        /// Delete the existing folder and extract into the original name.
        case replace
    }

    /// NSAlert (like QuickActionJobRouter.present) so the question shows
    /// regardless of window state — Extract Here auto-starts with no key
    /// window guaranteed.
    private func askCollisionDecision(for collisions: [URL]) -> CollisionDecision? {
        let names = collisions
            .map { "\"\($0.lastPathComponent)\"" }
            .joined(separator: ", ")
        let dir = collisions[0].deletingLastPathComponent().path

        let alert = NSAlert()
        alert.messageText = "Folder already exists"
        alert.informativeText = collisions.count == 1
            ? "\(names) already exists in \(dir).\nReplace it, or extract alongside it under a numbered name?"
            : "These folders already exist in \(dir): \(names).\nReplace them, or extract alongside under numbered names?"
        alert.addButton(withTitle: "Keep Both")       // default: non-destructive
        alert.addButton(withTitle: "Replace")
        let cancelButton = alert.addButton(withTitle: "Cancel")
        alert.buttons[1].hasDestructiveAction = true
        cancelButton.hasDestructiveAction = false

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .keepBoth
        case .alertSecondButtonReturn: return .replace
        default: return nil
        }
    }

    private func applyCollisionDecision(_ decision: CollisionDecision,
                                        to jobs: inout [(archive: URL, destination: URL, replaceExisting: Bool)]) {
        // Names claimed by an earlier pick in this batch count as occupied:
        // the renamed folders do not exist on disk until extraction runs, so
        // two archives resolving to the same name must not share a pick.
        var chosen: [URL] = []
        func isOccupied(_ url: URL) -> Bool {
            chosen.contains(url) || FileManager.default.fileExists(atPath: url.path)
        }

        for index in jobs.indices
        where FileManager.default.fileExists(atPath: jobs[index].destination.path) {
            switch decision {
            case .keepBoth:
                let unique = DestinationNamer.uniqueURL(
                    for: jobs[index].destination, exists: isOccupied)
                chosen.append(unique)
                jobs[index].destination = unique
            case .replace:
                jobs[index].replaceExisting = true
            }
        }
    }

    // MARK: - Internals

    /// Brings each destination folder to the front in Finder. Finder
    /// reuses (and front-mosts) an already-open window for the same
    /// folder rather than stacking duplicates. Security-scoped access is
    /// granted around the reveal for bookmarked custom folders.
    private func revealDestinations(_ destinations: [URL]) {
        var seen = Set<String>()
        for destination in destinations where seen.insert(destination.path).inserted {
            let scoped = destination.startAccessingSecurityScopedResource()
            NSWorkspace.shared.open(destination)
            if scoped { destination.stopAccessingSecurityScopedResource() }
        }
    }

    private func record(_ update: ExtractProgress) {
        progress = update
        guard !update.logLine.isEmpty else { return }
        logLines.append(update.logLine)
        // Bound the log so huge archives cannot grow it without limit.
        if logLines.count > 500 {
            logLines.removeFirst(logLines.count - 500)
        }
    }

    /// Shows the password field when any archive in the job is encrypted.
    private func scanForEncryption() {
        let lister = self.lister
        let urls = archives
        Task.detached(priority: .utility) { [weak self] in
            var encrypted = false
            for url in urls {
                do {
                    let listing = try lister.list(url)
                    if listing.hasEncryptedContent {
                        encrypted = true
                        break
                    }
                } catch let error as ArchiveListError {
                    // For header-encrypted (or fully encrypted) 7z archives
                    // the lister cannot even read the file list without a
                    // password — 7zz prompts on stdout, which the failure
                    // message now carries. Treat that as "encrypted".
                    if case .toolFailed(_, _, let message) = error,
                       ExtractError.messageLooksPasswordRelated(message) {
                        encrypted = true
                        break
                    }
                } catch {
                    // Other failures: leave needsPassword alone.
                }
            }
            guard encrypted else { return }
            await MainActor.run { self?.needsPassword = true }
        }
    }
}

/// Thread-safe cancellation flag shared between the UI and the extract task.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func reset() {
        lock.lock(); cancelled = false; lock.unlock()
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
}

/// Owns the extract window. One window at a time: opening a new job closes
/// (and thereby cancels) any previous one.
@MainActor
final class ExtractWindowManager {
    static let shared = ExtractWindowManager()

    private var window: NSWindow?

    private init() {}

    func open(session: ExtractSession, title: String) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Closing the old window cancels its session via the delegate.
        window?.close()

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        newWindow.title = title
        newWindow.isReleasedWhenClosed = false
        newWindow.identifier = NSUserInterfaceItemIdentifier("zimzip.extract")
        newWindow.center()

        let delegate = ExtractWindowCloseDelegate { [weak self, weak session] in
            if let self, self.window === newWindow {
                self.window = nil
            }
            session?.cancel()
        }
        newWindow.delegate = delegate
        newWindow.contentView = NSHostingView(
            rootView: ExtractDialogView(session: session))

        window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
    }
}

/// Cancels the session and clears the manager's registry when the window
/// closes — including the user closing it mid-extraction.
private final class ExtractWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}