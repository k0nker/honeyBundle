import Foundation
@_exported import ArchiveKit

/// A command-line tool honeyBundle knows how to use for archive operations.
public struct ToolDescriptor: Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    /// Lowercased candidate binary names, in preference order
    /// (e.g. `["7zz", "7z"]` — newer 7-Zip installs ship `7zz`).
    public let candidateNames: [String]
    /// Homebrew formula a user could install to get this tool.
    public let brewFormula: String?
    /// MacPorts port a user could install to get this tool. The binaries
    /// MacPorts and Homebrew ship are identical; only the package names
    /// differ (e.g. 7-Zip: `sevenzip` vs `7zip`).
    public let macportsPort: String?
    /// Arguments that make the tool print its version info; first line is parsed.
    public let versionProbeArgs: [String]
    /// Whether absence of this tool degrades a core feature (7z) vs. a niche one (brotli).
    public let isCritical: Bool

    public init(id: String,
                displayName: String,
                candidateNames: [String],
                brewFormula: String?,
                macportsPort: String? = nil,
                versionProbeArgs: [String],
                isCritical: Bool) {
        self.id = id
        self.displayName = displayName
        self.candidateNames = candidateNames
        self.brewFormula = brewFormula
        self.macportsPort = macportsPort
        self.versionProbeArgs = versionProbeArgs
        self.isCritical = isCritical
    }

    /// `brew install <formula>` hint, or nil when the tool ships with macOS.
    public var brewInstallCommand: String? {
        brewFormula.map { "brew install \($0)" }
    }

    /// `sudo port install <port>` hint, or nil when the tool ships with macOS.
    public var macportsInstallCommand: String? {
        macportsPort.map { "sudo port install \($0)" }
    }
}

/// Where a resolved binary came from, derived from its path prefix.
/// Homebrew and MacPorts ship identical libarchive frontends (`bsdtar`,
/// `bsdcpio`) under different prefixes, so the path — not the version
/// line — is the provenance signal; `/usr/bin` is Apple's build.
public enum ToolProvenance: String, Sendable {
    case homebrew
    case macports
    case apple
    case custom

    public var displayName: String {
        switch self {
        case .homebrew: return "Homebrew"
        case .macports: return "MacPorts"
        case .apple: return "Apple"
        case .custom: return "Custom"
        }
    }

    public static func fromPath(_ path: String) -> ToolProvenance {
        if path.hasPrefix("/opt/homebrew/") || path.hasPrefix("/usr/local/opt/")
            || path.hasPrefix("/usr/local/bin/") || path.hasPrefix("/usr/local/sbin/") {
            return .homebrew
        }
        if path.hasPrefix("/opt/local/") {
            return .macports
        }
        if path.hasPrefix("/usr/bin/") || path.hasPrefix("/bin/")
            || path.hasPrefix("/usr/sbin/") || path.hasPrefix("/sbin/") {
            return .apple
        }
        return .custom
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

    /// The binary's own name (e.g. `bsdtar`), not the descriptor's
    /// display name — the two diverge for aliases like `tar`/`libarchive`.
    public var binaryName: String {
        (path as NSString).lastPathComponent
    }

    public var provenance: ToolProvenance {
        ToolProvenance.fromPath(path)
    }

    /// First version-like token from the probe line ("bsdtar 3.5.3 - …"
    /// → "3.5.3"), or nil when the probe printed no version number.
    public var shortVersion: String? {
        guard let line = versionLine, !line.isEmpty else { return nil }
        if let range = line.range(of: #"\d+(?:\.\w+)+"#,
                                  options: .regularExpression) {
            return String(line[range])
        }
        return nil
    }
}

/// The catalog of tools honeyBundle knows about.
public enum ToolCatalog {

    public static let sevenZip = ToolDescriptor(
        id: "7z", displayName: "7-Zip",
        candidateNames: ["7zz", "7z"],
        brewFormula: "sevenzip",
        macportsPort: "7zip",
        versionProbeArgs: ["i"], isCritical: true)

    public static let zip = ToolDescriptor(
        id: "zip", displayName: "Info-ZIP",
        candidateNames: ["zip"],
        brewFormula: "zip",
        macportsPort: "zip",
        versionProbeArgs: ["-v"], isCritical: false)

    public static let unzip = ToolDescriptor(
        id: "unzip", displayName: "Info-ZIP unzip",
        candidateNames: ["unzip"],
        brewFormula: "unzip",
        macportsPort: "unzip",
        versionProbeArgs: ["-v"], isCritical: false)

    public static let libarchive = ToolDescriptor(
        id: "libarchive", displayName: "libarchive (bsdtar)",
        candidateNames: ["bsdtar", "tar"],
        brewFormula: "libarchive",
        macportsPort: "libarchive",
        versionProbeArgs: ["--version"], isCritical: false)

