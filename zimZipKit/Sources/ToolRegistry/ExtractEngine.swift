import Foundation

/// Runs extractions through detected system binaries, streaming progress
/// and honoring cancellation.
///
/// Tool preference: 7-Zip whenever installed (uniform flags across formats,
/// password support), with `unzip`/`tar` fallbacks and per-format
/// decompressors for standalone streams. Command construction is pure and
/// unit-testable; execution goes through `ProcessRunner`.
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
                        shouldCancel: @escaping () -> Bool = { false }) throws -> ExtractReport {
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

        // Standalone compression stream without 7z: decompress to a file.
        if !format.isContainer,
           installed[ToolCatalog.sevenZip] == nil {
            return try extractStandalone(
                request: request, format: format,
                installed: installed,
                progress: progress, shouldCancel: shouldCancel)
        }

        // Tar variants go to bsdtar FIRST: it sees through the compression
        // layer (gz/bz2/xz/zst) to the tar inside, while `7z x` on e.g.
        // `x.tar.xz` only strips the outer layer and leaves a `.tar` file
        // behind instead of the tar's contents. (The lister makes the same
        // choice for the same reason.)
        if format.isTarVariant, let tar = installed[ToolCatalog.tar] {
            return try runExtract(
                toolPath: tar.path,
                arguments: Self.tarArgs(
                    archive: request.archiveURL.path,
                    destination: request.destinationURL.path,
                    mode: request.existingFileMode),
                request: request, family: .tar,
                progress: progress, shouldCancel: shouldCancel)
        }

        guard let sevenZip = installed[ToolCatalog.sevenZip] else {
            if format == .zip, let unzip = installed[ToolCatalog.unzip] {
                return try runExtract(
                    toolPath: unzip.path,
                    arguments: Self.unzipArgs(
                        archive: request.archiveURL.path,
                        destination: request.destinationURL.path,
                        mode: request.existingFileMode,
                        password: request.password),
                    request: request, family: .unzip,
                    progress: progress, shouldCancel: shouldCancel)
            }
            throw ExtractError.missingTool(
                format.displayName)
        }

        return try runExtract(
            toolPath: sevenZip.path,
            arguments: Self.sevenZipArgs(
                archive: request.archiveURL.path,
                destination: request.destinationURL.path,
                mode: request.existingFileMode,
                password: request.password),
            request: request, family: .sevenZip,
            progress: progress, shouldCancel: shouldCancel)
    }

    // MARK: - Command construction (pure)

    enum ToolFamily { case sevenZip, unzip, tar, unar }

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
                        mode: FileExistsMode) -> [String] {
        var args: [String] = []
        if mode == .skip {
            args.append("--keep-old-files")
        }
        // -v prints one line per extracted entry (bsdtar is otherwise
        // silent), which feeds the progress counter.
        args.append(contentsOf: ["-x", "-v", "-f", archive, "-C", destination])
        return args
    }

    /// Decompressor arguments for standalone streams (stdout carries the
    /// decompressed bytes); nil for container formats.
    static func decompressArgs(format: ArchiveFormat, archive: String) -> [String]? {
        switch format {
        case .gzip: return ["-d", "-c", archive]
        case .bzip2: return ["-d", "-c", archive]
        case .xz: return ["-d", "-c", archive]
        case .zstd: return ["-d", "-c", archive]
        default: return nil
        }
    }

    // MARK: - Execution

    private func runExtract(toolPath: String,
                            arguments: [String],
                            request: ExtractRequest,
                            family: ToolFamily,
                            progress: ((ExtractProgress) -> Void)?,
                            shouldCancel: @escaping () -> Bool) throws -> ExtractReport {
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
                                   installed: [ToolDescriptor: InstalledTool],
                                   progress: ((ExtractProgress) -> Void)?,
                                   shouldCancel: @escaping () -> Bool) throws -> ExtractReport {
        let descriptor: ToolDescriptor
        switch format {
        case .gzip: descriptor = ToolCatalog.gzip
        case .bzip2: descriptor = ToolCatalog.bzip2
        case .xz: descriptor = ToolCatalog.xz
        case .zstd: descriptor = ToolCatalog.zstd
        default: throw ExtractError.unsupportedFormat(request.archiveURL.lastPathComponent)
        }
        guard let tool = installed[descriptor],
              let args = Self.decompressArgs(format: format,
                                             archive: request.archiveURL.path) else {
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