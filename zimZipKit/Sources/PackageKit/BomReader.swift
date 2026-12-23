import Foundation
import ArchiveKit

/// Minimal seam so the Bom reader can be tested without shelling out.
public protocol ProcessRunning: Sendable {
    func run(executable: String, arguments: [String],
             currentDirectory: String?, environment: [String: String]?,
             timeout: Duration?, standardInput: Data?,
             shouldCancel: @escaping @Sendable () -> Bool
    ) throws -> ProcessResult
}

extension ProcessRunner: ProcessRunning {}

/// One entry of a package's Bom file list — the canonical record of what
/// the payload installs, with the permissions and ownership the installer
/// will apply.
public struct BomEntry: Identifiable, Hashable, Sendable {
    /// Normalized payload-relative path (no leading "./", no trailing "/").
    public let path: String
    /// Full st_mode bits, including the file-type bits.
    public let mode: UInt32
    public let uid: Int
    public let gid: Int
    /// Payload size in bytes for files (0 for directories and symlinks).
    public let size: Int64
    /// For symlinks, the link target; nil otherwise.
    public let symlinkTarget: String?
    /// Modification time recorded in the Bom when the package was built.
    /// Optional: legacy listings and some containers do not carry one.
    public var modifiedAt: Date?

    public var id: String { path }

    public var isDirectory: Bool { Self.fileType(of: mode) == 0o040000 }
    public var isSymlink: Bool { Self.fileType(of: mode) == 0o120000 }
    public var isRegularFile: Bool { Self.fileType(of: mode) == 0o100000 }

    /// The low 12 permission bits as an `rwxr-xr-x`-style string.
    public var permissionString: String {
        var result = ""
        for shift in [6, 3, 0] {
            let triplet = Int((mode >> UInt32(shift)) & 0o7)
            result += triplet & 4 != 0 ? "r" : "-"
            result += triplet & 2 != 0 ? "w" : "-"
            result += triplet & 1 != 0 ? "x" : "-"
        }
        return result
    }

    static func fileType(of mode: UInt32) -> UInt32 { mode & 0o170000 }

    /// Normalizes a raw Bom path: strips "./" prefixes and trailing
    /// separators so "dir/" and "./dir" compare equal.
    static func normalize(_ raw: String) -> String {
        var path = raw
        while path.hasPrefix("./") { path.removeFirst(2) }
        if path == "." { return "" }
        while path.hasSuffix("/") && path.count > 1 { path.removeLast() }
        return path
    }
}

/// Reads a package Bom file into `BomEntry` records.
///
/// Two on-disk formats exist:
/// - the classic `070707` cpio-ASCII Bom, parsed natively here;
/// - the newer binary "BOMStore" container written by current pkgbuild
///   versions, which is parsed by shelling out to Apple's `lsbom`.
public enum BomReader {

    /// Reads `bomURL`, choosing the native or lsbom path by magic.
    public static func read(bomURL: URL,
                            runner: any ProcessRunning = ProcessRunner()) throws -> [BomEntry] {
        let data = try Data(contentsOf: bomURL)
        if data.starts(with: Data("070707".utf8)) {
            return try parseCpio(data)
        }
        // BOMStore and any other unknown container: let Apple's lsbom do it.
        let listing = try parseLsbomOutput(lsbomText(for: bomURL, runner: runner))
        // The default listing carries no dates; one `-p ft` pass adds them
        // (best-effort — a failed probe simply leaves modifiedAt nil).
        let modTimes = lsbomModTimes(for: bomURL, runner: runner)
        return listing.map { entry in
            var entry = entry
            if entry.modifiedAt == nil {
                entry.modifiedAt = modTimes[BomEntry.normalize(entry.path)]
            }
            return entry
        }
    }

    /// Runs `lsbom -p ft` (tab-separated path + epoch mtime) and returns
    /// the path → modification-time map. Directories have no recorded mtime
    /// and are absent from the map.
    static func lsbomModTimes(for bomURL: URL,
                              runner: any ProcessRunning) -> [String: Date] {
        guard let result = try? runner.run(executable: "/usr/bin/lsbom",
                                           arguments: ["-p", "ft", bomURL.path],
                                           currentDirectory: nil,
                                           environment: nil,
                                           timeout: .seconds(120),
                                           standardInput: nil,
                                           shouldCancel: { false }),
              result.succeeded else {
            return [:]
        }
        var times: [String: Date] = [:]
        for line in result.outputText.split(whereSeparator: \.isNewline)
        where !line.isEmpty {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { continue }
            let path = BomEntry.normalize(String(columns[0]))
            guard !path.isEmpty, let epoch = TimeInterval(columns[1]) else { continue }
            times[path] = Date(timeIntervalSince1970: epoch)
        }
        return times
    }

    /// Runs `/usr/bin/lsbom` and returns its default listing.
    static func lsbomText(for bomURL: URL,
                          runner: any ProcessRunning) throws -> String {
        let result = try runner.run(executable: "/usr/bin/lsbom",
                                    arguments: [bomURL.path],
                                    currentDirectory: nil,
                                    environment: nil,
                                    timeout: .seconds(120), standardInput: nil, shouldCancel: { false })
        guard result.succeeded else {
            throw PkgError.bomFailed(
                "lsbom exited with code \(result.exitCode): \(result.errorText)")
        }
        return result.outputText
    }

    // MARK: - Classic 070707 cpio-ASCII Bom

