import Foundation
import SwiftUI
import ArchiveKit
import ToolRegistry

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
    }

    /// Save progress for the Save button / title indicator.
    enum SavePhase: Equatable {
        case idle
        case saving
        case failed(String)
    }

    let url: URL
    private(set) var state: LoadState = .idle
    private(set) var listing: ArchiveListing?
    /// Changes staged since the last load or save; empty means "clean".
    private(set) var pendingMutations: [ArchiveMutation] = []
    private(set) var savePhase: SavePhase = .idle

    var hasChanges: Bool { !pendingMutations.isEmpty }

    /// Read-only formats until their native write adapter is implemented.
    /// RAR is permanently proprietary/read-only; Apple package/disk-image
    /// containers, RPM, virtual disks, installer containers, and other
    /// dedicated first-class formats remain browse/extract-only here.
    var isReadOnly: Bool {
        guard let format = listing?.format else { return false }
        switch format {
        case .rar, .dmg, .xar, .pkg, .aar, .wim, .squashfs, .cpio,
             .rpm, .arDeb, .stuffIt, .vhd, .vhdx, .qcow, .qcow2,
             .vmdk, .vdi, .msi, .msp, .nsis:
            return true
        default:
            return false
        }
    }

    /// Folder tree rooted at the archive root node; mirrors the listing with
    /// all pending mutations applied so edits preview instantly.
    var rootNode: ArchiveTreeNode? {
        guard listing != nil else { return nil }
        return buildNode(path: "",
                         name: url.deletingPathExtension().lastPathComponent,
                         ownEntry: nil,
                         entries: displayEntries)
    }

    /// The listing's entries with every pending mutation applied.
    private var displayEntries: [ArchiveEntry] {
        guard let listing else { return [] }
        var entries = listing.entries
        for mutation in pendingMutations {
            switch mutation {
            case .remove(let target):
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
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
            case .createFolder(let target):
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
                entries.append(ArchiveEntry(path: target,
                                            modified: Date(),
                                            isDirectory: true))
            case .add(let sourceURL, let target):
                // A later mutation replaces whatever the add contributed.
                entries.removeAll {
                    $0.path == target || $0.path.hasPrefix(target + "/")
                }
                entries.append(contentsOf: Self.previewEntries(forDropped: sourceURL,
                                                               targetPath: target))
            }
        }
        return entries
    }

    /// Tree-preview entries for a file or folder about to be added. Folder
    /// children are walked locally so the preview mirrors what `7z a` will
    /// store.
    private static func previewEntries(forDropped sourceURL: URL,
                                       targetPath: String) -> [ArchiveEntry] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path,
                                     isDirectory: &isDirectory) else { return [] }
        let values = try? sourceURL.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        let modified = values?.contentModificationDate ?? Date()

        if isDirectory.boolValue {
            var entries: [ArchiveEntry] = []
            let folderPath = targetPath
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey,
                                          .contentModificationDateKey]
            if let enumerator = fileManager.enumerator(
                at: sourceURL,
                includingPropertiesForKeys: keys,
                options: []) {
                for case let childURL as URL in enumerator {
                    let relative = childURL.path
                        .replacingOccurrences(of: sourceURL.path + "/", with: "")
                    guard !relative.isEmpty else { continue }
                    let path = folderPath.isEmpty ? relative
                        : folderPath + "/" + relative
                    let childValues = try? childURL.resourceValues(forKeys: Set(keys))
                    let childIsDir = childValues?.isDirectory ?? false
                    if childIsDir {
                        entries.append(ArchiveEntry(path: path,
                                                    uncompressedSize: -1,
                                                    compressedSize: -1,
                                                    modified: modified,
                                                    isDirectory: true))
                    } else {
                        entries.append(ArchiveEntry(
                            path: path,
                            uncompressedSize: Int64(childValues?.fileSize ?? -1),
                            compressedSize: -1,
                            modified: childValues?.contentModificationDate ?? modified))
                    }
                }
            }
            // The folder itself, when the archive shows an entry per folder.
            entries.insert(ArchiveEntry(path: folderPath,
                                        uncompressedSize: -1,
                                        compressedSize: -1,
                                        modified: modified,
                                        isDirectory: true), at: 0)
            return entries
        }
        return [ArchiveEntry(path: targetPath,
                             uncompressedSize: Int64(values?.fileSize ?? -1),
                             compressedSize: -1,
                             modified: modified)]
    }

    /// Currently selected folder in the sidebar (path; `""` = root).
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

    init(url: URL) {
        self.url = url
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
                           entries: [ArchiveEntry]) -> ArchiveTreeNode {
        let prefix = path.isEmpty ? "" : path + "/"
        var folderNames: Set<String> = []
        var folderEntries: [String: ArchiveEntry] = [:]
        var directFiles: [ArchiveEntry] = []
        for entry in entries where entry.path.hasPrefix(prefix) {
            let rest = entry.path.dropFirst(prefix.count)
            guard !rest.isEmpty else { continue }
            let components = rest.split(separator: "/", omittingEmptySubsequences: true)
            guard let firstName = components.first else { continue }
            let folderName = String(firstName)
            if components.count == 1 {
                if entry.isDirectory {
                    folderNames.insert(folderName)
                    folderEntries[folderName] = entry
                } else {
                    directFiles.append(entry)
                }
            } else {
                // Deeper entry: its first segment names a subfolder of this
                // node, synthesized unless the listing carries an explicit one.
                folderNames.insert(folderName)
            }
        }
        let childFolders = folderNames.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }.map { folderName in
            buildNode(path: prefix + folderName, name: folderName,
                      ownEntry: folderEntries[folderName], entries: entries)
        }
        let fileNodes = directFiles
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { entry in
                ArchiveTreeNode(path: entry.path, name: entry.name, isDirectory: false,
                                entry: entry, childFolders: [], contents: [])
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
        if state == .loading { return }
        state = .loading
        do {
            let lister = ArchiveLister()
            let target = url
            let result = try await Task.detached(priority: .userInitiated) {
                try lister.list(target)
            }.value
            listing = result
            pendingMutations = []
            savePhase = .idle
            state = .loaded
            selectedFolderPath = ""
            selectedEntryIDs = []
            expandedFolderPaths = []
        } catch {
            let missingTool = (error as? ArchiveListError).map {
                if case .missingTool = $0 { return true }
                return false
            } ?? false
            state = .failed(error.localizedDescription, missingTool: missingTool)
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
    @discardableResult
    func save(destination: URL?) async -> URL? {
        guard !isReadOnly, !pendingMutations.isEmpty else { return nil }
        savePhase = .saving
        let mutations = pendingMutations
        let archiveURL = url
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                try ArchiveWriter().apply(mutations: mutations,
                                          to: archiveURL,
                                          destinationURL: destination)
            }
        }.value
        switch result {
        case .success(let savedURL):
            pendingMutations = []
            savePhase = .idle
            if destination != nil { return savedURL }
            await load()
            return nil
        case .failure(let error):
            savePhase = .failed(error.localizedDescription)
            return nil
        }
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
            .appendingPathComponent("zimzip-drag-\(UUID().uuidString)")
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