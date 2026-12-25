import Foundation
import ArchiveKit

/// One capability a tool has with respect to an archive format.
public struct ArchiveOperation: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Enumerate entries (list contents).
    public static let list = ArchiveOperation(rawValue: 1 << 0)
    /// Extract entries out of an archive.
    public static let extract = ArchiveOperation(rawValue: 1 << 1)
    /// Create a new archive of the format.
    public static let create = ArchiveOperation(rawValue: 1 << 2)
    /// Modify an existing archive (add/remove/update entries).
    public static let modify = ArchiveOperation(rawValue: 1 << 3)
    /// Test archive integrity without extracting.
    public static let test = ArchiveOperation(rawValue: 1 << 4)
}

/// Declarative capability table: which operations each tool supports for
/// each format, and the user-facing summary of that set.
///
/// This is the single source of truth for the Tools pane's Capability
/// column and the seed for the options schemas (plan W2/W5). Seeded from
/// the man-dump-verified Master Format Matrix
/// (`_NonRepoFiles/_Planning/capability-matrix.md`, §6 verification log).
///
/// Lookups are total: any (format, tool) pair returns *something* — an
/// empty set when the pairing is unknown, so the UI can render "—".
public enum ArchiveCapabilities {

    /// Operations `toolID` supports for `format`.
    public static func operations(for format: ArchiveFormat,
                                  toolID: String) -> ArchiveOperation {
        guard let entry = table[format]?[toolID] else { return [] }
        return entry.operations
    }

    /// User-facing capability summary for the Tools pane, e.g.
    /// "List, extract, create, modify, test" or "Compress, decompress, test".
    public static func summary(for format: ArchiveFormat,
                               toolID: String) -> String {
        if let custom = table[format]?[toolID]?.customSummary {
            return custom
        }
        let ops = operations(for: format, toolID: toolID)
        guard !ops.isEmpty else { return "" }
        // Single-file compression streams talk about compressing and
        // decompressing, not listing and extracting.
        if !format.isContainer {
            var parts: [String] = []
            if ops.contains(.create) { parts.append("Compress") }
            if ops.contains(.extract) { parts.append("decompress") }
            if ops.contains(.test) { parts.append("test") }
            if ops.contains(.modify) { parts.append("modify") }
            return parts.joined(separator: ", ")
        }
        var parts: [String] = []
        if ops.contains(.list) { parts.append("List") }
        if ops.contains(.extract) { parts.append("extract") }
        if ops.contains(.create) { parts.append("create") }
        if ops.contains(.modify) { parts.append("modify") }
        if ops.contains(.test) { parts.append("test") }
        return parts.joined(separator: ", ")
    }

    // MARK: - Table

    private struct Entry {
        let operations: ArchiveOperation
        /// Overrides the generated summary when the ops vocabulary does
        /// not fit the tool (e.g. `pkgutil`'s expand/flatten model).
        let customSummary: String?
        init(_ ops: ArchiveOperation, customSummary: String? = nil) {
            self.operations = ops
            self.customSummary = customSummary
        }
    }

    private static let allOps: ArchiveOperation =
        [.list, .extract, .create, .modify, .test]
    private static let readOps: ArchiveOperation = [.list, .extract]
    private static let listExtractTest: ArchiveOperation = [.list, .extract, .test]

