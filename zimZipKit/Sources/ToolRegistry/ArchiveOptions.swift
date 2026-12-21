import Foundation
import ArchiveKit

// MARK: - Option keys

/// The option vocabulary shared by every writer tool. A format×tool pair
/// exposes a subset of these (see `OptionSchema`); an option a binary does
/// not support is never shown (plan decision D6).
public enum ToolOptionKey: String, Sendable, Hashable, CaseIterable {
    case compressionLevel
    case compressionMethod
    case solid
    case headerEncryption
    case encryptionMethod
    case dictionarySize
    case volumeSize
    case sfx
    case storeSymlinks
    case storeNTFSTimes
    case updateMode
    case password
    case threads
    case keepOriginal
    case recurse
    case junkPaths
    case excludedPaths
    case tarFormat
    case blockSize
    case tarOwner
    case tarGroup
    case symlinks
    case isoVolumeID
    case isoVolumeSetID
    case isoSystemID
    case isoPublisherID
    case isoApplicationID
    case isoPreparerID
    case isoCopyrightFile
    case isoAbstractFile
    case isoBiblioFile
    case isoLevel
    case isoCharacterSet
    case isoUID
    case isoGID
    case isoPadding
    case joliet
    case rockRidge
    case hfsPlus
    case acl
    case xattr
    case zisofs
    case bootImage
    case bootEmulation
    case bootLoadSize
    case bootInfoTable
    case bootSystemArea
    case partitionTable
    case compressionAlgorithm
    case wimBoot
    case wimSolid
    case wimVerify
    case wimUnixData
    case squashfsFragments
    case squashfsXattrs
    case squashfsExports
}

// MARK: - Descriptors

/// A user-facing option offered by one format×tool pair.
public struct ToolOption: Sendable, Hashable, Identifiable {
    public var id: ToolOptionKey { key }

    public let key: ToolOptionKey
    public let label: String
    /// Optional explanatory footnote (e.g. ZipCrypto weakness warning).
    public let hint: String?
    public let control: Control

    public enum Control: Sendable, Hashable {
        /// Integer stepper with an inclusive range (compression level,
        /// thread count, 512-byte-record block size).
        case level(Int, Int)
        case toggle
        /// Password entry; kept in memory only, never persisted.
        case secureText
        /// Fixed choice list (encryption method, tar format, algorithm).
        case menu([String])
        /// Single-line free text (ISO volume identifier).
        case text
        /// Byte-denominated size picker (dictionary, volume).
        case byteSizes([Int64])
        /// Free-form list of exclude patterns.
        case pathList
    }

    public init(key: ToolOptionKey,
                label: String,
                hint: String? = nil,
                control: Control) {
        self.key = key
        self.label = label
        self.hint = hint
        self.control = control
    }
}

// MARK: - Values

/// User-selected option values. `nil` means "tool default" — the binary's
/// own default is what runs when the value is absent, so a fresh
/// `OperationOptions()` is always a valid, default invocation.
///
/// Value semantics give free dirty-checking: the Options pane compares the
/// live struct against the baseline (defaults for a new archive, or the
/// queried/last-applied values for an existing one).
public struct OperationOptions: Sendable, Equatable {
    public var compressionLevel: Int?
    public var compressionMethod: String?
    public var solid: Bool?
    public var headerEncryption: Bool?
    public var encryptionMethod: String?
    public var dictionarySize: Int64?
    public var volumeSize: Int64?
    public var sfx: Bool?
    public var storeSymlinks: Bool?
    public var storeNTFSTimes: Bool?
    public var updateMode: String?
    /// In memory only. Never written to settings, defaults, or disk.
    public var password: String?
    public var threads: Int?
    /// App-level: delete the source file after a successful in-place
    /// stream compression. Stream creation always compresses via `-c` to
    /// a new file, so this is never a tool flag.
    public var keepOriginal: Bool?
    public var recurse: Bool?
    public var junkPaths: Bool?
    public var excludedPaths: [String]
    public var tarFormat: String?
    /// tar block size in 512-byte records.
    public var blockSize: Int?
    public var tarOwner: String?
    public var tarGroup: String?
    public var symlinks: Bool?
    /// ISO 9660 volume identifier (xorriso `-volid`).
    public var isoVolumeID: String?
    public var isoVolumeSetID: String?
    public var isoSystemID: String?
    public var isoPublisherID: String?
    public var isoApplicationID: String?
    public var isoPreparerID: String?
    public var isoCopyrightFile: String?
    public var isoAbstractFile: String?
    public var isoBiblioFile: String?
    public var isoLevel: String?
    public var isoCharacterSet: String?
    public var isoUID: Int?
    public var isoGID: Int?
    public var isoPadding: Int64?
    /// Enable the Joliet filename extension on ISOs (xorriso `-joliet`).
    public var joliet: Bool?
    public var rockRidge: Bool?
    public var hfsPlus: Bool?
    public var acl: Bool?
    public var xattr: Bool?
    public var zisofs: Bool?
    public var bootImage: String?
    public var bootEmulation: String?
    public var bootLoadSize: Int64?
    public var bootInfoTable: Bool?
    public var bootSystemArea: String?
    public var partitionTable: Bool?
    /// Container compression algorithm name, passed through verbatim
    /// (`aa -a`, mksquashfs `-comp`, wimlib `--compress`).
    public var compressionAlgorithm: String?
    public var wimBoot: Bool?
    public var wimSolid: Bool?
    public var wimVerify: Bool?
    public var wimUnixData: Bool?
    public var squashfsFragments: Bool?
    public var squashfsXattrs: Bool?
    public var squashfsExports: Bool?

