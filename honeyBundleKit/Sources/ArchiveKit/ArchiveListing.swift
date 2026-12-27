import Foundation

/// One entry inside an archive listing.
public struct ArchiveEntry: Sendable, Hashable, Identifiable {
    /// Slash-separated relative path as reported by the listing tool.
    public let path: String
    /// Uncompressed size in bytes; -1 when unknown (e.g. `unzip -l`).
    public let uncompressedSize: Int64
    /// Compressed (packed) size in bytes; -1 when unknown or not applicable.
    public let compressedSize: Int64
    /// Last-modified timestamp when the tool reported one.
    public let modified: Date?
    public let isDirectory: Bool

    /// True when the entry is stored encrypted (7-Zip reporting).
    public let isEncrypted: Bool

    public init(path: String,
                uncompressedSize: Int64 = -1,
                compressedSize: Int64 = -1,
                modified: Date? = nil,
                isDirectory: Bool = false,
                isEncrypted: Bool = false) {
        self.path = path
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
        self.modified = modified
        self.isDirectory = isDirectory
        self.isEncrypted = isEncrypted
    }

    public var id: String { path }

    /// Final path component.
    public var name: String {
        (path as NSString).lastPathComponent
    }

    /// Number of path components minus one (0 = archive root).
    public var depth: Int {
        max(path.split(separator: "/", omittingEmptySubsequences: true).count - 1, 0)
    }
}

/// A parsed listing of an archive's contents.
public struct ArchiveListing: Sendable, Equatable {
    public let format: ArchiveFormat
    public let entries: [ArchiveEntry]
    /// True when the tool reported any encrypted entry or an encrypted header.
    public let hasEncryptedContent: Bool
    /// Absolute path of the tool that produced the listing.
    public let toolPath: String
    /// Size of the archive file(s) on disk; -1 when unknown. Used as the
    /// compressed total for formats whose tools report no per-entry packed
    /// size (tarballs, RAR via 7zz, standalone compression streams).
    public let archiveSizeOnDisk: Int64
    /// Raw `7z l -slt` output when the listing came from 7-Zip, so the
    /// caller can parse settings facts from the same pass instead of
    /// listing again. Nil for every other backend.
    public let sevenZipListOutput: String?
    /// Settings facts accumulated while parsing that same `7z l -slt`
    /// output, so callers read the codec/solid/encryption facts without
    /// re-splitting the output. Nil for every other backend.
    public let appliedFacts: AppliedArchiveFacts?

    public init(format: ArchiveFormat,
                entries: [ArchiveEntry],
                hasEncryptedContent: Bool = false,
                toolPath: String,
                archiveSizeOnDisk: Int64 = -1,
                sevenZipListOutput: String? = nil,
                appliedFacts: AppliedArchiveFacts? = nil) {
        self.format = format
        self.entries = entries
        self.hasEncryptedContent = hasEncryptedContent
        self.toolPath = toolPath
        self.archiveSizeOnDisk = archiveSizeOnDisk
        self.sevenZipListOutput = sevenZipListOutput
        self.appliedFacts = appliedFacts
    }

    public var totalUncompressedSize: Int64 {
        entries.filter { !$0.isDirectory }
            .map { max($0.uncompressedSize, 0) }
            .reduce(0, +)
    }

    /// Total compressed size.
    ///
    /// Per-file containers (zip, 7z) report a packed size per entry, so the
    /// sum of those is the most informative figure. Formats that cannot
    /// attribute compression per file (tar + xz/gzip/zstd wrappers, RAR)
    /// fall back to the archive's size on disk, which is exactly what the
    /// whole-file compression layer produced. -1 when neither is known.
    public var totalCompressedSize: Int64 {
        let packedSizes = entries.filter { !$0.isDirectory && $0.compressedSize >= 0 }
            .map(\.compressedSize)
        if !packedSizes.isEmpty {
            return packedSizes.reduce(0, +)
        }
        return archiveSizeOnDisk
    }
}

/// Errors from listing an archive.
public enum ArchiveListError: Error, LocalizedError, Equatable {
    /// The format was not recognized.
    case unsupportedFormat(String)
    /// No installed tool can list this format.
    case missingTool(String)
    /// The listing tool exited non-zero.
    case toolFailed(tool: String, exitCode: Int32, message: String)
    /// The file could not be read.
    case unreadable(String)
    /// A multi-volume set is incomplete — sibling volumes are missing.
    case incompleteVolumeSet(archive: String, missing: [String])

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let name):
            return "Unsupported archive format: \(name)"
        case .missingTool(let format):
            return "No installed tool can read \(format) archives. Please reinstall honeyBundle from: https://github.com/k0nker/honeyBundle/releases"
        case .toolFailed(let tool, let code, let message):
            let trimmed = message.isEmpty ? "no details" : message
            return "\(tool) failed (exit \(code)): \(trimmed)"
        case .unreadable(let path):
            return "Could not read \(path)"
        case .incompleteVolumeSet(let archive, let missing):
            return "“\(archive)” is split across multiple volumes, but "
                + "these volumes are missing: \(missing.joined(separator: ", ")). "
                + "Put all the volumes in the same folder and try again."
        }
    }
}