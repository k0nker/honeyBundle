import Foundation

/// Lists archive contents by driving detected command-line tools.
///
/// Tool choice per format follows `FormatToolSupport` (bsdtar for tar
/// variants, 7-Zip (`7z l -slt`) otherwise). Standalone compression
/// streams (gz/bz2/xz/zstd/lzma/brotli) produce a single synthetic entry
/// naming the decompressed output file — no tool needed.
public struct ArchiveLister: Sendable {

    private let registry: ToolRegistry
    private let runner: ProcessRunner

    public init(registry: ToolRegistry = ToolRegistry(),
                runner: ProcessRunner = ProcessRunner()) {
        self.registry = registry
        self.runner = runner
    }

    // MARK: - Public API

    /// List the contents of `archiveURL`.
    ///
    /// `password` is forwarded to tools that support it (7-Zip's `l`
    /// command); it is required for header-encrypted 7z archives, whose
    /// file list cannot be read without it.
    public func list(_ archiveURL: URL, password: String? = nil) throws -> ArchiveListing {
        let fm = FileManager.default
        // A split create (`-v`) leaves only `<name>.001` parts beside the
        // base name — the base itself never exists. Detect the set from
        // the first part in that case.
        let firstPartURL = URL(fileURLWithPath: archiveURL.path + ".001")
        if !fm.fileExists(atPath: archiveURL.path),
           !fm.fileExists(atPath: firstPartURL.path) {
            throw ArchiveListError.unreadable(archiveURL.path)
        }
        // Multi-volume sets: list from the first volume. Continuation
        // volumes (.001, .zNN, .partNN) have no magic or type of their own
        // to sniff, so the detected set format wins.
        var targetURL = archiveURL
        var format: ArchiveFormat?
        let volumeSet = ArchiveVolume.detect(url: archiveURL)
            ?? (fm.fileExists(atPath: firstPartURL.path)
                ? ArchiveVolume.detect(url: firstPartURL) : nil)
        if let volumeSet {
            guard volumeSet.missingVolumes.isEmpty else {
                throw ArchiveListError.incompleteVolumeSet(
                    archive: archiveURL.lastPathComponent,
                    missing: volumeSet.missingVolumes)
            }
            targetURL = volumeSet.firstVolumeURL
            format = volumeSet.format
        }
        if format == nil {
            format = ArchiveProbe.detect(url: targetURL)
        }
        guard let format else {
            throw ArchiveListError.unsupportedFormat(archiveURL.lastPathComponent)
        }
        guard format.isContainer else {
            // Standalone stream: one synthetic entry for the output file.
            let outName = ArchiveFormat.standaloneOutputName(
                forPath: archiveURL.lastPathComponent)
            let entry = ArchiveEntry(path: outName)
            return ArchiveListing(format: format, entries: [entry],
                                  toolPath: "",
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }

        let path = targetURL.path
        let installed = registry.locateAll()
        guard let chosen = FormatToolSupport.resolve(
                for: format, installed: installed) else {
            throw ArchiveListError.missingTool(format.displayName)
        }

        // One tool per format (Phase 2 single-tool mapping). Tar
        // variants go to bsdtar: it sees through the compression layer
        // (gz/bz2/xz/zst) to the tar inside, while `7z l` on e.g.
        // `x.tar.xz` only reports the single xz stream as one entry —
        // which used to surface as an "empty" archive.
        if format.isTarVariant {
            let output = try run(chosen.path, ["tvf", path], tool: "tar")
            return ArchiveListing(format: format,
                                  entries: Self.parseTarList(output),
                                  toolPath: chosen.path,
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }
        // ISO: xorriso is the project's ISO manager — listing goes
        // through it. One `-find` pass per type; sizes stay unknown
        // (-1), which the entry tree does not need.
        if format == .iso {
            let dirs = try run(chosen.path, ["-indev", path, "-find", "/", "-type", "d"],
                               tool: "xorriso")
            let files = try run(chosen.path, ["-indev", path, "-find", "/", "-type", "f"],
                                tool: "xorriso")
            return ArchiveListing(format: format,
                                  entries: Self.parseXorrisoFind(dirs: dirs, files: files),
                                  toolPath: chosen.path,
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }
        // Apple Archive: 7zz cannot open .aar at all, so `aa list`
        // does the work. Sizes stay unknown (-1) — aa reports none.
        if format == .aar {
            let output = try run(chosen.path, ["list", "-i", path], tool: "aa")
            return ArchiveListing(format: format,
                                  entries: Self.parseAAList(output),
                                  toolPath: chosen.path,
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }
        // SquashFS lists through unsquashfs (`-l` prints one path per
        // line under the `squashfs-root` prefix).
        if format == .squashfs,
           let unsquashfs = registry.locate(ToolCatalog.unsquashfs) {
            let output = try run(unsquashfs.path, ["-l", path], tool: "unsquashfs")
            return ArchiveListing(format: format,
                                  entries: Self.parseUnsquashfsList(output),
                                  toolPath: unsquashfs.path,
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }
        // CPIO lists through bsdcpio `-it` (one file per line, read
        // from stdin).
        if format == .cpio,
           let archiveData = try? Data(contentsOf: targetURL) {
            let output = try run(chosen.path, ["-it"], tool: "bsdcpio",
                                 standardInput: archiveData)
            return ArchiveListing(format: format,
                                  entries: Self.parseCpioList(output),
                                  toolPath: chosen.path,
                                  archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
        }
        // 7zz handles everything else — uniform output across formats.
        return try listWithSevenZip(chosen.path, archive: path, format: format,
                                    password: password,
                                    archiveSizeOnDisk: Self.onDiskSize(of: targetURL))
    }

    // MARK: - Tool dispatch

    private func listWithSevenZip(_ toolPath: String,
                                  archive: String,
                                  format: ArchiveFormat,
                                  password: String?,
                                  archiveSizeOnDisk: Int64) throws -> ArchiveListing {
        // -slt = technical (machine-readable) listing format.
        var arguments = ["l", "-slt"]
        // No `-p` flag at all: any `-p` form sets a password silently
        // (the suffix becomes the literal password), so the prompt
        // never happens. The password travels on stdin, single-written,
        // via `sevenZipReadPasswordInput`; empty means none.
        arguments.append(archive)
        let output = try run(toolPath, arguments, tool: "7z",
                             standardInput: ArchiveWriter.sevenZipReadPasswordInput(password))
        let parsed = Self.parseSevenZipList(output)
        return ArchiveListing(format: format,
                              entries: parsed.entries,
                              hasEncryptedContent: parsed.encryptedHeader,
                              toolPath: toolPath,
                              archiveSizeOnDisk: archiveSizeOnDisk,
                              sevenZipListOutput: output)
    }

    /// Size of a file on disk in bytes; -1 when it cannot be determined.
    static func onDiskSize(of url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return -1 }
        return Int64(size)
    }

    private func run(_ toolPath: String,
                     _ arguments: [String],
                     tool: String,
                     standardInput: Data? = nil) throws -> String {
        let result: ProcessResult
        do {
            result = try runner.run(executable: toolPath,
                                    arguments: arguments,
                                    timeout: .seconds(60),
                                    standardInput: standardInput)
        } catch {
            throw ArchiveListError.toolFailed(tool: tool, exitCode: -1,
                                              message: error.localizedDescription)
        }
        guard result.succeeded else {
            // Include stdout as well: 7z writes its "Enter password:"
            // prompt to stdout and the failure signal ("Break signaled")
            // to stderr — callers detect encrypted archives by looking
            // for the prompt in the message.
            var message = result.errorText.trimmedTail
            let out = result.outputText.trimmedTail
            if !out.isEmpty {
                message = message.isEmpty ? out : message + "\n" + out
            }
            throw ArchiveListError.toolFailed(tool: tool,
                                              exitCode: result.exitCode,
                                              message: message)
        }
        return result.outputText
    }

    // MARK: - Parsers (pure functions of tool output; unit-testable)

    /// Parse `7z l -slt` technical output into entries.
    ///
    /// Blocks are separated by blank lines; each entry block contains
    /// `Key = Value` lines (Path, Size, Packed Size, Modified, Attributes,
    /// Encrypted).
    public static func parseSevenZipList(_ output: String)
        -> (entries: [ArchiveEntry], encryptedHeader: Bool) {
        var entries: [ArchiveEntry] = []
        var encryptedHeader = false

        for block in output.components(separatedBy: "\n\n") {
            var fields: [String: String] = [:]
            for line in block.components(separatedBy: "\n") {
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = line[line.startIndex..<eq]
                    .trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: eq)...]
                    .trimmingCharacters(in: .whitespaces)
                fields[key] = value
            }
            guard let path = fields["Path"], !path.isEmpty else { continue }
            // The archive-header block carries Path (the archive name) and
            // Properties but no per-entry Size; skip it.
            guard fields["Size"] != nil else { continue }
            let attributes = fields["Attributes"] ?? ""
            // 7z flags directories three ways depending on the underlying
            // container: `Folder = +` (tar), a trailing `/` in Path, or a
            // `D` in the Attributes/Mode string.
            let isDir = fields["Folder"] == "+" || path.hasSuffix("/")
                || attributes.first == "D"
            let modified = Self.parseSevenZipDate(fields["Modified"])
            let encrypted = fields["Encrypted"] == "+"
            if encrypted { encryptedHeader = true }
            entries.append(ArchiveEntry(
                path: path,
                uncompressedSize: Int64(fields["Size"] ?? "") ?? -1,
                compressedSize: Int64(fields["Packed Size"] ?? "") ?? -1,
                modified: modified,
                isDirectory: isDir,
                isEncrypted: encrypted))
        }
        return (entries, encryptedHeader)
    }

    /// 7z reports `Modified = 2026-12-19 04:28:20.6335220` in UTC; the
    /// fractional-seconds part (and any trailing token) is ignored.
    static func parseSevenZipDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let parts = value.components(separatedBy: " ")
        guard parts.count >= 2 else { return nil }
        var time = parts[1]
        if let dot = time.firstIndex(of: ".") {
            time = String(time[..<dot])
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: parts[0] + " " + time)
    }

    ///
    /// Entry lines look like:
    /// `     1234  2026-12-19 04:00   dir/file.txt`
    /// (Length, Date, Time, Name). Sizes are uncompressed only; the
    /// archive header/footer, `Length` header line, and summary are skipped
    /// (they never match the entry pattern).
    public static func parseUnzipList(_ output: String) -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        let entryPattern = /^(\d+)\s+(\d{4}-\d{2}-\d{2})\s+(\d{2}:\d{2})\s+(\S.*?)\s*$/
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.drop(while: { $0 == " " })
            guard !line.isEmpty,
                  !line.hasPrefix("-"),
                  !line.hasPrefix("Archive:"),
                  !line.hasPrefix("Length") else { continue }
            guard let match = line.firstMatch(of: entryPattern) else { continue }
            // Note: for bare regex literals, output index 0 is the whole
            // match; capture groups start at index 1.
            var name = String(match.output.4)
            let isDir = name.hasSuffix("/")
            if isDir { name = String(name.dropLast()) }
            guard !name.isEmpty else { continue }
            let modified = formatter.date(
                from: "\(match.output.2) \(match.output.3)")
            entries.append(ArchiveEntry(
                path: name,
                uncompressedSize: Int64(match.output.1) ?? -1,
                compressedSize: -1,
                modified: modified,
                isDirectory: isDir))
        }
        return entries
    }

