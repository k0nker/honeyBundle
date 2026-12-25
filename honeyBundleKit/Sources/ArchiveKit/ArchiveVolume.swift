import Foundation

/// Multi-volume ("split") archive support.
///
/// Volume naming schemes recognized:
/// - RAR parts: `name.part1.rar` … `name.partN.rar` (first volume is part1)
/// - Numeric suffixes: `name.7z.001` … / `name.zip.001` …
/// - Bare numeric suffixes: `name.001` … (7-Zip's default split naming)
/// - Split-marker suffixes: `name.split.001` …
/// - Part-numbered 7z/zip: `name.part1.7z` … / `name.part1.zip` …
/// - Bare parts: `name.part1` … (first volume is part1)
/// - Alpha splits: `name.aa` … `name.ab` … (first volume is `.aa`)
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
        /// `7zz` finds the remaining volumes as siblings.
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
    nonisolated(unsafe) private static let partNumberedPattern = /^(?i)(.*)\.part\d+\.(7z|zip)$/
    nonisolated(unsafe) private static let splitPattern = /^(?i)(.*)\.split\.(\d{3})$/
    nonisolated(unsafe) private static let bareNumericPattern = /^(?i)(.*)\.(\d{3})$/
    nonisolated(unsafe) private static let barePartPattern = /^(?i)(.*)\.part(\d+)$/
    nonisolated(unsafe) private static let alphaPattern = /^(?i)(.*)\.([a-z]{2})$/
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
        if let match = name.firstMatch(of: partNumberedPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: splitPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        // Bare `.001` only: a 3-digit final component. `.zNN` is handled
        // by winZipPattern below, and single digits (`.1`) never match.
        if let match = name.firstMatch(of: bareNumericPattern),
           !match.output.1.isEmpty,
           String(match.output.2).count == 3 {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: winZipPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: barePartPattern),
           !match.output.1.isEmpty {
            return String(match.output.1)
        }
        if let match = name.firstMatch(of: alphaPattern),
           !match.output.1.isEmpty,
           Self.isAlphaSuffix(String(match.output.2)) {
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

        // Part-numbered 7z/zip: <base>.part<N>.7z / .zip (RAR's scheme
        // generalized; 7-Zip reads the first volume's local headers).
        if let match = fileName.firstMatch(of: Self.partNumberedPattern) {
            let ext = String(match.output.2.lowercased())
            let pattern = ext == "7z"
                ? /(?i)\.part(\d+)\.7z$/ : /(?i)\.part(\d+)\.zip$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                name.firstMatch(of: pattern)
                    .flatMap { Int($0.output.1) }
            }
            guard !numbers.isEmpty else { return nil }
            let format: ArchiveFormat = ext == "7z" ? .sevenZip : .zip
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: format) { base, n in
                "\(base).part\(n).\(ext)"
            }
        }

        // Split-marker sets: <base>.split.<NNN> (7-Zip reads the first
        // volume; continuation volumes follow the same numbering).
        if fileName.firstMatch(of: Self.splitPattern) != nil {
            let pattern = /(?i)\.split\.(\d{3})$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                name.firstMatch(of: pattern)
                    .flatMap { Int($0.output.1) }
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .sevenZip) { base, n in
                "\(base).split.\(String(n).leftPadded(toLength: 3, withPad: "0"))"
            }
        }

        // Bare numeric sets: <base>.001 … (7-Zip's default split naming
        // for 7z/zip). The format is 7-Zip's; the extension carries no
        // format hint, so the scan decides by first-volume presence.
        if fileName.firstMatch(of: Self.bareNumericPattern) != nil,
           !lower.hasSuffix(".zip"),
           !lower.hasSuffix(".7z") {
            let pattern = /^(?i)(.*)\.(\d{3})$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                guard let m = name.firstMatch(of: pattern),
                      String(m.output.1) == base else { return nil }
                return Int(String(m.output.2))
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .sevenZip) { base, n in
                "\(base).\(String(n).leftPadded(toLength: 3, withPad: "0"))"
            }
        }

        // Bare parts: <base>.part<N> (first volume is part1; tools read
        // the first volume's local headers, so the set reports as .zip).
        if fileName.firstMatch(of: Self.barePartPattern) != nil {
            let pattern = /^(?i)(.*)\.part(\d+)$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                guard let m = name.firstMatch(of: pattern),
                      String(m.output.1) == base else { return nil }
                return Int(String(m.output.2))
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .zip) { base, n in
                "\(base).part\(n)"
            }
        }

        // Alpha splits: <base>.aa … .ab … (first volume is .aa; same
        // local-header reading as bare parts, so the set reports as .zip).
        if fileName.firstMatch(of: Self.alphaPattern) != nil {
            let pattern = /^(?i)(.*)\.([a-z]{2})$/
            let numbers = volumeNumbers(base: base, directory: directory) { name in
                guard let m = name.firstMatch(of: pattern),
                      String(m.output.1) == base,
                      Self.isAlphaSuffix(String(m.output.2)) else { return nil }
                return Self.alphaNumber(String(m.output.2))
            }
            guard !numbers.isEmpty else { return nil }
            return makeSet(base: base, directory: directory,
                           numbers: numbers, format: .zip) { base, n in
                "\(base).\(Self.alphaName(n))"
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

    /// Split parts of a `-v` create sitting beside `baseURL`: files named
    /// `<base>.<NNN>` (exactly three digits), sorted by number. A split
    /// create leaves only `.001` parts beside the base name — the base
    /// itself never exists. Empty when no split parts sit beside `baseURL`.
    public static func splitParts(of baseURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
                at: baseURL.deletingLastPathComponent(),
                includingPropertiesForKeys: nil) else { return [] }
        let base = baseURL.lastPathComponent
        var parts: [(Int, URL)] = []
        for url in contents {
            let name = url.lastPathComponent
            guard name.hasPrefix(base + ".") else { continue }
            let suffix = String(name.dropFirst(base.count + 1))
            guard suffix.count == 3,
                  suffix.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let n = Int(suffix) else { continue }
            parts.append((n, url))
        }
        return parts.sorted { $0.0 < $1.0 }.map(\.1)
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

    /// Two-letter suffixes that are real archive extensions, not alpha
    /// volume markers (`pack.tar.gz` is a tar variant, not volume `gz`).
    private static let realTwoLetterExtensions: Set<String> =
        ["gz", "xz", "br", "ar"]

    private static func isAlphaSuffix(_ suffix: String) -> Bool {
        suffix.count == 2
            && suffix.lowercased().allSatisfy { $0 >= "a" && $0 <= "z" }
            && !realTwoLetterExtensions.contains(suffix.lowercased())
    }

    /// `aa` → 1, `ab` → 2, …, `az` → 26, `ba` → 27, …, `zz` → 702.
    private static func alphaNumber(_ suffix: String) -> Int? {
        guard suffix.count == 2 else { return nil }
        let chars = Array(suffix.lowercased())
        guard chars.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { return nil }
        return (Int(chars[0].asciiValue! - 97) * 26
                + Int(chars[1].asciiValue! - 97)) + 1
    }

    /// Inverse of `alphaNumber`.
    private static func alphaName(_ n: Int) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        let idx = n - 1
        return String(letters[idx / 26]) + String(letters[idx % 26])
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