    private static let table: [ArchiveFormat: [String: Entry]] = {
        var t: [ArchiveFormat: [String: Entry]] = [:]

        // Container formats readable/writable through 7-Zip natively.
        t[.sevenZip] = [
            "7z": Entry(allOps),
            "libarchive": Entry([.list, .extract, .create, .modify, .test])
        ]
        t[.zip] = [
            "7z": Entry(allOps),
            "libarchive": Entry(allOps),
            // ditto -c -k creates PKZip, -x extracts; metadata-preserving.
            "ditto": Entry([.list, .extract, .create],
                           customSummary: "List, extract, create, preserve metadata"),
            // Info-ZIP zip: create/update/freshen/delete/test. Listing and
            // extraction are unzip's job, not zip's.
            "zip": Entry([.create, .modify, .test]),
            "unzip": Entry(listExtractTest),
        ]

        // tar: bsdtar lists/extracts/creates/appends/updates and tests (-T).
        for f in [ArchiveFormat.tar, .tarGz, .tarBz2, .tarXz, .tarZst] {
            t[f] = [
                "libarchive": Entry(allOps),
                "tar": Entry(allOps),
                // 7-Zip sees through the compression layer for reading but
                // cannot rebuild tar variants in one step.
                "7z": Entry(readOps),
            ]
        }

        // Plain tar: 7-Zip can create and update tar archives directly.
        t[.tar]?["7z"] = Entry([.list, .extract, .create, .modify, .test])

        // 7-Zip extension aliases: read-only through 7-Zip; creation is
        // always routed to the format's own tool by the tools(for:) table.
        t[.sevenZipAlias] = [
            "7z": Entry(readOps),
            "libarchive": Entry(readOps),
        ]

        t[.cab] = [
            "libarchive": Entry([.list, .extract, .test]),
            "7z": Entry(listExtractTest),
        ]

        t[.iso] = [
            "xorriso": Entry(allOps),
            // 7zz reads ISO/UDF (-tiso/-tudf); it cannot write ISO and
            // is only reached as a reader when xorriso is not installed.
            "7z": Entry([.list, .extract]),
        ]

        t[.diskImage] = [
            // Matrix row 16: 7zz-only, limited filesystem-dependent access.
            "7z": Entry([.list, .extract]),
        ]

        t[.rar] = [
            "7z": Entry(listExtractTest),
            "libarchive": Entry([.list, .extract, .test]),
        ]

        // Compression streams: decompress (x) / compress (c) / test.
        let streamOps: ArchiveOperation = [.extract, .create]
        t[.gzip] = [
            "gzip": Entry([.extract, .create, .test]),
            "pigz": Entry([.extract, .create, .test]),
            "bsdcat": Entry([.extract]),
            "7z": Entry(streamOps),
        ]
        t[.bzip2] = [
            "bzip2": Entry([.extract, .create, .test]),
            "pbzip2": Entry(streamOps),
            "bsdcat": Entry([.extract]),
            "7z": Entry(streamOps),
        ]
        for f in [ArchiveFormat.xz, .lzma] {
            t[f] = [
                "xz": Entry([.extract, .create, .test]),
                "bsdcat": Entry([.extract]),
                "7z": Entry(streamOps),
            ]
        }
        t[.zstd] = [
            "zstd": Entry([.extract, .create, .test]),
            "bsdcat": Entry([.extract]),
            "7z": Entry(streamOps),
        ]
        t[.brotli] = [
            "brotli": Entry([.extract, .create, .test]),
            "7z": Entry(streamOps),
        ]

        // Apple package formats — explicitly-openable, packages-wave scope.
        t[.pkg] = [
            "pkgutil": Entry([], customSummary: "List, expand, flatten"),
            "7z": Entry([.list, .extract]),
        ]
        t[.aar] = [
            // `aa append` is unreliable (path-normalization failures), so
            // modifying an .aar always goes through the rebuild path.
            "aa": Entry([.list, .extract, .create, .test],
                        customSummary: "List, extract, create, verify"),
        ]

        t[.wim] = [
            // 7-Zip packs and unpacks WIM directly (-twim); no NTFS
            // ACLs, reparse points, or bootable-image flags.
            "7z": Entry([.list, .extract, .create, .test]),
        ]
        t[.squashfs] = [
            // Matrix row 21: no modify (mksquashfs cannot update in place).
            "mksquashfs": Entry([.list, .extract, .create, .test]),
            "7z": Entry(listExtractTest),
        ]
        t[.cpio] = [
            "cpio": Entry([.list, .extract, .create, .modify]),
            "libarchive": Entry([.list, .extract, .create, .modify, .test]),
            "tar": Entry([.list, .extract, .create, .modify, .test]),
        ]
        t[.rpm] = [
            "cpio": Entry([.extract]),
            "libarchive": Entry([.list, .extract, .test]),
            "tar": Entry([.list, .extract, .test]),
            "7z": Entry(listExtractTest),
        ]
        t[.arDeb] = [
            // /usr/bin/ar has -t -x -r -d -m but no integrity test.
            "ar": Entry([.list, .extract, .create, .modify]),
            "libarchive": Entry([.list, .extract, .create, .modify, .test]),
            "tar": Entry([.list, .extract, .create, .modify, .test]),
            "7z": Entry(listExtractTest),
        ]

        // Virtual disks and installer containers: 7-Zip read fallback only.
        for f in [ArchiveFormat.vhd, .vhdx, .qcow, .qcow2, .vmdk, .vdi,
                  .msi, .msp, .nsis] {
            t[f] = ["7z": Entry(listExtractTest)]
        }


        return t
    }()
}