import Foundation
import SwiftUI
import AppKit
import ArchiveKit
import ToolRegistry
import SharedSettings

/// A folder or file node in the archive's directory tree. Folder nodes for
/// intermediate directories may be synthesized when the archive listing has
/// no explicit directory entry for them (not all containers store one).
struct ArchiveTreeNode: Identifiable {
    /// Slash-separated path; `""` is the archive root.
    let path: String
    let name: String
    let isDirectory: Bool
    /// The underlying listing entry; nil for the root and synthesized folders.
    let entry: ArchiveEntry?
    /// Direct subfolders, sorted by name (drives the sidebar outline).
    let childFolders: [ArchiveTreeNode]
    /// Folders then files, sorted by name (drives the detail table).
    let contents: [ArchiveTreeNode]
    /// True when this node is a symlink discovered in a staged local
    /// source; drives the orange SYMLINK kind and toolbar badge.
    var isSymbolicLink = false

    var id: String { path }

    var childFoldersOptional: [ArchiveTreeNode]? {
        childFolders.isEmpty ? nil : childFolders
    }

    /// Whether this folder can be expanded inline in the detail list.
    var canExpand: Bool { isDirectory && !contents.isEmpty }

    var uncompressedSize: Int64 { entry?.uncompressedSize ?? -1 }
    var compressedSize: Int64 { entry?.compressedSize ?? -1 }
    var modified: Date? { entry?.modified }
}

/// One symlink discovered while previewing staged local additions.
/// `archivePath` is the link's location inside the prospective archive;
/// `link` carries the on-disk facts (target, broken state).
struct PreviewedSymlink: Identifiable {
    let archivePath: String
    let link: DiscoveredSymlink

    var id: String { archivePath }
    var displayName: String { (archivePath as NSString).lastPathComponent }
}

