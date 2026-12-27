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
        /// Pre-flight listing and disk checks, before the first child runs.
        case preparing
        case running
        case finished
        case failed(String)
    }

    /// Entry facts from a pre-flight listing, for the configuration
    /// summary. Keyed by archive path.
    struct ArchiveFact: Sendable {
        /// Non-directory entry count.
        var fileCount: Int
        /// Uncompressed total in bytes, when the listing reports sizes.
        var uncompressedBytes: Int64?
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
    @Published private(set) var startDate: Date?
    @Published private(set) var resultSummary: String?
    /// Listing facts for the configuration summary; filled off the
    /// main actor and read by the view as listings arrive.
    @Published private(set) var archiveFacts: [String: ArchiveFact] = [:]

    /// Named-folder extraction from Finder-initiated flows (double-click,
    /// quick actions) renumbers a colliding destination folder with a
    /// counter suffix instead of asking Replace/Keep-Both: the modal
    /// breaks the hand-off flow and keeps a transient app alive.
    var autoResolveFolderCollisions = false

    /// Invoked once when the session reaches a terminal phase (finished or
    /// failed), with success as the argument. Used by the transient-launch
    /// lifecycle (§1.7) to auto-quit after a cold-launched service extract.
    var onFinished: ((Bool) -> Void)?

    /// Invoked when a run falls back to configuration because the archive
    /// needs a password (missing or wrong). Windowless flows use it to
    /// prompt and restart the session.
    var onPasswordRequired: (() -> Void)?

    private let engine = ExtractEngine()
    private let lister = ArchiveLister()
    private let cancelFlag = CancelFlag()
    /// One `ArchiveLister.list` per archive, shared by the encryption
    /// scan, the configuration facts, the disk check, and the
    /// per-job progress totals — instead of re-listing the same
    /// archive three times.
    private let listingCache = ListingCache()
    private var workTask: Task<Void, Never>?

    init(archives: [URL],
         autoStart: Bool = false,
         autoResolveFolderCollisions: Bool = false,
         settings: HoneyBundleSettings = HoneyBundleSettings()) {
        self.archives = archives
        // Must be set before autoStart runs start() below — a collision
        // asked inside start() would block the caller.
        self.autoResolveFolderCollisions = autoResolveFolderCollisions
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
        refreshArchiveFacts()
        if autoStart {
            start()
        }
    }

    /// Lists one archive through the shared cache; called off the main
    /// actor so the listing tools never block the UI.
    func fetchListing(_ url: URL) async -> ArchiveListing? {
        if let cached = listingCache.get(url) { return cached }
        let lister = self.lister
        let listing = await Task.detached(priority: .utility) {
            try? lister.list(url)
        }.value
        if let listing { listingCache.set(url, listing) }
        return listing
    }

    /// Populates `archiveFacts` for the configuration summary from the
    /// same cached listings the run reuses.
    private func refreshArchiveFacts() {
        let urls = archives
        Task { @MainActor [weak self] in
            for url in urls {
                guard let self, let listing = await self.fetchListing(url) else { continue }
                self.archiveFacts[url.path] = ArchiveFact(
                    fileCount: listing.entries.filter { !$0.isDirectory }.count,
                    uncompressedBytes: listing.totalUncompressedSize)
            }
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
        // silently merged into. Finder-initiated flows renumber the new
        // folder with a counter suffix automatically; other flows ask once
        // per run whether to replace it or extract alongside it.
        if useNamedFolder {
            let collisions = jobs.map(\.destination).filter {
                FileManager.default.fileExists(atPath: $0.path)
            }
            if !collisions.isEmpty {
                if autoResolveFolderCollisions {
                    applyCollisionDecision(.keepBoth, to: &jobs)
                } else {
                    guard let decision = askCollisionDecision(for: collisions) else {
                        return // cancelled — stay in the configuring phase
                    }
                    applyCollisionDecision(decision, to: &jobs)
                }
            }
        }

        phase = .preparing
        cancelFlag.reset()
        progress = ExtractProgress(phase: .preparing)
        startDate = nil
        passwordHint = nil

        let engine = self.engine
        let lister = self.lister
        let cancelFlag = self.cancelFlag
        let mode = existingFileMode
        let useNamedFolder = self.useNamedFolder
        let passwordValue = password.isEmpty ? nil : password

        workTask = Task.detached(priority: .utility) { [weak self] in
            var totalFiles = 0
            var totalBytes: Int64 = 0
            var lastDestination: URL?
            var failureMessage: String?
            var failureIsPasswordRelated = false

            // Pre-flight: list each archive once into the shared cache.
            // The same listing feeds the disk check, the per-job
            // progress totals, and the summary bytes, so no archive
            // is listed more than once.
            var listings: [String: ArchiveListing] = [:]
            for job in jobs {
                if cancelFlag.isCancelled { break }
                if let cached = self?.listingCache.get(job.archive) {
                    listings[job.archive.path] = cached
                } else if let listing = try? lister.list(job.archive) {
                    self?.listingCache.set(job.archive, listing)
                    listings[job.archive.path] = listing
                }
            }

            // Pre-flight disk check: warn (and offer to continue) when a
            // destination volume would drop below the 5 GB reserve after
            // extraction. Capacity is purgeable-aware — see tightSpace.
            let tight = Self.tightSpace(
                jobs: jobs, listings: listings,
                reserveBytes: 5 * 1024 * 1024 * 1024)
            if !tight.isEmpty {
                let proceed = await MainActor.run { [weak self] in
                    self?.askAboutTightSpace(tight) ?? false
                }
                if !proceed {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.phase = .finished
                        self.resultSummary = "Extraction cancelled."
                        self.onFinished?(false)
                    }
                    return
                }
            }

            // The first child is about to start: now the clock starts
            // and the running phase takes over from preparing.
            if !cancelFlag.isCancelled {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.phase = .running
                    self.startDate = Date()
                    self.progress = ExtractProgress(phase: .extracting)
                }
            }

            // Staged extraction: every archive lands in a private temp
            // folder first and is moved into place only after its job
            // extracts cleanly. A cancel or failure therefore never
            // touches the destination — the standard atomic-extract
            // practice.
            let fm = FileManager.default
            let stagingRoot = fm.temporaryDirectory.appendingPathComponent(
                "honeyBundle-extract-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: stagingRoot,
                                       withIntermediateDirectories: true)
            } catch {
                failureMessage = "Could not create a temporary staging folder."
            }
            defer { try? fm.removeItem(at: stagingRoot) }

            for (index, job) in jobs.enumerated() where failureMessage == nil {
                if cancelFlag.isCancelled { break }
                let jobStaging = stagingRoot.appendingPathComponent(
                    "item-\(index)", isDirectory: true)
                do {
                    let listing = listings[job.archive.path]
                    let filesTotal = listing?
                        .entries.filter { !$0.isDirectory }.count
                    let request = ExtractRequest(
                        archiveURL: job.archive,
                        destinationURL: jobStaging,
                        existingFileMode: mode,
                        password: passwordValue,
                        filesTotal: filesTotal,
                        knownEncrypted: listing?.hasEncryptedContent)
                    let coalescer = ProgressCoalescer()
                    let report = try engine.extract(
                        request,
                        progress: { update in
                            coalescer.submit(update) { [weak self] update in
                                guard let self else { return }
                                MainActor.assumeIsolated {
                                    self.record(update)
                                }
                            }
                        },
                        shouldCancel: { cancelFlag.isCancelled })
                    totalFiles += report.filesExtracted
                    totalBytes += report.bytesExtracted

                    // First moment the destination is touched: move the
                    // staged tree into place, honoring the file-exists
                    // mode and cancel requests along the way.
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.record(ExtractProgress(
                            phase: .moving,
                            filesDone: self.progress.filesDone,
                            filesTotal: self.progress.filesTotal))
                    }
                    let scoped = job.destination.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { job.destination.stopAccessingSecurityScopedResource() }
                    }
                    if useNamedFolder {
                        // The staged folder becomes the destination folder.
                        if job.replaceExisting ||
                                fm.fileExists(atPath: job.destination.path) {
                            try? fm.removeItem(at: job.destination)
                        }
                        try fm.moveItem(at: jobStaging, to: job.destination)
                    } else {
                        try await Self.moveStagedEntries(
                            jobStaging: jobStaging,
                            into: job.destination,
                            mode: mode,
                            cancelFlag: cancelFlag,
                            askReplacements: { names in
                                await MainActor.run { [weak self] in
                                    self?.askReplacementDecision(names)
                                }
                            })
                    }
                    lastDestination = job.destination
                } catch let error as ExtractError {
                    if case .cancelled = error { break }
                    failureMessage = error.errorDescription
                    // A password-related failure is recoverable: show the
                    // password field instead of dead-ending in .failed.
                    failureIsPasswordRelated = error.isPasswordRelated
                } catch {
                    failureMessage = error.localizedDescription
                }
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
                        self.onPasswordRequired?()
                    } else {
                        self.phase = .failed(failureMessage)
                        self.onFinished?(false)
                    }
                } else if cancelFlag.isCancelled {
                    self.phase = .finished
                    self.resultSummary = "Extraction cancelled — destination unchanged."
                    self.onFinished?(false)
                } else {
                    self.phase = .finished
                    let noun = totalFiles == 1 ? "file" : "files"
                    let destinationPath = lastDestination?.path ?? ""
                    let formatter = ByteCountFormatter()
                    formatter.countStyle = .file
                    self.resultSummary = totalBytes > 0
                        ? "Extracted \(totalFiles) \(noun) (\(formatter.string(fromByteCount: totalBytes))) to \(destinationPath)"
                        : "Extracted \(totalFiles) \(noun) to \(destinationPath)"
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

    // MARK: - Staged-extraction helpers

    /// Summarizes destination volumes that would fall below `reserveBytes`
    /// free after extraction, based on each archive's total uncompressed
    /// size. Capacity comes from `volumeAvailableCapacityForImportantUsage`
    /// — the purgeable-aware figure macOS itself uses, unlike the raw free
    /// space `df`/statfs report. Archives whose listing cannot be read
    /// (e.g. header-encrypted) contribute no estimate.
    ///
    /// The precheck is lazy: archives over 500 MB compressed skip the
    /// full listing entirely and rely on the engine surfacing write
    /// failures as the extraction runs. The eager listing only runs for
    /// archives under the threshold, where it is cheap.
    nonisolated static let tightSpaceListingThreshold: Int64 =
        500 * 1024 * 1024

    nonisolated static func tightSpace(
            jobs: [(archive: URL, destination: URL, replaceExisting: Bool)],
            listings: [String: ArchiveListing],
            reserveBytes: Int64) -> [(base: URL, needed: Int64, available: Int64)] {
        var neededByBase: [String: (url: URL, needed: Int64)] = [:]
        for job in jobs {
            if let onDisk = try? job.archive.resourceValues(
                    forKeys: [.fileSizeKey]).fileSize,
               Int64(onDisk) > tightSpaceListingThreshold {
                continue
            }
            guard let size = listings[job.archive.path]?.totalUncompressedSize else { continue }
            let base = job.destination.deletingLastPathComponent().standardizedFileURL
            var entry = neededByBase[base.path] ?? (base, 0)
            entry.needed += size
            neededByBase[base.path] = entry
        }
        var tight: [(base: URL, needed: Int64, available: Int64)] = []
        for (_, entry) in neededByBase {
            guard let values = try? entry.url.resourceValues(
                    forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
                  let available = values.volumeAvailableCapacityForImportantUsage
            else { continue }
            if Int64(available) - entry.needed < reserveBytes {
                tight.append((entry.url, entry.needed, Int64(available)))
            }
        }
        return tight
    }

    private func askAboutTightSpace(_ tight: [(base: URL, needed: Int64, available: Int64)]) -> Bool {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let lines = tight.map { t in
            "\(t.base.lastPathComponent) (\(t.base.path)): needs about \(formatter.string(fromByteCount: t.needed)), has \(formatter.string(fromByteCount: t.available)) available"
        }.joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "Not enough disk space"
        alert.informativeText =
            "Extraction would leave less than 5 GB free on the destination volume:\n\(lines)\n\nCancel the extraction, or continue anyway?"
        alert.addButton(withTitle: "Cancel")        // default: non-destructive
        alert.addButton(withTitle: "Continue")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Moves a job's staged top-level entries into the destination,
    /// honoring the file-exists mode. `askReplacements` is asked (on the
    /// main actor) when the mode is `.ask` and collisions exist; it
    /// returns nil when the user cancels, which aborts the run — files
    /// already moved stay, files not yet moved stay in staging (which the
    /// run's cleanup deletes).
    nonisolated static func moveStagedEntries(
            jobStaging: URL,
            into destination: URL,
            mode: FileExistsMode,
            cancelFlag: CancelFlag,
            askReplacements: ([String]) async -> ReplaceDecision?) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let stagedNames = try fm.contentsOfDirectory(atPath: jobStaging.path)

        var effectiveMode = mode
        if mode == .ask {
            let collisions = stagedNames.filter {
                fm.fileExists(atPath: destination.appendingPathComponent($0).path)
            }
            if !collisions.isEmpty {
                if cancelFlag.isCancelled { throw ExtractError.cancelled }
                guard let decision = await askReplacements(collisions) else {
                    throw ExtractError.cancelled
                }
                switch decision {
                case .replace: break
                case .skip: effectiveMode = .skip
                case .cancel: throw ExtractError.cancelled
                }
            }
        }

        for name in stagedNames {
            if cancelFlag.isCancelled { throw ExtractError.cancelled }
            let from = jobStaging.appendingPathComponent(name)
            let to = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) {
                switch effectiveMode {
                case .overwrite, .ask:
                    try fm.removeItem(at: to)
                case .skip:
                    continue    // staged entry is dropped with the staging root
                case .rename:
                    let unique = DestinationNamer.uniqueURL(for: to) {
                        fm.fileExists(atPath: $0.path)
                    }
                    try fm.moveItem(at: from, to: unique)
                    continue
                }
            }
            try fm.moveItem(at: from, to: to)
        }
    }

    /// What the user chose when staged files collide with existing ones
    /// in `.ask` mode.
    enum ReplaceDecision {
        case replace
        case skip
        case cancel
    }

    /// Mirrors the Finder replace question with an NSAlert: macOS does not
    /// expose its system replace dialog to programs, so this presents the
    /// same three choices.
    private func askReplacementDecision(_ collisions: [String]) -> ReplaceDecision? {
        let names = collisions
            .prefix(3)
            .map { "\"\($0)\"" }
            .joined(separator: ", ")
        let more = collisions.count > 3 ? " and \(collisions.count - 3) more" : ""
        let alert = NSAlert()
        alert.messageText = collisions.count == 1
            ? "\(names) already exists"
            : "\(collisions.count) items already exist"
        alert.informativeText = "\(names)\(more) already exist at the destination.\nReplace them, keep the existing files, or cancel the extraction?"
        alert.addButton(withTitle: "Replace")       // default: the common intent
        alert.addButton(withTitle: "Keep Existing")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .replace
        case .alertSecondButtonReturn: return .skip
        default: return nil
        }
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

    /// Reveals each destination folder in Finder — the parent window comes
    /// to the front with the folder highlighted (the `open -R` behavior),
    /// so the user sees where the extraction landed. Security-scoped access
    /// is granted around the reveal for bookmarked custom folders.
    private func revealDestinations(_ destinations: [URL]) {
        var seen = Set<String>()
        for destination in destinations where seen.insert(destination.path).inserted {
            let scoped = destination.startAccessingSecurityScopedResource()
            NSWorkspace.shared.activateFileViewerSelecting([destination])
            if scoped { destination.stopAccessingSecurityScopedResource() }
        }
    }

    private func record(_ update: ExtractProgress) {
        progress = update
    }

    /// True when any archive in the job is encrypted — or the lister failed
    /// in a password-looking way. Goes through the shared listing cache
    /// so the scan never re-lists an archive the run already listed.
    func archivesEncrypted() async -> Bool {
        for url in archives {
            if let listing = await fetchListing(url) {
                if listing.hasEncryptedContent { return true }
                continue
            }
            // A failed listing may still mean a password-looking
            // failure (header-encrypted 7z archives list no file list
            // without a password). Re-list once for the error message.
            let lister = self.lister
            let passwordRelated = await Task.detached(priority: .utility) {
                do {
                    _ = try lister.list(url)
                    return false
                } catch let error as ArchiveListError {
                    if case .toolFailed(_, _, let message) = error {
                        return ExtractError.messageLooksPasswordRelated(message)
                    }
                    return false
                } catch {
                    return false
                }
            }.value
            if passwordRelated { return true }
        }
        return false
    }

    /// Shows the password field when any archive in the job is encrypted.
    private func scanForEncryption() {
        Task { @MainActor [weak self] in
            guard let self, await self.archivesEncrypted() else { return }
            self.needsPassword = true
        }
    }
}