    /// Backward-compatible alias used by existing libarchive tar/cpio routing.
    public static let tar = libarchive

    public static let gzip = ToolDescriptor(
        id: "gzip", displayName: "gzip",
        candidateNames: ["gzip"],
        brewFormula: "gzip",
        macportsPort: "gzip",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bzip2 = ToolDescriptor(
        id: "bzip2", displayName: "bzip2",
        candidateNames: ["bzip2"],
        brewFormula: "bzip2",
        macportsPort: "bzip2",
        versionProbeArgs: ["--help"], isCritical: false)

    public static let xz = ToolDescriptor(
        id: "xz", displayName: "XZ Utils",
        candidateNames: ["xz"],
        brewFormula: "xz",
        macportsPort: "xz",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let zstd = ToolDescriptor(
        id: "zstd", displayName: "Zstandard",
        candidateNames: ["zstd"],
        brewFormula: "zstd",
        macportsPort: "zstd",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let ditto = ToolDescriptor(
        id: "ditto", displayName: "ditto",
        candidateNames: ["ditto"],
        brewFormula: nil,
        macportsPort: nil,
        versionProbeArgs: [], isCritical: false)

    public static let unar = ToolDescriptor(
        id: "unar", displayName: "The Unarchiver (unar/lsar)",
        candidateNames: ["lsar", "unar"],
        brewFormula: "unar",
        macportsPort: "unar",
        // Both binaries print just the version (e.g. "v1.10.7") for -v
        // when invoked without arguments.
        versionProbeArgs: ["-v"], isCritical: false)

    public static let cabextract = ToolDescriptor(
        id: "cabextract", displayName: "CABextract",
        candidateNames: ["cabextract"],
        brewFormula: "cabextract",
        macportsPort: "cabextract",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let brotli = ToolDescriptor(
        id: "brotli", displayName: "Brotli",
        candidateNames: ["brotli"],
        brewFormula: "brotli",
        macportsPort: "brotli",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let xorriso = ToolDescriptor(
        id: "xorriso", displayName: "xorriso",
        candidateNames: ["xorriso"],
        brewFormula: "xorriso",
        macportsPort: "xorriso",
        versionProbeArgs: ["-version"], isCritical: false)

    public static let pkgutil = ToolDescriptor(
        id: "pkgutil", displayName: "pkgutil",
        candidateNames: ["pkgutil"],
        brewFormula: nil, macportsPort: nil,
        versionProbeArgs: [], isCritical: false)

    public static let aa = ToolDescriptor(
        id: "aa", displayName: "Apple Archive",
        candidateNames: ["aa"],
        brewFormula: nil, macportsPort: nil,
        versionProbeArgs: ["-h"], isCritical: false)

    public static let cpio = ToolDescriptor(
        id: "cpio", displayName: "libarchive (cpio)",
        candidateNames: ["bsdcpio", "cpio"],
        brewFormula: "libarchive", macportsPort: "libarchive",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdcat = ToolDescriptor(
        id: "bsdcat", displayName: "libarchive bsdcat",
        candidateNames: ["bsdcat"],
        brewFormula: "libarchive", macportsPort: "libarchive",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let ar = ToolDescriptor(
        id: "ar", displayName: "ar",
        candidateNames: ["ar"],
        brewFormula: nil, macportsPort: nil,
        versionProbeArgs: ["--version"], isCritical: false)

    public static let wimlib = ToolDescriptor(
        id: "wimlib", displayName: "wimlib-imagex",
        candidateNames: ["wimlib-imagex"],
        brewFormula: "wimlib", macportsPort: "wimlib",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let mksquashfs = ToolDescriptor(
        id: "mksquashfs", displayName: "SquashFS",
        candidateNames: ["mksquashfs", "unsquashfs"],
        brewFormula: "squashfs", macportsPort: "squashfs-tools",
        versionProbeArgs: ["-version"], isCritical: false)

    public static let pigz = ToolDescriptor(
        id: "pigz", displayName: "pigz",
        candidateNames: ["pigz"],
        brewFormula: "pigz", macportsPort: "pigz",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pbzip2 = ToolDescriptor(
        id: "pbzip2", displayName: "pbzip2",
        candidateNames: ["pbzip2"],
        brewFormula: "pbzip2", macportsPort: "pbzip2",
        versionProbeArgs: ["--version"], isCritical: false)

    /// All known tools, in display order.
    public static let all: [ToolDescriptor] = [
        sevenZip, zip, unzip, tar, gzip, bzip2, xz, zstd,
        libarchive, ditto, unar, cabextract, brotli, xorriso,
        pkgutil, aa, cpio, bsdcat, ar, wimlib, mksquashfs,
        pigz, pbzip2,
    ]
}

/// Detects installed command-line tools on the system.
///
/// Search order (first hit wins per tool, POSIX-style):
/// 1. Directories explicitly passed to `init(extraDirectories:)`
/// 2. The user-configured tool search path (`ToolSearchPath.configured`),
///    seeded from Settings → Tools and handed to spawned tools as their
///    `PATH`; falls back to `defaultExtraDirectories` when never configured
///
/// Never installs anything; presence is all that matters.
public struct ToolRegistry: Sendable {

    /// Package-manager locations where dedicated libarchive frontends live.
    /// These take precedence over Apple `/usr/bin/bsdtar`, `/usr/bin/cpio`,
    /// and `/usr/bin` generally for libarchive descriptors.
    public static let libarchivePackageDirectories = [
        "/opt/homebrew/opt/libarchive/bin",
        "/usr/local/opt/libarchive/bin",
        "/opt/local/libexec/libarchive/bin",
        "/opt/local/bin",
    ]

    /// Built-in search order used until the user configures a tool
    /// search path: Homebrew, MacPorts, then the system locations.
    /// Also what "Reset to defaults" restores in the search-path editor.
    public static let defaultExtraDirectories = [
        "/opt/homebrew/opt/libarchive/bin",
        "/opt/homebrew/bin",
        "/usr/local/opt/libarchive/bin",
        "/usr/local/bin",
        "/opt/local/libexec/libarchive/bin",
        "/opt/local/bin",
        "/opt/local/sbin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    private let runner: ProcessRunner
    private let searchDirectories: [String]

    /// - Parameters:
    ///   - extraDirectories: directories to search before the user-configured
    ///     (or built-in default) list.
    ///   - runner: process runner used for version probes (injectable for tests).
    public init(extraDirectories: [String] = [],
                runner: ProcessRunner = ProcessRunner()) {
        self.searchDirectories = extraDirectories
            + (ToolSearchPath.configured ?? Self.defaultExtraDirectories)
        self.runner = runner
    }

    /// Creates a registry that searches exactly `searchDirectories`,
    /// ignoring the user-configured path and the built-in defaults.
    /// Used for seed / "Reset to defaults" discovery scans that must not
    /// depend on current user state.
    public init(searchDirectories: [String],
                runner: ProcessRunner = ProcessRunner()) {
        self.searchDirectories = searchDirectories
        self.runner = runner
    }

    // MARK: - Detection

    /// Locate a single tool. Returns nil when no candidate name is found.
    ///
    /// - Parameter probingVersion: when false, skips the version-probe
    ///   subprocess. Callers that only need to know *whether* a tool is
    ///   installed (never its version) should pass false — probes are
    ///   process spawns and add up badly in UI refresh loops.
    public func locate(_ descriptor: ToolDescriptor,
                       probingVersion: Bool = true) -> InstalledTool? {
        if descriptor.id == ToolCatalog.libarchive.id
            || descriptor.id == ToolCatalog.cpio.id
            || descriptor.id == ToolCatalog.bsdcat.id {
            for dir in Self.libarchivePackageDirectories {
                for name in descriptor.candidateNames {
                    let candidate = (dir as NSString).appendingPathComponent(name)
                    if isExecutableFile(candidate) {
                        let version = probingVersion
                            ? probeVersion(path: candidate, descriptor: descriptor)
                            : nil
                        return InstalledTool(descriptor: descriptor, path: candidate,
                                             versionLine: version)
                    }
                }
            }
        }
        for name in descriptor.candidateNames {
            if let path = findExecutable(name) {
                let version = probingVersion
                    ? probeVersion(path: path, descriptor: descriptor)
                    : nil
                return InstalledTool(descriptor: descriptor, path: path,
                                     versionLine: version)
            }
        }
        return nil
    }

    /// IDs of catalog tools whose executable is found, without version
    /// probes. Cheap enough for repeated UI refreshes.
    public func installedToolIDs() -> Set<String> {
        var ids = Set<String>()
        for descriptor in ToolCatalog.all
        where locate(descriptor, probingVersion: false) != nil {
            ids.insert(descriptor.id)
        }
        return ids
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
        // Version info sometimes lands on stdout, sometimes stderr. Scan
        // both streams for the first line that actually carries a version
        // number: probes like `zip -v` print a copyright line first and
        // the version second, and failed probes (Apple `ar`) print usage
        // text that must not masquerade as a version.
        for text in [result.outputText, result.errorText] {
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty else { continue }
                if line.range(of: #"\d+(?:\.\w+)+"#,
                              options: .regularExpression) != nil {
                    return line
                }
            }
        }
        return nil
    }
}