import CryptoKit
import Foundation
@_exported import ArchiveKit

/// A command-line tool honeyBundle uses for archive operations.
///
/// Every tool is either bundled with the app — under
/// `Contents/Resources/Binaries`, pinned to an expected version and a
/// SHA-256 checksum in the catalog below — or a macOS native (`ditto`,
/// `pkgutil`, `gzip`, `bzip2`, `ar`) that ships with every macOS install.
/// The registry resolves bundled tools only from the bundle directory and
/// natives only from the standard system directories; it never searches
/// the user's PATH, so what the app runs is exactly what was shipped.
public struct ToolDescriptor: Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    /// The binary file name as bundled, e.g. `7zz`, `bsdtar`.
    public let binaryName: String
    /// Version the shipped binary is expected to report, e.g. `26.06`.
    /// `nil` for macOS natives, whose version varies by macOS release.
    public let expectedVersion: String?
    /// SHA-256 of the bundled binary, used to verify the staged copy.
    /// `nil` for macOS natives.
    public let sha256: String?
    /// Whether the binary ships inside the app bundle.
    public let isBundled: Bool
    /// Arguments that make the tool print its version info; first line is parsed.
    public let versionProbeArgs: [String]
    /// Whether absence of this tool degrades a core feature (7z) vs. a niche one (brotli).
    public let isCritical: Bool

    public init(id: String,
                displayName: String,
                binaryName: String,
                expectedVersion: String? = nil,
                sha256: String? = nil,
                isBundled: Bool = true,
                versionProbeArgs: [String],
                isCritical: Bool) {
        self.id = id
        self.displayName = displayName
        self.binaryName = binaryName
        self.expectedVersion = expectedVersion
        self.sha256 = sha256
        self.isBundled = isBundled
        self.versionProbeArgs = versionProbeArgs
        self.isCritical = isCritical
    }
}

/// Where a resolved binary came from, derived from its path. Bundled
/// binaries live under `Resources/Binaries` inside the app; everything
/// else is a macOS native from the standard system directories.
public enum ToolProvenance: String, Sendable {
    case bundled
    case homebrew
    case macports
    case apple
    case custom

    public var displayName: String {
        switch self {
        case .bundled: return "Bundled"
        case .homebrew: return "Homebrew"
        case .macports: return "MacPorts"
        case .apple: return "Apple"
        case .custom: return "Custom"
        }
    }

    public static func fromPath(_ path: String) -> ToolProvenance {
        if path.contains("/Resources/Binaries/") {
            return .bundled
        }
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

/// A tool that was found, with resolved path and version.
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

    /// First version-like token from the probe line ("bsdtar 3.8.12 - …"
    /// → "3.8.12"), or nil when the probe printed no version number.
    public var shortVersion: String? {
        guard let line = versionLine, !line.isEmpty else { return nil }
        if let range = line.range(of: #"\d+(?:\.\w+)+"#,
                                  options: .regularExpression) {
            return String(line[range])
        }
        return nil
    }

    /// The version the shipped binary is expected to report, if pinned.
    public var expectedVersion: String? { descriptor.expectedVersion }

    /// The SHA-256 the shipped binary is expected to hash to, if pinned.
    public var sha256: String? { descriptor.sha256 }

    /// Whether the probed version matches the pinned expectation:
    /// true when both are present and equal, false when they differ,
    /// nil when either side is unknown.
    public var versionMatches: Bool? {
        guard let expected = expectedVersion, let actual = shortVersion else {
            return nil
        }
        return expected == actual
    }
}

/// The catalog of tools honeyBundle knows about. Bundled binaries are
/// pinned to the version and SHA-256 they ship with; macOS natives are
/// unpinned because they vary by macOS release.
public enum ToolCatalog {

    // MARK: - 7-Zip family (bundled)

    public static let sevenZip = ToolDescriptor(
        id: "7z", displayName: "7-Zip (7zz)",
        binaryName: "7zz", expectedVersion: "26.06",
        sha256: "f45be05e8a8dbc25643865d183443a587a49e8b95e3bb796252141c5bb9ace7c",
        versionProbeArgs: ["i"], isCritical: true)