    /// Parse `tar tvf` (bsdtar/libarchive) output.
    ///
    /// Line layout: `perms links user group size month day <time|year> name`
    /// where the 8th field is time (`HH:MM`) for recent files or a year
    /// (`YYYY`) for older ones, and the name may contain spaces (it is
    /// everything after the 8th field).
    public static func parseTarList(_ output: String) -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        let calendar = Calendar(identifier: .gregorian)
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let currentYear = calendar.component(.year, from: Date())

        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // Need at least: perms links user group size month day <time|year> name
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
                .map(String.init)
            guard fields.count >= 9 else { continue }
            let perms = fields[0]
            guard let month = months.firstIndex(of: fields[5]),
                  let day = Int(fields[6]) else { continue }
            let size = Int64(fields[4].filter(\.isNumber)) ?? -1

            // Field 7: time (recent files) or year (older files).
            var year = currentYear
            var hour = 0
            var minute = 0
            let timeField = fields[7]
            let timeParts = timeField.split(separator: ":")
            if timeParts.count == 2,
               let h = Int(timeParts[0]), let m = Int(timeParts[1]) {
                hour = h
                minute = m
            } else if let y = Int(timeField), (1970...9999).contains(y) {
                year = y
            }

            // bsdtar omits the year for recent files; if that assumption
            // lands the date in the future, the file is from last year.
            func makeDate(year: Int) -> Date? {
                calendar.date(from: DateComponents(year: year, month: month + 1,
                                                   day: day, hour: hour,
                                                   minute: minute))
            }
            var modified = makeDate(year: year)
            if let current = modified, current > Date().addingTimeInterval(86_400) {
                modified = makeDate(year: year - 1) ?? modified
            }

