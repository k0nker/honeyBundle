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
                    throw ArchiveWriteError.failed("Malformed zimZip drag payload.")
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
    /// Extracts (or copies) one entry into `destination`, preserving the
    /// entry's path structure relative to the archive root. Returns the URL
    /// of the produced file or folder.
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
        let finalURL = destination.appendingPathComponent(entryPath)

        // Entries that exist only as pending mutations are not on disk in the
        // archive yet; serve them from their source instead of extracting.
        if let unsaved = unsavedSourceURL {
            try FileManager.default.createDirectory(
                at: finalURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: unsaved, to: finalURL)
            return finalURL
        }
        if stagesEmptyFolder {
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
            let produced = destination.appendingPathComponent(entryPath)
            guard FileManager.default.fileExists(atPath: produced.path) else {
                throw ArchiveWriteError.failed(
                    "Could not export '\(entryPath)': entry not found.")
            }
            return produced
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
        // Extraction by the on-disk path produces that path's structure;
        // relabel it so the display entry path is what lands on disk.
        let produced = destination.appendingPathComponent(sourcePath)
        guard FileManager.default.fileExists(atPath: produced.path) else {
            throw ArchiveWriteError.failed(
                "Could not export '\(entryPath)': entry not found.")
        }
        if sourcePath != entryPath {
            try FileManager.default.createDirectory(
                at: finalURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: produced, to: finalURL)
        }
        return finalURL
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