    public init(compressionLevel: Int? = nil,
                compressionMethod: String? = nil,
                solid: Bool? = nil,
                headerEncryption: Bool? = nil,
                encryptionMethod: String? = nil,
                dictionarySize: Int64? = nil,
                volumeSize: Int64? = nil,
                sfx: Bool? = nil,
                storeSymlinks: Bool? = nil,
                storeNTFSTimes: Bool? = nil,
                updateMode: String? = nil,
                password: String? = nil,
                threads: Int? = nil,
                keepOriginal: Bool? = nil,
                recurse: Bool? = nil,
                junkPaths: Bool? = nil,
                excludedPaths: [String] = [],
                tarFormat: String? = nil,
                blockSize: Int? = nil,
                tarOwner: String? = nil,
                tarGroup: String? = nil,
                symlinks: Bool? = nil,
                isoVolumeID: String? = nil,
                isoVolumeSetID: String? = nil,
                isoSystemID: String? = nil,
                isoPublisherID: String? = nil,
                isoApplicationID: String? = nil,
                isoPreparerID: String? = nil,
                isoCopyrightFile: String? = nil,
                isoAbstractFile: String? = nil,
                isoBiblioFile: String? = nil,
                isoLevel: String? = nil,
                isoCharacterSet: String? = nil,
                isoUID: Int? = nil,
                isoGID: Int? = nil,
                isoPadding: Int64? = nil,
                joliet: Bool? = nil,
                rockRidge: Bool? = nil,
                hfsPlus: Bool? = nil,
                acl: Bool? = nil,
                xattr: Bool? = nil,
                zisofs: Bool? = nil,
                bootImage: String? = nil,
                bootEmulation: String? = nil,
                bootLoadSize: Int64? = nil,
                bootInfoTable: Bool? = nil,
                bootSystemArea: String? = nil,
                partitionTable: Bool? = nil,
                compressionAlgorithm: String? = nil,
                wimBoot: Bool? = nil,
                wimSolid: Bool? = nil,
                wimVerify: Bool? = nil,
                wimUnixData: Bool? = nil,
                squashfsFragments: Bool? = nil,
                squashfsXattrs: Bool? = nil,
                squashfsExports: Bool? = nil) {
        self.compressionLevel = compressionLevel
        self.compressionMethod = compressionMethod
        self.solid = solid
        self.headerEncryption = headerEncryption
        self.encryptionMethod = encryptionMethod
        self.dictionarySize = dictionarySize
        self.volumeSize = volumeSize
        self.sfx = sfx
        self.storeSymlinks = storeSymlinks
        self.storeNTFSTimes = storeNTFSTimes
        self.updateMode = updateMode
        self.password = password
        self.threads = threads
        self.keepOriginal = keepOriginal
        self.recurse = recurse
        self.junkPaths = junkPaths
        self.excludedPaths = excludedPaths
        self.tarFormat = tarFormat
        self.blockSize = blockSize
        self.tarOwner = tarOwner
        self.tarGroup = tarGroup
        self.symlinks = symlinks
        self.isoVolumeID = isoVolumeID
        self.isoVolumeSetID = isoVolumeSetID
        self.isoSystemID = isoSystemID
        self.isoPublisherID = isoPublisherID
        self.isoApplicationID = isoApplicationID
        self.isoPreparerID = isoPreparerID
        self.isoCopyrightFile = isoCopyrightFile
        self.isoAbstractFile = isoAbstractFile
        self.isoBiblioFile = isoBiblioFile
        self.isoLevel = isoLevel
        self.isoCharacterSet = isoCharacterSet
        self.isoUID = isoUID
        self.isoGID = isoGID
        self.isoPadding = isoPadding
        self.joliet = joliet
        self.rockRidge = rockRidge
        self.hfsPlus = hfsPlus
        self.acl = acl
        self.xattr = xattr
        self.zisofs = zisofs
        self.bootImage = bootImage
        self.bootEmulation = bootEmulation
        self.bootLoadSize = bootLoadSize
        self.bootInfoTable = bootInfoTable
        self.bootSystemArea = bootSystemArea
        self.partitionTable = partitionTable
        self.compressionAlgorithm = compressionAlgorithm
        self.wimBoot = wimBoot
        self.wimSolid = wimSolid
        self.wimVerify = wimVerify
        self.wimUnixData = wimUnixData
        self.squashfsFragments = squashfsFragments
        self.squashfsXattrs = squashfsXattrs
        self.squashfsExports = squashfsExports
    }

    /// True when every field is nil/empty — the tool-default invocation.
    public var isDefault: Bool {
        self == OperationOptions()
    }