            var name = fields[8...].joined(separator: " ")
            let isDir = perms.first == "d" || name.hasSuffix("/")
            if name.hasSuffix("/") { name = String(name.dropLast()) }
            guard !name.isEmpty else { continue }
            entries.append(ArchiveEntry(path: name,
                                        uncompressedSize: size,
                                        compressedSize: -1,
                                        modified: modified,
                                        isDirectory: isDir))
        }
        return entries
    }

    /// Parses `aa list` output: one entry path per line. Directories are
    /// not marked by aa — any path that is the parent of another listed
    /// path is a directory. Sizes stay unknown (-1); aa reports none.
    public static func parseAAList(_ output: String) -> [ArchiveEntry] {
        var paths: [String] = []
        var seen = Set<String>()
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !seen.contains(line) else { continue }
            seen.insert(line)
            paths.append(line)
        }
        // A bare line is a directory when some other seen entry lives
        // underneath it (e.g. "sub" is a directory because "sub/x.txt"
        // was also printed).
        func hasChildren(_ path: String) -> Bool {
            seen.contains { $0.hasPrefix(path + "/") }
        }
        return paths
            .sorted()
            .map { ArchiveEntry(path: $0, isDirectory: hasChildren($0)) }
    }

    /// Parses xorriso `-find` output. Each line is a single-quoted
    /// absolute ISO RR path like `'/sub/beta.txt'`; the leading `/`
    /// becomes the tree root and is stripped.
    public static func parseXorrisoFind(dirs: String, files: String) -> [ArchiveEntry] {
        func paths(from output: String) -> [String] {
            output.components(separatedBy: "\n").compactMap { raw in
                var line = raw.trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("'"), line.hasSuffix("'"), line.count >= 2 else {
                    return nil
                }
                line.removeFirst()
                line.removeLast()
                guard line.hasPrefix("/") else { return nil }
                let relative = String(line.dropFirst())
                return relative.isEmpty ? nil : relative
            }
        }
        var entries: [ArchiveEntry] = paths(from: dirs).map {
            ArchiveEntry(path: $0, isDirectory: true)
        }
        entries.append(contentsOf: paths(from: files).map {
            ArchiveEntry(path: $0, isDirectory: false)
        })
        return entries.sorted { $0.path < $1.path }
    }

    /// Parses `unsquashfs -l` output: one path per line under the
    /// `squashfs-root` prefix (which is stripped). Sizes stay unknown
    /// (-1); `-l` reports none. A path is a directory when some other
    /// listed path lives underneath it.
    public static func parseUnsquashfsList(_ output: String) -> [ArchiveEntry] {
        var paths: [String] = []
        var seen = Set<String>()
        for rawLine in output.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line == "squashfs-root" { continue }
            if line.hasPrefix("squashfs-root/") {
                line = String(line.dropFirst("squashfs-root/".count))
            }
            guard !line.isEmpty, !seen.contains(line) else { continue }
            seen.insert(line)
            paths.append(line)
        }
        func hasChildren(_ path: String) -> Bool {
            seen.contains { $0.hasPrefix(path + "/") }
        }
        return paths
            .sorted()
            .map { ArchiveEntry(path: $0, isDirectory: hasChildren($0)) }
    }

    /// Parses `bsdcpio -it` output: one file path per line. cpio has
    /// no directory entries, so parent directories are inferred from
    /// longer paths. Sizes stay unknown (-1); `-t` reports none.
    public static func parseCpioList(_ output: String) -> [ArchiveEntry] {
        var paths: [String] = []
        var seen = Set<String>()
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !seen.contains(line) else { continue }
            seen.insert(line)
            paths.append(line)
        }
        func hasChildren(_ path: String) -> Bool {
            seen.contains { $0.hasPrefix(path + "/") }
        }
        return paths
            .sorted()
            .map { ArchiveEntry(path: $0, isDirectory: hasChildren($0)) }
    }
}

private extension String {
    /// Last few non-empty lines of text, trimmed — for error messages.
    var trimmedTail: String {
        let lines = self.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.suffix(3).joined(separator: " | ")
    }
}