    /// Parses the classic `070707` ASCII cpio Bom format.
    ///
    /// Layout: the 6-byte magic, then whitespace-separated hex fields,
    /// then the NUL-terminated name, padded to an even total. Two field
    /// counts occur in the wild:
    /// - 13 fields (current): ino, mode, uid, gid, nlink, mtime, filesize,
    ///   devmajor, devminor, rdevmajor, rdevminor, namesize, checksum;
    /// - 9 fields (legacy): ino, mode, uid, gid, nlink, mtime, filesize,
    ///   namesize, checksum.
    ///
    /// For symlinks, the name field holds the link path followed by a
    /// second NUL-terminated string with the link target.
    public static func parseCpio(_ data: Data) throws -> [BomEntry] {
        let magic = Data("070707".utf8)
        guard data.starts(with: magic) else {
            throw PkgError.bomFailed("not a 070707 cpio archive")
        }

        var entries: [BomEntry] = []
        var index = data.startIndex + magic.count

        while index < data.endIndex {
            // Hex fields, separated by single spaces (or newlines). Stop when
            // the field list runs out — the 9-field legacy layout ends before
            // 13, and the name follows the last field.
            var fields: [UInt64] = []
            while fields.count < 13, index < data.endIndex {
                guard let (value, next) = readHexField(data, from: index) else {
                    break
                }
                fields.append(value)
                index = next
            }
            guard fields.count >= 9 else {
                throw PkgError.bomFailed("truncated header")
            }
            // The name follows a single space after the last field.
            if index < data.endIndex, data[index] == 0x20 { index += 1 }

            // namesize sits at index 11 in the 13-field layout and index 7
            // in the legacy 9-field layout.
            let namesize = Int(fields.count >= 13 ? fields[11] : fields[7])
            guard namesize > 0, index + namesize <= data.endIndex else {
                throw PkgError.bomFailed("bad name size")
            }

            let nameRange = index..<index + namesize
            let nameBytes = Array(data[nameRange])
            guard let zero = nameBytes.firstIndex(of: 0) else {
                throw PkgError.bomFailed("name is not NUL-terminated")
            }
            let path = String(decoding: nameBytes[nameBytes.startIndex..<zero],
                              as: UTF8.self)

            // Symlink targets ride along in the name field after the path.
            var target: String? = nil
            if fileType(of: UInt32(clamping: fields[1])) == 0o120000 {
                let tailStart = zero + 1
                if tailStart < namesize {
                    let tail = nameBytes[tailStart..<namesize]
                    let tailEnd = tail.firstIndex(of: 0) ?? tail.endIndex
                    target = String(decoding: tail[tail.startIndex..<tailEnd],
                                    as: UTF8.self)
                }
            }
            index += namesize

            // Pad the entry so the next header starts on an even offset.
            if (index - data.startIndex) % 2 == 1 { index += 1 }

            // Field 5 is the mtime (epoch seconds); 0 means "not recorded".
            let mtime = UInt64(clamping: fields[5])
            entries.append(BomEntry(path: BomEntry.normalize(path),
                                    mode: UInt32(clamping: fields[1]),
                                    uid: Int(fields[2]),
                                    gid: Int(fields[3]),
                                    size: Int64(clamping: fields[6]),
                                    symlinkTarget: target,
                                    modifiedAt: mtime > 0
                                        ? Date(timeIntervalSince1970: TimeInterval(mtime))
                                        : nil))
        }
        return entries
    }

    private static func fileType(of mode: UInt32) -> UInt32 { mode & 0o170000 }

    /// Reads one whitespace-separated hex field starting at `index`.
    /// Returns the value and the offset just past the field digits.
    private static func readHexField(_ data: Data,
                                     from index: Data.Index) -> (UInt64, Data.Index)? {
        var cursor = index
        while cursor < data.endIndex, data[cursor] == 0x20 || data[cursor] == 0x0A {
            cursor += 1
        }
        var value: UInt64 = 0
        var digits = 0
        while cursor < data.endIndex {
            let byte = data[cursor]
            let digit: UInt64
            switch byte {
            case 0x30...0x39: digit = UInt64(byte - 0x30)
            case 0x61...0x66: digit = UInt64(byte - 0x61 + 10)
            case 0x41...0x46: digit = UInt64(byte - 0x41 + 10)
            default: return digits > 0 ? (value, cursor) : nil
            }
            value = value &* 16 &+ digit
            digits += 1
            cursor += 1
        }
        return digits > 0 ? (value, cursor) : nil
    }

    // MARK: - lsbom output

    /// Parses the default `lsbom` listing. Each line is tab-separated:
    /// - directory: `path  mode  uid/gid`
    /// - file: `path  mode  uid/gid  size  checksum`
    /// - symlink: `path  mode  uid/gid  size  checksum  target`
    public static func parseLsbomOutput(_ text: String) throws -> [BomEntry] {
        var entries: [BomEntry] = []
        for line in text.split(whereSeparator: \.isNewline) where !line.isEmpty {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { continue }
            let path = BomEntry.normalize(String(columns[0]))
            guard !path.isEmpty else { continue }
            guard let mode = UInt32(String(columns[1]), radix: 8) else {
                throw PkgError.bomFailed("bad mode on line: \(line)")
            }
            let ownership = columns[2].split(separator: "/", maxSplits: 1)
            let uid = Int(ownership.first ?? "") ?? 0
            let gid = ownership.count > 1 ? Int(ownership[1]) ?? 0 : 0
            var size: Int64 = 0
            if columns.count >= 4 { size = Int64(columns[3]) ?? 0 }
            var target: String? = nil
            if columns.count >= 6 {
                // Everything from column 5 on is the link target; targets
                // with embedded tabs stay intact by rejoining.
                target = columns[5..<columns.count].joined(separator: "\t")
            }
            entries.append(BomEntry(path: path, mode: mode, uid: uid, gid: gid,
                                    size: size, symlinkTarget: target))
        }
        return entries
    }
}
