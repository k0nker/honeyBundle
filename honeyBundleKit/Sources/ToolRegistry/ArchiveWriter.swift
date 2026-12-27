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

/// Plan for rebuilding an existing archive: unpack it, apply mutations,
/// then re-create it with the chosen format, tool, and options. Used when
/// options or format drifted from what is on disk — in-place editing cannot
/// retroactively change settings baked into an archive.
public struct ArchiveRebuildPlan: Sendable {
    public var targetFormat: ArchiveFormat
    public var tool: ToolDescriptor
    public var options: OperationOptions

    public init(targetFormat: ArchiveFormat,
                tool: ToolDescriptor,
                options: OperationOptions) {
        self.targetFormat = targetFormat
        self.tool = tool
        self.options = options
    }
}

/// Progress of one archive-create run, parsed from the tool's output while
/// files are being added. Tools that report nothing simply never call the
/// progress handler, leaving the UI in its indeterminate style.
public struct ArchiveWriteProgress: Sendable, Equatable {
    public let filesDone: Int
    public let currentFile: String?

    public init(filesDone: Int, currentFile: String? = nil) {
        self.filesDone = filesDone
        self.currentFile = currentFile
    }
}

/// Errors from applying mutations to an archive.
public enum ArchiveWriteError: Error, LocalizedError, Equatable {
    case missingSevenZip
    case emptyMutations
    case failed(String)
    /// The caller's cancellation flag tripped mid-operation.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missingSevenZip:
            return "Saving requires 7-Zip. Please reinstall honeyBundle from: https://github.com/k0nker/honeyBundle/releases"
        case .emptyMutations:
            return "There are no changes to save."
        case .failed(let message):
            return "Could not save the archive: \(message)"
        case .cancelled:
            return "The operation was cancelled."
        }
    }
}

/// Applies add / remove / rename mutations to an archive through 7-Zip.
///
/// Default strategy: copy the original to a working file, mutate the copy
/// with `7z a` / `7z d` / `7z rn`, verify the result still lists, then
/// place it — either replacing the original (with a rollback-safe backup)
/// or at a "Save As" destination. With `apply(inPlace: true)` and no
/// destination, the mutations run directly against the original instead,
/// skipping honeyBundle's full copy of it — the win matters for large archives,
/// where the copy would double the disk writes. 7z still rewrites the file
/// internally (new inode), so the original creation date is captured
/// first and restored afterwards.
public struct ArchiveWriter: Sendable {

    /// Formats whose binaries cannot mutate an existing archive in place
    /// (no 7z/bsdtar entry-point edit): ISO, Apple Archive, WIM,
    /// SquashFS, CPIO, and AR/deb. Saves to these formats always take
    /// the rebuild path, even when the options pane is untouched.
    public static let rebuildOnlyFormats: Set<ArchiveFormat> =
        [.iso, .aar, .wim, .squashfs, .cpio, .arDeb]

    /// Mutation amplification cap: `7z rn` accepts exactly one old/new
    /// pair and every edit re-opens the whole archive, so a save with
    /// more than this many mutating entries on an archive larger than
    /// `mutationAmplificationArchiveSize` switches to the rebuild path
    /// (extract once, apply all mutations in staging, re-create once).
    public static let mutationAmplificationThreshold = 8
    public static let mutationAmplificationArchiveSize: Int64 =
        200 * 1024 * 1024

    /// True when the mutation set is big enough, on a big enough archive,
    /// that sequential 7z edits cost more than one rebuild.
    public static func exceedsAmplificationCap(_ mutations: [ArchiveMutation],
                                               archiveURL: URL) -> Bool {
        let mutating = mutations.filter { mutation in
            switch mutation {
            case .remove, .rename, .createFolder: return true
            case .add: return false
            }
        }
        guard mutating.count > mutationAmplificationThreshold else {
            return false
        }
        guard let size = try? FileManager.default
            .attributesOfItem(atPath: archiveURL.path)[.size] as? Int64,
              size > mutationAmplificationArchiveSize else {
            return false
        }
        return true
    }

    /// Whether a format/tool pair supports direct modification of the
    /// existing archive instead of extracting and rebuilding it.
    public static func canModifyInPlace(format: ArchiveFormat,
                                        toolID: String,
                                        optionsDirty: Bool,
                                        formatChanged: Bool) -> Bool {
        guard !optionsDirty, !formatChanged else { return false }
        switch (format, toolID) {
        case (.sevenZip, "7z"),
             (.zip, "7z"):
            return true
        default:
            return false
        }
    }

    private let registry: ToolRegistry
    private let runner: ProcessRunner
    private let stripMacOSFiles: Bool

    public init(registry: ToolRegistry = ToolRegistry(),
                runner: ProcessRunner = ProcessRunner(),
                stripMacOSFiles: Bool = false) {
        self.registry = registry
        self.runner = runner
        self.stripMacOSFiles = stripMacOSFiles
    }

    /// True when a file or folder name is macOS-specific metadata that
    /// honeyBundle can strip from archives it builds or saves (Settings →
    /// Behavior → "Strip macOS Files").
    static func isMacOSMetadata(name: String) -> Bool {
        switch name {
        case ".DS_Store", "__MACOSX", ".Spotlight-V100", ".Trashes",
             ".fseventsd", ".TemporaryItems", ".apdisk":
            return true
        default:
            // AppleDouble resource-fork sidecars ("._foo").
            return name.hasPrefix("._")
        }
    }

    /// 7-Zip wildcard patterns matching everything `isMacOSMetadata(name:)`
    /// matches, for `-xr!` exclusion on the create command.
    static let macOSMetadataExclusionPatterns: [String] = [
        ".DS_Store", "._*", "__MACOSX", ".Spotlight-V100", ".Trashes",
        ".fseventsd", ".TemporaryItems", ".apdisk"
    ]