    /// Drop values the pair does not offer, so switching tools never
    /// leaks a stale flag into another tool's command line.
    public func restricted(to offered: [ToolOptionKey]) -> OperationOptions {
        OperationOptions(
            compressionLevel: offered.contains(.compressionLevel) ? compressionLevel : nil,
            compressionMethod: offered.contains(.compressionMethod) ? compressionMethod : nil,
            solid: offered.contains(.solid) ? solid : nil,
            headerEncryption: offered.contains(.headerEncryption) ? headerEncryption : nil,
            encryptionMethod: offered.contains(.encryptionMethod) ? encryptionMethod : nil,
            dictionarySize: offered.contains(.dictionarySize) ? dictionarySize : nil,
            volumeSize: offered.contains(.volumeSize) ? volumeSize : nil,
            sfx: offered.contains(.sfx) ? sfx : nil,
            storeSymlinks: offered.contains(.storeSymlinks) ? storeSymlinks : nil,
            storeNTFSTimes: offered.contains(.storeNTFSTimes) ? storeNTFSTimes : nil,
            updateMode: offered.contains(.updateMode) ? updateMode : nil,
            password: offered.contains(.password) ? password : nil,
            threads: offered.contains(.threads) ? threads : nil,
            keepOriginal: offered.contains(.keepOriginal) ? keepOriginal : nil,
            recurse: offered.contains(.recurse) ? recurse : nil,
            junkPaths: offered.contains(.junkPaths) ? junkPaths : nil,
            excludedPaths: offered.contains(.excludedPaths) ? excludedPaths : [],
            tarFormat: offered.contains(.tarFormat) ? tarFormat : nil,
            blockSize: offered.contains(.blockSize) ? blockSize : nil,
            tarOwner: offered.contains(.tarOwner) ? tarOwner : nil,
            tarGroup: offered.contains(.tarGroup) ? tarGroup : nil,
            symlinks: offered.contains(.symlinks) ? symlinks : nil,
            isoVolumeID: offered.contains(.isoVolumeID) ? isoVolumeID : nil,
            isoVolumeSetID: offered.contains(.isoVolumeSetID) ? isoVolumeSetID : nil,
            isoSystemID: offered.contains(.isoSystemID) ? isoSystemID : nil,
            isoPublisherID: offered.contains(.isoPublisherID) ? isoPublisherID : nil,
            isoApplicationID: offered.contains(.isoApplicationID) ? isoApplicationID : nil,
            isoPreparerID: offered.contains(.isoPreparerID) ? isoPreparerID : nil,
            isoCopyrightFile: offered.contains(.isoCopyrightFile) ? isoCopyrightFile : nil,
            isoAbstractFile: offered.contains(.isoAbstractFile) ? isoAbstractFile : nil,
            isoBiblioFile: offered.contains(.isoBiblioFile) ? isoBiblioFile : nil,
            isoLevel: offered.contains(.isoLevel) ? isoLevel : nil,
            isoCharacterSet: offered.contains(.isoCharacterSet) ? isoCharacterSet : nil,
            isoUID: offered.contains(.isoUID) ? isoUID : nil,
            isoGID: offered.contains(.isoGID) ? isoGID : nil,
            isoPadding: offered.contains(.isoPadding) ? isoPadding : nil,
            joliet: offered.contains(.joliet) ? joliet : nil,
            rockRidge: offered.contains(.rockRidge) ? rockRidge : nil,
            hfsPlus: offered.contains(.hfsPlus) ? hfsPlus : nil,
            acl: offered.contains(.acl) ? acl : nil,
            xattr: offered.contains(.xattr) ? xattr : nil,
            zisofs: offered.contains(.zisofs) ? zisofs : nil,
            bootImage: offered.contains(.bootImage) ? bootImage : nil,
            bootEmulation: offered.contains(.bootEmulation) ? bootEmulation : nil,
            bootLoadSize: offered.contains(.bootLoadSize) ? bootLoadSize : nil,
            bootInfoTable: offered.contains(.bootInfoTable) ? bootInfoTable : nil,
            bootSystemArea: offered.contains(.bootSystemArea) ? bootSystemArea : nil,
            partitionTable: offered.contains(.partitionTable) ? partitionTable : nil,
            compressionAlgorithm:
                offered.contains(.compressionAlgorithm)
                    ? compressionAlgorithm : nil,
            wimBoot: offered.contains(.wimBoot) ? wimBoot : nil,
            wimSolid: offered.contains(.wimSolid) ? wimSolid : nil,
            wimVerify: offered.contains(.wimVerify) ? wimVerify : nil,
            wimUnixData: offered.contains(.wimUnixData) ? wimUnixData : nil,
            squashfsFragments: offered.contains(.squashfsFragments) ? squashfsFragments : nil,
            squashfsXattrs: offered.contains(.squashfsXattrs) ? squashfsXattrs : nil,
            squashfsExports: offered.contains(.squashfsExports) ? squashfsExports : nil)
    }
}

// MARK: - Schema

/// Which options each writable format×tool pair exposes, plus the CLI
/// argument builder. Seeded from the man-dump-verified Master Format
/// Matrix (`_NonRepoFiles/_Planning/capability-matrix.md`, §3 + §6 log):
///
/// - 7zz 7z-format: level `-mx`, solid `-ms`, dict `-md`, volumes `-v`,
///   password `-p`, header encryption `-mhe`, encrypt method `-mem`.
/// - 7zz zip-format: level, password, method only — no solid/header-enc
///   (`-mhe` is 7z-only) and no split volumes (`-v` is 7z-format).
/// - Info-ZIP zip: level `-0..-9`, password `-P` (weak ZipCrypto),
///   recurse, junk paths, exclude.
/// - bsdtar: compression level via `--options <mod>:compression-level=N`
///   (gzip/xz/zstd; bzip2 has no level key), `--format`, `-b` blocksize.
///   No password/solid/split (D6).
/// - Streams: per-tool level ranges, threads (pigz/pbzip2/xz/zstd),
///   keep-original.
public enum OptionSchema {

