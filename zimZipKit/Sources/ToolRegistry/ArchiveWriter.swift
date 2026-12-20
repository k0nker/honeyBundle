import Foundation
import ArchiveKit

/// A pending change to apply to an archive's contents.
public enum ArchiveMutation: Sendable, Equatable {
    /// Add a local file or folder into the archive at `targetPath`
    /// (slash-separated, archive-relative).
    case add(sourceURL: URL, targetPath: String)
    /// Remove an entry (or a folder and everything under it).
    case remove(targetPath: String)
    /// Rename or move an entry; `toPath` is the full new archive path.
    case rename(fromPath: String, toPath: String)
    /// Create a new empty folder at `targetPath` (slash-separated).
    case createFolder(targetPath: String)
}

/// Errors from applying mutations to an archive.
public enum ArchiveWriteError: Error, LocalizedError, Equatable {
    case missingSevenZip
    case emptyMutations
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .missingSevenZip:
            return "Saving requires 7-Zip. Install it with: brew install sevenzip"
        case .emptyMutations:
            return "There are no changes to save."
        case .failed(let message):
            return "Could not save the archive: \(message)"
        }
    }
}

/// Applies add / remove / rename mutations to an archive through 7-Zip.
///
/// Strategy: copy the original to a working file, mutate the working copy
/// with `7z a` / `7z d` / `7z rn`, verify the result still lists, then
/// place it — either replacing the original (with a rollback-safe backup)
/// or at a "Save As" destination. The original is never mutated in place.
public struct ArchiveWriter: Sendable {

    private let registry: ToolRegistry
    private let runner: ProcessRunner

    public init(registry: ToolRegistry = ToolRegistry(),
                runner: ProcessRunner = ProcessRunner()) {
        self.registry = registry
        self.runner = runner
    }

    /// Apply `mutations` to `archiveURL`.
    ///
    /// - Parameters:
    ///   - mutations: changes to apply, in order.
    ///   - archiveURL: the archive being edited.
    ///   - destinationURL: when non-nil, the result is written there
    ///     ("Save As") and the original is untouched; when nil the original
    ///     is replaced.
    /// - Returns: the URL of the saved archive.
    @discardableResult
    public func apply(mutations: [ArchiveMutation],
                      to archiveURL: URL,
                      destinationURL: URL? = nil) throws -> URL {
        guard !mutations.isEmpty else { throw ArchiveWriteError.emptyMutations }
        guard FileManager.default.fileExists(atPath: archiveURL.path) else {
            throw ArchiveWriteError.failed("The archive no longer exists.")
        }

        let fileManager = FileManager.default
        let workDir = fileManager.temporaryDirectory
            .appendingPathComponent("zimzip-write-\(UUID().uuidString)")
        try fileManager.createDirectory(at: workDir,
                                        withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDir) }

        let workingCopy = workDir.appendingPathComponent(archiveURL.lastPathComponent)
        try fileManager.copyItem(at: archiveURL, to: workingCopy)

        let format = ArchiveFormat.format(forFileName: archiveURL.lastPathComponent)
        let resultArchive: URL
        if let format, format.isTarVariant {
            // A tar.* is ONE compressed stream wrapping a single tar file:
            // 7z cannot see — or edit — the entries inside, and `7z a/d/rn`
            // would silently no-op. Unpack with bsdtar (which sees through
            // gz/bz2/xz/zst), apply the mutations on the file system, then
            // rebuild with the same compression.
            guard let tar = registry.locate(ToolCatalog.tar) else {
                throw ArchiveWriteError.failed(
                    "Editing tar archives requires the system tar tool.")
            }
            resultArchive = try rebuildTarArchive(
                tarPath: tar.path,
                archiveName: archiveURL.lastPathComponent,
                mutations: mutations,
                workDir: workDir,
                workingCopy: workingCopy)
            do {
                _ = try ArchiveLister().list(resultArchive)
            } catch {
                throw ArchiveWriteError.failed(
                    "The rebuilt archive could not be read back: "
                    + error.localizedDescription)
            }
        } else {
            guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
                throw ArchiveWriteError.missingSevenZip
            }
            let before = (try? ArchiveLister().list(workingCopy).entries) ?? []
            for mutation in mutations {
                try runMutation(sevenZipPath: sevenZip.path,
                                workDir: workDir,
                                workingCopy: workingCopy,
                                mutation: mutation)
            }
            // Some containers accept `7z a/d/rn` with exit 0 yet leave the
            // archive untouched; verify each mutation actually landed.
            try verifyMutations(mutations: mutations,
                                before: before,
                                workingCopy: workingCopy)