/// Lock-protected per-archive listing cache. The same listing feeds
/// the encryption scan, the configuration facts, the disk check, and
/// the per-job progress totals, so each archive is listed once.
final class ListingCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: ArchiveListing] = [:]

    func get(_ url: URL) -> ArchiveListing? {
        lock.lock(); defer { lock.unlock() }
        return cache[url.path]
    }

    func set(_ url: URL, _ listing: ArchiveListing) {
        lock.lock(); defer { lock.unlock() }
        cache[url.path] = listing
    }
}

/// Coalesces bursts of progress callbacks into at most one main-actor
/// hop per 50 ms, instead of one `Task { @MainActor }` per output
/// line. The callback runs on the main actor.
final class ProgressCoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: ExtractProgress?
    private var drainScheduled = false

    func submit(_ update: ExtractProgress, apply: @escaping @Sendable (ExtractProgress) -> Void) {
        lock.lock()
        pending = update
        if drainScheduled {
            lock.unlock()
            return
        }
        drainScheduled = true
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let latest = self.pending
            self.pending = nil
            self.drainScheduled = false
            self.lock.unlock()
            if let latest {
                MainActor.assumeIsolated {
                    apply(latest)
                }
            }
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
            // Open at the config height; the view resizes about the
            // center if the phase moves first.
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        newWindow.title = title
        newWindow.isReleasedWhenClosed = false
        newWindow.identifier = NSUserInterfaceItemIdentifier("honeybundle.extract")
        // Stay above other windows for the duration of the job.
        newWindow.level = .floating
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