    /// Options `toolID` offers when creating `format`. Empty when the
    /// pair is not writable or the tool exposes no knobs.
    public static func schemas(for format: ArchiveFormat,
                               toolID: String) -> [ToolOption] {
        if !ArchiveCapabilities.operations(for: format, toolID: toolID)
                                .contains(.create) {
            return []
        }
        switch (format, toolID) {
        case (.sevenZip, "7z"):
            return sevenZipFormatOptions
        case (.zip, "7z"):
            return zipViaSevenZipOptions
        case (.zip, "zip"):
            return infoZipOptions
        case (.tar, "tar"), (.tarGz, "tar"), (.tarBz2, "tar"),
             (.tarXz, "tar"), (.tarZst, "tar"):
            return tarOptions(for: format)
        case (.gzip, "gzip"), (.gzip, "pigz"):
            return streamOptions(level: 1...9, threads: toolID == "pigz",
                                 keep: true)
        case (.bzip2, "bzip2"), (.bzip2, "pbzip2"):
            return streamOptions(level: 1...9, threads: toolID == "pbzip2",
                                 keep: true)
        case (.xz, "xz"), (.lzma, "xz"):
            return streamOptions(level: 0...9, threads: true, keep: true)
        case (.zstd, "zstd"):
            return streamOptions(level: 1...19, threads: true, keep: false)
        case (.brotli, "brotli"):
            return streamOptions(level: 0...11, threads: false, keep: false)
        case (.gzip, "7z"), (.bzip2, "7z"), (.xz, "7z"), (.lzma, "7z"),
             (.zstd, "7z"), (.brotli, "7z"):
            return [compressionLevelOption(0...9,
                        hint: "7-Zip compresses single files through its "
                            + "generic codec pipeline.")]
        case (.iso, "xorriso"):
            return isoOptions
        case (.aar, "aa"):
            return [
                ToolOption(key: .compressionAlgorithm,
                           label: "Compression",
                           hint: "Apple Archive codec (`aa -a`).",
                           control: .menu(aaAlgorithms)),
                ToolOption(key: .threads, label: "Threads",
                           control: .level(1, 64)),
            ]
        case (.wim, "wimlib"):
            return [
                ToolOption(key: .compressionAlgorithm,
                           label: "Compression",
                           hint: "wimlib `--compress` mode; default LZX.",
                           control: .menu(wimAlgorithms)),
                ToolOption(key: .wimSolid, label: "Solid compression",
                           hint: "Compress WIM resources as a solid archive.",
                           control: .toggle),
                ToolOption(key: .wimBoot, label: "Bootable image",
                           hint: "Mark the first image as bootable.",
                           control: .toggle),
                ToolOption(key: .wimVerify, label: "Verify integrity",
                           hint: "Verify resources while writing.",
                           control: .toggle),
                ToolOption(key: .wimUnixData, label: "Preserve Unix data",
                           hint: "Capture Unix ownership, permissions, and timestamps.",
                           control: .toggle),
                ToolOption(key: .threads, label: "Threads",
                           control: .level(1, 64)),
            ]
        case (.squashfs, "mksquashfs"):
            return [
                ToolOption(key: .compressionAlgorithm,
                           label: "Compression",
                           hint: "SquashFS compressor (`-comp`); default gzip.",
                           control: .menu(squashfsAlgorithms)),
                ToolOption(key: .blockSize, label: "Block size",
                           hint: "SquashFS block size in bytes (`-b`).",
                           control: .byteSizes([65_536, 131_072, 262_144,
                                                1_048_576])),
                ToolOption(key: .squashfsFragments, label: "Fragment blocks",
                           hint: "Disable fragment block storage.",
                           control: .toggle),
                ToolOption(key: .squashfsXattrs, label: "Preserve xattrs",
                           hint: "Preserve extended attributes.",
                           control: .toggle),
                ToolOption(key: .squashfsExports, label: "Exportable image",
                           hint: "Make the image exportable via NFS.",
                           control: .toggle),
            ]
        case (.cpio, "cpio"):
            return [
                ToolOption(key: .tarFormat, label: "Header format",
                           hint: "cpio header dialect (`newc` is SVR4, "
                               + "the universal modern choice).",
                           control: .menu(cpioFormats)),
            ]
        default:
            return []
        }
    }

    // MARK: Shared descriptors

    private static func compressionLevelOption(_ range: ClosedRange<Int>,
                                               hint: String? = nil) -> ToolOption {
        ToolOption(key: .compressionLevel, label: "Compression level",
                   hint: hint,
                   control: .level(range.lowerBound, range.upperBound))
    }

    private static let passwordOption = ToolOption(
        key: .password, label: "Password", control: .secureText)

    private static let zipCryptoWarning =
        "Info-ZIP passwords use weak ZipCrypto encryption. "
        + "Prefer 7-Zip for strong (AES) encryption."

    private static let encryptionMethodOption = ToolOption(
        key: .encryptionMethod, label: "Encryption method",
        control: .menu(["AES-256", "AES-192", "AES-128", "Plain"]))

    private static let isoOptions: [ToolOption] = [
        ToolOption(key: .isoVolumeID, label: "Volume name",
                   hint: "ISO 9660 volume identifier (xorriso `-volid`).",
                   control: .text),
        ToolOption(key: .isoVolumeSetID, label: "Volume set ID",
                   control: .text),
        ToolOption(key: .isoSystemID, label: "System ID",
                   control: .text),
        ToolOption(key: .isoPublisherID, label: "Publisher",
                   control: .text),
        ToolOption(key: .isoApplicationID, label: "Application",
                   control: .text),
        ToolOption(key: .isoPreparerID, label: "Preparer",
                   control: .text),
        ToolOption(key: .isoCopyrightFile, label: "Copyright file",
                   hint: "ISO 9660 path to a copyright statement.",
                   control: .text),
        ToolOption(key: .isoAbstractFile, label: "Abstract file",
                   hint: "ISO 9660 path to an abstract statement.",
                   control: .text),
        ToolOption(key: .isoBiblioFile, label: "Bibliographic file",
                   hint: "ISO 9660 path to a bibliographic statement.",
                   control: .text),
        ToolOption(key: .isoLevel, label: "ISO 9660 level",
                   hint: "ISO level 1, 2, or 3.",
                   control: .menu(["1", "2", "3"])),
        ToolOption(key: .isoCharacterSet, label: "Output character set",
                   hint: "xorriso character set name.",
                   control: .text),
        ToolOption(key: .isoUID, label: "File owner UID",
                   hint: "User ID written for every file.",
                   control: .level(0, 65535)),
        ToolOption(key: .isoGID, label: "File owner GID",
                   hint: "Group ID written for every file.",
                   control: .level(0, 65535)),
        ToolOption(key: .isoPadding, label: "Padding",
                   hint: "Safe default is 300k. Use 0 for disk-only images.",
                   control: .byteSizes([0, 300_000, 1_048_576, 16_777_216,
                                        100_000_000])),
        ToolOption(key: .joliet, label: "Joliet filenames",
                   hint: "Windows-friendly long filenames (on by default "
                       + "in xorriso).",
                   control: .toggle),
        ToolOption(key: .rockRidge, label: "Rock Ridge",
                   hint: "POSIX names, permissions, links, and timestamps.",
                   control: .toggle),
        ToolOption(key: .hfsPlus, label: "HFS+ filesystem",
                   hint: "Add an Apple HFS+ tree inside the ISO.",
                   control: .toggle),
        ToolOption(key: .acl, label: "Preserve ACLs",
                   hint: "Record POSIX ACL metadata.",
                   control: .toggle),
        ToolOption(key: .xattr, label: "Preserve xattrs",
                   hint: "Record extended attributes.",
                   control: .toggle),
        ToolOption(key: .zisofs, label: "zisofs compression",
                   hint: "Enable xorriso's transparent ISO content compression.",
                   control: .toggle),
        ToolOption(key: .bootImage, label: "Boot image",
                   hint: "El Torito BIOS or EFI boot image path.",
                   control: .text),
        ToolOption(key: .bootEmulation, label: "Boot emulation",
                   hint: "El Torito boot-medium emulation.",
                   control: .menu(["no_emulation", "hard_disk", "diskette"])),
        ToolOption(key: .bootLoadSize, label: "Boot load size",
                   hint: "El Torito load size in 2 KiB blocks.",
                   control: .byteSizes([2048, 4096, 8192, 16_384, 32_768,
                                        33_552_384])),
        ToolOption(key: .bootInfoTable, label: "Boot info table",
                   hint: "Patch ISOLINUX/GRUB address information.",
                   control: .toggle),
        ToolOption(key: .bootSystemArea, label: "System area / MBR",
                   hint: "Disk path containing MBR or other system-area data.",
                   control: .text),
        ToolOption(key: .partitionTable, label: "Partition table",
                   hint: "Enable the ISO hybrid partition table.",
                   control: .toggle),
    ]

