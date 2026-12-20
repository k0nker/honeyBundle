import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ArchiveKit
import ToolRegistry

/// A single drag payload used for everything the explore list supports:
///
/// * **Internal reorganize** — dragging an entry onto another folder moves it
///   within the archive. Recognized in-app via the proxy (text) representation.
/// * **Export out** — dropping onto Finder writes the real file out. Recognized
///   externally via the file representation, which materializes the entry with
///   7-Zip at drag time.
/// * **Add from Finder** — a drag that originates in Finder carries only a
///   file URL; the file representation's *import* path turns that into
///   `.externalFile`, which the drop handler adds to the archive.
///
/// One payload with two representations lets a single `.draggable` serve both
/// the internal-move and the export-to-Finder gestures without ambiguity.
struct ArchiveItemDrag: Transferable {
    enum Origin {
        /// An entry inside the archive being edited; a drop re-parents it.
        case internalEntry(archivePath: String, entryPath: String)
        /// A file dragged in from Finder; a drop adds it to the archive.
        case externalFile(url: URL)
    }

    let origin: Origin

    /// The path this entry has *inside the archive on disk*, even when a
    /// pending (unsaved) rename/move changed its display path. Export
    /// materializes from disk, so extraction must use this path.
    var onDiskEntryPath: String? = nil

    /// For an entry added from Finder but not yet saved: the original file
    /// on disk, handed out directly instead of extracting from the archive.
    var unsavedSourceURL: URL? = nil

    /// For a folder created in-app but not yet saved: export stages an
    /// empty directory rather than failing (the folder is not on disk yet).
    var stagesEmptyFolder: Bool = false

    var entryPath: String? {
        if case .internalEntry(_, let path) = origin { return path }
        return nil
    }

    var externalURL: URL? {
        if case .externalFile(let url) = origin { return url }
        return nil
    }

    /// When an internal entry's drag is re-imported through the file
    /// representation, the materialized temp file still carries the original
    /// entry path after its `zimzip-drag-…` directory component. Recognizing
    /// that pattern turns what looks like an external file back into an
    /// internal move instead of an accidental re-add.
    var reimportedEntryPath: String? {
        guard case .externalFile(let url) = origin else { return nil }
        let path = url.path
        guard let marker = path.range(of: "/zimzip-drag-",
                                      options: .backwards) else { return nil }
        let tail = path[marker.upperBound...]
        guard let slash = tail.firstIndex(of: "/") else { return nil }
        let entryPath = String(tail[tail.index(after: slash)...])
        return entryPath.isEmpty ? nil : entryPath
    }

    /// Separator that cannot legally appear in a POSIX path in practice.
    private static let fieldSeparator = "\u{1F}"

    static var transferRepresentation: some TransferRepresentation {
        // In-app representation: a compact, decodable string carrying the
        // archive path and entry path so an internal drop can move the entry.
        ProxyRepresentation(
            exporting: { item in
                guard case .internalEntry(let archivePath, let entryPath) = item.origin
                else {
                    // An external file being re-dragged inside the app still
                    // travels as a file; there is no internal entry path.
                    if case .externalFile(let url) = item.origin {
                        return url.path
                    }
                    return ""
                }
                return archivePath + Self.fieldSeparator + entryPath
            },
            importing: { text in
                let parts = text.split(separator: Character(Self.fieldSeparator),
                                       maxSplits: 1,
                                       omittingEmptySubsequences: false)
                    .map(String.init)
                if parts.count == 2 {
                    return ArchiveItemDrag(
                        origin: .internalEntry(archivePath: parts[0],
                                               entryPath: parts[1]))
                }
                // Plain path with no separator: treat as an external file.
                return ArchiveItemDrag(origin: .externalFile(
                    url: URL(fileURLWithPath: text)))
            })

        // External representation: materialize the entry to a temp file so a
        // Finder drop writes it out, and import Finder files for "add".
        FileRepresentation(
            contentType: .item,
            exporting: { item in
                guard case .internalEntry(let archivePath, let entryPath) = item.origin
                else {
                    if case .externalFile(let url) = item.origin {
                        return SentTransferredFile(url)
                    }
                    throw ArchiveWriteError.failed("Nothing to export.")
                }
                // Entries that exist only as pending mutations are not in
                // the archive on disk yet; serve them from their source.
                if let unsaved = item.unsavedSourceURL {
                    return SentTransferredFile(unsaved)
                }
                if item.stagesEmptyFolder {
                    let dir = FileManager.default.temporaryDirectory
                        .appendingPathComponent(
                            "zimzip-drag-\(UUID().uuidString)")
                        .appendingPathComponent(
                            (entryPath as NSString).lastPathComponent)
                    try FileManager.default.createDirectory(
                        at: dir, withIntermediateDirectories: true)
                    return SentTransferredFile(dir)
                }
                let url = try await Self.materializeEntry(
                    archivePath: archivePath, entryPath: entryPath,
                    onDiskEntryPath: item.onDiskEntryPath)
                return SentTransferredFile(url)
            },
            importing: { received in
                ArchiveItemDrag(origin: .externalFile(url: received.file))
            })
    }

