import Foundation

/// Runs extractions through detected system binaries, streaming progress
/// and honoring cancellation.
///
/// Tool choice per format comes from `FormatToolSupport` (bsdtar for tar
/// variants, 7-Zip otherwise, dedicated decompressors for standalone
/// streams), overridden by the user's per-format preference
/// (`ToolPreferences`). RAR is always The Unarchiver. Command construction
/// is pure and unit-testable; execution goes through `ProcessRunner`.
public struct ExtractEngine: Sendable {

    private let registry: ToolRegistry
    private let runner: ProcessRunner
    private let preferences: ToolPreferences

    public init(registry: ToolRegistry = ToolRegistry(),
                runner: ProcessRunner = ProcessRunner(),
                preferences: ToolPreferences = .stored) {
        self.registry = registry
        self.runner = runner
        self.preferences = preferences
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

        // RAR is The Unarchiver's domain — never routed through 7-Zip.
        if format == .rar {
            guard let unarTool = installed[ToolCatalog.unar],
                  let unarPath = Self.unarBinary(fromPath: unarTool.path) else {
                throw ExtractError.missingTool("RAR")
            }
            return try runExtract(
                toolPath: unarPath,
                arguments: Self.unarArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode,
                    password: request.password),
                request: request, family: .unar,
                progress: progress, shouldCancel: shouldCancel)
        }

        // Standalone compression stream: the resolved tool (7-Zip by
        // default) either decompresses through the generic container path
        // below or runs as a dedicated decompressor writing to a file.
        if !format.isContainer {
            guard let chosen = FormatToolSupport.resolve(
                    for: format, installed: installed,
                    preferences: preferences) else {
                throw ExtractError.missingTool(format.displayName)
            }
            if chosen.descriptor.id != ToolCatalog.sevenZip.id {
                return try extractStandalone(
                    request: request, format: format, tool: chosen,
                    progress: progress, shouldCancel: shouldCancel)
            }
            // Chosen tool is 7-Zip: fall through to the generic path.
        }

