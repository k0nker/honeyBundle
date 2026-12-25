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
        sha256: "bb4dd9ddf752855f51b54b9b498084575323f83dae5023525a55a1b370f7c583",
        versionProbeArgs: ["i"], isCritical: true)

    public static let sevenZipLegacy = ToolDescriptor(
        id: "7za", displayName: "7-Zip (7za)",
        binaryName: "7za", expectedVersion: "26.06",
        sha256: "1d45d9d16a9249a47dae6775196423448f6755f6b1206cfe87522d5ebcfa1896",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipRecovery = ToolDescriptor(
        id: "7zr", displayName: "7-Zip (7zr)",
        binaryName: "7zr", expectedVersion: "26.06",
        sha256: "f75a9a6ca81d4f520bdaf58c23a7558301f774367a0f43770e8dd52d6016d026",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipPlain = ToolDescriptor(
        id: "7z-plain", displayName: "7-Zip (7z)",
        binaryName: "7z", expectedVersion: "26.06",
        sha256: "e30e997dae1d9f5a264118db0fc12f89051c9ec260492f6fc4e7e39d2257e43a",
        versionProbeArgs: ["i"], isCritical: false)

    // MARK: - libarchive frontends (bundled)

    public static let libarchive = ToolDescriptor(
        id: "libarchive", displayName: "libarchive (bsdtar)",
        binaryName: "bsdtar", expectedVersion: "3.8.12",
        sha256: "c10d08edee5548023daca23bf81e0a6fe53d8423dd836f0cdf8aa7ef1cdc0fb2",
        versionProbeArgs: ["--version"], isCritical: false)

    /// Backward-compatible alias used by existing libarchive tar/cpio routing.
    public static let tar = libarchive

    public static let cpio = ToolDescriptor(
        id: "cpio", displayName: "libarchive (bsdcpio)",
        binaryName: "bsdcpio", expectedVersion: "3.8.12",
        sha256: "84788c8bbf4c3dccbd268ceaadb7133a53ba6965bd435a03eedc2ddcce0a07ed",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdcat = ToolDescriptor(
        id: "bsdcat", displayName: "libarchive (bsdcat)",
        binaryName: "bsdcat", expectedVersion: "3.8.12",
        sha256: "fc4c183ea4509cb0cc799f28b6eb818d3faf0950f5095b6acd87164ac4c3049b",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdunzip = ToolDescriptor(
        id: "bsdunzip", displayName: "libarchive (bsdunzip)",
        binaryName: "bsdunzip", expectedVersion: "3.8.12",
        sha256: "2edf5721d2c9cce68171ff9fd2100be020610143a8fda927f198aec9d37a1c3b",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Compression (bundled)

    public static let brotli = ToolDescriptor(
        id: "brotli", displayName: "Brotli",
        binaryName: "brotli", expectedVersion: "1.2.1",
        sha256: "9ef8348c5e859071f20d862bc2029cdf4fd37859b6a6553615f59418817f43bd",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let xz = ToolDescriptor(
        id: "xz", displayName: "XZ Utils",
        binaryName: "xz", expectedVersion: "5.8.5",
        sha256: "33980b37816208a5c916104eb2e57cd0cb6283f453a36fa0d4e18e7451895deb",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let zstd = ToolDescriptor(
        id: "zstd", displayName: "Zstandard",
        binaryName: "zstd", expectedVersion: "1.6.0",
        sha256: "ac39b88213a294743a547d6da13e6d7d8e3dfdd7798a420aa8f7307178964f6a",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pigz = ToolDescriptor(
        id: "pigz", displayName: "pigz",
        binaryName: "pigz", expectedVersion: "2.8",
        sha256: "c086e779726d8721a59e73fdcd6ac858dacd2996e901a5e879c13c4abf61b693",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pbzip2 = ToolDescriptor(
        id: "pbzip2", displayName: "pbzip2",
        binaryName: "pbzip2", expectedVersion: "1.1.13",
        sha256: "bd30f3026a01dce2cd8b5b00ab45e68ab2eb4abaa75982cbddc24a4ced13bbf3",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Filesystem / disk image (bundled)

    public static let xorriso = ToolDescriptor(
        id: "xorriso", displayName: "xorriso",
        binaryName: "xorriso", expectedVersion: "1.5.8.pl02",
        sha256: "d32fe78b4d942fd0f1793de04294a8a5558b8fc9efcca0d5a52dbabb639dffcc",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let mksquashfs = ToolDescriptor(
        id: "mksquashfs", displayName: "SquashFS (mksquashfs)",
        binaryName: "mksquashfs", expectedVersion: "4.7.5",
        sha256: "00e869537ebf072bdae1881fb4353b58aa7a9ad690fc0d58221cd480acc5bbdb",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let unsquashfs = ToolDescriptor(
        id: "unsquashfs", displayName: "SquashFS (unsquashfs)",
        binaryName: "unsquashfs", expectedVersion: "4.7.5",
        sha256: "6f8d31ab3b9517dc38e7dcbdb9a01b3c8cdebc83fb57102d39a29141b2a29899",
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
        let sourceDir = URL(fileURLWithPath: #filePath)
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
        // A pinned bundled binary whose bytes do not match the catalog
        // hash is not the binary we shipped, so it must not be run:
        // mismatches resolve as absent everywhere (locateAll,
        // installedToolIDs, hasSevenZip). Unpinned natives skip the
        // check entirely.
        if descriptor.isBundled, let expected = descriptor.sha256,
           Self.hashMatches(path: path, expected: expected) != true {
            return nil
        }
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
    ///
    /// Pins are computed from the signed copies staged in
    /// `_NonRepoFiles/Binaries` (signed once, then left untouched so
    /// every build ships byte-identical files). An unsigned or
    /// re-signed file therefore reads as a mismatch.
    public func sha256Matches(_ descriptor: ToolDescriptor) -> Bool? {
        guard let expected = descriptor.sha256,
              let path = resolvedPath(for: descriptor) else { return nil }
        return Self.hashMatches(path: path, expected: expected)
    }

    /// SHA-256 of the file at `path`, compared against a hex pin.
    /// Returns nil when the file cannot be read.
    private static func hashMatches(path: String, expected: String) -> Bool? {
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