    /// Extracts one entry out of the archive into a fresh temp directory and
    /// returns the materialized URL. Runs off the main actor at drag time.
    ///
    /// Tar variants are extracted with bsdtar because 7-Zip cannot address
    /// members inside a single compressed tar stream. A pending (unsaved)
    /// rename means the entry's on-disk name differs from its display name;
    /// extraction uses the on-disk path and the result is relabeled.
    private static func materializeEntry(archivePath: String,
                                         entryPath: String,
                                         onDiskEntryPath: String?) async throws -> URL {
        let registry = ToolRegistry()
        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zimzip-drag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDir,
                                                withIntermediateDirectories: true)
        let sourcePath = onDiskEntryPath ?? entryPath
        let isTar = ArchiveFormat.format(forFileName: archivePath)?.isTarVariant == true
        // RAR export goes through unar — never 7-Zip (proprietary format).
        if ArchiveFormat.format(forFileName: archivePath) == .rar {
            guard let unarTool = registry.locate(ToolCatalog.unar),
                  let unarPath = Self.siblingBinary(named: "unar",
                                                    fromPath: unarTool.path) else {
                throw ArchiveWriteError.failed(
                    "Install The Unarchiver to export RAR entries: brew install unar")
            }
            let result = try await Task.detached(priority: .userInitiated) {
                let runner = ProcessRunner()
                return try runner.run(executable: unarPath,
                                      arguments: ["-o", outputDir.path,
                                                  "-D", "-f", archivePath,
                                                  sourcePath],
                                      timeout: .seconds(300))
            }.value
            guard result.succeeded else {
                throw ArchiveWriteError.failed(
                    "Could not export '\(entryPath)': \(result.errorText)")
            }
            let produced = outputDir.appendingPathComponent(entryPath)
            guard FileManager.default.fileExists(atPath: produced.path) else {
                throw ArchiveWriteError.failed(
                    "Could not export '\(entryPath)': entry not found.")
            }
            return produced
        }
        let result: ProcessResult
        if isTar, let tar = registry.locate(ToolCatalog.tar) {
            result = try await Task.detached(priority: .userInitiated) {
                let runner = ProcessRunner()
                return try runner.run(executable: tar.path,
                                      arguments: ["-xf", archivePath,
                                                  "-C", outputDir.path,
                                                  sourcePath],
                                      timeout: .seconds(300))
            }.value
        } else {
            guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
                throw ArchiveWriteError.missingSevenZip
            }
            result = try await Task.detached(priority: .userInitiated) {
                let runner = ProcessRunner()
                return try runner.run(executable: sevenZip.path,
                                      arguments: ["x", "-y",
                                                  "-o" + outputDir.path,
                                                  archivePath, sourcePath],
                                      timeout: .seconds(300))
            }.value
        }
        guard result.succeeded else {
            throw ArchiveWriteError.failed(
                "Could not export '\(entryPath)': \(result.errorText)")
        }
        // Extraction by the on-disk path produces that path's structure;
        // relabel it so the payload's entry path is what lands on disk.
        let produced = outputDir.appendingPathComponent(sourcePath)
        guard FileManager.default.fileExists(atPath: produced.path) else {
            throw ArchiveWriteError.failed(
                "Could not export '\(entryPath)': entry not found.")
        }
        if sourcePath != entryPath {
            let final = outputDir.appendingPathComponent(entryPath)
            try FileManager.default.createDirectory(
                at: final.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: produced, to: final)
        }
        return outputDir.appendingPathComponent(entryPath)
    }

    /// The `unar`/`lsar` binary beside a located tool path — the unar
    /// descriptor may resolve to either binary; both ship together.
    private static func siblingBinary(named name: String,
                                      fromPath: String) -> String? {
        let ns = fromPath as NSString
        if ns.lastPathComponent == name { return fromPath }
        let sibling = ns.deletingLastPathComponent + "/\(name)"
        return FileManager.default.isExecutableFile(atPath: sibling)
            ? sibling : nil
    }
}