    static let aaAlgorithms = ["lzfse", "lzma", "lz4", "lzraven",
                               "zlib", "lzbitmap", "raw"]

    static let wimAlgorithms = ["none", "xpress", "maximum",
                                "wimlib:lzma", "wimlib:deflate"]

    static let squashfsAlgorithms = ["gzip", "lzo", "lz4", "xz", "zstd",
                                     "bzip2", "lzma", "deflate"]

    static let cpioFormats = ["newc", "odc", "pwb", "bin"]

    private static let sevenZipFormatOptions: [ToolOption] = [
        compressionLevelOption(0...9),
        ToolOption(key: .compressionMethod, label: "Compression method",
                   hint: "Seven-Zip method for 7z containers.",
                   control: .menu(["LZMA2", "LZMA", "PPMd", "BZip2", "Deflate",
                                   "Deflate64", "Copy"])),
        ToolOption(key: .solid, label: "Solid archive", control: .toggle),
        ToolOption(key: .dictionarySize, label: "Dictionary size",
                   control: .byteSizes([Int64(1) << 20, Int64(1) << 22,
                                        Int64(1) << 24, Int64(1) << 26])),
        ToolOption(key: .volumeSize, label: "Split volumes",
                   hint: "Creates .001/.002… parts of the given size.",
                   control: .byteSizes([Int64(1_457_424_000), // 650 CD
                                        Int64(1_457_424_000 * 4), // 4.7 GB DVD
                                        Int64(25_000_000_000), // 25 GB BD
                                        Int64(50_000_000_000)])),
        passwordOption,
        ToolOption(key: .headerEncryption, label: "Encrypt file names",
                   hint: "7z-format only (-mhe); requires a password.",
                   control: .toggle),
        encryptionMethodOption,
        ToolOption(key: .sfx, label: "Create self-extracting archive",
                   hint: "Adds 7-Zip self-extracting wrapper (`-sfx`).",
                   control: .toggle),
        ToolOption(key: .storeSymlinks, label: "Store symbolic links",
                   hint: "Preserve symlinks instead of following them.",
                   control: .toggle),
        ToolOption(key: .storeNTFSTimes, label: "Store NTFS timestamps",
                   hint: "Store NTFS alternate timestamp metadata.",
                   control: .toggle),
        ToolOption(key: .updateMode, label: "Update mode",
                   hint: "Controls how existing members are updated.",
                   control: .menu(["Add", "Update", "Freshen", "Synchronize"]))
    ]

    private static let zipViaSevenZipOptions: [ToolOption] = [
        compressionLevelOption(0...9),
        passwordOption,
        encryptionMethodOption,
    ]

    private static let infoZipOptions: [ToolOption] = [
        compressionLevelOption(0...9),
        ToolOption(key: .password, label: "Password",
                   hint: zipCryptoWarning, control: .secureText),
        ToolOption(key: .recurse, label: "Recurse into subfolders",
                   control: .toggle),
        ToolOption(key: .junkPaths, label: "Junk paths",
                   hint: "Store file names without folder structure (-j).",
                   control: .toggle),
        ToolOption(key: .symlinks, label: "Store symbolic links",
                   hint: "Preserve symbolic links where supported.",
                   control: .toggle),
        ToolOption(key: .excludedPaths, label: "Exclude",
                   hint: "Patterns excluded from the archive (-x).",
                   control: .pathList),
    ]

    private static func tarOptions(for format: ArchiveFormat) -> [ToolOption] {
        var options: [ToolOption] = []
        switch format {
        case .tarGz:
            options.append(compressionLevelOption(1...9,
                hint: "Passed as gzip:compression-level."))
        case .tarXz:
            options.append(compressionLevelOption(0...9,
                hint: "Passed as xz:compression-level."))
        case .tarZst:
            options.append(compressionLevelOption(1...22,
                hint: "Passed as zstd:compression-level."))
        case .tarBz2:
            break // bsdtar exposes no bzip2 compression-level key.
        default:
            break
        }
        if format == .tarXz || format == .tarZst {
            options.append(ToolOption(key: .threads, label: "Threads",
                control: .level(1, 64)))
        }
        options.append(ToolOption(
            key: .tarFormat, label: "tar format",
            control: .menu(["pax", "gnu", "ustar"])))
        options.append(ToolOption(
            key: .blockSize, label: "Block size (512-byte records)",
            hint: "Mostly relevant for tape archives.",
            control: .level(1, 126)))
        options.append(ToolOption(key: .tarOwner, label: "Owner",
                                  hint: "Override owner name.",
                                  control: .text))
        options.append(ToolOption(key: .tarGroup, label: "Group",
                                  hint: "Override group name.",
                                  control: .text))
        return options
    }

