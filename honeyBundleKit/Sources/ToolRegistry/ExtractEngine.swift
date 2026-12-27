import Foundation

/// Runs extractions through detected system binaries, streaming progress
/// and honoring cancellation.
///
/// Tool choice per format comes from `FormatToolSupport` — one bundled
/// tool per format: bsdtar for tar variants, ditto for unencrypted
/// `.zip`, unsquashfs for `.squashfs`, bsdcpio for `.cpio`, xorriso
/// for ISO, `aa` for `.aar`, dedicated decompressors for standalone
/// streams, and 7zz for everything else. Command construction is pure
/// and unit-testable; execution goes through `ProcessRunner`.
public struct ExtractEngine: Sendable {

    private let registry: ToolRegistry
    private let runner: ProcessRunner

    public init(registry: ToolRegistry = ToolRegistry(),
                runner: ProcessRunner = ProcessRunner()) {
        self.registry = registry
        self.runner = runner
    }

    // MARK: - Public API

    /// Extract `request.archiveURL` into `request.destinationURL`.
    ///
    /// The destination is created if missing. `progress` is invoked on the
    /// calling thread as output lines arrive; when `shouldCancel` returns
    /// true the child is terminated and `.cancelled` is thrown (after the
    /// stream has drained).
    public func extract(_ request: ExtractRequest,
                        progress: ((ExtractProgress) -> Void)? = nil,
                        shouldCancel: @escaping @Sendable () -> Bool = { false }) throws -> ExtractReport {
        let fm = FileManager.default

        // Multi-volume sets: operate on the first volume (tools find the
        // rest as siblings) and refuse early when the set is incomplete.
        var request = request
        let volumeSet = ArchiveVolume.detect(url: request.archiveURL)
        if let volumeSet, !volumeSet.missingVolumes.isEmpty {
            throw ExtractError.incompleteVolumeSet(
                archive: volumeSet.firstVolumeURL.lastPathComponent,
                missing: volumeSet.missingVolumes)
        }
        if let volumeSet {
            request.archiveURL = volumeSet.firstVolumeURL
        }
        guard let format = volumeSet?.format
                ?? ArchiveProbe.detect(url: request.archiveURL) else {
            throw ExtractError.unsupportedFormat(request.archiveURL.lastPathComponent)
        }
        do {
            try fm.createDirectory(at: request.destinationURL,
                                   withIntermediateDirectories: true)
        } catch {
            throw ExtractError.writeFailed(request.destinationURL.path)
        }

        let installed = registry.locateAll()
        guard let chosen = FormatToolSupport.resolve(
                for: format, installed: installed) else {
            throw ExtractError.missingTool(format.displayName)
        }

        // Standalone compression stream: a dedicated decompressor writes
        // to a file; 7-Zip (the resolved tool for a few stream formats)
        // falls through to the generic container path below.
        if !format.isContainer,
           chosen.descriptor.id != ToolCatalog.sevenZip.id {
            return try extractStandalone(
                request: request, format: format, tool: chosen,
                progress: progress, shouldCancel: shouldCancel)
        }

        // One tool per format (Phase 2 single-tool mapping). Dispatch
        // on the format: bsdtar sees through the compression layer of
        // tar variants (7zz only strips the outer layer, leaving a
        // `.tar` behind), ISO is xorriso-only, `.aar` only opens in
        // Apple's `aa`, `.squashfs` in `unsquashfs`, `.cpio` in
        // `bsdcpio`, unencrypted `.zip` in `ditto` for macOS metadata,
        // and everything else in 7zz.
        switch format {
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.tarArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode,
                    keepOldFiles: request.keepOldFiles,
                    keepNewerFiles: request.keepNewerFiles,
                    safeWrites: request.safeWrites),
                request: request, family: .tar,
                progress: progress, shouldCancel: shouldCancel)
        case .iso:
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.xorrisoArgs(archive: request.archiveURL.path,
                                            destination: request.destinationURL.path),
                request: request, family: .iso,
                progress: progress, shouldCancel: shouldCancel)
        case .aar:
            return try runExtract(
                toolPath: chosen.path,
                arguments: ["extract", "-i", request.archiveURL.path,
                            "-d", request.destinationURL.path],
                request: request, family: .aa,
                progress: progress, shouldCancel: shouldCancel)
        case .zip:
            // ditto overwrites silently and has no prompt/skip/rename
            // mode, so only plain overwrites go through it.
            if request.existingFileMode == .overwrite,
               request.preferMacMetadata,
               let ditto = registry.locate(ToolCatalog.ditto),
               // A pre-flight listing already answers the encryption
               // question; only probe when the caller did not list.
               request.knownEncrypted.map({ !$0 })
                   ?? !zipHasEncryption(archive: request.archiveURL.path) {
                return try runExtract(
                    toolPath: ditto.path,
                    arguments: Self.dittoArgs(archive: request.archiveURL.path,
                                              destination: request.destinationURL.path),
                    request: request, family: .ditto,
                    progress: progress, shouldCancel: shouldCancel)
            }
            return try runSevenZip(request: request, chosen: chosen,
                                   progress: progress, shouldCancel: shouldCancel)
        case .squashfs:
            guard let unsquashfs = registry.locate(ToolCatalog.unsquashfs) else {
                throw ExtractError.missingTool(format.displayName)
            }
            return try runExtract(
                toolPath: unsquashfs.path,
                arguments: Self.unsquashfsArgs(archive: request.archiveURL.path,
                                               destination: request.destinationURL.path),
                request: request, family: .squashfs,
                progress: progress, shouldCancel: shouldCancel)
        case .cpio:
            guard let archiveData = try? Data(contentsOf: request.archiveURL) else {
                throw ExtractError.writeFailed(request.archiveURL.path)
            }
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.cpioExtractArgs(),
                request: request, family: .cpio,
                standardInput: archiveData,
                currentDirectory: request.destinationURL.path,
                progress: progress, shouldCancel: shouldCancel)
        default:
            return try runSevenZip(request: request, chosen: chosen,
                                   progress: progress, shouldCancel: shouldCancel)
        }
    }

    /// The generic 7zz path: `x` with the mode switches and the
    /// password on stdin (never `-p`, which would set it silently).
    private func runSevenZip(request: ExtractRequest, chosen: InstalledTool,
                             progress: ((ExtractProgress) -> Void)?,
                             shouldCancel: @escaping @Sendable () -> Bool) throws -> ExtractReport {
        try runExtract(
            toolPath: chosen.path,
            arguments: Self.sevenZipArgs(
                archive: request.archiveURL.path,
                destination: request.destinationURL.path,
                mode: request.existingFileMode,
                password: request.password),
            request: request, family: .sevenZip,
            standardInput: ArchiveWriter.sevenZipReadPasswordInput(request.password),
            progress: progress, shouldCancel: shouldCancel)
    }

    /// Whether any entry of `archive` is encrypted, per `7zz l -slt`
    /// (`Encrypted = +` per entry). ditto has no headless password
    /// prompt, so encrypted zips go to 7zz. Any probe failure also
    /// routes to 7zz.
    private func zipHasEncryption(archive: String) -> Bool {
        guard let sevenZip = registry.locate(ToolCatalog.sevenZip) else {
            return true
        }
        guard let result = try? runner.run(executable: sevenZip.path,
                                           arguments: ["l", "-slt", archive]),
              result.exitCode == 0 else {
            return true
        }
        return result.outputText
            .components(separatedBy: .newlines)
            .contains { $0.trimmingCharacters(in: .whitespaces) == "Encrypted = +" }
    }

    // MARK: - Command construction (pure)

    enum ToolFamily { case sevenZip, unzip, tar, aa, iso, ditto, squashfs, cpio }

    static func sevenZipArgs(archive: String, destination: String,
                             mode: FileExistsMode,
                             password: String?) -> [String] {
        var args = ["x", archive, "-o" + destination]
        switch mode {
        case .ask: break          // 7z default; prompts on a tty.
        case .overwrite: args.append("-aoa")
        case .skip: args.append("-aos")
        case .rename: args.append("-aot")
        }
        // No `-p` flag: any `-p` form sets a password silently, so
        // the prompt never happens. The password travels on stdin
        // (single-written) via `ArchiveWriter.sevenZipReadPasswordInput`.
        return args
    }

    static func tarArgs(archive: String, destination: String,
                        mode: FileExistsMode,
                        keepOldFiles: Bool = false,
                        keepNewerFiles: Bool = false,
                        safeWrites: Bool = false) -> [String] {
        var args: [String] = []
        if mode == .skip || keepOldFiles {
            args.append("--keep-old-files")
        }
        if keepNewerFiles {
            args.append("--keep-newer-files")
        }
        if safeWrites {
            args.append("--safe-writes")
        }
        // -v prints one line per extracted entry (bsdtar is otherwise
        // silent), which feeds the progress counter. -p restores
        // permissions, ACLs, owner, file flags and xattrs — Homebrew's
        // bsdtar drops xattrs without it (G12). --mac-metadata always
        // preserves AppleDouble files, FinderInfo and xattrs on
        // extraction: the user never sees extraction flags. --xattrs
        // restores extended attributes explicitly.
        args.append(contentsOf: ["-x", "-p", "--mac-metadata", "--xattrs", "-v", "-f", archive, "-C", destination])
        return args
    }

    /// ditto extraction for unencrypted `.zip`: `-x` extracts, `-k`
    /// keeps resource forks / xattrs (the macOS-native metadata path
    /// 7zz cannot synthesize).
    static func dittoArgs(archive: String, destination: String) -> [String] {
        ["-x", "-k", archive, destination]
    }

    /// `unsquashfs -d <dest> <archive>` — extraction only; creation
    /// stays with `mksquashfs`.
    static func unsquashfsArgs(archive: String, destination: String) -> [String] {
        ["-d", destination, archive]
    }

    /// `bsdcpio` reads the archive from stdin and extracts into the
    /// process's working directory (the destination, set by the
    /// caller). `-i` input mode, `-d` creates leading directories,
    /// `-v` prints one line per extracted file for progress.
    static func cpioExtractArgs() -> [String] {
        ["-i", "-d", "-v"]
    }

    /// xorriso extraction: `-osirrox on` enables image-to-disk copies and
    /// `-extract /` walks the whole ISO tree into the destination. The
    /// app stages extractions, so collision modes are applied at the move
    /// step, not here.
    static func xorrisoArgs(archive: String, destination: String) -> [String] {
        ["-osirrox", "on", "-indev", archive, "-extract", "/", destination]
    }

    /// Decompressor arguments for standalone streams (stdout carries the
    /// decompressed bytes); nil for container formats.
    static func decompressArgs(format: ArchiveFormat, archive: String) -> [String]? {
        switch format {
        case .gzip: return ["-d", "-c", archive]
        case .bzip2: return ["-d", "-c", archive]
        case .xz: return ["-d", "-c", archive]
        case .zstd: return ["-d", "-c", archive]
        // xz decodes legacy .lzma streams natively; brotli uses the same
        // decompress-to-stdout shape as the others.
        case .lzma: return ["-d", "-c", archive]
        case .brotli: return ["-d", "-c", archive]
        default: return nil
        }
    }

    // MARK: - Execution

    private func runExtract(toolPath: String,
                            arguments: [String],
                            request: ExtractRequest,
                            family: ToolFamily,
                            standardInput: Data? = nil,
                            currentDirectory: String? = nil,
                            progress: ((ExtractProgress) -> Void)?,
                            shouldCancel: @escaping @Sendable () -> Bool) throws -> ExtractReport {
        var filesDone = 0
        var currentFile: String?
        var percent: Double?

        let stream = try runner.runStreaming(
            executable: toolPath,
            arguments: arguments,
            currentDirectory: currentDirectory,
            // `tar -v` reports entries on stderr; stdout stays empty.
            streamStderr: family == .tar,
            onText: { line in
                Self.observe(line: line, family: family,
                             filesDone: &filesDone,
                             currentFile: &currentFile,
                             percent: &percent)
                progress?(ExtractProgress(percent: percent,
                                          currentFile: currentFile,
                                          filesDone: filesDone,
                                          filesTotal: request.filesTotal,
                                          logLine: line))
            },
            standardInput: standardInput,
            shouldCancel: shouldCancel)

        if stream.cancelledByCaller {
            throw ExtractError.cancelled
        }

        let exit = stream.result.exitCode
        // 7z uses exit 1 for non-fatal warnings; accept 0 and 1.
        let ok = family == .sevenZip ? exit <= 1 : exit == 0
        guard ok else {
            let tail = stream.result.outputText
                .components(separatedBy: "\n")
                .suffix(5).joined(separator: "\n")
            throw ExtractError.toolFailed(tool: (toolPath as NSString).lastPathComponent,
                                          exitCode: exit, message: tail)
        }

        return ExtractReport(filesExtracted: filesDone,
                             destinationURL: request.destinationURL,
                             toolPath: toolPath)
    }

    private func extractStandalone(request: ExtractRequest,
                                   format: ArchiveFormat,
                                   tool: InstalledTool,
                                   progress: ((ExtractProgress) -> Void)?,
                                   shouldCancel: @escaping @Sendable () -> Bool) throws -> ExtractReport {
        let descriptor = tool.descriptor
        let args: [String]?
        if descriptor.id == ToolCatalog.bsdcat.id {
            args = [request.archiveURL.path]
        } else {
            args = Self.decompressArgs(format: format,
                                      archive: request.archiveURL.path)
        }
        guard let args else {
            throw ExtractError.missingTool(format.displayName)
        }

        let outName = ArchiveFormat.standaloneOutputName(
            forPath: request.archiveURL.lastPathComponent)
        let outURL = request.destinationURL.appendingPathComponent(outName)

        progress?(ExtractProgress(currentFile: outName, filesTotal: 1,
                                  logLine: "Decompressing \(outName)"))
        let result = try runner.runStreaming(
            executable: tool.path,
            arguments: args,
            onText: { _ in },
            shouldCancel: shouldCancel)
        if result.cancelledByCaller { throw ExtractError.cancelled }
        guard result.result.succeeded else {
            throw ExtractError.toolFailed(
                tool: descriptor.displayName,
                exitCode: result.result.exitCode,
                message: result.result.errorText.trimmedTail)
        }
        do {
            try result.result.standardOutput.write(to: outURL)
        } catch {
            throw ExtractError.writeFailed(outURL.path)
        }
        progress?(ExtractProgress(percent: 100, currentFile: outName,
                                  filesDone: 1, filesTotal: 1,
                                  logLine: "Wrote \(outURL.path)"))
        let writtenBytes = (try? outURL.resourceValues(
            forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return ExtractReport(filesExtracted: 1,
                             destinationURL: request.destinationURL,
                             toolPath: tool.path,
                             bytesExtracted: writtenBytes)
    }

    // MARK: - Progress parsing (pure)

    /// Fold one output line into the running progress state.
    static func observe(line: String, family: ToolFamily,
                        filesDone: inout Int,
                        currentFile: inout String?,
                        percent: inout Double?) {
        if let p = Self.parsePercent(line) { percent = p }

        switch family {
        case .sevenZip:
            if line.hasPrefix("Extracting ") {
                currentFile = String(line.dropFirst("Extracting ".count))
                filesDone += 1
            } else if line.hasPrefix("ERROR") || line.hasPrefix("WARNING") {
                currentFile = line
            }
        case .unzip:
            for verb in ["inflating: ", "creating: ", "extracting: ", "warning: "] {
                if line.hasPrefix(verb) {
                    currentFile = String(line.dropFirst(verb.count))
                    filesDone += 1
                    break
                }
            }
        case .tar:
            // `tar -x -v` prints one line per extracted entry. Directory
            // markers (trailing `/`) are shown as the current item but
            // do not advance the file counter, so it never exceeds the
            // non-directory total.
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                currentFile = line.trimmingCharacters(in: .whitespaces)
                if !currentFile!.hasSuffix("/") { filesDone += 1 }
            }
        case .aa:
            // `aa extract` prints one line per top-level entry.
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                currentFile = line.trimmingCharacters(in: .whitespaces)
                if !currentFile!.hasSuffix("/") { filesDone += 1 }
            }
        case .iso, .ditto, .squashfs:
            // xorriso, ditto and unsquashfs log chatter is not
            // per-entry; nothing to count.
            break
        case .cpio:
            // `bsdcpio -v` prints one line per extracted file.
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                currentFile = line.trimmingCharacters(in: .whitespaces)
                if !currentFile!.hasSuffix("/") { filesDone += 1 }
            }
        }
    }

    /// A standalone `NN%` token (7-Zip redraws progress with `\r`), or nil.
    static func parsePercent(_ line: String) -> Double? {
        for token in line.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            guard token.hasSuffix("%"), token.count > 1 else { continue }
            let number = token.dropLast()
            if let value = Double(number), (0...100).contains(value) {
                return value
            }
        }
        return nil
    }
}

private extension String {
    /// Last few non-empty lines of text, trimmed — for error messages.
    var trimmedTail: String {
        components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .suffix(3)
            .joined(separator: "\n")
    }
}