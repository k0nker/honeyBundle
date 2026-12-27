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
        sha256: "22933b7e4b7cf5575c6f20a8b3e8b6ffa62ef9a59d90eb5856aacb47f3ea2920",
        versionProbeArgs: ["i"], isCritical: true)

    public static let sevenZipLegacy = ToolDescriptor(
        id: "7za", displayName: "7-Zip (7za)",
        binaryName: "7za", expectedVersion: "26.06",
        sha256: "694c5d4d9ed58ce149e80dee940187384accc90df58e40d984c172c3004424a3",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipRecovery = ToolDescriptor(
        id: "7zr", displayName: "7-Zip (7zr)",
        binaryName: "7zr", expectedVersion: "26.06",
        sha256: "09255e5cb0d452c443d5d1f2985363436cc467ef3de37d2905cf4faeba5a0fd7",
        versionProbeArgs: ["i"], isCritical: false)

    public static let sevenZipPlain = ToolDescriptor(
        id: "7z-plain", displayName: "7-Zip (7z)",
        binaryName: "7z", expectedVersion: "26.06",
        sha256: "02233e4d4dbd4fc4c961be30b84d8c754ece42c25b1c823b7d43752749b77685",
        versionProbeArgs: ["i"], isCritical: false)

    // MARK: - libarchive frontends (bundled)

    public static let libarchive = ToolDescriptor(
        id: "libarchive", displayName: "libarchive (bsdtar)",
        binaryName: "bsdtar", expectedVersion: "3.8.12",
        sha256: "70c46fe4ac2b5f24bf2c455bcaea01b457104b47214541bee2843a5d483c6d51",
        versionProbeArgs: ["--version"], isCritical: false)

    /// Backward-compatible alias used by existing libarchive tar/cpio routing.
    public static let tar = libarchive

    public static let cpio = ToolDescriptor(
        id: "cpio", displayName: "libarchive (bsdcpio)",
        binaryName: "bsdcpio", expectedVersion: "3.8.12",
        sha256: "6e8bdf13b0dfdea96b9065ed7d8c6565fbdd0dc38a7983f5ffbcc3d8cb659e7d",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdcat = ToolDescriptor(
        id: "bsdcat", displayName: "libarchive (bsdcat)",
        binaryName: "bsdcat", expectedVersion: "3.8.12",
        sha256: "c3743e4b643e1465f24a40cc9270d2bffa7e64b59a079f0f97b66ab159d578ce",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let bsdunzip = ToolDescriptor(
        id: "bsdunzip", displayName: "libarchive (bsdunzip)",
        binaryName: "bsdunzip", expectedVersion: "3.8.12",
        sha256: "327528a332a2f6269dd05d75e81119d0c2a460c49ec1b0ef36ab74da2f93bea3",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Compression (bundled)

    public static let brotli = ToolDescriptor(
        id: "brotli", displayName: "Brotli",
        binaryName: "brotli", expectedVersion: "1.2.1",
        sha256: "3b37cc293db82ae4e9ee363e60a886672ae64d9220c4eab1221ce459fe2d1a01",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let xz = ToolDescriptor(
        id: "xz", displayName: "XZ Utils",
        binaryName: "xz", expectedVersion: "5.8.5",
        sha256: "26f3a0e553bb1cce4b82e9558a501a635a91bbcca3e77e1857bec60fb55f0940",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let zstd = ToolDescriptor(
        id: "zstd", displayName: "Zstandard",
        binaryName: "zstd", expectedVersion: "1.6.0",
        sha256: "6e497058a4e0f310ce947a227672518d2a7e06335ef1a8afc130a9abcf213e29",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pigz = ToolDescriptor(
        id: "pigz", displayName: "pigz",
        binaryName: "pigz", expectedVersion: "2.8",
        sha256: "e6e77bb84012b72d14789c9218fe9f79c677aa44288f4a6b4c71cf3ce30b4493",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let pbzip2 = ToolDescriptor(
        id: "pbzip2", displayName: "pbzip2",
        binaryName: "pbzip2", expectedVersion: "1.1.13",
        sha256: "ac527e8dd3ca1637f87d6aee23477c0ba9d9ec2c53757b0195e62fc629ba41b9",
        versionProbeArgs: ["--version"], isCritical: false)

    // MARK: - Filesystem / disk image (bundled)

    public static let xorriso = ToolDescriptor(
        id: "xorriso", displayName: "xorriso",
        binaryName: "xorriso", expectedVersion: "1.5.8.pl02",
        sha256: "112ae42741db41547146cc01ce597bcc74f1c8794012ef351f13c037e103b4d0",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let mksquashfs = ToolDescriptor(
        id: "mksquashfs", displayName: "SquashFS (mksquashfs)",
        binaryName: "mksquashfs", expectedVersion: "4.7.5",
        sha256: "070a907496d51833a597a313e0af7b00ee9d39254ff8f0ec73e6104ab9e0ee91",
        versionProbeArgs: ["--version"], isCritical: false)

    public static let unsquashfs = ToolDescriptor(
        id: "unsquashfs", displayName: "SquashFS (unsquashfs)",
        binaryName: "unsquashfs", expectedVersion: "4.7.5",
        sha256: "c7f7f0467b66be9995baccc22be3e4488adf51d90583d2ed853a8f44a0c4e2c6",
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
                  Self.containsRealBinary(
                    at: resourceURL.appendingPathComponent("Binaries",
                                                            isDirectory: true)) {
            // Only trust the bundle copy when it actually holds
            // binaries. After `build_and_notarize.sh` restores the
            // `.txt` placeholders, a plain Xcode-run Debug app would
            // otherwise resolve every bundled tool as absent.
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

    /// Whether `directory` holds at least one non-`.txt` file — i.e.
    /// real staged binaries rather than the placeholders the build
    /// script restores after building.
    static func containsRealBinary(at directory: URL) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil) else {
            return false
        }
        return entries.contains { $0.pathExtension != "txt" }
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

    /// Locate all known tools. `probingVersion` defaults on for callers
    /// that display versions; presence-only callers (listing) pass
    /// `false` to skip one version-probe subprocess per tool.
    public func locateAll(probingVersion: Bool = true) -> [ToolDescriptor: InstalledTool] {
        var result: [ToolDescriptor: InstalledTool] = [:]
        for descriptor in ToolCatalog.all {
            if let tool = locate(descriptor, probingVersion: probingVersion) {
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
        // Check the POSIX mode bits via stat instead of access(X_OK):
        // under App Sandbox, access() denies X_OK for files outside
        // the appex's own bundle path (e.g. the host app's
        // Contents/Resources/Binaries) even when stat succeeds.
        var st = stat()
        // S_IFMT (0o170000) / S_IFREG (0o100000): regular file.
        guard stat(path, &st) == 0, (st.st_mode & 0o170000) == 0o100000,
              (st.st_mode & 0o111) != 0 else { return false }
        return true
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
