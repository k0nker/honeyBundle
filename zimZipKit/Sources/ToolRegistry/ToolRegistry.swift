import Foundation
@_exported import ArchiveKit

/// A command-line tool zimZip knows how to use for archive operations.
public struct ToolDescriptor: Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    /// Lowercased candidate binary names, in preference order
    /// (e.g. `["7zz", "7z"]` — newer 7-Zip installs ship `7zz`).
    public let candidateNames: [String]
    /// Homebrew formula a user could install to get this tool.
    public let brewFormula: String?
    /// Arguments that make the tool print its version info; first line is parsed.
    public let versionProbeArgs: [String]
    /// Whether absence of this tool degrades a core feature (7z) vs. a niche one (brotli).
    public let isCritical: Bool

    public init(id: String,
                displayName: String,
                candidateNames: [String],
                brewFormula: String?,
                versionProbeArgs: [String],
                isCritical: Bool) {
        self.id = id
        self.displayName = displayName
        self.candidateNames = candidateNames
        self.brewFormula = brewFormula
        self.versionProbeArgs = versionProbeArgs
        self.isCritical = isCritical
    }
}

/// A tool that was found on the system, with resolved path and version.
public struct InstalledTool: Sendable, Hashable {
    public let descriptor: ToolDescriptor
    public let path: String
    public let versionLine: String?

    public init(descriptor: ToolDescriptor, path: String, versionLine: String? = nil) {
        self.descriptor = descriptor
        self.path = path
        self.versionLine = versionLine
    }
}

/// The catalog of tools zimZip knows about.
public enum ToolCatalog {

    public static let sevenZip = ToolDescriptor(
        id: "7z", displayName: "7-Zip",
        candidateNames: ["7zz", "7z"],
        brewFormula: "sevenzip",
        versionProbeArgs: ["i"], isCritical: true)

    public static let zip = ToolDescriptor(
        id: "zip", displayName: "Info-ZIP",
        candidateNames: ["zip"],
        brewFormula: nil,
        versionProbeArgs: ["-v"], isCritical: false)

    public static let unzip = ToolDescriptor(
        id: "unzip", displayName: "Info-ZIP unzip",
        candidateNames: ["unzip"],
        brewFormula: nil,
        versionProbeArgs: ["-v"], isCritical: false)

    public static let tar = ToolDescriptor(
        id: "tar", displayName: "bsdtar",
        candidateNames: ["tar"],
        brewFormula: nil,
        versionProbeArgs: ["--version"], isCritical: false)

    public static let gzip = ToolDescriptor(
        id: "gzip", displayName: "gzip",
        candidateNames: ["gzip"],
        brewFormula: nil,
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bzip2 = ToolDescriptor(
        id: "bzip2", displayName: "bzip2",
        candidateNames: ["bzip2"],
        brewFormula: nil,
        versionProbeArgs: ["--help"], isCritical: false)

    public static let xz = ToolDescriptor(
        id: "xz", displayName: "XZ Utils",
        candidateNames: ["xz"],
        brewFormula: "xz",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let zstd = ToolDescriptor(
        id: "zstd", displayName: "Zstandard",
        candidateNames: ["zstd"],
        brewFormula: "zstd",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let ditto = ToolDescriptor(
        id: "ditto", displayName: "ditto",
        candidateNames: ["ditto"],
        brewFormula: nil,
        versionProbeArgs: [], isCritical: false)

    public static let unar = ToolDescriptor(
        id: "unar", displayName: "The Unarchiver (unar/lsar)",
        candidateNames: ["lsar", "unar"],
        brewFormula: "unar",
        versionProbeArgs: [], isCritical: false)

    public static let cabextract = ToolDescriptor(
        id: "cabextract", displayName: "CABextract",
        candidateNames: ["cabextract"],
        brewFormula: "cabextract",
        versionProbeArgs: [], isCritical: false)

    public static let zpaq = ToolDescriptor(
        id: "zpaq", displayName: "Zpaq",
        candidateNames: ["zpaq"],
        brewFormula: "zpaq",
        versionProbeArgs: [], isCritical: false)

    public static let lrzip = ToolDescriptor(
        id: "lrzip", displayName: "LRZip",
        candidateNames: ["lrzip"],
        brewFormula: "lrzip",
        versionProbeArgs: [], isCritical: false)

    public static let brotli = ToolDescriptor(
        id: "brotli", displayName: "Brotli",
        candidateNames: ["brotli"],
        brewFormula: "brotli",
        versionProbeArgs: [], isCritical: false)

    /// All known tools, in display order.
    public static let all: [ToolDescriptor] = [
        sevenZip, zip, unzip, tar, gzip, bzip2, xz, zstd,
        ditto, unar, cabextract, zpaq, lrzip, brotli,
    ]
}

/// Detects installed command-line tools on the system.
///
/// Search order (first hit wins per tool):
/// 1. User-configured override directories (settings), expanded
/// 2. `/opt/homebrew/bin`, `/usr/local/bin` (Apple Silicon / Intel Homebrew)
/// 3. `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin` (system + CLT)
///
/// Never installs anything; presence is all that matters.
public struct ToolRegistry: Sendable {

    /// Default extra search directories beyond the standard locations.
    public static let defaultExtraDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    private let runner: ProcessRunner
    private let searchDirectories: [String]

    /// - Parameters:
    ///   - extraDirectories: directories to search before the defaults
    ///     (e.g. user overrides from settings).
    ///   - runner: process runner used for version probes (injectable for tests).
    public init(extraDirectories: [String] = [],
                runner: ProcessRunner = ProcessRunner()) {
        self.searchDirectories = extraDirectories + Self.defaultExtraDirectories
        self.runner = runner
    }

    // MARK: - Detection

    /// Locate a single tool. Returns nil when no candidate name is found.
    public func locate(_ descriptor: ToolDescriptor) -> InstalledTool? {
        for name in descriptor.candidateNames {
            if let path = findExecutable(name) {
                let version = probeVersion(path: path, descriptor: descriptor)
                return InstalledTool(descriptor: descriptor, path: path,
                                     versionLine: version)
            }
        }
        return nil
    }

    /// Locate all known tools.
    public func locateAll() -> [ToolDescriptor: InstalledTool] {
        var result: [ToolDescriptor: InstalledTool] = [:]
        for descriptor in ToolCatalog.all {
            if let tool = locate(descriptor) {
                result[descriptor] = tool
            }
        }
        return result
    }

    /// Convenience: is 7-Zip available?
    public func hasSevenZip() -> Bool {
        locate(ToolCatalog.sevenZip) != nil
    }

    // MARK: - Internals

    private func findExecutable(_ name: String) -> String? {
        // Dedupe while preserving order.
        var seen = Set<String>()
        for dir in searchDirectories where seen.insert(dir).inserted {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if isExecutableFile(candidate) {
                return candidate
            }
        }
        return nil
    }

    private func isExecutableFile(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        // isExecutableFile can report true for non-files via odd permissions;
        // make sure it's actually a regular file or symlink to one.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            return false
        }
        return !isDir.boolValue
    }

    private func probeVersion(path: String, descriptor: ToolDescriptor) -> String? {
        guard !descriptor.versionProbeArgs.isEmpty else { return nil }
        guard let result = try? runner.run(executable: path,
                                           arguments: descriptor.versionProbeArgs,
                                           timeout: .seconds(10)) else {
            return nil
        }
        // Version info sometimes lands on stdout, sometimes stderr.
        let text = result.succeeded ? result.outputText : result.errorText
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return line.map { String($0) }
    }
}