    private static func streamOptions(level: ClosedRange<Int>,
                                      threads: Bool,
                                      keep: Bool) -> [ToolOption] {
        var options = [compressionLevelOption(level)]
        if threads {
            options.append(ToolOption(key: .threads, label: "Threads",
                control: .level(1, 64)))
        }
        if keep {
            options.append(ToolOption(
                key: .keepOriginal, label: "Keep original file",
                hint: "zimZip always writes a new file; this deletes the "
                    + "source after a successful compression.",
                control: .toggle))
        }
        return options
    }
}

// MARK: - CLI argument building

/// Pure command-line construction for writer invocations. No process is
/// ever started here — tests assert the exact argument arrays.
public enum ArchiveOptionCommand {

    /// `7z a` arguments creating `outputPath` from `inputPaths`.
    /// Returns nil when the pair has no supported create path.
    public static func sevenZipArguments(format: ArchiveFormat,
                                         output: String,
                                         inputs: [String],
                                         options: OperationOptions) -> [String]? {
        switch format {
        case .sevenZip:
            var args = ["a", output]
            args.append(contentsOf: levelFlags(options.compressionLevel))
            if let method = options.compressionMethod {
                args.append("-m0=" + sevenZipMethodToken(method))
            }
            if let solid = options.solid {
                args.append(solid ? "-ms=on" : "-ms=off")
            }
            if let dict = options.dictionarySize {
                args.append("-md" + formatBytes(dict))
            }
            if let volume = options.volumeSize {
                args.append("-v" + formatBytes(volume))
            }
            if let password = options.password, !password.isEmpty {
                args.append("-p" + password)
                if options.headerEncryption == true {
                    args.append("-mhe=on")
                }
                if let method = options.encryptionMethod {
                    args.append("-mem=" + encryptionMethodToken(method))
                }
            }
            if options.sfx == true { args.append("-sfx") }
            if options.storeSymlinks == true { args.append("-snl") }
            if options.storeNTFSTimes == true { args.append("-stl") }
            switch options.updateMode {
            case "Update": args.append("-u-")
            case "Freshen": args.append("-uf")
            case "Synchronize": args.append("-u=+")
            default: break
            }
            args.append(contentsOf: inputs)
            return args
        case .zip:
            var args = ["a", "-tzip", output]
            args.append(contentsOf: levelFlags(options.compressionLevel))
            if let password = options.password, !password.isEmpty {
                args.append("-p" + password)
                if let method = options.encryptionMethod {
                    args.append("-mem=" + encryptionMethodToken(method))
                }
            }
            if options.storeSymlinks == true { args.append("-snl") }
            args.append(contentsOf: inputs)
            return args
        default:
            return nil
        }
    }