            // Verify the mutated archive still lists before placing it.
            let verify = try runner.run(executable: sevenZip.path,
                                        arguments: ["l", workingCopy.path],
                                        timeout: .seconds(120))
            guard verify.succeeded else {
                throw ArchiveWriteError.failed(
                    "The modified archive could not be read back: "
                    + verify.errorText.trimmedTail)
            }
            resultArchive = workingCopy
        }

        return try placeResult(workingCopy: resultArchive,
                               originalURL: archiveURL,
                               destinationURL: destinationURL)
    }

    // MARK: - Tar rebuild

    /// Creates an empty archive with compression matching the file name.
    private static func tarCompressionFlags(for fileName: String) -> [String] {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "gz":  return ["-czf"]
        case "bz2": return ["-cjf"]
        case "xz":  return ["-cJf"]
        case "zst": return ["--zstd", "-cf"]
        default:    return ["-cf"]
        }
    }

    /// Unpacks the tar variant, applies every mutation on the file system,
    /// and re-creates the archive with the same compression. Passing the
    /// top-level names explicitly (rather than `.`) keeps stored paths free
    /// of `./` prefixes.
    private func rebuildTarArchive(tarPath: String,
                                   archiveName: String,
                                   mutations: [ArchiveMutation],
                                   workDir: URL,
                                   workingCopy: URL) throws -> URL {
        let fileManager = FileManager.default
        let stagingDir = workDir.appendingPathComponent("staging")
        try fileManager.createDirectory(at: stagingDir,
                                        withIntermediateDirectories: true)
        do {
            let extract = try runner.run(executable: tarPath,
                                         arguments: ["xf", workingCopy.path],
                                         currentDirectory: stagingDir.path,
                                         timeout: .seconds(600))
            guard extract.succeeded else {
                throw ArchiveWriteError.failed(
                    "could not unpack '\(archiveName)': "
                    + extract.errorText.trimmedTail)
            }
        } catch let error as ArchiveWriteError {
            throw error
        } catch {
            throw ArchiveWriteError.failed(
                "could not unpack '\(archiveName)': \(error.localizedDescription)")
        }

        for mutation in mutations {
            try applyMutationToStaging(mutation, stagingDir: stagingDir)
        }

        let topLevelNames = try fileManager
            .contentsOfDirectory(atPath: stagingDir.path).sorted()
        let rebuilt = workDir.appendingPathComponent("rebuilt-\(archiveName)")
        var arguments = Self.tarCompressionFlags(for: archiveName)
        arguments.append(rebuilt.path)
        arguments += ["-C", stagingDir.path]
        arguments += topLevelNames
        do {
            let result = try runner.run(executable: tarPath,
                                        arguments: arguments,
                                        currentDirectory: workDir.path,
                                        timeout: .seconds(600))
            guard result.succeeded else {
                throw ArchiveWriteError.failed(
                    "could not rebuild '\(archiveName)': "
                    + result.errorText.trimmedTail)
            }
        } catch let error as ArchiveWriteError {
            throw error
        } catch {
            throw ArchiveWriteError.failed(
                "could not rebuild '\(archiveName)': \(error.localizedDescription)")
        }
        return rebuilt
    }

    /// Applies one mutation directly against the unpacked staging directory.
    private func applyMutationToStaging(_ mutation: ArchiveMutation,
                                        stagingDir: URL) throws {
        let fileManager = FileManager.default
        switch mutation {
        case .remove(let targetPath):
            let target = stagingDir.appendingPathComponent(targetPath)
            guard fileManager.fileExists(atPath: target.path) else {
                throw ArchiveWriteError.failed(
                    "'\(targetPath)' is not in the archive.")
            }
            try fileManager.removeItem(at: target)
        case .rename(let fromPath, let toPath):
            let source = stagingDir.appendingPathComponent(fromPath)
            guard fileManager.fileExists(atPath: source.path) else {
                throw ArchiveWriteError.failed(
                    "'\(fromPath)' is not in the archive.")
            }
            let destination = stagingDir.appendingPathComponent(toPath)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try fileManager.moveItem(at: source, to: destination)
        case .add(let sourceURL, let targetPath):
            let destination = stagingDir.appendingPathComponent(targetPath)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try fileManager.copyItem(at: sourceURL, to: destination)
        case .createFolder(let targetPath):
            try fileManager.createDirectory(
                at: stagingDir.appendingPathComponent(targetPath),
                withIntermediateDirectories: true)
        }
    }

    // MARK: - Effect verification

    /// Confirms each mutation actually changed the listing. Guards against
    /// containers where 7z exits 0 but leaves the archive untouched.
    private func verifyMutations(mutations: [ArchiveMutation],
                                 before: [ArchiveEntry],
                                 workingCopy: URL) throws {
        guard let after = try? ArchiveLister().list(workingCopy).entries else {
            return
        }
        let afterPaths = after.map(\.path)
        func covers(_ path: String, _ target: String) -> Bool {
            path == target || path.hasPrefix(target + "/")
        }
        for mutation in mutations {
            switch mutation {
            case .remove(let target):
                if afterPaths.contains(where: { covers($0, target) }) {
                    throw ArchiveWriteError.failed(
                        "'\(target)' is still in the archive after removal — "
                        + "this format cannot be edited in place.")
                }
            case .rename(let fromPath, let toPath):
                let hadSource = before.contains { covers($0.path, fromPath) }
                guard hadSource else { continue }
                if afterPaths.contains(where: { covers($0, fromPath) })
                    || !afterPaths.contains(where: { covers($0, toPath) }) {
                    throw ArchiveWriteError.failed(
                        "renaming '\(fromPath)' → '\(toPath)' did not take "
                        + "effect — this format cannot be edited in place.")
                }
            case .add(_, let target), .createFolder(let target):
                if !afterPaths.contains(where: { covers($0, target) }) {
                    throw ArchiveWriteError.failed(
                        "adding '\(target)' did not take effect — "
                        + "this format cannot be edited in place.")
                }
            }
        }
    }

    // MARK: - Mutation dispatch

    private func runMutation(sevenZipPath: String,
                             workDir: URL,
                             workingCopy: URL,
                             mutation: ArchiveMutation) throws {
        // Always reference the working copy by absolute path: mutations run
        // with varied working directories (e.g. the add stage root) and a
        // relative name would silently operate on a fresh empty archive.
        let archive = workingCopy.path
        switch mutation {
        case .add(let sourceURL, let targetPath):
            try runAdd(sevenZipPath: sevenZipPath,
                       workDir: workDir,
                       archive: archive,
                       sourceURL: sourceURL,
                       targetPath: targetPath)
        case .remove(let targetPath):
            try runSevenZip(sevenZipPath,
                            ["d", archive, targetPath],
                            currentDirectory: workDir,
                            action: "remove '\(targetPath)'")
        case .rename(let fromPath, let toPath):
            try runSevenZip(sevenZipPath,
                            ["rn", archive, fromPath, toPath],
                            currentDirectory: workDir,
                            action: "rename '\(fromPath)' → '\(toPath)'")
        case .createFolder(let targetPath):
            try runCreateFolder(sevenZipPath: sevenZipPath,
                                workDir: workDir,
                                archive: archive,
                                targetPath: targetPath)
        }
    }

    /// 7z stores empty directory entries, so staging an empty folder and
    /// adding it is enough to create it inside the archive.
    private func runCreateFolder(sevenZipPath: String,
                                 workDir: URL,
                                 archive: String,
                                 targetPath: String) throws {
        let fileManager = FileManager.default
        guard !targetPath.isEmpty else {
            throw ArchiveWriteError.failed("Invalid folder path.")
        }
        let stageRoot = workDir.appendingPathComponent("stage-\(UUID().uuidString)")
        try fileManager.createDirectory(at: stageRoot,
                                        withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageRoot) }
        try fileManager.createDirectory(
            at: stageRoot.appendingPathComponent(targetPath),
            withIntermediateDirectories: true)
        try runSevenZip(sevenZipPath,
                        ["a", archive, targetPath],
                        currentDirectory: stageRoot,
                        action: "create folder '\(targetPath)'")
    }

    /// 7-Zip stores added paths exactly as passed, so stage the source into
    /// a directory layout mirroring `targetPath` and add from there. This
    /// supports single files, nested targets (`docs/readme.txt`), and
    /// folders dropped in whole.
    private func runAdd(sevenZipPath: String,
                        workDir: URL,
                        archive: String,
                        sourceURL: URL,
                        targetPath: String) throws {
        let fileManager = FileManager.default
        let stageRoot = workDir.appendingPathComponent("stage-\(UUID().uuidString)")
        try fileManager.createDirectory(at: stageRoot,
                                        withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageRoot) }

        let finalName = (targetPath as NSString).lastPathComponent
        guard !finalName.isEmpty else {
            throw ArchiveWriteError.failed("Invalid target path '\(targetPath)'.")
        }
        // Mirror the target's full directory layout inside the stage so the
        // stored path comes out exactly as `targetPath`.
        let staged = stageRoot.appendingPathComponent(targetPath)
        try fileManager.createDirectory(
            at: staged.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try fileManager.copyItem(at: sourceURL, to: staged)

        try runSevenZip(sevenZipPath,
                        ["a", archive, targetPath],
                        currentDirectory: stageRoot,
                        action: "add '\(finalName)'")
    }

    private func runSevenZip(_ path: String,
                             _ arguments: [String],
                             currentDirectory: URL,
                             action: String) throws {
        let result: ProcessResult
        do {
            result = try runner.run(executable: path,
                                    arguments: arguments,
                                    currentDirectory: currentDirectory.path,
                                    timeout: .seconds(600))
        } catch {
            throw ArchiveWriteError.failed("\(action): \(error.localizedDescription)")
        }
        guard result.succeeded else {
            throw ArchiveWriteError.failed(
                "\(action): 7z failed (exit \(result.exitCode)) "
                + result.errorText.trimmedTail)
        }
    }

    // MARK: - Placement

    private func placeResult(workingCopy: URL,
                             originalURL: URL,
                             destinationURL: URL?) throws -> URL {
        let fileManager = FileManager.default

        guard let destinationURL else {
            // Replace the original, rollback-safe: rename the original out
            // of the way, move the new archive in, delete the backup on
            // success or restore on failure.
            let backup = originalURL.deletingLastPathComponent()
                .appendingPathComponent(
                    ".\(originalURL.lastPathComponent).zimzip-backup")
            try? fileManager.removeItem(at: backup)
            try fileManager.moveItem(at: originalURL, to: backup)
            do {
                try fileManager.moveItem(at: workingCopy, to: originalURL)
                try? fileManager.removeItem(at: backup)
                return originalURL
            } catch {
                // Restore the original and rethrow.
                try? fileManager.removeItem(at: originalURL)
                try? fileManager.moveItem(at: backup, to: originalURL)
                throw ArchiveWriteError.failed(
                    "Replacing the archive failed: \(error.localizedDescription)")
            }
        }

        // Save As: copy over the destination if it exists.
        let destinationDirectory = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: destinationDirectory,
                                        withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: workingCopy, to: destinationURL)
        return destinationURL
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