    public static let sevenZipLegacy = ToolDescriptor(
        id: "7za", displayName: "7-Zip (7za)",
        binaryName: "7za", expectedVersion: "26.06",
        sha256: "618012a7a852debdffcbbdf40590d368715d4ad4931c3c5ad763086e13fc360f",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipRecovery = ToolDescriptor(
        id: "7zr", displayName: "7-Zip (7zr)",
        binaryName: "7zr", expectedVersion: "26.06",
        sha256: "60d6f1e893fefb15d7b3448a42faef93ccbd299da800320c1e113aa3a3c6f06e",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipPlain = ToolDescriptor(
        id: "7z-plain", displayName: "7-Zip (7z)",
        binaryName: "7z", expectedVersion: "26.06",
        sha256: "a8c4e764eb4dda647913901566853af48ee07fd0f2c548040312260e5cf06a06",
        versionProbeArgs: ["i"], isCritical: false)

    // MARK: - libarchive frontends (bundled)

    public static let libarchive = ToolDescriptor(
        id: "libarchive", displayName: "libarchive (bsdtar)",
        binaryName: "bsdtar", expectedVersion: "3.8.12",
        sha256: "16093882d9fb2a108b4c3cd073554efcaec066d45b5224019ad105dcb3465986",
        versionProbeArgs: ["--version"], isCritical: false)

    /// Backward-compatible alias used by existing libarchive tar/cpio routing.
    public static let tar = libarchive

    public static let cpio = ToolDescriptor(
        id: "cpio", displayName: "libarchive (bsdcpio)",
        binaryName: "bsdcpio", expectedVersion: "3.8.12",
        sha256: "fc54f0e3349db0a6a99fae3af8d4e199a3dda12499228dc313d7402900f05c02",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdcat = ToolDescriptor(
        id: "bsdcat", displayName: "libarchive (bsdcat)",
        binaryName: "bsdcat", expectedVersion: "3.8.12",
        sha256: "443f2f3b708cd07b17a51a85ab57cf5acc9fd51985bd00df90869a2c37fdd030",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdunzip = ToolDescriptor(
        id: "bsdunzip", displayName: "libarchive (bsdunzip)",
        binaryName: "bsdunzip", expectedVersion: "3.8.12",
        sha256: "820be8a5bb0ea88288e0f64380d1175393d87463253b576bc7d2cf5981f3e64d",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Compression (bundled)

    public static let brotli = ToolDescriptor(
        id: "brotli", displayName: "Brotli",
        binaryName: "brotli", expectedVersion: "1.2.1",
        sha256: "e5afce31901281177965bfae7a0c14fb97c3448fe4db75ae646c7a4d98a88032",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let xz = ToolDescriptor(
        id: "xz", displayName: "XZ Utils",
        binaryName: "xz", expectedVersion: "5.8.5",
        sha256: "1e3a7600b098a0d28c9da91d1cba8e4da88e2ad0df5e7eb8910d30b06503f3be",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let zstd = ToolDescriptor(
        id: "zstd", displayName: "Zstandard",
        binaryName: "zstd", expectedVersion: "1.6.0",
        sha256: "2b16ee15cf76fb88265ae526dcdc7bd82b5fd42bb7d2cbad487df45249490f33",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pigz = ToolDescriptor(
        id: "pigz", displayName: "pigz",
        binaryName: "pigz", expectedVersion: "2.8",
        sha256: "67fac8b93c9ac92aa6fbe6c2ca9a267ca6216b3054f60acf4621145ff0d0c114",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pbzip2 = ToolDescriptor(
        id: "pbzip2", displayName: "pbzip2",
        binaryName: "pbzip2", expectedVersion: "1.1.13",
        sha256: "e173ee443b13c000ffc6aa0970c9ddb325fa920645b5afd1a81c423397df0975",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Filesystem / disk image (bundled)

    public static let xorriso = ToolDescriptor(
        id: "xorriso", displayName: "xorriso",
        binaryName: "xorriso", expectedVersion: "1.5.8.pl02",
        sha256: "329c1bcdfa88d7933fe49b71d476419ded0424155aeb507b6fa328959e458fbd",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let mksquashfs = ToolDescriptor(
        id: "mksquashfs", displayName: "SquashFS (mksquashfs)",
        binaryName: "mksquashfs", expectedVersion: "4.7.5",
        sha256: "536fd769ccd2db1f7a83d80b165f290ededbd55f5f1bb7010abfaa6c00c3e24d",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let unsquashfs = ToolDescriptor(
        id: "unsquashfs", displayName: "SquashFS (unsquashfs)",
        binaryName: "unsquashfs", expectedVersion: "4.7.5",
        sha256: "c08418f073892b1d6873d263588fd55ce12ebfc84993c573aeb538c6985c3ba3",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - macOS natives (unpinned)

    public static let ditto = ToolDescriptor(
        id: "ditto", displayName: "ditto",
        binaryName: "ditto", isBundled: false,
        versionProbeArgs: [], isCritical: false)

    public static let pkgutil = ToolDescriptor(
        id: "pkgutil", displayName: "pkgutil",
        binaryName: "pkgutil", isBundled: false,
        versionProbeArgs: [], isCritical: false)

    public static let gzip = ToolDescriptor(
        id: "gzip", displayName: "gzip",
        binaryName: "gzip", isBundled: false,
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bzip2 = ToolDescriptor(
        id: "bzip2", displayName: "bzip2",
        binaryName: "bzip2", isBundled: false,
        versionProbeArgs: ["--version"], isCritical: false)

    public static let ar = ToolDescriptor(
        id: "ar", displayName: "ar",
        binaryName: "ar", isBundled: false,
        versionProbeArgs: [], isCritical: false)

    /// Apple's Apple Archive tool. 7-Zip cannot open `.aar` at all, so
    /// this native binary is the only reader and writer.
    public static let aa = ToolDescriptor(
        id: "aa", displayName: "Apple Archive (aa)",
        binaryName: "aa", isBundled: false,
        versionProbeArgs: [], isCritical: false)

    /// All known tools, in display order.
    public static let all: [ToolDescriptor] = [
        sevenZip, sevenZipLegacy, sevenZipRecovery, sevenZipPlain,
        tar, gzip, bzip2, xz, zstd, libarchive, ditto, brotli, xorriso,
        pkgutil, cpio, bsdcat, bsdunzip, ar, aa, mksquashfs, unsquashfs,
        pigz, pbzip2,
    ]
}

/// Resolves bundled and macOS-native command-line tools.
///
/// Bundled tools are looked up only in the app bundle's `Binaries`
/// directory; macOS natives only in `/usr/bin`, `/usr/sbin`, `/bin`,
/// `/sbin`. The user's PATH is never consulted.
public struct ToolRegistry: Sendable {

    /// Standard directories holding macOS natives.
    public static let nativeDirectories = [
        "/usr/bin", "/usr/sbin", "/bin", "/sbin",
    ]

    private let bundleBinariesRoot: URL?
    private let runner: ProcessRunner

    /// - Parameters:
    ///   - bundleRoot: the app bundle's `Contents/Resources` directory
    ///     (or any directory containing a `Binaries` folder). Defaults
    ///     to `Bundle.main.resourceURL`; when that is unavailable
    ///     (e.g. `swift test`), bundled tools resolve to nil.
    ///   - runner: process runner used for version probes (injectable for tests).
    public init(bundleRoot: URL? = nil,
                runner: ProcessRunner = ProcessRunner()) {
        if let bundleRoot {
            self.bundleBinariesRoot = bundleRoot
                .appendingPathComponent("Binaries", isDirectory: true)
        } else if let resourceURL = Bundle.main.resourceURL,
                  FileManager.default.fileExists(
                    atPath: resourceURL.appendingPathComponent("Binaries")
                        .path) {
            self.bundleBinariesRoot = resourceURL
                .appendingPathComponent("Binaries", isDirectory: true)
        } else {
            // Development fallback: outside an installed app (e.g.
            // `swift test`) look for the staged `_NonRepoFiles/Binaries`
            // by walking up from the test executable toward the repo root.
            self.bundleBinariesRoot = Self.developmentBinariesRoot()
        }
        self.runner = runner
    }

    /// The staged `_NonRepoFiles/Binaries` directory, found by walking
    /// up from the running executable and from this source file's
    /// location. Returns nil when not found.
    private static func developmentBinariesRoot() -> URL? {
        // Source-tree anchor: `honeyBundleKit/Sources/ToolRegistry/`
        // → repo root → `_NonRepoFiles/Binaries`. This is the reliable
        // path under `swift test`, where `Bundle.main.executableURL`
        // may be absent.
        var sourceDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ToolRegistry/
            .deletingLastPathComponent() // Sources/
            .deletingLastPathComponent() // honeyBundleKit/
            .deletingLastPathComponent() // repo root
        let sourceCandidate = sourceDir
            .appendingPathComponent("_NonRepoFiles/Binaries",
                                    isDirectory: true)
        if FileManager.default.fileExists(atPath: sourceCandidate.path) {
            return sourceCandidate
        }
        guard let executable = Bundle.main.executableURL else { return nil }
        var directory = executable.deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = directory
                .appendingPathComponent("_NonRepoFiles/Binaries",
                                        isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            let parent = directory.deletingLastPathComponent()
            if parent == directory { break }
            directory = parent
        }
        return nil
    }

    /// Creates a registry rooted at an explicit `Binaries` directory
    /// (e.g. the staged `_NonRepoFiles/Binaries` during development).
    /// Used by tests and by the build script's smoke checks.
    public init(binariesDirectory: URL,
                runner: ProcessRunner = ProcessRunner()) {
        self.bundleBinariesRoot = binariesDirectory
        self.runner = runner
    }

    // MARK: - Detection

    /// Locate a single tool. Returns nil when the binary is not present.
    ///
    /// - Parameter probingVersion: when false, skips the version-probe
    ///   subprocess. Callers that only need to know *whether* a tool is
    ///   installed (never its version) should pass false — probes are
    ///   process spawns and add up badly in UI refresh loops.
    public func locate(_ descriptor: ToolDescriptor,
                       probingVersion: Bool = true) -> InstalledTool? {
        guard let path = resolvedPath(for: descriptor) else { return nil }
        let version = probingVersion
            ? probeVersion(path: path, descriptor: descriptor)
            : nil
        return InstalledTool(descriptor: descriptor, path: path,
                             versionLine: version)
    }

    /// The path `locate` would return for `descriptor`, without probing.
    public func resolvedPath(for descriptor: ToolDescriptor) -> String? {
        if descriptor.isBundled {
            guard let root = bundleBinariesRoot else { return nil }
            let candidate = root.appendingPathComponent(descriptor.binaryName)
                .path
            return isExecutableFile(candidate) ? candidate : nil
        }
        for dir in Self.nativeDirectories {
            let candidate = (dir as NSString)
                .appendingPathComponent(descriptor.binaryName)
            if isExecutableFile(candidate) { return candidate }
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

    // MARK: - Hash verification

    /// Whether the located binary's SHA-256 matches the catalog pin.
    /// Returns nil when the tool is unpinned or not located.
    public func sha256Matches(_ descriptor: ToolDescriptor) -> Bool? {
        guard let expected = descriptor.sha256,
              let path = resolvedPath(for: descriptor) else { return nil }
        guard let data = FileManager.default.contents(atPath: path) else {
            return nil
        }
        let digest = SHA256.hash(data: data)
        let actual = digest.map { String(format: "%02x", $0) }.joined()
        return actual == expected
    }

    // MARK: - Internals

    private func isExecutableFile(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return false
        }
        // isExecutableFile can report true for non-files via odd permissions;
        // make sure it's actually a regular file or symlink to one.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        else { return false }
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