    /// Apple/Info-ZIP `zip` arguments. Archive name comes first, then the
    /// inputs, then `-x` exclusion patterns (zip's required order).
    public static func infoZipArguments(output: String,
                                        inputs: [String],
                                        options: OperationOptions) -> [String]? {
        var args: [String] = []
        if options.recurse == true { args.append("-r") }
        if let level = options.compressionLevel {
            args.append("-\(level)")
        }
        if options.junkPaths == true { args.append("-j") }
        if let password = options.password, !password.isEmpty {
            args.append("-P" + password)
        }
        if options.symlinks == true { args.append("-y") }
        args.append(output)
        args.append(contentsOf: inputs)
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["-x", pattern])
        }
        return args
    }

    /// bsdtar create arguments for `format` (tar and compressed variants).
    /// Compression level/threads go through `--options` module keys.
    public static func tarArguments(format: ArchiveFormat,
                                    output: String,
                                    inputs: [String],
                                    options: OperationOptions) -> [String]? {
        guard format.isTarVariant else { return nil }
        var args = ["-c"]
        switch format {
        case .tarGz:  args.append("-z")
        case .tarBz2: args.append("-j")
        case .tarXz:  args.append("-J")
        case .tarZst: args.append("--zstd")
        default:      break
        }
        if let formatName = options.tarFormat {
            args.append(contentsOf: ["--format", formatName])
        }
        if let block = options.blockSize {
            args.append(contentsOf: ["-b", String(block)])
        }
        if let owner = options.tarOwner, !owner.isEmpty {
            args.append(contentsOf: ["--owner", owner])
        }
        if let group = options.tarGroup, !group.isEmpty {
            args.append(contentsOf: ["--group", group])
        }
        let optionKeys = tarOptionKeys(for: format, options: options)
        if !optionKeys.isEmpty {
            args.append(contentsOf: ["--options", optionKeys.joined(separator: ",")])
        }
        args.append(contentsOf: ["-f", output])
        args.append(contentsOf: inputs)
        return args
    }

    /// xorriso ISO creation. xorriso's `-add` is greedy — it consumes
    /// every following argument — so all session options must precede the
    /// input paths, and `-commit` must come before `-add`. Run with the
    /// staging directory as cwd so `-add .` records clean relative paths.
    public static func xorrisoArguments(format: ArchiveFormat,
                                        output: String,
                                        inputs: [String],
                                        options: OperationOptions) -> [String]? {
        guard format == .iso else { return nil }
        var args: [String] = ["-outdev", output]
        if let volid = options.isoVolumeID, !volid.isEmpty {
            args.append(contentsOf: ["-volid", volid])
        }
        if let setID = options.isoVolumeSetID, !setID.isEmpty {
            args.append(contentsOf: ["-volset_id", setID])
        }
        if let systemID = options.isoSystemID, !systemID.isEmpty {
            args.append(contentsOf: ["-system_id", systemID])
        }
        if let publisher = options.isoPublisherID, !publisher.isEmpty {
            args.append(contentsOf: ["-publisher", publisher])
        }
        if let application = options.isoApplicationID, !application.isEmpty {
            args.append(contentsOf: ["-application_id", application])
        }
        if let preparer = options.isoPreparerID, !preparer.isEmpty {
            args.append(contentsOf: ["-preparer_id", preparer])
        }
        if let copyright = options.isoCopyrightFile, !copyright.isEmpty {
            args.append(contentsOf: ["-copyright_file", copyright])
        }
        if let abstract = options.isoAbstractFile, !abstract.isEmpty {
            args.append(contentsOf: ["-abstract_file", abstract])
        }
        if let biblio = options.isoBiblioFile, !biblio.isEmpty {
            args.append(contentsOf: ["-biblio_file", biblio])
        }
        if let level = options.isoLevel {
            args.append(contentsOf: ["-compliance", "iso_9660_level=\(level)"])
        }
        if let charset = options.isoCharacterSet, !charset.isEmpty {
            args.append(contentsOf: ["-out_charset", charset])
        }
        if let uid = options.isoUID {
            args.append(contentsOf: ["-uid", String(uid)])
        }
        if let gid = options.isoGID {
            args.append(contentsOf: ["-gid", String(gid)])
        }
        if let padding = options.isoPadding {
            args.append(contentsOf: ["-padding", String(padding)])
        }
        if let joliet = options.joliet {
            args.append(contentsOf: ["-joliet", joliet ? "on" : "off"])
        }
        if let rockRidge = options.rockRidge {
            args.append(contentsOf: ["-rockridge", rockRidge ? "on" : "off"])
        }
        if let hfsPlus = options.hfsPlus {
            args.append(contentsOf: ["-hfsplus", hfsPlus ? "on" : "off"])
        }
        if let acl = options.acl {
            args.append(contentsOf: ["-acl", acl ? "on" : "off"])
        }
        if let xattr = options.xattr {
            args.append(contentsOf: ["-xattr", xattr ? "on" : "off"])
        }
        if options.zisofs == true {
            args.append(contentsOf: ["-zisofs", "on"])
        }
        if let systemArea = options.bootSystemArea, !systemArea.isEmpty {
            args.append(contentsOf: ["-boot_image", "any", "system_area=\(systemArea)"])
        }
        if let boot = options.bootImage, !boot.isEmpty {
            let emulation = options.bootEmulation ?? "no_emulation"
            args.append(contentsOf: [
                "-boot_image", "any",
                "bin_path=\(boot)",
                "emul_type=\(emulation)"
            ])
            if let loadSize = options.bootLoadSize {
                args.append(contentsOf: ["-boot_image", "any", "load_size=\(loadSize)"])
            }
            if options.bootInfoTable == true {
                args.append(contentsOf: ["-boot_image", "any", "boot_info_table=on"])
            }
        }
        if options.partitionTable == true {
            args.append(contentsOf: ["-boot_image", "any", "part_like_isohybrid=on"])
        }
        args.append(contentsOf: ["-commit", "-add"])
        args.append(contentsOf: inputs.isEmpty ? ["."] : inputs)
        return args
    }

    /// CPIO creation via bsdtar. macOS's bsdcpio does not recurse into
    /// directories given as arguments, so creation goes through
    /// libarchive (`--format <dialect>`), which walks trees recursively.
    /// The "bin" menu value maps to libarchive's plain `cpio` dialect.
    public static func cpioArguments(format: ArchiveFormat,
                                     output: String,
                                     inputs: [String],
                                     options: OperationOptions) -> [String]? {
        guard format == .cpio else { return nil }
        var header = options.tarFormat ?? "newc"
        if header == "bin" { header = "cpio" }
        var args = ["--format", header, "-cf", output]
        args.append(contentsOf: inputs)
        return args
    }

    /// ar archive. `-rc` replaces members without `-rcs`'s symbol-table
    /// pass — ranlib warns noisily on non-Mach-O members (deb data).
    public static func arArguments(output: String,
                                   inputs: [String],
                                   options: OperationOptions) -> [String]? {
        var args = ["-rc", output]
        args.append(contentsOf: inputs)
        return args
    }

    /// Apple Archive creation. Run with the staging directory as cwd:
    /// `aa archive -d .` captures the contents recursively with clean
    /// relative paths (`aa append` is unreliable, so modification is
    /// always a rebuild).
    public static func aaArguments(format: ArchiveFormat,
                                   output: String,
                                   inputs: [String],
                                   options: OperationOptions) -> [String]? {
        guard format == .aar else { return nil }
        var args = ["archive", "-d", ".", "-o", output]
        if let algo = options.compressionAlgorithm, !algo.isEmpty {
            args.append(contentsOf: ["-a", algo])
        }
        if let threads = options.threads {
            args.append(contentsOf: ["-t", String(threads)])
        }
        return args
    }

    /// mksquashfs creation. `source` is the staging directory; entries
    /// are stored relative to it. The output file must not exist yet.
    public static func squashfsArguments(format: ArchiveFormat,
                                         output: String,
                                         source: String,
                                         options: OperationOptions) -> [String]? {
        guard format == .squashfs else { return nil }
        var args = [source, output, "-noappend"]
        if let algo = options.compressionAlgorithm, !algo.isEmpty {
            args.append(contentsOf: ["-comp", algo])
        }
        if let block = options.blockSize {
            args.append(contentsOf: ["-b", String(block)])
        }
        if options.squashfsFragments == true {
            args.append("-no-fragments")
        }
        if options.squashfsXattrs == true {
            args.append("-xattrs")
        }
        if options.squashfsExports == true {
            args.append("-exports")
        }
        return args
    }

    /// wimlib-imagex capture. `source` is the staging directory; the
    /// single image is named "zimZip". `--unix-data` preserves Unix
    /// permissions and modification times. The output file must not
    /// exist yet.
    public static func wimArguments(format: ArchiveFormat,
                                    output: String,
                                    source: String,
                                    options: OperationOptions) -> [String]? {
        guard format == .wim else { return nil }
        var args = ["capture", source, output, "zimZip"]
        if let algo = options.compressionAlgorithm, !algo.isEmpty {
            args.append(contentsOf: ["--compress=" + algo])
        }
        if options.wimSolid == true { args.append("--solid") }
        if options.wimBoot == true { args.append("--boot") }
        if options.wimVerify == true { args.append("--check") }
        if let threads = options.threads {
            args.append(contentsOf: ["--threads=" + String(threads)])
        }
        if options.wimUnixData != false { args.append("--unix-data") }
        return args
    }

    /// Dedicated stream-compressor arguments. Output goes to stdout
    /// (`-c`); the caller redirects it to the destination file. The
    /// original is therefore never touched, and `keepOriginal` is an
    /// app-level decision rather than a flag.
    public static func streamArguments(format: ArchiveFormat,
                                       toolID: String,
                                       input: String,
                                       options: OperationOptions) -> [String]? {
        switch (format, toolID) {
        case (.gzip, "gzip"), (.gzip, "pigz"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append("-\(level)") }
            if toolID == "pigz", let threads = options.threads {
                args.append("-p\(threads)")
            }
            args.append(input)
            return args
        case (.bzip2, "bzip2"), (.bzip2, "pbzip2"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append("-\(level)") }
            if toolID == "pbzip2", let threads = options.threads {
                args.append("-p\(threads)")
            }
            args.append(input)
            return args
        case (.xz, "xz"), (.lzma, "xz"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append("-\(level)") }
            if let threads = options.threads { args.append("-T\(threads)") }
            args.append(input)
            return args
        case (.zstd, "zstd"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append("-\(level)") }
            if let threads = options.threads { args.append("-T\(threads)") }
            args.append(input)
            return args
        case (.brotli, "brotli"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append(contentsOf: ["-q", String(level)]) }
            args.append(input)
            return args
        default:
            return nil
        }
    }

    // MARK: Helpers (pure)

    private static func levelFlags(_ level: Int?) -> [String] {
        guard let level else { return [] }
        return ["-mx\(level)"]
    }

    /// `--options` module keys for the tar compression layer. bzip2 has
    /// no level key in bsdtar (verified against tar.man).
    static func tarOptionKeys(for format: ArchiveFormat,
                              options: OperationOptions) -> [String] {
        switch format {
        case .tarGz:
            if let level = options.compressionLevel {
                return ["gzip:compression-level=\(level)"]
            }
        case .tarXz:
            var keys: [String] = []
            if let level = options.compressionLevel {
                keys.append("xz:compression-level=\(level)")
            }
            if let threads = options.threads {
                keys.append("xz:threads=\(threads)")
            }
            return keys
        case .tarZst:
            var keys: [String] = []
            if let level = options.compressionLevel {
                keys.append("zstd:compression-level=\(level)")
            }
            if let threads = options.threads {
                keys.append("zstd:threads=\(threads)")
            }
            return keys
        default:
            return []
        }
        return []
    }

    static func encryptionMethodToken(_ method: String) -> String {
        switch method.lowercased() {
        case "aes-192": return "aes-192"
        case "aes-128": return "aes-128"
        case "plain":   return "zipcrypto"
        default:        return "aes-256"
        }
    }

    static func sevenZipMethodToken(_ method: String) -> String {
        switch method.lowercased() {
        case "lzma": return "lzma"
        case "ppmd": return "ppmd"
        case "bzip2": return "bzip2"
        case "deflate64": return "deflate64"
        case "copy": return "copy"
        default: return "lzma2"
        }
    }

    /// Human-readable binary size for `-md`/`-v` values, e.g.
    /// 16777216 → "16m", 25_000_000_000 → "23g" (7zz rounds down).
    public static func formatBytes(_ bytes: Int64) -> String {
        let gb = Int64(1_000_000_000)
        let mb = Int64(1_048_576)
        if bytes >= gb {
            return "\(bytes / gb)g"
        }
        if bytes >= mb {
            return "\(bytes / mb)m"
        }
        return "\(max(1, bytes / 1024))k"
    }
}