        // Tar variants go to bsdtar by default: it sees through the
        // compression layer (gz/bz2/xz/zst) to the tar inside, while
        // `7z x` on e.g. `x.tar.xz` only strips the outer layer and leaves
        // a `.tar` file behind instead of the tar's contents. (The lister
        // makes the same choice for the same reason.) A 7-Zip selection —
        // default or user preference — falls through to the generic path.
        if format.isTarVariant,
           let tar = FormatToolSupport.resolve(
               for: format, installed: installed,
               preferences: preferences),
           tar.descriptor.id == ToolCatalog.tar.id {
            return try runExtract(
                toolPath: tar.path,
                arguments: Self.tarArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode,
                    keepOldFiles: request.keepOldFiles,
                    keepNewerFiles: request.keepNewerFiles,
                    safeWrites: request.safeWrites),
                request: request, family: .tar,
                progress: progress, shouldCancel: shouldCancel)
        }

        // ISO: xorriso is the project's ISO manager — extraction never
        // routes through 7-Zip while xorriso is installed.
        if format == .iso,
           let iso = FormatToolSupport.resolve(
               for: .iso, installed: installed,
               preferences: preferences),
           iso.descriptor.id == ToolCatalog.xorriso.id {
            return try runExtract(
                toolPath: iso.path,
                arguments: Self.xorrisoArgs(archive: request.archiveURL.path,
                                            destination: request.destinationURL.path),
                request: request, family: .iso,
                progress: progress, shouldCancel: shouldCancel)
        }

        // Apple Archive: 7zz cannot open .aar at all, so Apple's own
        // binary extracts it.
        if format == .aar,
           let aa = FormatToolSupport.resolve(
               for: .aar, installed: installed,
               preferences: preferences),
           aa.descriptor.id == ToolCatalog.aa.id {
            return try runExtract(
                toolPath: aa.path,
                arguments: ["extract", "-i", request.archiveURL.path,
                            "-d", request.destinationURL.path],
                request: request, family: .aa,
                progress: progress, shouldCancel: shouldCancel)
        }

        // libarchive/bsdtar can extract nearly every container family
        // supported by the libarchive build.  Use the native tar frontend
        // for list/extract while respecting the user's tool preference.
        if let chosen = FormatToolSupport.resolve(
                for: format, installed: installed,
                preferences: preferences),
           format != .iso,
           chosen.descriptor.id == ToolCatalog.libarchive.id {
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
        }

        // Everything else (7z, zip, cab, plus ISO when xorriso is absent):
        // the resolved tool runs it.
        // Dedicated write tools do not imply dedicated read parsers.
        // Keep read/extract routing on 7-Zip for these container families
        // until their native read adapters are independently implemented.
        let useSevenZipFallback: Bool = {
            switch format {
            case .iso, .diskImage, .pkg, .aar, .wim, .squashfs,
                 .cpio, .rpm, .arDeb, .stuffIt, .vhd, .vhdx, .qcow,
                 .qcow2, .vmdk, .vdi, .msi, .msp, .nsis:
                return true
            default:
                return false
            }
        }()
        let resolutionFormat = useSevenZipFallback ? ArchiveFormat.sevenZip : format
        guard let chosen = FormatToolSupport.resolve(
                for: resolutionFormat, installed: installed,
                preferences: preferences) else {
            throw ExtractError.missingTool(format.displayName)
        }

        switch chosen.descriptor.id {
        case ToolCatalog.unzip.id:
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.unzipArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode,
                    password: request.password),
                request: request, family: .unzip,
                progress: progress, shouldCancel: shouldCancel)
        case ToolCatalog.cabextract.id:
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.cabextractArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path),
                request: request, family: .cabextract,
                progress: progress, shouldCancel: shouldCancel)
        default:
            return try runExtract(
                toolPath: chosen.path,
                arguments: Self.sevenZipArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode,
                    password: request.password),
                request: request, family: .sevenZip,
                progress: progress, shouldCancel: shouldCancel)
        }
    }

    // MARK: - Command construction (pure)

    enum ToolFamily { case sevenZip, unzip, tar, unar, cabextract, aa, iso }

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
        if let password, !password.isEmpty {
            args.append("-p" + password)
        }
        return args
    }

    static func unzipArgs(archive: String, destination: String,
                          mode: FileExistsMode,
                          password: String?) -> [String] {
        var args = [archive, "-d", destination]
        switch mode {
        case .ask, .rename: break // Prompted interactively; no CLI rename.
        case .overwrite: args.append("-o")
        case .skip: args.append("-n")
        }
        if let password, !password.isEmpty {
            args.append("-P" + password)
        }
        return args
    }

    /// `unar` arguments (The Unarchiver). `-D` extracts directly into the
    /// destination instead of wrapping contents in a containing directory
    /// (the caller already resolved the layout). unar supports rename on
    /// collision (`-r`), which unzip cannot.
    static func unarArgs(archive: String, destination: String,
                         mode: FileExistsMode,
                         password: String?) -> [String] {
        var args = ["-o", destination, "-D"]
        switch mode {
        case .ask: break          // unar prompts when possible, else skips.
        case .overwrite: args.append("-f")
        case .skip: args.append("-s")
        case .rename: args.append("-r")
        }
        if let password, !password.isEmpty {
            args.append(contentsOf: ["-p", password])
        }
        args.append(archive)
        return args
    }

    /// The `unar` binary that lives beside a located tool path (the
    /// unar descriptor resolves to `lsar` first; both ship together).
    static func unarBinary(fromPath: String) -> String? {
        ArchiveLister.siblingBinary(named: "unar", fromPath: fromPath)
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
        // bsdtar drops xattrs without it (G12).
        args.append(contentsOf: ["-x", "-p", "-v", "-f", archive, "-C", destination])
        return args
    }

    /// xorriso extraction: `-osirrox on` enables image-to-disk copies and
    /// `-extract /` walks the whole ISO tree into the destination. The
    /// app stages extractions, so collision modes are applied at the move
    /// step, not here.
    static func xorrisoArgs(archive: String, destination: String) -> [String] {
        ["-osirrox", "on", "-indev", archive, "-extract", "/", destination]
    }

    /// `cabextract` arguments. No password support (cab files are
    /// effectively unencrypted); collision handling is left to the tool's
    /// defaults.
    static func cabextractArgs(archive: String, destination: String) -> [String] {
        ["-d", destination, archive]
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
                            progress: ((ExtractProgress) -> Void)?,
                            shouldCancel: @escaping @Sendable () -> Bool) throws -> ExtractReport {
        var filesDone = 0
        var currentFile: String?
        var percent: Double?

        let stream = try runner.runStreaming(
            executable: toolPath,
            arguments: arguments,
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
                                          logLine: line))
            },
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

        progress?(ExtractProgress(currentFile: outName, logLine: "Decompressing \(outName)"))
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
                                  filesDone: 1, logLine: "Wrote \(outURL.path)"))
        return ExtractReport(filesExtracted: 1,
                             destinationURL: request.destinationURL,
                             toolPath: tool.path)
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
            // `tar -x -v` prints one line per extracted entry.
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                currentFile = line.trimmingCharacters(in: .whitespaces)
                filesDone += 1
            }
        case .aa:
            // `aa extract` prints one line per top-level entry.
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                currentFile = line.trimmingCharacters(in: .whitespaces)
                filesDone += 1
            }
        case .iso:
            // xorriso's log chatter is not per-entry; nothing to count.
            break
        case .cabextract:
            // cabextract prints one " extracting <file>" line per entry.
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("extracting ") {
                currentFile = String(trimmed.dropFirst("extracting ".count))
                filesDone += 1
            }
        case .unar:
            // Per-entry lines look like:
            //   `  ./a.txt  (6 B)... OK.`   or   `  ./dir/  (dir)... OK.`
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("... OK.") {
                var path = trimmed
                for marker in ["  (", " (", "  ...", " ..."]
                where path.contains(marker) {
                    if let cut = path.range(of: marker) {
                        path = String(path[..<cut.lowerBound])
                    }
                    break
                }
                currentFile = path.trimmingCharacters(in: .whitespaces)
                filesDone += 1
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