    /// Recursively removes macOS metadata from a staging directory.
    ///
    /// Uses POSIX `opendir`/`readdir` rather than `FileManager`: Foundation
    /// silently hides AppleDouble `._*` sidecars from its enumeration APIs,
    /// which is exactly the junk this strip pass must find.
    private func pruneMacOSMetadata(in directory: URL) throws {
        guard stripMacOSFiles else { return }
        let fileManager = FileManager.default
        func walk(_ dir: URL) throws {
            guard let handle = opendir(dir.path) else { return }
            defer { closedir(handle) }
            while let entry = readdir(handle) {
                // d_name is a fixed-size C tuple; rebind it to a NUL-terminated
                // C string pointer.
                let name = withUnsafePointer(to: entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                        String(cString: $0)
                    }
                }
                if name == "." || name == ".." { continue }
                let child = dir.appendingPathComponent(name)
                if Self.isMacOSMetadata(name: name) {
                    try fileManager.removeItem(at: child)
                    continue
                }
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: child.path,
                                             isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                try walk(child)
            }
        }
        try walk(directory)
    }

    /// Apply `mutations` to `archiveURL`.
    ///
    /// - Parameters:
    ///   - mutations: changes to apply, in order.
    ///   - archiveURL: the archive being edited.
    ///   - destinationURL: when non-nil, the result is written there
    ///     ("Save As") and the original is untouched; when nil the original
    ///     is replaced.
    ///   - rebuildPlan: when non-nil, the save rebuilds the archive
    ///     (extract → re-create with the plan's format/tool/options)
    ///     instead of editing in place. Mutations may be empty.
    ///   - sourcePassword: the password of an already-encrypted original
    ///     archive, needed to unpack or edit it. New passwords for the
    ///     result belong in `rebuildPlan.options.password`.
    ///   - inPlace: when true and `destinationURL` is nil, mutate the
    ///     original file directly instead of copy-mutate-swap. Only
    ///     honored for formats 7z can edit in place (see
    ///     `canModifyInPlace`); a "Save As" destination or a rebuild plan
    ///     takes precedence, and tar variants throw.
    ///   - symlinkPolicies: per-symlink decisions keyed by absolute source
    ///     path (from `SymlinkScanner.scan`). When non-nil, the caller has
    ///     scanned the sources: the no-staging fast path is disabled and
    ///     staged copies honor the policies (broken links are skipped).
    ///     Links missing from the dictionary default to `.retainAsFile`.
    ///   - onProgress: called from the tool's output-reading thread as
    ///     files are added (7-Zip and Info-ZIP report per-file lines).
    ///   - onWarning: called when a tool finished with a non-fatal warning
    ///     exit (7-Zip exit 1) but the result still verified.
    /// - Returns: the URL of the saved archive.
    @discardableResult
    public func apply(mutations: [ArchiveMutation],
                      to archiveURL: URL,
                      destinationURL: URL? = nil,
                      rebuildPlan: ArchiveRebuildPlan? = nil,
                      sourcePassword: String? = nil,
                      inPlace: Bool = false,
                      symlinkPolicies: [String: SymlinkPolicy]? = nil,
                      onProgress: (@Sendable (ArchiveWriteProgress) -> Void)? = nil,
                      onWarning: (@Sendable (String) -> Void)? = nil,
                      shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        guard !mutations.isEmpty || rebuildPlan != nil else {
            throw ArchiveWriteError.emptyMutations
        }
        // Defensive: container formats without an in-place edit path must
        // arrive with a rebuild plan (ExploreModel forces one).
        if rebuildPlan == nil,
           let format = ArchiveFormat.format(forFileName: archiveURL.lastPathComponent),
           Self.rebuildOnlyFormats.contains(format) {
            throw ArchiveWriteError.failed(
                "'\(format.displayName)' archives can only be saved by "
                + "rebuilding — the in-place path is not available.")
        }
        // A rebuild plan may target a file that does not exist yet — that
        // is the New Archive flow (create from scratch). Editing an
        // existing archive in place still requires the original.
        guard FileManager.default.fileExists(atPath: archiveURL.path)
            || rebuildPlan != nil else {
            throw ArchiveWriteError.failed("The archive no longer exists.")
        }

        let fileManager = FileManager.default
        let workDir = fileManager.temporaryDirectory
            .appendingPathComponent("honeybundle-write-\(UUID().uuidString)")
        try fileManager.createDirectory(at: workDir,
                                        withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDir) }

        if let rebuildPlan {
            let rebuilt = try applyRebuild(mutations: mutations,
                                           archiveURL: archiveURL,
                                           destinationURL: destinationURL,
                                           plan: rebuildPlan,
                                           workDir: workDir,
                                           sourcePassword: sourcePassword,
                                           symlinkPolicies: symlinkPolicies,
                                           onProgress: onProgress,
                                           onWarning: onWarning,
                                           shouldCancel: shouldCancel)
            return try placeResult(workingCopy: rebuilt,
                                   originalURL: archiveURL,
                                   destinationURL: destinationURL)
        }

        // Amplification cap: many mutating entries on a large archive
        // cost more as sequential 7z edits than one extract → stage →
        // re-create, so route through the rebuild path with a default
        // 7z plan when no caller plan was supplied.
        if Self.exceedsAmplificationCap(mutations, archiveURL: archiveURL),
           let format = ArchiveFormat.format(
               forFileName: archiveURL.lastPathComponent) {
            let plan = ArchiveRebuildPlan(
                targetFormat: format, tool: ToolCatalog.sevenZip,
                options: OperationOptions(password: sourcePassword))
            let rebuilt = try applyRebuild(mutations: mutations,
                                           archiveURL: archiveURL,
                                           destinationURL: destinationURL,
                                           plan: plan,
                                           workDir: workDir,
                                           sourcePassword: sourcePassword,
                                           symlinkPolicies: symlinkPolicies,
                                           onProgress: onProgress,
                                           onWarning: onWarning,
                                           shouldCancel: shouldCancel)
            return try placeResult(workingCopy: rebuilt,
                                   originalURL: archiveURL,
                                   destinationURL: destinationURL)
        }

        // True in-place path: mutate the user's file directly, skipping
        // the working copy and the atomic swap. A "Save As" destination
        // always wins — inPlace only applies to replaces.
        if inPlace, destinationURL == nil {
            return try applyInPlace(mutations: mutations,
                                    archiveURL: archiveURL,
                                    workDir: workDir,
                                    sourcePassword: sourcePassword,
                                    symlinkPolicies: symlinkPolicies)
        }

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
                workingCopy: workingCopy,
                symlinkPolicies: symlinkPolicies)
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
            try mutateWithSevenZip(sevenZipPath: sevenZip.path,
                                   workDir: workDir,
                                   target: workingCopy,
                                   mutations: mutations,
                                   password: sourcePassword,
                                   symlinkPolicies: symlinkPolicies)
            resultArchive = workingCopy
        }

        return try placeResult(workingCopy: resultArchive,
                               originalURL: archiveURL,
                               destinationURL: destinationURL)
    }

    // MARK: - In-place editing

    /// Mutates `archiveURL` directly: no working copy, no swap. This is
    /// the cheap path for large archives — skipping honeyBundle's own copy of
    /// the original halves the total disk writes, since 7z rewrites the
    /// archive internally either way.
    ///
    /// 7z replaces the file during its internal update (new inode), which
    /// resets the creation date to "now", so the original creation date
    /// is captured up front and restored once the mutations land.
    private func applyInPlace(mutations: [ArchiveMutation],
                              archiveURL: URL,
                              workDir: URL,
                              sourcePassword: String?,
                              symlinkPolicies: [String: SymlinkPolicy]? = nil) throws -> URL {
        let format = ArchiveFormat.format(forFileName: archiveURL.lastPathComponent)
        if let format, format.isTarVariant {
            // A tar.* is one compressed stream: 7z cannot see inside it,
            // so in-place editing is not possible (the copy path rebuilds).
            throw ArchiveWriteError.failed(
                "'\(format.displayName)' archives cannot be edited in "
                + "place — 7z cannot see inside a single compressed stream.")
        }
        guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
            throw ArchiveWriteError.missingSevenZip
        }
        let originalCreation = try FileManager.default
            .attributesOfItem(atPath: archiveURL.path)[.creationDate] as? Date
        try mutateWithSevenZip(sevenZipPath: sevenZip.path,
                               workDir: workDir,
                               target: archiveURL,
                               mutations: mutations,
                               password: sourcePassword,
                               symlinkPolicies: symlinkPolicies)
        // Best effort: a failed metadata restore must not fail a save
        // whose mutations already landed.
        if let originalCreation {
            try? FileManager.default.setAttributes([.creationDate: originalCreation],
                                                   ofItemAtPath: archiveURL.path)
        }
        return archiveURL
    }

    /// The shared 7z edit pipeline: strip junk → snapshot the listing →
    /// apply each mutation → verify each landed → confirm the result
    /// still lists. `target` is either the working copy or the original
    /// file itself.
    private func mutateWithSevenZip(sevenZipPath: String,
                                    workDir: URL,
                                    target: URL,
                                    mutations: [ArchiveMutation],
                                    password: String?,
                                    symlinkPolicies: [String: SymlinkPolicy]? = nil) throws {
        if stripMacOSFiles {
            try stripJunkEntries(sevenZipPath: sevenZipPath,
                                 workDir: workDir,
                                 archive: target,
                                 password: password)
        }
        // The `before` snapshot exists only for rename verification;
        // add-only saves have nothing to verify against, so skip it.
        let before = mutations.contains { mutation in
            if case .rename = mutation { return true }
            return false
        } ? (try? ArchiveLister().list(target,
                                       password: password).entries) ?? [] : []
        var index = 0
        while index < mutations.count {
            if case .remove(let first) = mutations[index] {
                // Batch a run of consecutive removes into one `7z d`
                // invocation — 7z accepts multiple targets and missing
                // targets are tolerated, exit 0.
                var targets = [first]
                var next = index + 1
                while next < mutations.count,
                      case .remove(let target) = mutations[next] {
                    targets.append(target)
                    next += 1
                }
                try runSevenZip(sevenZipPath,
                                ["d"] + Self.sevenZipPasswordArgs(password)
                                    + [target.path] + targets,
                                currentDirectory: workDir,
                                action: "remove \(targets.count) entr"
                                    + "ies",
                                standardInput: Self.sevenZipPasswordInput(password))
                index = next
                continue
            }
            try runMutation(sevenZipPath: sevenZipPath,
                            workDir: workDir,
                            archive: target,
                            mutation: mutations[index],
                            password: password,
                            symlinkPolicies: symlinkPolicies)
            index += 1
        }
        // Some containers accept `7z a/d/rn` with exit 0 yet leave the
        // archive untouched; verify each mutation actually landed.
        let after = try verifyMutations(mutations: mutations,
                                        before: before,
                                        archive: target,
                                        password: password)
        // Reuse the verify listing as the read-back check; only list
        // again when the verify pass could not produce one.
        if after.isEmpty {
            let verify = try runner.run(executable: sevenZipPath,
                                        arguments: ["l", target.path],
                                        timeout: .seconds(120),
                                        standardInput: Self.sevenZipReadPasswordInput(password))
            guard verify.succeeded else {
                throw ArchiveWriteError.failed(
                    "The modified archive could not be read back: "
                    + verify.errorText.trimmedTail)
            }
        }
    }

    // MARK: - Rebuild (extract → re-create)

    /// Unpacks the original into staging, applies mutations there, then
    /// re-creates the archive with the plan's tool and options. The
    /// rollback-safe placement in `apply` handles putting the result in
    /// place. Returns the rebuilt archive URL (inside `workDir`).
    private func applyRebuild(mutations: [ArchiveMutation],
                              archiveURL: URL,
                              destinationURL: URL?,
                              plan: ArchiveRebuildPlan,
                              workDir: URL,
                              sourcePassword: String?,
                              symlinkPolicies: [String: SymlinkPolicy]? = nil,
                              onProgress: (@Sendable (ArchiveWriteProgress) -> Void)? = nil,
                              onWarning: (@Sendable (String) -> Void)? = nil,
                              shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        let fileManager = FileManager.default

        // D3: a format change can never replace the original file — its
        // name and extension belong to the old format.
        let originalFormat = ArchiveFormat.format(forFileName: archiveURL.lastPathComponent)
        if destinationURL == nil,
           let originalFormat, originalFormat != plan.targetFormat {
            throw ArchiveWriteError.failed(
                "Saving in a different format requires “Save As” — "
                + "the original file must keep its name and extension.")
        }

        let stagingDir = workDir.appendingPathComponent("staging")
        try fileManager.createDirectory(at: stagingDir,
                                        withIntermediateDirectories: true)

        // Extraction goes through 7z for most formats, but a tar variant
        // is ONE compressed stream wrapping a single tar file: 7zz sees
        // only the decompressed blob (e.g. `test.tar` inside
        // `test.tar.bz2`) and never the entries inside it. bsdtar sees
        // through gz/bz2/xz/zst, so tar variants unpack with `bsdtar xf`
        // into staging, exactly as `rebuildTarArchive` does. Two other
        // exceptions: ISO, where xorriso is the project's ISO manager,
        // and Apple Archive, where 7zz cannot open .aar at all and
        // Apple's own binary unpacks it. A missing original means a
        // brand-new archive: staging simply starts empty and the
        // mutations alone fill it.
        if fileManager.fileExists(atPath: archiveURL.path) {
            let extractArguments: (executable: String, args: [String],
                                   currentDirectory: String?)
            if originalFormat == .aar {
                guard let aa = registry.locate(ToolCatalog.aa) else {
                    throw ArchiveWriteError.failed(
                        "The Apple Archive tool (aa) is not installed.")
                }
                extractArguments = (aa.path,
                                    ["extract", "-i", archiveURL.path,
                                     "-d", stagingDir.path],
                                    nil)
            } else if originalFormat?.isTarVariant == true {
                guard let tar = registry.locate(ToolCatalog.tar) else {
                    throw ArchiveWriteError.failed(
                        "Editing tar archives requires the system tar tool.")
                }
                extractArguments = (tar.path,
                                    ["xf", archiveURL.path],
                                    stagingDir.path)
            } else if originalFormat == .iso,
                      let xorriso = registry.locate(ToolCatalog.xorriso) {
                extractArguments = (xorriso.path,
                                    ["-osirrox", "on", "-indev", archiveURL.path,
                                     "-extract", "/", stagingDir.path],
                                    nil)
            } else {
                guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
                    throw ArchiveWriteError.missingSevenZip
                }
                // An encrypted original needs its password here, or 7zz
                // stalls on an interactive prompt ("Break signaled").
                // No `-p` flag: any `-p` form sets a password silently,
                // so the prompt would never happen.
                extractArguments = (sevenZip.path,
                                    ["x", "-y", "-o" + stagingDir.path, archiveURL.path],
                                    nil)
            }
            do {
                let extract = try runner.run(executable: extractArguments.executable,
                                             arguments: extractArguments.args,
                                             currentDirectory: extractArguments.currentDirectory,
                                             timeout: .seconds(600),
                                             standardInput: Self.sevenZipReadPasswordInput(sourcePassword),
                                             shouldCancel: shouldCancel)
                guard extract.succeeded else {
                    throw ArchiveWriteError.failed(
                        "could not unpack '\(archiveURL.lastPathComponent)': "
                        + extract.errorText.trimmedTail)
                }
            } catch let error as ArchiveWriteError {
                throw error
            } catch {
                throw ArchiveWriteError.failed(
                    "could not unpack '\(archiveURL.lastPathComponent)': "
                    + error.localizedDescription)
            }
        }

        // Fast path: hand the original sources straight to 7-Zip instead
        // of copying them into staging first — for large selections the
        // copy doubles the disk writes for nothing. Only when every
        // condition holds; anything else falls back to staging. A scanned
        // source tree (symlinkPolicies != nil) always takes the staging
        // path: the policies may transform links, and 7-Zip would trip
        // over broken ones on its own.
        // Tar variants never take the direct-inputs path: `recreateArchive`
        // builds them with bsdtar, which would store absolute inputs by
        // their full path instead of their base name.
        let directInputs = symlinkPolicies == nil
            && !plan.targetFormat.isTarVariant
            ? Self.directAddInputs(
                mutations,
                isNewArchive: !fileManager.fileExists(atPath: archiveURL.path),
                toolID: plan.tool.id)
            : nil

        if directInputs == nil {
            for mutation in mutations {
                try applyMutationToStaging(mutation,
                                           stagingDir: stagingDir,
                                           symlinkPolicies: symlinkPolicies)
            }

            // Strip macOS metadata (Settings → Archives) — from whatever
            // the original archive carried in and whatever was just added.
            // On the fast path the same strip happens as 7-Zip exclusion
            // patterns instead (the sources are never copied).
            try pruneMacOSMetadata(in: stagingDir)
        }

        let rebuilt = try recreateArchive(plan: plan,
                                          stagingDir: stagingDir,
                                          workDir: workDir,
                                          outputName: destinationURL?.lastPathComponent
                                              ?? archiveURL.lastPathComponent,
                                          directInputs: directInputs,
                                          onProgress: onProgress,
                                          onWarning: onWarning,
                                          shouldCancel: shouldCancel)
        do {
            _ = try ArchiveLister().list(rebuilt,
                                         password: plan.options.password)
        } catch let error as ArchiveListError {
            // A freshly encrypted archive cannot be listed without a
            // password; a password-style failure means the rebuild landed
            // and encrypted, which is exactly what was asked for.
            guard case .toolFailed(_, _, let message) = error,
                  ExtractError.messageLooksPasswordRelated(message) else {
                throw ArchiveWriteError.failed(
                    "The rebuilt archive could not be read back: "
                    + error.localizedDescription)
            }
        } catch {
            throw ArchiveWriteError.failed(
                "The rebuilt archive could not be read back: "
                + error.localizedDescription)
        }
        return rebuilt
    }

    /// Source paths for the no-staging fast path, or nil when any fast-path
    /// condition fails. Eligible: a brand-new archive (nothing to extract),
    /// built only by adds that place each source at the archive's top level
    /// under its own name (7z stores absolute inputs by their base name),
    /// and with 7-Zip — the other tools' path handling of absolute inputs
    /// is not uniform enough to trust. A requested macOS-metadata strip is
    /// compatible: the strip becomes 7-Zip `-xr!` exclusion patterns on the
    /// create command instead of a staged pruning pass.
    private static func directAddInputs(_ mutations: [ArchiveMutation],
                                        isNewArchive: Bool,
                                        toolID: String) -> [String]? {
        guard isNewArchive,
              toolID == ToolCatalog.sevenZip.id else { return nil }
        guard !mutations.isEmpty else { return nil }
        var seen = Set<String>()
        var paths: [String] = []
        for mutation in mutations {
            guard case .add(let source, let target) = mutation,
                  target == (source.path as NSString).lastPathComponent,
                  seen.insert(target).inserted else { return nil }
            paths.append(source.path)
        }
        return paths
    }

    /// Creates the new archive from the staging directory using the plan's
    /// tool and options. Dedicated stream compressors (gzip, bzip2, …)
    /// only compress a single file, so they require a single-entry
    /// archive; multi-entry content is a tar.* or container format.
    private func recreateArchive(plan: ArchiveRebuildPlan,
                                 stagingDir: URL,
                                 workDir: URL,
                                 outputName: String,
                                 directInputs: [String]? = nil,
                                 onProgress: (@Sendable (ArchiveWriteProgress) -> Void)? = nil,
                                 onWarning: (@Sendable (String) -> Void)? = nil,
                                 shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> URL {
        let fileManager = FileManager.default
        // directInputs carries absolute source paths (the no-staging fast
        // path); otherwise the staged tree's top level is the input list.
        let topLevelNames: [String]
        if let directInputs {
            topLevelNames = directInputs
        } else {
            topLevelNames = try fileManager
                .contentsOfDirectory(atPath: stagingDir.path).sorted()
        }
        guard !topLevelNames.isEmpty else {
            throw ArchiveWriteError.failed(
                "The archive is empty — there is nothing to rebuild.")
        }
        let output = workDir.appendingPathComponent("rebuilt-" + outputName)

        // Resolve the single bundled tool for the format. .zip is the
        // one format with a metadata-driven tool choice: unless the
        // "Retain macOS File Features" toggle is explicitly off, ditto
        // writes AppleDouble forks; otherwise 7-Zip. Extraction detects
        // encryption first and picks the same way (Phase 4).
        let format = plan.targetFormat
        let options = plan.options
        let descriptor: ToolDescriptor
        if format == .zip, options.macMetadata != false {
            descriptor = ToolCatalog.ditto
        } else {
            guard let resolved = FormatToolSupport.tools(for: format).first else {
                throw ArchiveWriteError.failed(
                    "No bundled tool handles \(format.displayName).")
            }
            descriptor = resolved
        }
        guard let installed = registry.locate(descriptor) else {
            throw ArchiveWriteError.failed(
                "\(descriptor.displayName) is not installed.")
        }

        // Shared 7-Zip create path: exclusion switches, -bb3 progress
        // feed, password on stdin, non-fatal exit-1 warning surfacing.
        let runSevenZip: () throws -> Void = {
            var extraSwitches: [String] = []
            // The macOS-metadata strip rides along as 7-Zip exclusion
            // patterns — required on the no-staging fast path (the sources
            // are never copied, so there is nothing to prune) and equally
            // valid on the staged path.
            if stripMacOSFiles {
                extraSwitches.append(contentsOf:
                    Self.macOSMetadataExclusionPatterns.map { "-xr!" + $0 })
            }
            for pattern in options.excludedPaths where !pattern.isEmpty {
                extraSwitches.append("-xr!" + pattern)
            }
            if onProgress != nil {
                // -bb3 makes 7-Zip print one "+ <path>" line per stored
                // file — the feed for create progress.
                extraSwitches.append("-bb3")
            }
            guard let arguments = ArchiveOptionCommand.sevenZipArguments(
                    format: format,
                    output: output.path,
                    inputs: topLevelNames,
                    options: options,
                    extraSwitches: extraSwitches) else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            let parser = onProgress.map { CreateOutputParser(report: $0) }
            let result = try runTool(
                path: installed.path, arguments: arguments,
                currentDirectory: stagingDir,
                action: "re-create '\(outputName)'",
                toleratedExitCodes: Self.sevenZipToleratedExits,
                onTextLine: parser == nil
                    ? nil
                    : { line in parser?.consume(line) },
                standardInput: Self.sevenZipPasswordInput(options.password),
                shouldCancel: shouldCancel)
            if result.exitCode != 0 {
                // 7-Zip exited with a non-fatal warning (exit 1), e.g. an
                // entry it could not read. The read-back verification in
                // applyRebuild is the real gate; surface the text instead.
                let detail = result.errorText.trimmedTail
                onWarning?("7-Zip reported warnings while re-creating "
                    + "'\(outputName)'"
                    + (detail.isEmpty ? "." : ": " + detail))
            }
        }

        switch format {
        case .sevenZip, .wim:
            try runSevenZip()
        case .zip:
            if descriptor.id == ToolCatalog.ditto.id {
                // macOS 27 ditto accepts only a single source for `-c`
                // ("Can't archive multiple sources"). A single entry
                // goes straight to ditto, as before. Multi-entry staged
                // builds archive the staging directory itself — ditto
                // stores a directory's contents at the archive's top
                // level, recursing real directories and preserving
                // top-level symlinks. Multi-entry direct-input builds
                // stage a parent of symlinks, with real copies for
                // directories (a symlink to a directory would be stored
                // as a symlink entry instead of recursed).
                var dittoInputs = topLevelNames
                var stagedParent: URL?
                if topLevelNames.count > 1, directInputs == nil {
                    dittoInputs = ["."]
                } else if topLevelNames.count > 1 {
                    let parent = stagingDir.appendingPathComponent(
                        "__honeyBundleZipRoot__")
                    do {
                        try fileManager.createDirectory(
                            at: parent,
                            withIntermediateDirectories: true)
                        for name in topLevelNames {
                            let source = URL(fileURLWithPath: name)
                            var isDirectory: ObjCBool = false
                            let isSymlink = (try? fileManager
                                .destinationOfSymbolicLink(atPath: name)) != nil
                            fileManager.fileExists(
                                atPath: name, isDirectory: &isDirectory)
                            if !isSymlink, isDirectory.boolValue {
                                try fileManager.copyItem(
                                    at: source,
                                    to: parent.appendingPathComponent(name))
                            } else {
                                try fileManager.createSymbolicLink(
                                    at: parent.appendingPathComponent(name),
                                    withDestinationURL: source)
                            }
                        }
                    } catch {
                        throw ArchiveWriteError.failed(
                            "could not stage a single parent for ditto: "
                            + error.localizedDescription)
                    }
                    stagedParent = parent
                    dittoInputs = [parent.path]
                }
                // Remove the staging parent after the run; a `defer`
                // inside the `if` would fire at the block's end, before
                // ditto ran.
                defer {
                    if let stagedParent {
                        try? fileManager.removeItem(at: stagedParent)
                    }
                }
                guard let arguments = ArchiveOptionCommand.dittoZipArguments(
                        output: output.path,
                        inputs: dittoInputs,
                        options: options,
                        parentStaged: topLevelNames.count > 1) else {
                    throw ArchiveWriteError.failed(
                        "\(descriptor.displayName) cannot create "
                        + format.displayName + " archives.")
                }
                try runTool(path: installed.path, arguments: arguments,
                            currentDirectory: stagingDir,
                            action: "re-create '\(outputName)'",
                            shouldCancel: shouldCancel)
            } else {
                try runSevenZip()
            }
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            guard let arguments = ArchiveOptionCommand.tarArguments(
                    format: format,
                    output: output.path,
                    inputs: topLevelNames,
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: installed.path, arguments: arguments,
                        currentDirectory: stagingDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .iso:
            guard let arguments = ArchiveOptionCommand.xorrisoArguments(
                    format: format,
                    output: output.path,
                    inputs: topLevelNames,
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: installed.path, arguments: arguments,
                        currentDirectory: stagingDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .cpio:
            // bsdcpio does not recurse into directory arguments; bsdtar
            // writes cpio dialects recursively (see cpioArguments).
            guard let tar = registry.locate(ToolCatalog.tar),
                  let arguments = ArchiveOptionCommand.cpioArguments(
                    format: format,
                    output: output.path,
                    inputs: topLevelNames,
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: tar.path, arguments: arguments,
                        currentDirectory: stagingDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .arDeb:
            // A valid .deb is an ar archive with exactly three members,
            // in order: debian-binary ("2.0"), control.tar.gz, and
            // data.tar.gz. The tar members are built with bsdtar
            // (ustar, --no-mac-metadata, root ownership) so dpkg on
            // Linux unpacks clean files owned by root, then `ar -rcS`
            // assembles them (no symbol table).
            guard let tar = registry.locate(ToolCatalog.tar),
                  let ar = registry.locate(ToolCatalog.ar) else {
                throw ArchiveWriteError.failed(
                    "\(ToolCatalog.tar.displayName) and "
                    + "\(ToolCatalog.ar.displayName) are required to "
                    + "create \(format.displayName) archives.")
            }
            let buildDir = workDir.appendingPathComponent("deb-build")
            try fileManager.createDirectory(at: buildDir,
                                            withIntermediateDirectories: true)
            let packageName = (outputName as NSString)
                .deletingPathExtension
            try Data("2.0\n".utf8).write(
                to: buildDir.appendingPathComponent("debian-binary"))
            let control = """
            Package: \(packageName)
            Version: 1.0
            Architecture: all
            Maintainer: honeyBundle
            Description: honeyBundle-generated package.
            """
            try Data((control + "\n").utf8).write(
                to: buildDir.appendingPathComponent("control"))
            _ = try runTool(
                path: tar.path,
                arguments: ArchiveOptionCommand.debMemberArguments(
                    output: buildDir.appendingPathComponent(
                        "control.tar.gz").path) + ["control"],
                currentDirectory: buildDir,
                action: "build control.tar.gz for '\(outputName)'",
                shouldCancel: shouldCancel)
            _ = try runTool(
                path: tar.path,
                arguments: ArchiveOptionCommand.debMemberArguments(
                    output: buildDir.appendingPathComponent(
                        "data.tar.gz").path) + topLevelNames,
                currentDirectory: stagingDir,
                action: "build data.tar.gz for '\(outputName)'",
                shouldCancel: shouldCancel)
            guard let arguments = ArchiveOptionCommand.arArguments(
                    output: output.path,
                    inputs: ["debian-binary", "control.tar.gz",
                             "data.tar.gz"],
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(ToolCatalog.ar.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: ar.path, arguments: arguments,
                        currentDirectory: buildDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .aar:
            guard let aa = registry.locate(ToolCatalog.aa),
                  let arguments = ArchiveOptionCommand.aaArguments(
                    format: format,
                    output: output.path,
                    inputs: topLevelNames,
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(ToolCatalog.aa.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: aa.path, arguments: arguments,
                        currentDirectory: stagingDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .squashfs:
            guard let arguments = ArchiveOptionCommand.squashfsArguments(
                    format: format,
                    output: output.path,
                    source: stagingDir.path,
                    options: options) else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) cannot create "
                    + format.displayName + " archives.")
            }
            try runTool(path: installed.path, arguments: arguments,
                        currentDirectory: workDir,
                        action: "re-create '\(outputName)'",
                        shouldCancel: shouldCancel)
        case .gzip, .bzip2, .xz, .zstd, .brotli, .lzma:
            // Stream formats compress a single entry. 7-Zip writes the
            // archive directly to the output path; the dedicated
            // compressors stream to stdout and the caller captures it.
            guard topLevelNames.count == 1 else {
                throw ArchiveWriteError.failed(
                    "\(descriptor.displayName) compresses a single file — a "
                    + "multi-entry archive needs a tar.* or container "
                    + "format. Pick one of those instead.")
            }
            let input = directInputs?.first
                ?? stagingDir.appendingPathComponent(topLevelNames[0]).path
            if descriptor.id == ToolCatalog.sevenZip.id {
                guard let arguments = ArchiveOptionCommand.sevenZipStreamArguments(
                        format: format,
                        output: output.path,
                        input: input,
                        options: options) else {
                    throw ArchiveWriteError.failed(
                        "\(descriptor.displayName) cannot create "
                        + format.displayName + " archives.")
                }
                try runTool(path: installed.path, arguments: arguments,
                            currentDirectory: stagingDir,
                            action: "re-create '\(outputName)'",
                            standardInput: Self.sevenZipPasswordInput(options.password),
                            shouldCancel: shouldCancel)
            } else {
                guard let arguments = ArchiveOptionCommand.streamArguments(
                        format: format,
                        toolID: descriptor.id,
                        input: input,
                        options: options) else {
                    throw ArchiveWriteError.failed(
                        "\(descriptor.displayName) cannot create "
                        + format.displayName + " archives.")
                }
                do {
                    let result = try runner.run(executable: installed.path,
                                                arguments: arguments,
                                                currentDirectory: stagingDir.path,
                                                timeout: nil,
                                                shouldCancel: shouldCancel)
                    guard result.succeeded else {
                        throw ArchiveWriteError.failed(
                            "re-create '\(outputName)': "
                            + result.errorText.trimmedTail)
                    }
                    try result.standardOutput.write(to: output)
                } catch let error as ArchiveWriteError {
                    throw error
                } catch let error as ProcessRunnerError {
                    if case .cancelled = error { throw ArchiveWriteError.cancelled }
                    throw ArchiveWriteError.failed(
                        "re-create '\(outputName)': \(error.localizedDescription)")
                } catch {
                    throw ArchiveWriteError.failed(
                        "re-create '\(outputName)': \(error.localizedDescription)")
                }
            }
        default:
            throw ArchiveWriteError.failed(
                "\(descriptor.displayName) cannot create "
                + format.displayName + " archives.")
        }
        return output
    }

    @discardableResult
    private func runTool(path: String,
                         arguments: [String],
                         currentDirectory: URL,
                         action: String,
                         toleratedExitCodes: Set<Int> = [],
                         onTextLine: ((String) -> Void)? = nil,
                         standardInput: Data? = nil,
                         shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> ProcessResult {
        let result: ProcessResult
        do {
            // Archive creation has no sensible time ceiling — a large tree
            // can legitimately run for many minutes. Cancellation is the
            // user's job (the progress UI's Cancel button).
            if let onTextLine {
                // Streaming feed (create progress parsing). A non-zero
                // exit is not an error here either — inspect the result.
                let streaming = try runner.runStreaming(
                    executable: path,
                    arguments: arguments,
                    currentDirectory: currentDirectory.path,
                    timeout: nil,
                    streamStderr: true,
                    onText: onTextLine,
                    standardInput: standardInput,
                    shouldCancel: shouldCancel)
                if streaming.cancelledByCaller {
                    throw ArchiveWriteError.cancelled
                }
                result = streaming.result
            } else {
                result = try runner.run(executable: path,
                                        arguments: arguments,
                                        currentDirectory: currentDirectory.path,
                                        timeout: nil,
                                        standardInput: standardInput,
                                        shouldCancel: shouldCancel)
            }
        } catch let error as ProcessRunnerError {
            if case .cancelled = error { throw ArchiveWriteError.cancelled }
            throw ArchiveWriteError.failed("\(action): \(error.localizedDescription)")
        } catch let error as ArchiveWriteError {
            throw error
        } catch {
            throw ArchiveWriteError.failed("\(action): \(error.localizedDescription)")
        }
        if result.exitCode != 0,
           toleratedExitCodes.contains(Int(result.exitCode)) {
            return result
        }
        guard result.succeeded else {
            throw ArchiveWriteError.failed(
                "\(action): the tool failed (exit \(result.exitCode)) "
                + result.errorText.trimmedTail)
        }
        return result
    }

    // MARK: - Create output parsing

    /// Parses create-command output lines, feeding per-file progress to
    /// `report`. 7-Zip (with `-bb3`) prints one `+ <path>` line per stored
    /// file; Info-ZIP's zip prints `  adding: <path> (deflated N%)`.
    /// Instances are only touched from the process runner's single
    /// output-reading thread, hence the unchecked Sendable conformance.
    fileprivate final class CreateOutputParser: @unchecked Sendable {
        private let report: @Sendable (ArchiveWriteProgress) -> Void
        private var filesDone = 0

        init(report: @escaping @Sendable (ArchiveWriteProgress) -> Void) {
            self.report = report
        }

        func consume(_ rawLine: String) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("+ ") {
                reportFile(String(line.dropFirst(2)))
                return
            }
            if line.hasPrefix("adding: ") {
                var name = String(line.dropFirst("adding: ".count))
                // Strip the trailing " (deflated 62%)"-style status.
                for status in [" (deflated", " (stored", " (unchanged"] {
                    if let range = name.range(of: status) {
                        name = String(name[..<range.lowerBound])
                    }
                }
                if !name.isEmpty, !name.hasSuffix("/") {
                    reportFile(name)
                }
            }
        }

        private func reportFile(_ name: String) {
            filesDone += 1
            report(ArchiveWriteProgress(filesDone: filesDone, currentFile: name))
        }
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
                                   workingCopy: URL,
                                   symlinkPolicies: [String: SymlinkPolicy]? = nil) throws -> URL {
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
            try applyMutationToStaging(mutation,
                                       stagingDir: stagingDir,
                                       symlinkPolicies: symlinkPolicies)
        }

        try pruneMacOSMetadata(in: stagingDir)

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
                                        stagingDir: URL,
                                        symlinkPolicies: [String: SymlinkPolicy]? = nil) throws {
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
            if let symlinkPolicies {
                // Scanned sources: honor the per-link decisions while
                // copying (broken links are skipped by the copy itself).
                var visited = Set<String>()
                try StagingCopy.copy(source: sourceURL,
                                     destination: destination,
                                     policies: symlinkPolicies,
                                     visited: &visited)
            } else {
                try fileManager.copyItem(at: sourceURL, to: destination)
            }
        case .createFolder(let targetPath):
            try fileManager.createDirectory(
                at: stagingDir.appendingPathComponent(targetPath),
                withIntermediateDirectories: true)
        }
    }

    // MARK: - Effect verification

    /// Confirms each mutation actually changed the listing. Guards against
    /// containers where 7z exits 0 but leaves the archive untouched.
    /// Returns the post-mutation listing so the caller can reuse it as
    /// the read-back check instead of spawning another `7z l`; empty
    /// when the listing could not be produced.
    private func verifyMutations(mutations: [ArchiveMutation],
                                 before: [ArchiveEntry],
                                 archive: URL,
                                 password: String?) throws -> [ArchiveEntry] {
        guard let after = try? ArchiveLister().list(archive,
                                                    password: password).entries else {
            return []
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
                // Junk intentionally skipped by the macOS-metadata strip
                // never lands in the archive — that is not a failure.
                if stripMacOSFiles,
                   Self.isMacOSMetadata(name: (target as NSString).lastPathComponent) {
                    continue
                }
                if !afterPaths.contains(where: { covers($0, target) }) {
                    throw ArchiveWriteError.failed(
                        "adding '\(target)' did not take effect — "
                        + "this format cannot be edited in place.")
                }
            }
        }
        return after
    }

    /// Removes pre-existing macOS metadata entries from the archive
    /// (Settings → Archives → "Strip macOS Files"). Paths holding
    /// 7z wildcard characters are left alone — `7z d` would treat them as
    /// patterns and could delete unrelated entries.
    private func stripJunkEntries(sevenZipPath: String,
                                  workDir: URL,
                                  archive: URL,
                                  password: String?) throws {
        // `7z d` tolerates missing targets (exit 0, "Everything is
        // Ok") — a metadata pattern matching nothing can't fail, so
        // junk names can be passed verbatim without a pre-check.
        let entries = (try? ArchiveLister().list(archive,
                                                 password: password).entries) ?? []
        let junk = entries.map(\.path).filter { path in
            guard Self.isMacOSMetadata(name: (path as NSString).lastPathComponent)
            else { return false }
            return !path.contains(where: { "*?[".contains($0) })
        }
        guard !junk.isEmpty else { return }
        try runSevenZip(sevenZipPath,
                        ["d"] + Self.sevenZipPasswordArgs(password)
                            + [archive.path] + junk,
                        currentDirectory: workDir,
                        action: "strip macOS metadata",
                        standardInput: Self.sevenZipPasswordInput(password))
    }

    // MARK: - Mutation dispatch

    private func runMutation(sevenZipPath: String,
                             workDir: URL,
                             archive: URL,
                             mutation: ArchiveMutation,
                             password: String?,
                             symlinkPolicies: [String: SymlinkPolicy]? = nil) throws {
        // Always reference the archive by absolute path: mutations run
        // with varied working directories (e.g. the add stage root) and a
        // relative name would silently operate on a fresh empty archive.
        let archivePath = archive.path
        let pwd = Self.sevenZipPasswordArgs(password)
        switch mutation {
        case .add(let sourceURL, let targetPath):
            try runAdd(sevenZipPath: sevenZipPath,
                       workDir: workDir,
                       archive: archivePath,
                       sourceURL: sourceURL,
                       targetPath: targetPath,
                       password: password,
                       symlinkPolicies: symlinkPolicies)
        case .remove(let targetPath):
            try runSevenZip(sevenZipPath,
                            ["d"] + pwd + [archivePath, targetPath],
                            currentDirectory: workDir,
                            action: "remove '\(targetPath)'",
                            standardInput: Self.sevenZipPasswordInput(password))
        case .rename(let fromPath, let toPath):
            try runSevenZip(sevenZipPath,
                            ["rn"] + pwd + [archivePath, fromPath, toPath],
                            currentDirectory: workDir,
                            action: "rename '\(fromPath)' → '\(toPath)'",
                            standardInput: Self.sevenZipPasswordInput(password))
        case .createFolder(let targetPath):
            try runCreateFolder(sevenZipPath: sevenZipPath,
                                workDir: workDir,
                                archive: archivePath,
                                targetPath: targetPath,
                                password: password)
        }
    }

    /// 7z stores empty directory entries, so staging an empty folder and
    /// adding it is enough to create it inside the archive.
    private func runCreateFolder(sevenZipPath: String,
                                 workDir: URL,
                                 archive: String,
                                 targetPath: String,
                                 password: String?) throws {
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
                        ["a"] + Self.sevenZipPasswordArgs(password)
                            + [archive, targetPath],
                        currentDirectory: stageRoot,
                        action: "create folder '\(targetPath)'",
                        standardInput: Self.sevenZipPasswordInput(password))
    }

    /// 7-Zip stores added paths exactly as passed, so stage the source into
    /// a directory layout mirroring `targetPath` and add from there. This
    /// supports single files, nested targets (`docs/readme.txt`), and
    /// folders dropped in whole.
    private func runAdd(sevenZipPath: String,
                        workDir: URL,
                        archive: String,
                        sourceURL: URL,
                        targetPath: String,
                        password: String?,
                        symlinkPolicies: [String: SymlinkPolicy]? = nil) throws {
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
        // Strip macOS metadata from what is being added: a junk-named file
        // is skipped entirely; junk inside an added tree is pruned.
        if stripMacOSFiles {
            guard !Self.isMacOSMetadata(name: finalName) else { return }
        }
        let staged = stageRoot.appendingPathComponent(targetPath)
        try fileManager.createDirectory(
            at: staged.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        if let policies = symlinkPolicies {
            // Route through the policy-aware copy so per-link decisions
            // apply on this path too, and looped links terminate instead
            // of being dereferenced by 7-Zip during the add.
            var visited = Set<String>()
            try StagingCopy.copy(source: sourceURL,
                                 destination: staged,
                                 policies: policies,
                                 visited: &visited)
        } else {
            try fileManager.copyItem(at: sourceURL, to: staged)
        }
        try pruneMacOSMetadata(in: staged)

        try runSevenZip(sevenZipPath,
                        ["a"] + Self.sevenZipPasswordArgs(password)
                            + [archive, targetPath],
                        currentDirectory: stageRoot,
                        action: "add '\(finalName)'",
                        standardInput: Self.sevenZipPasswordInput(password))
    }

    /// Bare `-p` for write commands (`a`/`u`/`d`/`rn`) against an
    /// encrypted archive: 7-Zip 26.06 takes the rest of the argument
    /// as a literal password, so `-pi` would mean the password `"i"`.
    /// A bare `-p` prompts on stdin instead — twice for write
    /// commands (open, then update) — and the password itself
    /// travels via `sevenZipPasswordInput`, never in the arguments.
    /// Read commands (`x`/`l`/`t`) prompt only when no `-p` flag is
    /// present at all; see `sevenZipReadPasswordInput`.
    static func sevenZipPasswordArgs(_ password: String?) -> [String] {
        if let password, !password.isEmpty {
            return ["-p"]
        }
        return []
    }

    /// Password bytes for stdin delivery alongside bare `-p` on write
    /// commands: the password written twice, newline-terminated, so
    /// both prompts are answered. `nil` when no password is set.
    public static func sevenZipPasswordInput(_ password: String?) -> Data? {
        guard let password, !password.isEmpty else { return nil }
        return Data((password + "\n" + password + "\n").utf8)
    }

    /// Password bytes for stdin delivery on read commands (`x`/`l`/
    /// `t`): a single newline-terminated write, with no `-p` flag —
    /// any `-p` flag, even bare, sets an empty password silently and
    /// the prompt never happens. `nil` when no password is set.
    public static func sevenZipReadPasswordInput(_ password: String?) -> Data? {
        guard let password, !password.isEmpty else { return nil }
        return Data((password + "\n").utf8)
    }

    /// One 7-Zip exit-code convention for every call site: 0 is success,
    /// 1 is a warning (the archive was still written) — the same rule
    /// `recreateArchive` applies to creates, so in-place edits and
    /// rebuilds never disagree about what "succeeded" means.
    static let sevenZipToleratedExits: Set<Int> = [1]

    private func runSevenZip(_ path: String,
                             _ arguments: [String],
                             currentDirectory: URL,
                             action: String,
                             standardInput: Data? = nil) throws {
        _ = try runTool(path: path,
                        arguments: arguments,
                        currentDirectory: currentDirectory,
                        action: action,
                        toleratedExitCodes: Self.sevenZipToleratedExits,
                        standardInput: standardInput)
    }

    // MARK: - Placement

    private func placeResult(workingCopy: URL,
                             originalURL: URL,
                             destinationURL: URL?) throws -> URL {
        let fileManager = FileManager.default

        guard let destinationURL else {
            // New-archive creation: there is no original to replace, so
            // just move the rebuilt archive into place.
            guard fileManager.fileExists(atPath: originalURL.path) else {
                try fileManager.createDirectory(
                    at: originalURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                do {
                    try moveWorkingCopyAndParts(from: workingCopy,
                                                 to: originalURL)
                    return originalURL
                } catch {
                    throw ArchiveWriteError.failed(
                        "Creating the archive failed: \(error.localizedDescription)")
                }
            }
            // Replace the original, rollback-safe: rename the original out
            // of the way, move the new archive in, delete the backup on
            // success or restore on failure. Split parts of the original
            // (.001, .002, …) ride the same backup.
            let backup = originalURL.deletingLastPathComponent()
                .appendingPathComponent(
                    ".\(originalURL.lastPathComponent).honeybundle-backup")
            var partBackups: [(URL, URL)] = []
            for part in ArchiveVolume.splitParts(of: originalURL) {
                let partBackup = originalURL.deletingLastPathComponent()
                    .appendingPathComponent(
                        ".\(part.lastPathComponent).honeybundle-backup")
                try? fileManager.removeItem(at: partBackup)
                try fileManager.moveItem(at: part, to: partBackup)
                partBackups.append((part, partBackup))
            }
            try? fileManager.removeItem(at: backup)
            try fileManager.moveItem(at: originalURL, to: backup)
            do {
                try moveWorkingCopyAndParts(from: workingCopy,
                                             to: originalURL)
                try? fileManager.removeItem(at: backup)
                for (_, partBackup) in partBackups {
                    try? fileManager.removeItem(at: partBackup)
                }
                return originalURL
            } catch {
                // Restore the original and rethrow.
                try? fileManager.removeItem(at: originalURL)
                try? fileManager.moveItem(at: backup, to: originalURL)
                for (part, partBackup) in partBackups {
                    try? fileManager.moveItem(at: partBackup, to: part)
                }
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
        for part in ArchiveVolume.splitParts(of: destinationURL) {
            try? fileManager.removeItem(at: part)
        }
        try copyWorkingCopyAndParts(from: workingCopy, to: destinationURL)
        return destinationURL
    }

    /// Moves the working copy — and any `.NNN` split parts beside it —
    /// to `destination`, preserving each part's numeric suffix. A split
    /// create leaves only `.001` parts beside the base name, so the base
    /// moves only when it exists.
    private func moveWorkingCopyAndParts(from workingCopy: URL,
                                         to destination: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: workingCopy.path) {
            try fileManager.moveItem(at: workingCopy, to: destination)
        }
        for part in ArchiveVolume.splitParts(of: workingCopy) {
            let suffix = String(part.lastPathComponent.dropFirst(
                workingCopy.lastPathComponent.count + 1))
            let target = destination.deletingLastPathComponent()
                .appendingPathComponent(
                    destination.lastPathComponent + "." + suffix)
            try fileManager.moveItem(at: part, to: target)
        }
    }

    /// Copies the working copy — and any `.NNN` split parts beside it —
    /// to `destination`, preserving each part's numeric suffix.
    private func copyWorkingCopyAndParts(from workingCopy: URL,
                                         to destination: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: workingCopy.path) {
            try fileManager.copyItem(at: workingCopy, to: destination)
        }
        for part in ArchiveVolume.splitParts(of: workingCopy) {
            let suffix = String(part.lastPathComponent.dropFirst(
                workingCopy.lastPathComponent.count + 1))
            let target = destination.deletingLastPathComponent()
                .appendingPathComponent(
                    destination.lastPathComponent + "." + suffix)
            try fileManager.copyItem(at: part, to: target)
        }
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