/// Drives one explore window (§1.2). Listing plus editing: add / remove /
/// rename / move changes are staged as pending mutations, previewed live in
/// the tree, and applied to the archive on save via `ArchiveWriter`.
@MainActor
@Observable
final class ExploreModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String, missingTool: Bool)
        /// The archive is encrypted and the listing needs a password
        /// (missing or wrong). Carries the tool's failure message.
        case needsPassword(String)
    }

    /// Save progress for the Save button / title indicator.
    enum SavePhase: Equatable {
        case idle
        case saving
        case failed(String)
    }

    let url: URL
    private(set) var state: LoadState = .idle
    private(set) var listing: ArchiveListing? {
        didSet { invalidateTreeCache() }
    }
    /// Changes staged since the last load or save; empty means "clean".
    private(set) var pendingMutations: [ArchiveMutation] = [] {
        didSet { invalidateTreeCache() }
    }
    private(set) var savePhase: SavePhase = .idle
    /// Symlink decision sheet shown during a save that staged additions
    /// containing live symlinks. Non-nil while the sheet is up.
    var symlinkReview: SymlinkReviewModel?
    /// Live progress of a save in flight; drives the progress sheet.
    let saveProgress = CreateProgressModel()
    /// When the current save attempt began; drives the elapsed readout.
    var saveStartedAt: Date?
    /// Set after a successful save whose tool emitted a warning.
    var lastSaveWarning: String?
    private let saveCancel = CancelFlag()

    /// Cancels a save in flight.
    func cancelSave() {
        saveCancel.cancel()
    }
    /// Resumes `promptForSymlinkDecisions` when the sheet is answered.
    private var symlinkDecision: CheckedContinuation<[String: SymlinkPolicy]?, Never>?
    /// Builder mode for the New Archive flow: `url` is the location chosen
    /// in the New Archive sheet and no file exists on disk yet. The first
    /// successful Save creates it; later saves behave like a normal archive.
    private(set) var isNewArchive = false

    /// Password supplied for reading encrypted entries (export). Kept for
    /// the session so repeated exports do not re-prompt.
    var archivePassword: String?

    /// Anything the Save button should light up for: staged mutations or
    /// options pane drift from the loaded baseline. A brand-new archive has
    /// no baseline to drift from until its first save.
    var hasChanges: Bool {
        if isNewArchive { return !pendingMutations.isEmpty }
        return !pendingMutations.isEmpty || optionsDirty
    }

    // MARK: - Options pane state (D3/D5/D13)

    /// Format the options pane currently targets. Starts as the archive's
    /// own format; changing it re-renders the option rows and forces the
    /// save-panel flow with the new extension (W7).
    var selectedFormat: ArchiveFormat = .sevenZip
    /// Tool id the options pane targets for `selectedFormat` — each
    /// format maps to exactly one tool, so this is derived, never
    /// chosen independently.
    var selectedToolID: String {
        FormatToolSupport.tools(for: selectedFormat).first?.id ?? ""
    }
    /// Live option values for the selected format×tool pair. Passwords
    /// live here in memory only — never persisted to disk or defaults.
    var options = OperationOptions()
    /// The format/tool/options as loaded; Reset restores these.
    private var baselineFormat: ArchiveFormat?
    private var baselineOptions = OperationOptions()
    /// Facts read back via `7z l -slt` for 7z/zip archives (D13); nil
    /// when unavailable or not applicable.
    private(set) var appliedFacts: AppliedArchiveFacts?

    /// Whether the pane has drifted from the loaded baseline (mutations
    /// aside). Consumed by the save flow in W7.
    var optionsDirty: Bool {
        options != baselineOptions || selectedFormat != baselineFormat
    }

    /// Whether the user re-targeted the format away from the archive's own.
    /// A format change forces the save-panel flow with the new extension —
    /// the original file can never be replaced (D3).
    var formatChanged: Bool {
        guard let baselineFormat else { return false }
        return selectedFormat != baselineFormat
    }

    var requiresRebuild: Bool {
        guard !isNewArchive else { return false }
        return optionsDirty
            || formatChanged
            || ArchiveWriter.rebuildOnlyFormats.contains(selectedFormat)
            || !canModifyInPlace
    }

    /// Modify Original is offered only when the current mutation can be
    /// applied natively without extracting and rebuilding the archive.
    var canModifyInPlace: Bool {
        guard let format = listing?.format else { return false }
        return ArchiveWriter.canModifyInPlace(
            format: format,
            toolID: selectedToolID,
            optionsDirty: optionsDirty,
            formatChanged: formatChanged)
    }

    /// Options the selected format×tool pair actually offers (D6 — no
    /// fake options; the pane renders exactly these).
    var offeredOptions: [ToolOption] {
        OptionSchema.schemas(for: selectedFormat)
    }

    /// Re-targets the pane at `format`: the format's single tool is
    /// selected, and when the format matches Quick Archive's, its stored
    /// options prefill.
    func selectFormat(_ format: ArchiveFormat) {
        guard format != selectedFormat else { return }
        selectedFormat = format
        applyPairOptions()
    }

    /// Rebuilds `options` for the current format. When the format is
    /// Quick Archive's, its stored options (restricted to what the
    /// format offers) are prefilled; otherwise the current values are
    /// kept where the format still offers them.
    private func applyPairOptions() {
        let offered = OptionSchema.schemas(for: selectedFormat)
            .map(\.key)
        if selectedFormat == QuickArchiveDefaults.resolvedFormat() {
            options = QuickArchiveDefaults.loadOptions()
                .restricted(to: offered)
        } else {
            options = options.restricted(to: offered)
        }
    }

    /// Reset: restores the options already employed by the loaded archive
    /// (defaults for a new archive, applied settings for an existing one).
    func resetOptions() {
        options = baselineOptions
    }

    /// Read-only formats until their native write adapter is implemented.
    /// RAR is permanently proprietary/read-only; Apple package/disk-image
    /// containers, RPM, virtual disks, installer containers, and other
    /// dedicated first-class formats remain browse/extract-only here.
    var isReadOnly: Bool {
        guard let format = listing?.format else { return false }
        let operations = ArchiveCapabilities.operations(
            for: format, toolID: selectedToolID)
        return !operations.contains(.create) && !operations.contains(.modify)
    }

    /// Folder tree rooted at the archive root node; mirrors the listing with
    /// all pending mutations applied so edits preview instantly.
    ///
    /// Cached: the flat-entry replay and the tree build are pure functions of
    /// (listing, pendingMutations), both of which invalidate the cache on
    /// change. Without this, every render re-walked staged source folders on
    /// disk — seconds of pinwheeling per expand on large folders.
    var rootNode: ArchiveTreeNode? {
        guard listing != nil else { return nil }
        if let cachedRootNode { return cachedRootNode }
        let entries = displayEntries
        let symlinkPaths = Set(cachedPreviewedSymlinks.map(\.archivePath))
        let node = buildNode(path: "",
                             name: url.deletingPathExtension().lastPathComponent,
                             ownEntry: nil,
                             entries: entries,
                             symlinkPaths: symlinkPaths)
        cachedRootNode = node
        return node
    }

    private var cachedRootNode: ArchiveTreeNode?
    private var cachedDisplayEntries: [ArchiveEntry]?
    /// Symlinks discovered while previewing staged local adds; drives the
    /// "SYMLINKS DETECTED" toolbar badge. Filled alongside the display
    /// entries and kept in step with the mutations that consume them.
    private var cachedPreviewedSymlinks: [PreviewedSymlink] = []
    /// Scan results for staged source folders, keyed by source path. A
    /// folder's contents rarely change mid-session, so repeated mutations
    /// don't re-walk the disk for the same source.
    private var sourceScanCache: [String: (entries: [ArchiveEntry],
                                          symlinks: [PreviewedSymlink],
                                          fileCount: Int,
                                          rootModified: Date)] = [:]
    /// Scan keys with a detached preview walk currently in flight, so a
    /// cache miss kicks one task per source+target, not one per access.
    private var previewScanInFlight: Set<String> = []

    private func invalidateTreeCache() {
        cachedRootNode = nil
        cachedDisplayEntries = nil
        cachedPreviewedSymlinks = []
    }

    /// Symlinks found in the staged local additions, in tree order. Empty
    /// unless local sources containing links have been staged.
    var detectedSymlinks: [PreviewedSymlink] {
        // Touching the display entries guarantees the scan caches are
        // warm even if the tree has not been rendered yet.
        _ = displayEntries
        return cachedPreviewedSymlinks
    }

    /// The listing's entries with every pending mutation applied.
    private var displayEntries: [ArchiveEntry] {
        guard let listing else { return [] }
        if let cachedDisplayEntries { return cachedDisplayEntries }
        var entries = listing.entries
        for mutation in pendingMutations {
            switch mutation {
            case .remove(let target):
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
                dropPreviewedSymlinks(under: target)
            case .rename(let from, let to):
                entries = entries.map { entry in
                    guard entry.path == from
                        || entry.path.hasPrefix(from + "/") else { return entry }
                    let suffix = entry.path.dropFirst(from.count)
                    return ArchiveEntry(path: to + suffix,
                                        uncompressedSize: entry.uncompressedSize,
                                        compressedSize: entry.compressedSize,
                                        modified: entry.modified,
                                        isDirectory: entry.isDirectory,
                                        isEncrypted: entry.isEncrypted)
                }
                cachedPreviewedSymlinks = cachedPreviewedSymlinks.map { found in
                    guard found.archivePath == from
                        || found.archivePath.hasPrefix(from + "/") else { return found }
                    let suffix = found.archivePath.dropFirst(from.count)
                    return PreviewedSymlink(archivePath: to + suffix, link: found.link)
                }
            case .createFolder(let target):
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
                dropPreviewedSymlinks(under: target)
                entries.append(ArchiveEntry(path: target,
                                            modified: Date(),
                                            isDirectory: true))
            case .add(let sourceURL, let target):
                // A later mutation replaces whatever the add contributed.
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
                dropPreviewedSymlinks(under: target)
                // Keyed by source *and* target: the scan bakes the target
                // path into every entry it produces.
                let scanKey = sourceURL.path + "|" + target
                // A cached scan is only fresh while the source root's
                // mtime matches; a changed root re-walks below.
                var cachedScan = sourceScanCache[scanKey]
                if let cached = cachedScan,
                   let rootValues = try? sourceURL.resourceValues(
                       forKeys: [.contentModificationDateKey]),
                   rootValues.contentModificationDate != cached.rootModified {
                    cachedScan = nil
                    sourceScanCache.removeValue(forKey: scanKey)
                }
                if let cached = cachedScan {
                    entries.append(contentsOf: cached.entries)
                    cachedPreviewedSymlinks.append(contentsOf: cached.symlinks)
                } else {
                    // Walk the source folder off the main actor: a large
                    // drop must not freeze the window. Until the scan
                    // lands, show a single placeholder for the target;
                    // completion stores the result and invalidates the
                    // cache so the next access renders the full tree.
                    if previewScanInFlight.insert(scanKey).inserted {
                        Task.detached(priority: .userInitiated) { [weak self] in
                            let scanned = Self.previewEntries(
                                forDropped: sourceURL, targetPath: target)
                            await MainActor.run { [weak self] in
                                guard let self else { return }
                                self.previewScanInFlight.remove(scanKey)
                                self.sourceScanCache[scanKey] = scanned
                                self.invalidateTreeCache()
                            }
                        }
                    }
                    entries.append(ArchiveEntry(path: target,
                                                uncompressedSize: -1,
                                                compressedSize: -1,
                                                modified: Date(),
                                                isDirectory: true))
                }
            }
        }
        cachedDisplayEntries = entries
        return entries
    }

    /// Tree-preview entries for a file or folder about to be added. One
    /// unified `scanSingle` walk produces the entries, the symlinks, and
    /// the file count; the preview mirrors what `7z a` will store, and
    /// symlinks preview as plain file entries (the save-time scan, which
    /// reads this same cache, is the source of truth for their fate).
    nonisolated private static func previewEntries(
        forDropped sourceURL: URL,
        targetPath: String
    ) -> (entries: [ArchiveEntry], symlinks: [PreviewedSymlink],
          fileCount: Int, rootModified: Date) {
        guard let scan = try? SymlinkScanner.scanSingle(source: sourceURL)
        else { return ([], [], 0, Date()) }
        var entries: [ArchiveEntry] = []
        entries.reserveCapacity(scan.entries.count)
        for entry in scan.entries {
            let path = entry.relativePath.isEmpty ? targetPath
                : (targetPath.isEmpty ? entry.relativePath
                      : targetPath + "/" + entry.relativePath)
            entries.append(ArchiveEntry(
                path: path,
                uncompressedSize: entry.isDirectory ? -1 : entry.size,
                compressedSize: -1,
                modified: entry.modified,
                isDirectory: entry.isDirectory))
        }
        let prefix = sourceURL.path + "/"
        var symlinks: [PreviewedSymlink] = []
        for link in scan.symlinks {
            let relative = link.path == sourceURL.path ? ""
                : String(link.path.dropFirst(prefix.count))
            let archivePath = relative.isEmpty ? targetPath
                : (targetPath.isEmpty ? relative
                      : targetPath + "/" + relative)
            symlinks.append(PreviewedSymlink(archivePath: archivePath,
                                             link: link))
        }
        let rootModified = scan.entries.first?.modified ?? Date()
        return (entries, symlinks, scan.fileCount, rootModified)
    }

    /// Removes previewed symlinks at or under an archive path.
    private func dropPreviewedSymlinks(under target: String) {
        cachedPreviewedSymlinks.removeAll {
            $0.archivePath == target || $0.archivePath.hasPrefix(target + "/")
        }
    }

    /// Sidebar search text; when non-empty the file pane shows flat
    /// matches instead of the current folder's rows.
    var searchText: String = ""
    /// Currently selected folder in the breadcrumb path (path; `""` = root).
    var selectedFolderPath: String = ""
    /// Selection inside the detail list (node paths).
    var selectedEntryIDs: Set<String> = []
    /// Folders expanded inline in the detail list (Finder-style); node paths.
    var expandedFolderPaths: Set<String> = []

    /// One visible row in the detail list: a node plus its outline depth.
    struct DetailRow: Identifiable {
        let node: ArchiveTreeNode
        let depth: Int
        var id: String { node.path }
        var canExpand: Bool { node.isDirectory && !node.contents.isEmpty }
    }

    /// Flat rows for the detail list: children of `selectedNodes` appear only
    /// when their folder is in `expandedFolderPaths`.
    var visibleRows: [DetailRow] {
        var rows: [DetailRow] = []
        appendRows(for: selectedNodes, depth: 0, into: &rows)
        return rows
    }

    /// Flat search results: every node (folder or file) whose name contains
    /// the search text, anywhere in the tree. Empty when `searchText` is
    /// empty; the file pane falls back to `visibleRows` in that case.
    var searchRows: [DetailRow] {
        guard !searchText.isEmpty, let root = rootNode else { return [] }
        let query = searchText.lowercased()
        var rows: [DetailRow] = []
        appendSearchMatches(for: root, query: query, into: &rows)
        return rows
    }

    private func appendSearchMatches(for node: ArchiveTreeNode,
                                     query: String,
                                     into rows: inout [DetailRow]) {
        for child in node.contents {
            if child.name.lowercased().contains(query) {
                rows.append(DetailRow(node: child, depth: 0))
            }
            if child.isDirectory {
                appendSearchMatches(for: child, query: query, into: &rows)
            }
        }
    }

    /// Breadcrumb components for the selected folder path:
    /// (name, cumulative path) pairs from the root down.
    var breadcrumbComponents: [(name: String, path: String)] {
        guard !selectedFolderPath.isEmpty else { return [] }
        var components: [(name: String, path: String)] = []
        var path = ""
        for part in selectedFolderPath.split(separator: "/",
                                             omittingEmptySubsequences: true) {
            path = path.isEmpty ? String(part) : path + "/" + part
            components.append((name: String(part), path: path))
        }
        return components
    }

    private func appendRows(for nodes: [ArchiveTreeNode], depth: Int,
                            into rows: inout [DetailRow]) {
        for node in nodes {
            rows.append(DetailRow(node: node, depth: depth))
            if node.canExpand && expandedFolderPaths.contains(node.path) {
                appendRows(for: node.contents, depth: depth + 1, into: &rows)
            }
        }
    }

    func toggleExpansion(_ node: ArchiveTreeNode) {
        guard node.canExpand else { return }
        if !expandedFolderPaths.insert(node.path).inserted {
            expandedFolderPaths.remove(node.path)
        }
    }

    /// Expands a folder without collapsing it (used by double-click in the
    /// detail list, so a double-click on the chevron still lands expanded).
    func expand(_ node: ArchiveTreeNode) {
        guard node.canExpand else { return }
        expandedFolderPaths.insert(node.path)
    }

    /// Jumps the viewer to the archive root and expands the ancestor chain
    /// of every discovered symlink so all of them are visible at once.
    func revealAllSymlinks() {
        searchText = ""
        selectedFolderPath = ""
        for found in detectedSymlinks {
            var folder = ""
            for part in found.archivePath
                .split(separator: "/", omittingEmptySubsequences: true)
                .dropLast() {
                folder = folder.isEmpty ? String(part) : folder + "/" + part
                expandedFolderPaths.insert(folder)
            }
        }
    }

    init(url: URL) {
        self.url = url
    }

    /// Builder-mode initializer for the New Archive flow: `url` is the
    /// destination picked in the sheet, `format` seeds the options
    /// pane baseline. An empty synthetic listing lets the tree render like
    /// a loaded archive; the file itself appears only on the first save.
    /// `initialFiles` pre-stages local files/folders as pending adds (the
    /// "honeyBundle: Create Archive" quick action), so they appear in the tree and land
    /// in the archive on the first save.
    init(newArchiveAt url: URL, format: ArchiveFormat,
         initialFiles: [URL] = [],
         initialOptions: OperationOptions = OperationOptions()) {
        self.url = url
        self.isNewArchive = true
        listing = ArchiveListing(format: format, entries: [], toolPath: "")
        state = .loaded
        selectedFormat = format
        baselineFormat = format
        // The caller prefills `initialOptions` from Quick Archive when
        // the picked pair matches it; Reset restores exactly these.
        baselineOptions = initialOptions
        options = initialOptions

        var staged = Set<String>()
        for source in initialFiles
        where FileManager.default.fileExists(atPath: source.path) {
            let target = source.lastPathComponent
            guard !staged.contains(target) else { continue }
            staged.insert(target)
            pendingMutations.append(.add(sourceURL: source, targetPath: target))
        }
    }

    // MARK: - Tree

    /// Nodes shown in the detail pane for the selected folder.
    var selectedNodes: [ArchiveTreeNode] {
        node(forPath: selectedFolderPath)?.contents ?? []
    }

    /// Looks up a node by folder path; `""` is the archive root.
    func node(forPath path: String) -> ArchiveTreeNode? {
        guard let root = rootNode else { return nil }
        guard !path.isEmpty else { return root }
        var current = root
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            guard let next = current.childFolders.first(where: { $0.name == String(component) })
            else { return nil }
            current = next
        }
        return current
    }

    /// Builds the tree from a flat listing. Intermediate folders are
    /// synthesized from path segments so the outline always mirrors the
    /// archive's real directory structure, even when the container does not
    /// store explicit directory entries.
    private func buildNode(path: String, name: String, ownEntry: ArchiveEntry?,
                           entries: [ArchiveEntry],
                           symlinkPaths: Set<String> = []) -> ArchiveTreeNode {
        let prefix = path.isEmpty ? "" : path + "/"
        // Single pass: partition the entries by first segment once, then
        // recurse on each subfolder's partition instead of rescanning the
        // whole listing at every node (that was O(entries × depth)).
        var folderEntries: [String: ArchiveEntry] = [:]
        var directFiles: [ArchiveEntry] = []
        var subfolderEntries: [String: [ArchiveEntry]] = [:]
        for entry in entries where entry.path.hasPrefix(prefix) {
            let rest = entry.path.dropFirst(prefix.count)
            guard !rest.isEmpty else { continue }
            let components = rest.split(separator: "/", omittingEmptySubsequences: true)
            guard let firstName = components.first else { continue }
            let folderName = String(firstName)
            if components.count == 1 {
                if entry.isDirectory {
                    folderEntries[folderName] = entry
                } else {
                    directFiles.append(entry)
                }
            } else {
                // Deeper entry: its first segment names a subfolder of this
                // node, synthesized unless the listing carries an explicit one.
                subfolderEntries[folderName, default: []].append(entry)
            }
        }
        let childFolderNames = Set(folderEntries.keys)
            .union(subfolderEntries.keys)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let childFolders = childFolderNames.map { folderName in
            buildNode(path: prefix + folderName, name: folderName,
                      ownEntry: folderEntries[folderName],
                      entries: subfolderEntries[folderName] ?? [],
                      symlinkPaths: symlinkPaths)
        }
        let fileNodes = directFiles
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { entry in
                ArchiveTreeNode(path: entry.path, name: entry.name, isDirectory: false,
                                entry: entry, childFolders: [], contents: [],
                                isSymbolicLink: symlinkPaths.contains(entry.path))
            }
        return ArchiveTreeNode(
            path: path,
            name: name,
            isDirectory: true,
            entry: ownEntry,
            childFolders: childFolders,
            contents: childFolders + fileNodes)
    }

    // MARK: - Loading

    func load() async {
        // Builder mode: there is no file on disk to list yet.
        guard !isNewArchive else { return }
        if state == .loading { return }
        state = .loading
        do {
            let lister = ArchiveLister()
            let target = url
            let password = archivePassword
            let result = try await Task.detached(priority: .userInitiated) {
                try lister.list(target, password: password)
            }.value
            listing = result
            let sevenZipListOutput = result.sevenZipListOutput
            // Content-encrypted archive (e.g. 7z without header
            // encryption): the listing succeeds because only names are
            // exposed, but extraction and saving require the original
            // password. Prompt now instead of letting the user reach a
            // save/extract failure with no password on file.
            let hasPasswordOnFile =
                !(archivePassword ?? "").isEmpty
            if result.hasEncryptedContent, !hasPasswordOnFile {
                state = .needsPassword(
                    "Encrypted files were found inside this archive. "
                    + "The password is required to extract them or save changes.")
                return
            }
            pendingMutations = []
            savePhase = .idle
            state = .loaded
            selectedFolderPath = ""
            selectedEntryIDs = []
            expandedFolderPaths = []
            // Options pane baseline: the archive's own format and its
            // default tool; every option stays unset (tool default) until
            // the user changes it.
            selectedFormat = result.format
            baselineFormat = result.format
            baselineOptions = OperationOptions()
            options = OperationOptions()
            await refreshAppliedFacts(rawSevenZipOutput: sevenZipListOutput)
        } catch {
            let listError = error as? ArchiveListError
            let missingTool = listError.map {
                if case .missingTool = $0 { return true }
                return false
            } ?? false
            // Encrypted archive: the listing failed because a password is
            // missing or wrong. Ask for one instead of dead-ending.
            if let listError,
               case .toolFailed(_, _, let message) = listError,
               ExtractError.messageLooksPasswordRelated(message) {
                state = .needsPassword(message)
                return
            }
            state = .failed(error.localizedDescription, missingTool: missingTool)
        }
    }

    private func loadOptions(from facts: AppliedArchiveFacts) {
        if let method = facts.methods.first {
            let base = method.split(separator: ":").first.map(String.init) ?? method
            if !base.isEmpty {
                options.compressionMethod = base
            }
        }
        if let level = facts.compressionLevel {
            options.compressionLevel = level
        }
        if let solid = facts.solid {
            options.solid = solid
        }
        if let dictionary = facts.dictionarySize {
            options.dictionarySize = dictionary
        }
        if let headerEncryption = facts.headerEncryption {
            options.headerEncryption = headerEncryption
        }
        if let format = facts.tarFormat {
            options.tarFormat = format
        }
        if let blockSize = facts.blockSize {
            options.blockSize = blockSize
        }
        if let volumeID = facts.isoVolumeID {
            options.isoVolumeID = volumeID
        }
        if let systemID = facts.isoSystemID {
            options.isoSystemID = systemID
        }
        if let publisher = facts.isoPublisherID {
            options.isoPublisherID = publisher
        }
        if let application = facts.isoApplicationID {
            options.isoApplicationID = application
        }
        if let preparer = facts.isoPreparerID {
            options.isoPreparerID = preparer
        }
        if let copyright = facts.isoCopyrightFile {
            options.isoCopyrightFile = copyright
        }
        if let abstract = facts.isoAbstractFile {
            options.isoAbstractFile = abstract
        }
        if let biblio = facts.isoBiblioFile {
            options.isoBiblioFile = biblio
        }
        if let isoLevel = facts.isoLevel {
            options.isoLevel = isoLevel
        }
        if let joliet = facts.joliet {
            options.joliet = joliet
        }
        if let rockRidge = facts.rockRidge {
            options.rockRidge = rockRidge
        }
        if let hfsPlus = facts.hfsPlus {
            options.hfsPlus = hfsPlus
        }
        if let bootIndex = facts.bootIndex {
            options.wimBoot = bootIndex > 0
        }
        if let compression = facts.wimCompression {
            options.compressionAlgorithm = compression
        }
        if let chunkSize = facts.wimChunkSize {
            options.wimChunkSize = chunkSize
        }
        if let blockSize = facts.squashfsBlockSize {
            options.blockSize = blockSize
        }
        if let compression = facts.squashfsCompression {
            options.compressionAlgorithm = compression
        }
        if let fragments = facts.squashfsFragments {
            options.squashfsFragments = !fragments
        }
        if let exports = facts.squashfsExports {
            options.squashfsExports = exports
        }
        if let xattrs = facts.squashfsXattrs {
            options.squashfsXattrs = xattrs
        }
        if let duplicates = facts.squashfsDuplicates {
            options.squashfsNoDuplicates = !duplicates
        }
    }

    private static func parseXorrisoFacts(_ text: String) -> AppliedArchiveFacts {
        func value(_ label: String) -> String? {
            guard let line = text.split(separator: "\n").first(where: {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix(label + ":")
            }) else { return nil }
            let pieces = line.split(separator: ":", maxSplits: 1)
            guard pieces.count == 2 else { return nil }
            let value = pieces[1].trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        let lower = text.lowercased()
        func flag(_ name: String) -> Bool? {
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Indev feature: \(name)="),
                   let last = trimmed.split(separator: "=").last {
                    return last == "1"
                }
            }
            return nil
        }
        var isoLevel: String?
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Indev feature: iso_level="),
               let last = trimmed.split(separator: "=").last {
                isoLevel = String(last)
            }
        }
        return AppliedArchiveFacts(
            isoVolumeID: value("Volume Id") ?? value("Volume id"),
            isoSystemID: value("System Id"),
            isoPublisherID: value("Publisher Id"),
            isoApplicationID: value("App Id"),
            isoPreparerID: value("Preparer Id"),
            isoCopyrightFile: value("CopyrightFile"),
            isoAbstractFile: value("Abstract File"),
            isoBiblioFile: value("Biblio File"),
            isoLevel: isoLevel,
            joliet: flag("joliet") ?? lower.contains("joliet"),
            rockRidge: flag("rockridge") ?? (lower.contains("rockridge") || lower.contains("rock ridge")),
            hfsPlus: lower.contains("hfsplus") || lower.contains("hfs+"))
    }

    private static func parseWIMFacts(_ text: String) -> AppliedArchiveFacts {
        func lineValue(_ label: String) -> String? {
            text.split(separator: "\n").first(where: {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix(label + ":")
            }).flatMap { line in
                line.split(separator: ":", maxSplits: 1).count == 2
                    ? line.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
                    : nil
            }
        }
        // 7zz -slt reports archive-level Method (e.g. "Copy:15"),
        // Cluster Size in bytes, and the image index inside the
        // Comment XML blob (IMAGE INDEX="n").
        let compression = lineValue("Method")?
            .split(separator: ":").first.map(String.init)
        var bootIndex: Int?
        if let start = text.range(of: "INDEX=\"")?.upperBound,
           let end = text[start...].firstIndex(where: { $0 == "\"" }) {
            bootIndex = Int(text[start..<end])
        }
        let chunkText = lineValue("Cluster Size") ?? ""
        var chunk: Int64?
        if let number = Int64(chunkText.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()),
           !chunkText.isEmpty {
            chunk = chunkText.lowercased().contains("m") ? number << 20 : number
        }
        return AppliedArchiveFacts(bootIndex: bootIndex,
                                   wimCompression: compression,
                                   wimChunkSize: chunk)
    }

    private static func parseSquashFSFacts(_ text: String) -> AppliedArchiveFacts {
        func valueAfter(_ label: String) -> String? {
            text.split(separator: "\n").first(where: {
                $0.contains(label)
            }).flatMap { line in
                line.split(separator: " ", maxSplits: 1).count == 2
                    ? line.split(separator: " ", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
                    : nil
            }
        }
        let lower = text.lowercased()
        let blockText = text.split(separator: "\n").first(where: {
            $0.contains("Block size")
        }).flatMap { line -> Int? in
            Int(line.components(separatedBy: CharacterSet.decimalDigits.inverted).joined())
        }
        let compression = valueAfter("Compression ")
        return AppliedArchiveFacts(
            squashfsCompression: compression,
            squashfsBlockSize: blockText,
            squashfsFragments: lower.contains("fragments are compressed") ||
                               lower.contains("number of fragments"),
            squashfsExports: lower.contains("exportable via nfs"),
            squashfsXattrs: lower.contains("xattrs are compressed"),
            squashfsDuplicates: lower.contains("duplicates are removed"))
    }

    /// Reads back the cheap settings facts about the loaded archive (D13).
    /// Only 7z/zip containers expose queryable settings via `7z l -slt`;
    /// other formats leave `appliedFacts` nil and the pane shows defaults.
    /// When `load()` already listed with `7z l -slt`, the raw output is
    /// reused here so opening spawns one listing pass, not two. Other
    /// formats' listings lack settings output, so their probes below are
    /// the fallback single listing per format.
    func refreshAppliedFacts(rawSevenZipOutput: String? = nil) async {
        appliedFacts = nil
        guard let format = listing?.format else { return }
        let registry = ToolRegistry()
        let archivePath = url.path
        let password = archivePassword

        if format == .sevenZip || format == .zip {
            // The listing already folded the facts during its single
            // `7z l -slt` parse; use them directly. Fall back to parsing
            // the raw output, then to a second listing pass.
            if let folded = listing?.appliedFacts {
                appliedFacts = folded
                loadOptions(from: folded)
                baselineOptions = options
                return
            }
            if let rawSevenZipOutput {
                let facts = ArchiveOptionCommand.parseAppliedFacts(
                    listOutput: rawSevenZipOutput)
                appliedFacts = facts
                loadOptions(from: facts)
                baselineOptions = options
                return
            }
            guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else { return }
            // No `-p` flag: any `-p` form sets a password silently, so
            // the prompt never happens. Password travels on stdin,
            // single-written, via `sevenZipReadPasswordInput`.
            let arguments = ["l", "-slt", archivePath]
            let result = await Task.detached(priority: .utility) {
                let runner = ProcessRunner()
                return try? runner.run(executable: sevenZip.path,
                                       arguments: arguments,
                                       timeout: .seconds(60),
                                       standardInput: ArchiveWriter.sevenZipReadPasswordInput(password))
            }.value
            guard let result, result.succeeded else { return }
            let facts = ArchiveOptionCommand.parseAppliedFacts(listOutput: result.outputText)
            appliedFacts = facts
            loadOptions(from: facts)
            baselineOptions = options
            return
        }

        if format == .iso,
           let xorriso = registry.locate(ToolCatalog.xorriso) {
            let result = await Task.detached(priority: .utility) {
                let runner = ProcessRunner()
                return try? runner.run(executable: xorriso.path,
                                       arguments: ["-indev", archivePath,
                                                   "-pvd_info",
                                                   "-assess_indev_features", "plain",
                                                   "-report_el_torito", "plain",
                                                   "-end"],
                                       timeout: .seconds(60))
            }.value
            guard let result, result.succeeded else { return }
            let facts = Self.parseXorrisoFacts(result.outputText)
            appliedFacts = facts
            loadOptions(from: facts)
            baselineOptions = options
            return
        }

        if format == .cpio || format == .arDeb {
            if let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
               data.count >= 6 {
                let prefix = String(bytes: data.prefix(6), encoding: .ascii)
                var tarFormat: String?
                if prefix == "070701" { tarFormat = "newc" }
                else if prefix == "070702" { tarFormat = "newc" }
                else if data.count >= 76 {
                    tarFormat = "odc"
                }
                if let tarFormat {
                    let facts = AppliedArchiveFacts(tarFormat: tarFormat)
                    appliedFacts = facts
                    loadOptions(from: facts)
                    baselineOptions = options
                }
            }
        }

        if format == .wim,
           let sevenZip = registry.locate(ToolCatalog.sevenZip) {
            let result = await Task.detached(priority: .utility) {
                let runner = ProcessRunner()
                return try? runner.run(executable: sevenZip.path,
                                       arguments: ["l", "-slt", archivePath],
                                       timeout: .seconds(60))
            }.value
            guard let result, result.succeeded else { return }
            let facts = Self.parseWIMFacts(result.outputText)
            appliedFacts = facts
            loadOptions(from: facts)
            baselineOptions = options
            return
        }

        if format == .squashfs {
            let tool = registry.locate(ToolCatalog.mksquashfs)
            guard let tool,
                  tool.path.contains("mksquashfs") else { return }
            let unsquashfs = (tool.path as NSString).deletingLastPathComponent
                + "/unsquashfs"
            guard FileManager.default.isExecutableFile(atPath: unsquashfs) else { return }
            let result = await Task.detached(priority: .utility) {
                let runner = ProcessRunner()
                return try? runner.run(executable: unsquashfs,
                                       arguments: ["-s", archivePath],
                                       timeout: .seconds(60))
            }.value
            guard let result, result.succeeded else { return }
            let facts = Self.parseSquashFSFacts(result.outputText)
            appliedFacts = facts
            loadOptions(from: facts)
            baselineOptions = options
        }
    }

    // MARK: - Mutations

    /// Joins a folder path with an entry name into an archive-relative path.
    private func joinPath(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    /// All display paths that currently exist and are not already targets of
    /// a pending removal (i.e. what a new mutation may touch).
    private var removableDisplayPaths: Set<String> {
        var paths: Set<String> = []
        for entry in displayEntries { paths.insert(entry.path) }
        for mutation in pendingMutations {
            if case .remove(let target) = mutation { paths.remove(target) }
        }
        return paths
    }

    /// Existing archive paths that would collide with files dropped from
    /// Finder into `folder` (used to offer Replace vs Cancel).
    func droppedFileConflicts(urls: [URL], intoFolder folder: String) -> [String] {
        var existing = removableDisplayPaths
        var conflicts: [String] = []
        for source in urls {
            let target = joinPath(folder, source.lastPathComponent)
            if existing.contains(target) { conflicts.append(target) }
            existing.insert(target)
        }
        return conflicts
    }

    /// Archive paths that would collide if `paths` were moved into `folder`
    /// (used to offer Replace vs Cancel for in-table drags). Moving an entry
    /// within its current folder is a no-op, never a conflict.
    func internalMoveConflicts(paths: [String], intoFolder folder: String) -> [String] {
        var existing = removableDisplayPaths
        var conflicts: [String] = []
        for path in paths {
            let name = (path as NSString).lastPathComponent
            let target = joinPath(folder, name)
            guard target != path else { continue }
            if existing.contains(target) { conflicts.append(target) }
            existing.insert(target)
        }
        return conflicts
    }

    /// Adds local files/folders dropped from Finder into `folder`.
    func addDroppedFiles(urls: [URL], intoFolder folder: String) {
        guard !isReadOnly else { return }
        var existing = removableDisplayPaths
        for source in urls {
            let name = source.lastPathComponent
            let target = joinPath(folder, name)
            guard !existing.contains(target) else { continue }
            existing.insert(target)
            pendingMutations.append(.add(sourceURL: source, targetPath: target))
        }
    }

    /// Moves entries within the archive (drag reorganize). Entries nested
    /// inside a moved folder travel with it.
    func moveEntries(paths: [String], toFolder destinationFolder: String) {
        guard !isReadOnly else { return }
        var existing = removableDisplayPaths
        var renames: [ArchiveMutation] = []
        for path in paths {
            guard existing.contains(path) else { continue }
            let name = (path as NSString).lastPathComponent
            let newFolder = destinationFolder
            // Current folder of the entry ("" for root-level entries).
            let currentFolder = (path as NSString).deletingLastPathComponent
            if newFolder == currentFolder { continue }
            let newTarget = joinPath(newFolder, name)
            guard !existing.contains(newTarget) else { continue }
            // Reserve the subtree so overlapping drops can't collide.
            for candidate in existing where candidate == newTarget
                || candidate.hasPrefix(newTarget + "/") {
                existing.remove(candidate)
                renames.append(.remove(targetPath: candidate))
            }
            existing.insert(newTarget)
            renames.append(.rename(fromPath: path, toPath: newTarget))
            // Move nested entries too.
            for candidate in existing where candidate.hasPrefix(path + "/") {
                let suffix = candidate.dropFirst(path.count)
                existing.remove(candidate)
                renames.append(.rename(fromPath: candidate,
                                       toPath: newTarget + suffix))
            }
        }
        guard !renames.isEmpty else { return }
        // Drops onto existing folders that will be replaced keep the folder
        // entry itself; nothing else to do — the renames preview live.
        pendingMutations.append(contentsOf: renames)
    }

    /// Resolves the path an entry has *inside the archive on disk*, walking
    /// pending renames backwards until stable. Drag export materializes from
    /// disk, so a just-moved (not yet saved) entry must be extracted under
    /// its old name.
    func onDiskPath(for path: String) -> String {
        var current = path
        // Single newest-first undo pass. Repeating until stable would spin
        // forever on rename cycles (move an entry into a folder, then move
        // it back: each rename undoes the other), pinning the main thread.
        for mutation in pendingMutations.reversed() {
            if case .rename(let from, let to) = mutation,
               to == current, from != current {
                current = from
            }
        }
        return current
    }

    /// The original file behind an entry that was added from Finder but not
    /// yet saved, if any.
    func unsavedSourceURL(for path: String) -> URL? {
        for mutation in pendingMutations {
            if case .add(let source, let target) = mutation, target == path {
                return source
            }
        }
        return nil
    }

    /// Whether the folder at `path` was created in-app but not yet saved
    /// (so it does not exist inside the archive on disk).
    func isUnsavedNewFolder(_ path: String) -> Bool {
        pendingMutations.contains {
            if case .createFolder(let target) = $0 { return target == path }
            return false
        }
    }

    /// Renames an entry within the archive.
    func renameEntry(path: String, to newName: String) {
        guard !isReadOnly else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != (path as NSString).lastPathComponent,
              !trimmed.contains("/"), trimmed != "." && trimmed != ".."
        else { return }
        let folder = (path as NSString).deletingLastPathComponent
        let newTarget = joinPath(folder, trimmed)
        guard !removableDisplayPaths.contains(newTarget) else { return }
        pendingMutations.append(.rename(fromPath: path, toPath: newTarget))
    }

    /// Creates a new empty folder inside `folder`. Duplicate names get a
    /// numeric suffix ("New Folder 2", …) so nothing collides silently.
    /// Returns the created folder's full archive path, or nil for invalid
    /// names.
    @discardableResult
    func createFolder(in folder: String, named name: String) -> String? {
        guard !isReadOnly else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"),
              trimmed != ".", trimmed != ".." else { return nil }
        let existing = removableDisplayPaths
        var candidate = joinPath(folder, trimmed)
        var counter = 2
        while existing.contains(candidate) {
            candidate = joinPath(folder, "\(trimmed) \(counter)")
            counter += 1
        }
        pendingMutations.append(.createFolder(targetPath: candidate))
        return candidate
    }

    /// Removes entries (and any nested content) from the archive.
    func removeEntries(paths: [String]) {
        guard !isReadOnly else { return }
        let existing = removableDisplayPaths
        var removals: [ArchiveMutation] = []
        for path in paths where existing.contains(path) {
            removals.append(.remove(targetPath: path))
        }
        guard !removals.isEmpty else { return }
        pendingMutations.append(contentsOf: removals)
    }

    /// Discards all pending changes and re-reads the archive from disk.
    func discardChanges() async {
        pendingMutations = []
        savePhase = .idle
        await load()
    }

    // MARK: - Saving

    /// Applies the pending mutations. `destination == nil` replaces the
    /// original archive; otherwise the result is written to `destination`
    /// ("Save As") and the returned URL is the new file to keep editing.
    ///
    /// `inPlace` asks for the original file to be modified directly
    /// (no working copy, no atomic swap). It is only honored when the
    /// save can natively modify in place — anything else (rebuild, Save
    /// As) degrades to the normal paths.
    ///
    /// When the options pane drifted from the loaded baseline, the save
    /// rebuilds the archive (extract → re-create with the chosen tool and
    /// options) instead of editing in place — settings baked into an
    /// archive cannot be changed retroactively (W9).
    @discardableResult
    func save(destination: URL?, inPlace: Bool = false) async -> URL? {
        guard !isReadOnly, hasChanges else { return nil }
        savePhase = .saving
        lastSaveWarning = nil
        saveCancel.reset()  // clear any stale cancellation
        let mutations = pendingMutations
        let archiveURL = url

        let rebuildPlan: ArchiveRebuildPlan?
        // A brand-new archive is always built from scratch with the pane's
        // format, tool, and options; an existing archive rebuilds only when
        // the pane drifted from its baseline — or when the format has no
        // in-place edit path at all (containers like ISO, AAR, WIM,
        // SquashFS, CPIO, and ar/deb).
        let needsRebuild = ArchiveWriter.rebuildOnlyFormats.contains(selectedFormat)
            || formatChanged
        let replaceInPlace = !isNewArchive
            && !formatChanged
            && !optionsDirty
            && canModifyInPlace
        if isNewArchive || optionsDirty || needsRebuild || !replaceInPlace {
            guard let tool = ToolCatalog.all.first(where: { $0.id == selectedToolID })
            else {
                savePhase = .failed(
                    "The selected tool is no longer available. "
                    + "Pick another tool or reset the options.")
                return nil
            }
            rebuildPlan = ArchiveRebuildPlan(targetFormat: selectedFormat,
                                             tool: tool,
                                             options: options)
        } else {
            rebuildPlan = nil
        }

        // Symlink decisions for the staged additions: scan first so a
        // clean tree keeps the writer's no-staging fast path, and live
        // links get a per-link decision from the user.
        var symlinkPolicies: [String: SymlinkPolicy]?
        let addPairs = mutations.compactMap { mutation -> (URL, String)? in
            if case .add(let sourceURL, let target) = mutation {
                return (sourceURL, target)
            }
            return nil
        }
        var scannedTotal = 0
        var zipBrokenLinkWarning: String?
        if !addPairs.isEmpty {
            // Read the unified walk from the preview cache when fresh;
            // otherwise run it detached. Every add is walked once — the
            // preview and the save share the same `scanSingle` result.
            var combinedSymlinks: [DiscoveredSymlink] = []
            var combinedFileCount = 0
            var sawAnyScan = false
            for (sourceURL, target) in addPairs {
                let scanKey = sourceURL.path + "|" + target
                if let cached = sourceScanCache[scanKey],
                   let rootValues = try? sourceURL.resourceValues(
                       forKeys: [.contentModificationDateKey]),
                   rootValues.contentModificationDate == cached.rootModified {
                    sawAnyScan = true
                    combinedFileCount += cached.fileCount
                    combinedSymlinks.append(contentsOf: cached.symlinks.map(\.link))
                } else {
                    let cancelFlag = saveCancel
                    let scan: SourceTreeScan? = await Task.detached(
                        priority: .userInitiated) {
                        try? SymlinkScanner.scanSingle(
                            source: sourceURL,
                            shouldCancel: { cancelFlag.isCancelled })
                    }.value
                    if let scan {
                        sawAnyScan = true
                        combinedFileCount += scan.fileCount
                        combinedSymlinks.append(contentsOf: scan.symlinks)
                    }
                }
            }
            if sawAnyScan {
                let scan = SymlinkScanResult(symlinks: combinedSymlinks,
                                             fileCount: combinedFileCount)
                scannedTotal = scan.fileCount
                // F3: Info-ZIP zip drops broken links silently (exit 0,
                // nothing in stderr). Surface it as a save warning so
                // the loss is visible.
                if rebuildPlan?.tool.id == "zip",
                   scan.symlinks.contains(where: { $0.isBroken }) {
                    zipBrokenLinkWarning = "Some broken links were "
                        + "omitted from the archive — Info-ZIP zip "
                        + "skips links whose target no longer exists."
                }
                if !scan.liveSymlinks.isEmpty {
                    guard let policies = await promptForSymlinkDecisions(scan) else {
                        // The user cancelled the review — abandon the save.
                        savePhase = .idle
                        return nil
                    }
                    symlinkPolicies = policies
                    // Recompute after the decision: pulled-in directory
                    // links expand to their contents, removed and
                    // broken links drop out.
                    scannedTotal = scan.archivedFileCount(
                        policies: policies, defaultPolicy: .retainAsFile)
                } else if !scan.symlinks.isEmpty {
                    // Only broken links: keep the staging path so the
                    // writer drops them instead of the plain fast path.
                    symlinkPolicies = [:]
                    scannedTotal = scan.archivedFileCount(
                        policies: [:], defaultPolicy: .retainAsFile)
                }
            }
        }

        let target = destination.map(applyFormatExtension(to:))
        // Snapshot before hopping off the main actor.
        var sourcePassword = archivePassword
        let outputPassword = options.password
        // `let` copy: the detached closure must not capture a mutable var.
        let policiesForWriter = symlinkPolicies
        let progress = saveProgress
        let warnings = WarningBox()
        let cancelFlag = saveCancel
        let throttler = ProgressThrottler { event in
            Task { @MainActor in progress.update(event) }
        }
        // Seed the denominator from the scan when we have one; otherwise
        // the sheet falls back to its centered indeterminate layout.
        // Seeded once here — retries re-apply the same denominator.
        progress.reset(total: scannedTotal)
        saveStartedAt = Date()

        while true {
            let attemptPassword = sourcePassword
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try ArchiveWriter(stripMacOSFiles: HoneyBundleSettings().stripMacOSFiles)
                        .apply(mutations: mutations,
                                              to: archiveURL,
                                              destinationURL: target,
                                              rebuildPlan: rebuildPlan,
                                              sourcePassword: attemptPassword,
                                              inPlace: inPlace
                                                  && rebuildPlan == nil
                                                  && target == nil,
                                              symlinkPolicies: policiesForWriter,
                                              onProgress: throttler.emit,
                                              onWarning: { warnings.add($0) },
                                              shouldCancel: { cancelFlag.isCancelled })
                }
            }.value
            switch result {
            case .success(let savedURL):
                pendingMutations = []
                savePhase = .idle
                saveStartedAt = nil
                if let warning = zipBrokenLinkWarning ?? warnings.all.first {
                    lastSaveWarning = warning
                }
                // The file exists now — later saves edit it like any archive.
                isNewArchive = false
                if destination == nil, rebuildPlan != nil {
                    // Replacing the original with rebuilt content: the
                    // password on disk is now the pane's, whatever it is.
                    // Keeping the stale original here would make the next
                    // save or extract try the old one.
                    archivePassword = (outputPassword?.isEmpty ?? true) ? nil : outputPassword
                }
                if destination != nil { return savedURL }
                await load()
                return nil
            case .failure(let error):
                saveStartedAt = nil
                if case ArchiveWriteError.cancelled = error {
                    // The user cancelled from the progress sheet.
                    savePhase = .idle
                    return nil
                }
                let message = error.localizedDescription
                // The source password we tried was wrong or missing —
                // give the user another shot before failing outright.
                if ExtractError.messageLooksPasswordRelated(message),
                   let retry = promptForSavePassword() {
                    sourcePassword = retry
                    archivePassword = retry
                    continue
                }
                savePhase = .failed(message)
                return nil
            }
        }
    }

    /// Shows the symlink decision sheet and suspends until it is answered.
    /// Returns the resolved policies, or nil when the user cancels.
    private func promptForSymlinkDecisions(_ scan: SymlinkScanResult)
        async -> [String: SymlinkPolicy]? {
        symlinkReview = SymlinkReviewModel(scan: scan, format: selectedFormat)
        return await withCheckedContinuation { continuation in
            symlinkDecision = continuation
        }
    }

    /// Resolves the symlink review sheet presented by the explore window.
    func finishSymlinkReview(accepted: Bool) {
        let policies = accepted ? symlinkReview?.resolvedPolicies() : nil
        symlinkReview = nil
        symlinkDecision?.resume(returning: policies)
        symlinkDecision = nil
    }

    /// Re-prompt for the source archive's password after a save failed
    /// with a wrong-password error. Returns nil when the user cancels.
    private func promptForSavePassword() -> String? {
        let alert = NSAlert()
        alert.messageText = "Wrong Password"
        alert.informativeText =
            "The archive password is unknown or incorrect. "
            + "Enter a password to try:"
        alert.addButton(withTitle: "Retry")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(
            frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    /// Rewrites a Save As destination's extension to the selected
    /// format's primary extension (D3). Always normalizes: the panel
    /// can hand back a doubled name (`test.tar.bz2.tar.bz2`) or a name
    /// carrying the previous format's extension, so every trailing
    /// archive extension is stripped from the base and the selected
    /// format's extension appended exactly once — `notes.tar.gz` →
    /// `notes.7z`, `test.tar.bz2` → `test.tar.bz2`, `test.tar` →
    /// `test.tar.bz2` when the selected format is `.tarBz2`.
    private func applyFormatExtension(to destination: URL) -> URL {
        guard let newExtension = selectedFormat.fileExtensions.first else {
            return destination
        }
        let base = ArchiveFormat.baseName(
            forFileName: destination.lastPathComponent)
        return destination.deletingLastPathComponent()
            .appendingPathComponent(base + "." + newExtension)
    }

    // MARK: - Export for drag-out

    /// Extracts one entry (file or folder) to a temporary location so it can
    /// be dragged out of the window. Returns the materialized URL.
    func materializedFile(for entryPath: String) async throws -> URL {
        let registry = ToolRegistry()
        guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
            throw ArchiveWriteError.missingSevenZip
        }
        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-drag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDir,
                                                withIntermediateDirectories: true)
        let archivePath = url.path
        let result = try await Task.detached(priority: .userInitiated) {
            let runner = ProcessRunner()
            return try runner.run(executable: sevenZip.path,
                                  arguments: ["x", "-y", "-o" + outputDir.path,
                                              archivePath, entryPath],
                                  timeout: .seconds(300))
        }.value
        guard result.succeeded else {
            throw ArchiveWriteError.failed(
                "Could not extract '\(entryPath)': "
                + result.errorText.trimmedTail)
        }
        return outputDir.appendingPathComponent(entryPath)
    }
}

private extension String {
    /// Last few non-empty lines of text, trimmed — for error messages.
    var trimmedTail: String {
        let lines = components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.suffix(3).joined(separator: " | ")
    }
}