// MARK: - Read-back reflection (D13)

/// Cheap facts zimZip can read back from an existing archive's `7z l -slt`
/// output. Used by the Options pane for pairs whose settings cannot be
/// queried any cheaper.
public struct AppliedArchiveFacts: Sendable, Equatable {
    /// Codec names seen across entries, e.g. ["LZMA2:24"].
    public var methods: [String]
    /// Any entry encrypted (`Encrypted = +`).
    public var encrypted: Bool

    public init(methods: [String] = [], encrypted: Bool = false) {
        self.methods = methods
        self.encrypted = encrypted
    }
}

public extension ArchiveOptionCommand {
    /// Parse `7z l -slt` stdout into the facts the pane can reflect.
    /// Pure string parsing — no process involved.
    static func parseAppliedFacts(listOutput: String) -> AppliedArchiveFacts {
        var methods: [String] = []
        var encrypted = false
        for line in listOutput.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[line.startIndex..<eq]
                .trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...]
                .trimmingCharacters(in: .whitespaces)
            switch key {
            case "Method":
                if !methods.contains(value) { methods.append(value) }
            case "Encrypted":
                if value == "+" { encrypted = true }
            default:
                break
            }
        }
        return AppliedArchiveFacts(methods: methods, encrypted: encrypted)
    }
}