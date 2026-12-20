import Foundation

/// Multi-volume ("split") archive support.
///
/// Volume naming schemes recognized:
/// - RAR parts: `name.part1.rar` … `name.partN.rar` (first volume is part1)
/// - Numeric suffixes: `name.7z.001` … / `name.zip.001` …
/// - WinZip splits: `name.z01` … `name.zNN` followed by `name.zip`
///
/// The volume count is not encoded in the names, so sibling files in the
/// archive's directory are scanned to size the set. When a volume inside
/// the run is absent, `missingVolumes` lists it so callers can surface a
/// clear error instead of letting the tool fail cryptically.
public enum ArchiveVolume {

    /// A detected multi-volume set anchored at its first volume.
    public struct VolumeSet: Sendable, Equatable {
        /// The first volume — the only file that must be handed to tools;
        /// `unar`/`7z` find the remaining volumes as siblings.
        public let firstVolumeURL: URL
        /// Format of the set (RAR parts → `.rar`, `.7z.001` → `.sevenZip`,
        /// `.zip.001`/`.z01` → `.zip`).
        public let format: ArchiveFormat
        /// Names of volumes expected inside the run but not present on disk.
        public let missingVolumes: [String]
    }

    /// The base name shared by all volumes of a file name, or nil when the
    /// name carries no volume marker. `movie.part2.rar` → `movie`;
    /// `bundle.7z.003` → `bundle`; `disk.z02` → `disk`.
    // Inline `(?i)` flag: this toolchain does not parse trailing-flag
    // bare regex literals (`/.../i`) or the `RegExp(_:options:)` builder.
    // `nonisolated(unsafe)`: `Regex` isn't Sendable, but the compiled
    // pattern is immutable after construction.
    nonisolated(unsafe) private static let partRarPattern = /^(?i)(.*)\.part\d+\.rar$/
    nonisolated(unsafe) private static let numericSuffixPattern = /^(?i)(.*)\.(7z|zip)\.\d{3}$/
    nonisolated(unsafe) private static let winZipPattern = /^(?i)(.*)\.z\d{2}$/

    public static func baseName(ofFile fileName: String) -> String? {
        let name = (fileName as NSString).lastPathComponent
        if let match = name.firstMatch(of: partRarPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: numericSuffixPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: winZipPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        return nil
    }

    /// Detect the volume set `url` belongs to, or nil when the file is a
    /// plain (non-volume) archive.
    public static func detect(url: URL) -> VolumeSet? {
        let fileName = url.lastPathComponent
        let lower = fileName.lowercased()
        // The WinZip set's final volume is a plain `.zip`, which carries no
        // volume marker for `baseName`; derive its base here so the
        // sibling scan below can run.
        let base: String?
        if let matched = baseName(ofFile: fileName) {
            base = matched
        } else if lower.hasSuffix(".zip"), fileName.count > 4 {
            base = String(fileName.dropLast(4))
        } else {
            return nil
        }
        guard let base else { return nil }
        let directory = url.deletingLastPathComponent()

        // RAR parts: <base>.part<N>.rar
        // (baseName matched, so a `.rar` name can only be the part pattern.)
        if lower.hasSuffix(".rar") {
            let pattern = /(?i)\.part(\d+)\.rar$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                name.firstMatch(of: pattern)
                    .flatMap { Int($0.output.1) }
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .rar) { base, n in
                "\(base).part\(n).rar"
            }
        }

        // Numeric-suffix sets: <base>.<7z|zip>.<NNN>
        if let match = fileName.firstMatch(of: Self.numericSuffixPattern) {
            let ext = String(match.output.2.lowercased())
            let pattern = ext == "7z"
                ? /(?i)\.7z\.(\d{3})$/
                : /(?i)\.zip\.(\d{3})$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                name.firstMatch(of: pattern)
                    .flatMap { Int($0.output.1) }
            }
            guard !numbers.isEmpty else { return nil }
            let format: ArchiveFormat = ext == "7z" ? .sevenZip : .zip
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: format) { base, n in
                "\(base).\(ext).\(String(n).leftPadded(toLength: 3, withPad: "0"))"
            }
        }

        // WinZip: the set's final volume is the plain `.zip`; the first
        // volume is the lowest `.zNN` present (z01 normally). Triggered by
        // either a `.zNN` name or a `.zip` with `.zNN` siblings.
        let zPattern = /(?i)\.z\d{2}$/
        let isZPart = lower.hasSuffix(".zip")
            ? hasSibling(base: base, directory: directory) { name in
                name.firstMatch(of: zPattern) != nil
              }
            : fileName.firstMatch(of: zPattern) != nil
        if isZPart {
            let zNumPattern = /(?i)\.z(\d{2})$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                name.firstMatch(of: zNumPattern)
                    .flatMap { Int($0.output.1) }
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .zip) { base, n in
                "\(base).z\(String(n).leftPadded(toLength: 2, withPad: "0"))"
            }
        }

        return nil
    }

    /// The URL callers should operate on for `url`: the set's first volume
    /// when `url` is any member of a multi-volume set, otherwise `url`.
    public static func canonicalFirstURL(for url: URL) -> URL {
        detect(url: url)?.firstVolumeURL ?? url
    }

    // MARK: - Internals

    private static func makeSet(base: String, directory: URL,
                                numbers: [Int], format: ArchiveFormat,
                                nameFor: (String, Int) -> String) -> VolumeSet {
        let highest = numbers.max() ?? 1
        let present = Set(numbers)
        let missing = (1...highest).filter { !present.contains($0) }
            .map { nameFor(base, $0) }
        let firstURL = directory.appendingPathComponent(nameFor(base, 1))
        return VolumeSet(firstVolumeURL: firstURL, format: format,
                         missingVolumes: missing)
    }

    /// Volume numbers present in `directory` for `base`, per `numberIn`.
    private static func volumeNumbers(base: String, directory: URL,
                                      numberIn: (String) -> Int?) -> [Int] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) else { return [] }
        let prefix = base.lowercased() + "."
        var numbers: Set<Int> = []
        for candidate in contents {
            let name = candidate.lastPathComponent
            guard name.lowercased().hasPrefix(prefix) else { continue }
            if let n = numberIn(name), n > 0 { numbers.insert(n) }
        }
        return numbers.sorted()
    }

    private static func hasSibling(base: String, directory: URL,
                                   matches: (String) -> Bool) -> Bool {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) else { return false }
        let prefix = base.lowercased() + "."
        return contents.contains {
            let name = $0.lastPathComponent
            return name.lowercased().hasPrefix(prefix) && matches(name)
        }
    }
}

private extension String {
    /// Zero-pads on the left to `length`.
    func leftPadded(toLength length: Int, withPad pad: Character) -> String {
        count >= length ? self
            : String(repeating: String(pad), count: length - count) + self
    }
}