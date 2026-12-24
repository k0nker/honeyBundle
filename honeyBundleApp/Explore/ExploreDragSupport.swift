import Foundation
import SwiftUI
import AppKit
import ArchiveKit
import ToolRegistry

/// Drag payload for internal reorganize inside the explore list: dragging an
/// entry onto another folder moves it within the archive.
///
/// The payload deliberately carries **only** the lightweight text (proxy)
/// representation. Apple's documentation notes that a `Transferable`'s export
/// closures run when the drag session *starts*, so a `FileRepresentation`
/// here would block every internal drag on a 7z/bsdtar extraction process —
/// that was the cause of drag stalls, selection rubber-band races, and CPU
/// spikes. Files dragged in from Finder arrive through the table's drop
/// handling. The "Export…" action is how entries leave the app.
struct ArchiveItemDrag: Transferable {
    let archivePath: String
    let entryPath: String

    /// Separator that cannot legally appear in a POSIX path in practice.
    private static let fieldSeparator = "\u{1F}"

    /// One-line description for drag debugging logs.
    var debugSummary: String { "internal(\(entryPath))" }

    static var transferRepresentation: some TransferRepresentation {
        // A compact, decodable string carrying the archive path and entry
        // path so an internal drop can move the entry. No process is spawned.
        ProxyRepresentation(
            exporting: { item in
                return item.archivePath + Self.fieldSeparator + item.entryPath
            },
            importing: { text in
                let parts = text.split(separator: Character(Self.fieldSeparator),
                                       maxSplits: 1,
                                       omittingEmptySubsequences: false)
                    .map(String.init)
                guard parts.count == 2 else {
                    throw ArchiveWriteError.failed("Malformed honeyBundle drag payload.")
                }
                return ArchiveItemDrag(archivePath: parts[0],
                                       entryPath: parts[1])
            })
    }
}

/// Materializes an archive entry onto disk for the "Export…" action.
///
/// Tar variants are extracted with bsdtar because 7-Zip cannot address members
/// inside a single compressed tar stream, and RAR goes through unar. A pending
/// (unsaved) rename means the entry's on-disk name differs from its display
/// name; extraction uses the on-disk path and the result is relabeled.
enum EntryExporter {
    /// Extracts (or copies) one entry directly into `destination` under
    /// its display name — archive parent folders are dropped, so
    /// exporting `folder1/folder2/file.jpg` to a chosen folder lands
    /// `file.jpg` in that folder, and exporting `folder1/folder2`
    /// lands `folder2` itself there. Returns the URL of the produced
    /// file or folder.
    static func export(entryPath: String,
                       onDiskEntryPath: String?,
                       unsavedSourceURL: URL?,
                       stagesEmptyFolder: Bool,
                       archivePath: String,
                       password: String?,
                       to destination: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try exportSync(entryPath: entryPath,
                           onDiskEntryPath: onDiskEntryPath,
                           unsavedSourceURL: unsavedSourceURL,
                           stagesEmptyFolder: stagesEmptyFolder,
                           archivePath: archivePath,
                           password: password,
                           to: destination)
        }.value
    }

    /// Synchronous core of `export`.
    static func exportSync(entryPath: String,
                           onDiskEntryPath: String?,
                           unsavedSourceURL: URL?,
                           stagesEmptyFolder: Bool,
                           archivePath: String,
                           password: String?,
                           to destination: URL) throws -> URL {
        // Flat: only the display name lands in `destination` — the
        // archive's parent folders for this entry are dropped.
        let displayName = (entryPath as NSString).lastPathComponent
        var finalURL = destination.appendingPathComponent(displayName)

        // Entries that exist only as pending mutations are not on disk in the
        // archive yet; serve them from their source instead of extracting.
        if let unsaved = unsavedSourceURL {
            finalURL = Self.uniquified(finalURL)
            try FileManager.default.copyItem(at: unsaved, to: finalURL)
            return finalURL
        }
        if stagesEmptyFolder {
            finalURL = Self.uniquified(finalURL)
            try FileManager.default.createDirectory(at: finalURL,
                                                    withIntermediateDirectories: true)
            return finalURL
        }

        let registry = ToolRegistry()
        let sourcePath = onDiskEntryPath ?? entryPath
        let format = ArchiveFormat.format(forFileName: archivePath)

        // RAR export goes through unar — never 7-Zip (proprietary format).
        if format == .rar {
            guard let unarTool = registry.locate(ToolCatalog.unar),
                  let unarPath = siblingBinary(named: "unar",
                                               fromPath: unarTool.path) else {
                throw ArchiveWriteError.failed(
                    "Install The Unarchiver to export RAR entries: brew install unar")
            }
            let result = try ProcessRunner().run(executable: unarPath,
                                                 arguments: ["-o", destination.path,
                                                             "-D", "-f", archivePath,
                                                             sourcePath],
                                                 timeout: .seconds(300))
            guard result.succeeded else {
                throw ArchiveWriteError.failed(
                    "Could not export '\(entryPath)': "
                    + Self.errorSummary(result))
            }
            return try Self.flatten(
                producedAt: destination.appendingPathComponent(sourcePath),
                to: finalURL, root: destination, entryPath: entryPath)
        }

        let result: ProcessResult
        if format?.isTarVariant == true {
            // Honor the per-format tool choice: bsdtar by default (it
            // extracts the tar inside the compression layer), 7-Zip when
            // the user selected it (strips only the outer layer).
            let installed = registry.locateAll()
            let chosen = FormatToolSupport.resolve(
                for: format!, installed: installed,
                preferences: ToolPreferences.stored)
            if let chosen, chosen.descriptor.id == ToolCatalog.sevenZip.id {
                result = try ProcessRunner().run(
                    executable: chosen.path,
                    arguments: sevenZipExtractArguments(
                        destination: destination.path,
                        archivePath: archivePath,
                        entryPath: sourcePath,
                        password: password),
                    timeout: .seconds(300))
            } else if let tar = installed[ToolCatalog.tar] {
                result = try ProcessRunner().run(executable: tar.path,
                                                 arguments: ["-xf", archivePath,
                                                             "-C", destination.path,
                                                             sourcePath],
                                                 timeout: .seconds(300))
            } else {
                throw ArchiveWriteError.missingSevenZip
            }
        } else {
            guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
                throw ArchiveWriteError.missingSevenZip
            }
            result = try ProcessRunner().run(
                executable: sevenZip.path,
                arguments: sevenZipExtractArguments(
                    destination: destination.path,
                    archivePath: archivePath,
                    entryPath: sourcePath,
                    password: password),
                timeout: .seconds(300))
        }
        guard result.succeeded else {
            // An encrypted archive with no (or wrong) password surfaces as a
            // failure; the caller detects that via the password-prompt text
            // carried in the message.
            throw ArchiveWriteError.failed(
                "Could not export '\(entryPath)': " + Self.errorSummary(result))
        }
        // Extraction preserves the on-disk path's structure; move the
        // result up to `destination` under its display name and prune
        // the now-empty parent folders.
        return try Self.flatten(
            producedAt: destination.appendingPathComponent(sourcePath),
            to: finalURL, root: destination, entryPath: entryPath)
    }

    /// Moves an extraction product (nested under archive parent folders
    /// by the backend) up to `final` — directly in `root` — and removes
    /// the intermediate folders the extraction left behind. `final` is
    /// uniquified when a previous export already occupies the name.
    private static func flatten(producedAt produced: URL, to final: URL,
                                root: URL, entryPath: String) throws -> URL {
        guard FileManager.default.fileExists(atPath: produced.path) else {
            throw ArchiveWriteError.failed(
                "Could not export '\(entryPath)': entry not found.")
        }
        guard produced != final else { return final }
        let target = Self.uniquified(final)
        try FileManager.default.moveItem(at: produced, to: target)
        Self.pruneEmptyParents(of: produced, within: root)
        return target
    }

    /// First free variant of `url`: the URL itself, or `name 2.ext`,
    /// `name 3.ext`, … when a previous export already uses the name.
    private static func uniquified(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return url
        }
        let name = url.lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = url.deletingLastPathComponent()
                .appendingPathComponent(
                    ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
    }

    /// Removes empty folders above `url` up to (but not including)
    /// `root`, stopping at the first non-empty parent.
    private static func pruneEmptyParents(of url: URL, within root: URL) {
        var parent = url.deletingLastPathComponent()
        while parent.path != root.path,
              parent.path.hasPrefix(root.path + "/") {
            do {
                try FileManager.default.removeItem(at: parent)
            } catch {
                break
            }
            parent = parent.deletingLastPathComponent()
        }
    }

    /// 7-Zip single-entry extract arguments. The password (when present) is
    /// passed as `-pPASSWORD` — 7zz requires no space between the flag and
    /// the value; an empty password would be indistinguishable from none.
    private static func sevenZipExtractArguments(destination: String,
                                                 archivePath: String,
                                                 entryPath: String,
                                                 password: String?) -> [String] {
        var args = ["x", "-y", "-o" + destination]
        if let password, !password.isEmpty {
            args.append("-p" + password)
        }
        args.append(archivePath)
        args.append(entryPath)
        return args
    }

    /// Last lines of stderr and stdout joined — 7zz writes its
    /// "Enter password:" prompt to stdout and failure signals to stderr, so
    /// both streams must be represented for password detection to work.
    private static func errorSummary(_ result: ProcessResult) -> String {
        let err = result.errorText.trimmedTail
        let out = result.outputText.trimmedTail
        if err.isEmpty { return out }
        if out.isEmpty { return err }
        return err + " | " + out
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

private extension String {
    /// Last few non-empty lines of text, trimmed — for error messages.
    var trimmedTail: String {
        let lines = components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.suffix(3).joined(separator: " | ")
    }
}

