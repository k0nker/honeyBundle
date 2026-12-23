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
    case preservePermissions
    case preserveOwner
    case preserveModificationTime
    case overwriteMode
    case macMetadata
    case excludeVCS
    case keepParent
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
    case wimACL
    case wimStrictACL
    case wimRPFix
    case wimWIMBoot
    case wimDereference
    case wimSnapshot
    case wimChunkSize
    case squashfsFragments
    case squashfsXattrs
    case squashfsExports
    case squashfsNoDuplicates
    case squashfsSparse
    case squashfsUID
    case squashfsGID
    case aaBlockSize
    case aaDedup
    case aaHoles
    case aaIgnoreEPERM
    case aaChecksum
    case extreme
    case ultra
    case rsyncable
    case dictionary
    case lgwin
    case largeWindow
    case concatenated
    case copyStat
    case absolutePaths
    case archiveFFlags
    case fastRead
    case keepOldFiles
    case keepNewerFiles
    case numericOwner
    case readSparse
    case safeWrites
    case sameOwner
    case stripComponents
    case includePaths
    case newerThan
    case newerMtimeThan
    case oneFileSystem
    case toStdout
    case hfsCompression
    case noHFSCompression
    case zipCompressionMethod
    case zipEncryptionType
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
public struct OperationOptions: Sendable, Equatable, Codable {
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
    public var preservePermissions: Bool?
    public var preserveOwner: Bool?
    public var preserveModificationTime: Bool?
    public var overwriteMode: String?
    public var macMetadata: Bool?
    public var excludeVCS: Bool?
    public var keepParent: Bool?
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
    public var wimACL: Bool?
    public var wimStrictACL: Bool?
    public var wimRPFix: Bool?
    public var wimWIMBoot: Bool?
    public var wimDereference: Bool?
    public var wimSnapshot: Bool?
    public var wimChunkSize: Int64?
    public var squashfsFragments: Bool?
    public var squashfsXattrs: Bool?
    public var squashfsExports: Bool?
    public var squashfsNoDuplicates: Bool?
    public var squashfsSparse: Bool?
    public var squashfsUID: Int?
    public var squashfsGID: Int?
    public var aaBlockSize: Int64?
    public var aaDedup: Bool?
    public var aaHoles: Bool?
    public var aaIgnoreEPERM: Bool?
    public var aaChecksum: String?
    public var extreme: Bool?
    public var ultra: Bool?
    public var rsyncable: Bool?
    public var dictionary: String?
    public var lgwin: Int?
    public var largeWindow: Bool?
    public var concatenated: Bool?
    public var copyStat: Bool?
    public var absolutePaths: Bool?
    public var archiveFFlags: Bool?
    public var fastRead: Bool?
    public var keepOldFiles: Bool?
    public var keepNewerFiles: Bool?
    public var numericOwner: Bool?
    public var readSparse: Bool?
    public var safeWrites: Bool?
    public var sameOwner: Bool?
    public var stripComponents: Int?
    public var includePaths: [String]
    public var newerThan: String?
    public var newerMtimeThan: String?
    public var oneFileSystem: Bool?
    public var toStdout: Bool?
    public var hfsCompression: Bool?
    public var noHFSCompression: Bool?
    public var zipCompressionMethod: String?
    public var zipEncryptionType: String?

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
                preservePermissions: Bool? = nil,
                preserveOwner: Bool? = nil,
                preserveModificationTime: Bool? = nil,
                overwriteMode: String? = nil,
                macMetadata: Bool? = nil,
                excludeVCS: Bool? = nil,
                keepParent: Bool? = nil,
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
                wimACL: Bool? = nil,
                wimStrictACL: Bool? = nil,
                wimRPFix: Bool? = nil,
                wimWIMBoot: Bool? = nil,
                wimDereference: Bool? = nil,
                wimSnapshot: Bool? = nil,
                wimChunkSize: Int64? = nil,
                squashfsFragments: Bool? = nil,
                squashfsXattrs: Bool? = nil,
                squashfsExports: Bool? = nil,
                squashfsNoDuplicates: Bool? = nil,
                squashfsSparse: Bool? = nil,
                squashfsUID: Int? = nil,
                squashfsGID: Int? = nil,
                aaBlockSize: Int64? = nil,
                aaDedup: Bool? = nil,
                aaHoles: Bool? = nil,
                aaIgnoreEPERM: Bool? = nil,
                aaChecksum: String? = nil,
                extreme: Bool? = nil,
                ultra: Bool? = nil,
                rsyncable: Bool? = nil,
                dictionary: String? = nil,
                lgwin: Int? = nil,
                largeWindow: Bool? = nil,
                concatenated: Bool? = nil,
                copyStat: Bool? = nil,
                absolutePaths: Bool? = nil,
                archiveFFlags: Bool? = nil,
                fastRead: Bool? = nil,
                keepOldFiles: Bool? = nil,
                keepNewerFiles: Bool? = nil,
                numericOwner: Bool? = nil,
                readSparse: Bool? = nil,
                safeWrites: Bool? = nil,
                sameOwner: Bool? = nil,
                stripComponents: Int? = nil,
                includePaths: [String] = [],
                newerThan: String? = nil,
                newerMtimeThan: String? = nil,
                oneFileSystem: Bool? = nil,
                toStdout: Bool? = nil,
                hfsCompression: Bool? = nil,
                noHFSCompression: Bool? = nil,
                zipCompressionMethod: String? = nil,
                zipEncryptionType: String? = nil) {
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
        self.preservePermissions = preservePermissions
        self.preserveOwner = preserveOwner
        self.preserveModificationTime = preserveModificationTime
        self.overwriteMode = overwriteMode
        self.macMetadata = macMetadata
        self.excludeVCS = excludeVCS
        self.keepParent = keepParent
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
        self.wimACL = wimACL
        self.wimStrictACL = wimStrictACL
        self.wimRPFix = wimRPFix
        self.wimWIMBoot = wimWIMBoot
        self.wimDereference = wimDereference
        self.wimSnapshot = wimSnapshot
        self.wimChunkSize = wimChunkSize
        self.squashfsFragments = squashfsFragments
        self.squashfsXattrs = squashfsXattrs
        self.squashfsExports = squashfsExports
        self.squashfsNoDuplicates = squashfsNoDuplicates
        self.squashfsSparse = squashfsSparse
        self.squashfsUID = squashfsUID
        self.squashfsGID = squashfsGID
        self.aaBlockSize = aaBlockSize
        self.aaDedup = aaDedup
        self.aaHoles = aaHoles
        self.aaIgnoreEPERM = aaIgnoreEPERM
        self.aaChecksum = aaChecksum
        self.extreme = extreme
        self.ultra = ultra
        self.rsyncable = rsyncable
        self.dictionary = dictionary
        self.lgwin = lgwin
        self.largeWindow = largeWindow
        self.concatenated = concatenated
        self.copyStat = copyStat
        self.absolutePaths = absolutePaths
        self.archiveFFlags = archiveFFlags
        self.fastRead = fastRead
        self.keepOldFiles = keepOldFiles
        self.keepNewerFiles = keepNewerFiles
        self.numericOwner = numericOwner
        self.readSparse = readSparse
        self.safeWrites = safeWrites
        self.sameOwner = sameOwner
        self.stripComponents = stripComponents
        self.includePaths = includePaths
        self.newerThan = newerThan
        self.newerMtimeThan = newerMtimeThan
        self.oneFileSystem = oneFileSystem
        self.toStdout = toStdout
        self.hfsCompression = hfsCompression
        self.noHFSCompression = noHFSCompression
        self.zipCompressionMethod = zipCompressionMethod
        self.zipEncryptionType = zipEncryptionType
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
            preservePermissions: offered.contains(.preservePermissions) ? preservePermissions : nil,
            preserveOwner: offered.contains(.preserveOwner) ? preserveOwner : nil,
            preserveModificationTime: offered.contains(.preserveModificationTime) ? preserveModificationTime : nil,
            overwriteMode: offered.contains(.overwriteMode) ? overwriteMode : nil,
            macMetadata: offered.contains(.macMetadata) ? macMetadata : nil,
            excludeVCS: offered.contains(.excludeVCS) ? excludeVCS : nil,
            keepParent: offered.contains(.keepParent) ? keepParent : nil,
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
            wimACL: offered.contains(.wimACL) ? wimACL : nil,
            wimStrictACL: offered.contains(.wimStrictACL) ? wimStrictACL : nil,
            wimRPFix: offered.contains(.wimRPFix) ? wimRPFix : nil,
            wimWIMBoot: offered.contains(.wimWIMBoot) ? wimWIMBoot : nil,
            wimDereference: offered.contains(.wimDereference) ? wimDereference : nil,
            wimSnapshot: offered.contains(.wimSnapshot) ? wimSnapshot : nil,
            wimChunkSize: offered.contains(.wimChunkSize) ? wimChunkSize : nil,
            squashfsFragments: offered.contains(.squashfsFragments) ? squashfsFragments : nil,
            squashfsXattrs: offered.contains(.squashfsXattrs) ? squashfsXattrs : nil,
            squashfsExports: offered.contains(.squashfsExports) ? squashfsExports : nil,
            squashfsNoDuplicates: offered.contains(.squashfsNoDuplicates) ? squashfsNoDuplicates : nil,
            squashfsSparse: offered.contains(.squashfsSparse) ? squashfsSparse : nil,
            squashfsUID: offered.contains(.squashfsUID) ? squashfsUID : nil,
            squashfsGID: offered.contains(.squashfsGID) ? squashfsGID : nil,
            aaBlockSize: offered.contains(.aaBlockSize) ? aaBlockSize : nil,
            aaDedup: offered.contains(.aaDedup) ? aaDedup : nil,
            aaHoles: offered.contains(.aaHoles) ? aaHoles : nil,
            aaIgnoreEPERM: offered.contains(.aaIgnoreEPERM) ? aaIgnoreEPERM : nil,
            aaChecksum: offered.contains(.aaChecksum) ? aaChecksum : nil,
            extreme: offered.contains(.extreme) ? extreme : nil,
            ultra: offered.contains(.ultra) ? ultra : nil,
            rsyncable: offered.contains(.rsyncable) ? rsyncable : nil,
            dictionary: offered.contains(.dictionary) ? dictionary : nil,
            lgwin: offered.contains(.lgwin) ? lgwin : nil,
            largeWindow: offered.contains(.largeWindow) ? largeWindow : nil,
            concatenated: offered.contains(.concatenated) ? concatenated : nil,
            copyStat: offered.contains(.copyStat) ? copyStat : nil,
            absolutePaths: offered.contains(.absolutePaths) ? absolutePaths : nil,
            archiveFFlags: offered.contains(.archiveFFlags) ? archiveFFlags : nil,
            fastRead: offered.contains(.fastRead) ? fastRead : nil,
            keepOldFiles: offered.contains(.keepOldFiles) ? keepOldFiles : nil,
            keepNewerFiles: offered.contains(.keepNewerFiles) ? keepNewerFiles : nil,
            numericOwner: offered.contains(.numericOwner) ? numericOwner : nil,
            readSparse: offered.contains(.readSparse) ? readSparse : nil,
            safeWrites: offered.contains(.safeWrites) ? safeWrites : nil,
            sameOwner: offered.contains(.sameOwner) ? sameOwner : nil,
            stripComponents: offered.contains(.stripComponents) ? stripComponents : nil,
            includePaths: offered.contains(.includePaths) ? includePaths : [],
            newerThan: offered.contains(.newerThan) ? newerThan : nil,
            newerMtimeThan: offered.contains(.newerMtimeThan) ? newerMtimeThan : nil,
            oneFileSystem: offered.contains(.oneFileSystem) ? oneFileSystem : nil,
            toStdout: offered.contains(.toStdout) ? toStdout : nil,
            hfsCompression: offered.contains(.hfsCompression) ? hfsCompression : nil,
            noHFSCompression: offered.contains(.noHFSCompression) ? noHFSCompression : nil,
            zipCompressionMethod: offered.contains(.zipCompressionMethod) ? zipCompressionMethod : nil,
            zipEncryptionType: offered.contains(.zipEncryptionType) ? zipEncryptionType : nil)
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
        case (.sevenZip, "libarchive"):
            return libarchiveSevenZipOptions
        case (.zip, "7z"):
            return zipViaSevenZipOptions
        case (.zip, "zip"):
            return infoZipOptions
        case (.zip, "ditto"):
            return dittoZipOptions
        case (.zip, "libarchive"):
            return libarchiveZipOptions
        case (.tar, "tar"), (.tarGz, "tar"), (.tarBz2, "tar"),
             (.tarXz, "tar"), (.tarZst, "tar"):
            return tarOptions(for: format)
        case (.tar, "libarchive"), (.tarGz, "libarchive"), (.tarBz2, "libarchive"),
             (.tarXz, "libarchive"), (.tarZst, "libarchive"):
            return libarchiveTarOptions(for: format)
        case (.gzip, "gzip"), (.gzip, "pigz"):
            return streamOptions(level: 1...9, threads: toolID == "pigz",
                                 keep: true)
        case (.bzip2, "bzip2"), (.bzip2, "pbzip2"):
            return streamOptions(level: 1...9, threads: toolID == "pbzip2",
                                 keep: true)
        case (.xz, "xz"), (.lzma, "xz"):
            var options = streamOptions(level: 0...9, threads: true, keep: true)
            options.append(ToolOption(key: .extreme, label: "Extreme preset",
                                      hint: "Try higher compression settings.",
                                      control: .toggle))
            return options
        case (.zstd, "zstd"):
            var options = streamOptions(level: 1...19, threads: true, keep: false)
            options.append(contentsOf:[
                ToolOption(key: .ultra, label: "Ultra compression",
                           hint: "Enable levels through 22.",
                           control: .toggle),
                ToolOption(key: .rsyncable, label: "Rsync-friendly",
                           control: .toggle),
                ToolOption(key: .dictionary, label: "Dictionary",
                           hint: "Zstandard dictionary file.",
                           control: .text),
            ])
            return options
        case (.brotli, "brotli"):
            var options = streamOptions(level: 0...11, threads: false, keep: false)
            options.append(contentsOf:[
                ToolOption(key: .lgwin, label: "Window size",
                           hint: "LZ77 window size.",
                           control: .level(10, 30)),
                ToolOption(key: .dictionary, label: "Dictionary",
                           hint: "Raw Brotli LZ77 dictionary.",
                           control: .text),
                ToolOption(key: .largeWindow, label: "Large-window format",
                           hint: "Use Brotli large-window compatibility mode.",
                           control: .toggle),
                ToolOption(key: .concatenated, label: "Concatenated streams",
                           control: .toggle),
                ToolOption(key: .copyStat, label: "Copy file attributes",
                           hint: "Keep source timestamps and permissions.",
                           control: .toggle),
            ])
            return options
        case (.gzip, "7z"), (.bzip2, "7z"), (.xz, "7z"), (.lzma, "7z"),
             (.zstd, "7z"), (.brotli, "7z"):
            return [compressionLevelOption(0...9,
                        hint: "7-Zip compresses single files through its "
                            + "generic codec pipeline.")]
        case (.iso, "xorriso"):
            return isoOptions
        case (.iso, "libarchive"):
            return libarchiveIsoOptions
        case (.aar, "aa"):
            return [
                ToolOption(key: .compressionAlgorithm,
                           label: "Compression",
                           hint: "Apple Archive codec (`aa -a`).",
                           control: .menu(aaAlgorithms)),
                ToolOption(key: .aaBlockSize, label: "Block size",
                           hint: "Apple Archive compression block size.",
                           control: .byteSizes([1<<20,4<<20,16<<20,64<<20])),
                ToolOption(key: .threads, label: "Threads",
                           control: .level(1, 64)),
                ToolOption(key: .aaDedup, label: "Deduplicate files",
                           control: .toggle),
                ToolOption(key: .aaHoles, label: "Preserve sparse holes",
                           control: .toggle),
                ToolOption(key: .aaIgnoreEPERM, label: "Ignore EPERM",
                           hint: "Continue when setting file attributes is denied.",
                           control: .toggle),
                ToolOption(key: .aaChecksum, label: "Checksum",
                           control: .menu(["none", "murmur64", "sha256"])),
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
                ToolOption(key: .wimChunkSize, label: "Compression chunk size",
                           hint: "WIM compression chunk size.",
                           control: .byteSizes([32_768, 65_536, 131_072,
                                                262_144, 524_288, 1_048_576,
                                                2_097_152, 4_194_304,
                                                16_777_216, 268_435_456,
                                                1_073_741_824])),
                ToolOption(key: .wimUnixData, label: "Preserve Unix data",
                           hint: "Capture Unix ownership, permissions, and timestamps.",
                           control: .toggle),
                ToolOption(key: .wimACL, label: "Preserve ACLs",
                           control: .toggle),
                ToolOption(key: .wimStrictACL, label: "Require strict ACLs",
                           control: .toggle),
                ToolOption(key: .wimRPFix, label: "Fix absolute links",
                           hint: "Apply WIM absolute-link fixups.",
                           control: .toggle),
                ToolOption(key: .wimWIMBoot, label: "WIMBoot mode",
                           control: .toggle),
                ToolOption(key: .wimDereference, label: "Dereference links",
                           control: .toggle),
                ToolOption(key: .wimSnapshot, label: "Snapshot mode",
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
                ToolOption(key: .squashfsNoDuplicates, label: "Disable duplicates",
                           hint: "Disable duplicate-file detection.",
                           control: .toggle),
                ToolOption(key: .squashfsSparse, label: "Detect sparse files",
                           hint: "Detect and preserve sparse file regions.",
                           control: .toggle),
                ToolOption(key: .squashfsUID, label: "Force UID",
                           hint: "Set all entries to this numeric UID.",
                   control: .level(0, 65535)),
                ToolOption(key: .squashfsGID, label: "Force GID",
                           hint: "Set all entries to this numeric GID.",
                   control: .level(0, 65535)),
            ]
        case (.cpio, "cpio"):
            return [
                ToolOption(key: .tarFormat, label: "Header format",
                           hint: "cpio header dialect (`newc` is SVR4, "
                               + "the universal modern choice).",
                           control: .menu(cpioFormats)),
            ]
        case (.cpio, "libarchive"):
            return libarchiveCpioOptions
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

    static let wimAlgorithms = ["none", "xpress", "lzx", "maximum",
                                "wimlib:lzma", "wimlib:deflate"]

    static let squashfsAlgorithms = ["gzip", "lzo", "lz4", "xz", "zstd",
                                     "bzip2", "lzma", "deflate"]

    static let cpioFormats = ["newc", "odc", "pwb", "bin"]

    private static let libarchiveSevenZipOptions: [ToolOption] = [
        ToolOption(key: .compressionLevel, label: "Compression level",
                   control: .level(0, 9)),
        ToolOption(key: .tarFormat, label: "Archive format",
                   hint: "libarchive 7-Zip writer.",
                   control: .menu(["7zip"])),
        passwordOption,
        ToolOption(key: .excludedPaths, label: "Exclude",
                   control: .pathList),
        ToolOption(key: .macMetadata, label: "Preserve macOS metadata",
                   hint: "Store macOS extended attributes and resource metadata.",
                   control: .toggle),
        ToolOption(key: .symlinks, label: "Follow symbolic links",
                   hint: "Store link targets instead of the symbolic link entries.",
                   control: .toggle),
    ]

    private static let dittoZipOptions: [ToolOption] = [
        compressionLevelOption(0...9,
            hint: "ZIP deflate level passed to ditto `--zlibCompressionLevel`."),
        ToolOption(key: .macMetadata, label: "Preserve macOS metadata",
                   hint: "Preserves resource forks, xattrs, quarantine, and ACLs.",
                   control: .toggle),
        ToolOption(key: .symlinks, label: "Preserve symbolic links",
                   hint: "ditto preserves metadata and file types rather than dereferencing.",
                   control: .toggle),
        ToolOption(key: .keepParent, label: "Keep parent directory",
                   hint: "Embed the source directory name in the destination archive.",
                   control: .toggle),
    ]

    private static let libarchiveZipOptions: [ToolOption] = [
        ToolOption(key: .compressionLevel, label: "Compression level",
                   hint: "libarchive ZIP deflate level.",
                   control: .level(0, 9)),
        ToolOption(key: .zipCompressionMethod, label: "ZIP compression",
                   hint: "libarchive ZIP module compression method.",
                   control: .menu(["store", "deflate"])),
        passwordOption,
        ToolOption(key: .zipEncryptionType, label: "Encryption type",
                   hint: "libarchive traditional ZIP or WinZip AES encryption.",
                   control: .menu(["zipcrypt", "aes128", "aes256"])),
        ToolOption(key: .excludedPaths, label: "Exclude",
                   control: .pathList),
        ToolOption(key: .excludeVCS, label: "Exclude VCS metadata",
                   hint: "Skip Git, Mercurial, CVS, SVN, and other VCS directories.",
                   control: .toggle),
        ToolOption(key: .macMetadata, label: "Preserve macOS metadata",
                   hint: "Store macOS extended attributes and resource metadata.",
                   control: .toggle),
        ToolOption(key: .symlinks, label: "Follow symbolic links",
                   control: .toggle),
    ]

    private static let libarchiveIsoOptions: [ToolOption] = [
        ToolOption(key: .blockSize, label: "Block size (512-byte records)",
                   hint: "Usually only needed for tape-style image layouts.",
                   control: .level(1, 126)),
        ToolOption(key: .excludedPaths, label: "Exclude",
                   control: .pathList),
        ToolOption(key: .excludeVCS, label: "Exclude VCS metadata",
                   control: .toggle),
        ToolOption(key: .macMetadata, label: "Preserve macOS metadata",
                   control: .toggle),
        ToolOption(key: .acl, label: "Preserve ACLs",
                   control: .toggle),
        ToolOption(key: .xattr, label: "Preserve xattrs",
                   control: .toggle),
        ToolOption(key: .symlinks, label: "Follow symbolic links",
                   control: .toggle),
    ]

    private static let libarchiveCpioOptions: [ToolOption] = [
        ToolOption(key: .tarFormat, label: "Header format",
                   hint: "CPIO/PAX header dialect.",
                   control: .menu(["newc", "odc", "pwb", "bin", "pax", "ustar"])),
        ToolOption(key: .compressionAlgorithm, label: "Compression",
                   hint: "libarchive output compression.",
                   control: .menu(["none", "gzip", "bzip2", "xz", "lzma",
                                   "zstd", "lz4", "lzo"])),
        ToolOption(key: .blockSize, label: "Block size",
                   hint: "Output record size.",
                   control: .level(512, 10240)),
        ToolOption(key: .symlinks, label: "Follow symbolic links",
                   control: .toggle),
        ToolOption(key: .numericOwner, label: "Numeric owner IDs",
                   hint: "Use numeric UID/GID values instead of names.",
                   control: .toggle),
        ToolOption(key: .preserveModificationTime, label: "Preserve modification time",
                   hint: "Reset extracted file timestamps from the archive.",
                   control: .toggle),
        ToolOption(key: .excludedPaths, label: "Exclude",
                   control: .pathList),
    ]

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

    private static func libarchiveTarOptions(for format: ArchiveFormat) -> [ToolOption] {
        var options = tarOptions(for: format)
        options.append(contentsOf: [
            ToolOption(key: .absolutePaths, label: "Absolute paths",
                       hint: "Preserve leading slashes and absolute pathnames.",
                       control: .toggle),
            ToolOption(key: .archiveFFlags, label: "Archive file flags",
                       hint: "Preserve BSD/macOS file flags.",
                       control: .toggle),
            ToolOption(key: .readSparse, label: "Read sparse files",
                       hint: "Preserve sparse-file hole information.",
                       control: .toggle),
            ToolOption(key: .oneFileSystem, label: "One filesystem",
                       hint: "Do not cross mount points.",
                       control: .toggle),
            ToolOption(key: .numericOwner, label: "Numeric owners",
                       hint: "Use numeric UID/GID values instead of names.",
                       control: .toggle),
            ToolOption(key: .safeWrites, label: "Atomic writes",
                       hint: "Create temporary files and atomically replace existing files.",
                       control: .toggle),
            ToolOption(key: .keepOldFiles, label: "Keep existing files",
                       hint: "Do not overwrite existing files during extraction.",
                       control: .toggle),
            ToolOption(key: .keepNewerFiles, label: "Keep newer files",
                       hint: "Do not replace files that are newer than archive entries.",
                       control: .toggle),
            ToolOption(key: .acl, label: "Preserve ACLs",
                       hint: "Store POSIX.1e or NFSv4 ACL metadata.",
                       control: .toggle),
            ToolOption(key: .xattr, label: "Preserve xattrs",
                       hint: "Store extended attributes.",
                       control: .toggle),
            ToolOption(key: .macMetadata, label: "Preserve macOS metadata",
                       hint: "Store copyfile(3) metadata, ACLs, and extended attributes.",
                       control: .toggle),
            ToolOption(key: .excludeVCS, label: "Exclude VCS metadata",
                       hint: "Skip Git, Mercurial, CVS, SVN, and similar internals.",
                       control: .toggle),
            ToolOption(key: .symlinks, label: "Follow symbolic links",
                       hint: "Archive link targets instead of symbolic-link entries.",
                       control: .toggle),
            ToolOption(key: .excludedPaths, label: "Exclude",
                   control: .pathList),
        ])
        return options
    }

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
    /// `extraSwitches` are inserted after the option switches and before
    /// the inputs (exclusion patterns, verbosity flags, …).
    /// Returns nil when the pair has no supported create path.
    public static func sevenZipArguments(format: ArchiveFormat,
                                         output: String,
                                         inputs: [String],
                                         options: OperationOptions,
                                         extraSwitches: [String] = []) -> [String]? {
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
            args.append(contentsOf: extraSwitches)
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
            args.append(contentsOf: extraSwitches)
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

    /// Apple ditto ZIP creation.
    public static func dittoZipArguments(output: String,
                                         inputs: [String],
                                         options: OperationOptions) -> [String]? {
        var args = ["-c", "-k"]
        if let level = options.compressionLevel {
            args.append(contentsOf: ["--zlibCompressionLevel", String(level)])
        }
        if options.keepParent == true { args.append("--keepParent") }
        args.append(contentsOf: inputs)
        args.append(output)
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
        if options.acl == true { args.append("--acls") }
        if options.xattr == true { args.append("--xattrs") }
        if options.macMetadata == true { args.append("--mac-metadata") }
        if options.excludeVCS == true { args.append("--exclude-vcs") }
        if options.symlinks == true { args.append("-L") }
        if options.numericOwner == true { args.append("-n") }
        if options.preserveModificationTime == true { args.append("-m") }
        if options.absolutePaths == true { args.append("-P") }
        if options.archiveFFlags == true { args.append("--fflags") }
        if options.readSparse == true { args.append("--read-sparse") }
        if options.oneFileSystem == true { args.append("--one-file-system") }
        if options.numericOwner == true { args.append("--numeric-owner") }
        if options.safeWrites == true { args.append("--safe-writes") }
        if options.keepOldFiles == true { args.append("-k") }
        if options.keepNewerFiles == true { args.append("--keep-newer-files") }
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["--exclude", pattern])
        }
        let optionKeys = tarOptionKeys(for: format, options: options)
        if !optionKeys.isEmpty {
            args.append(contentsOf: ["--options", optionKeys.joined(separator: ",")])
        }
        args.append(contentsOf: ["-f", output])
        args.append(contentsOf: inputs)
        return args
    }

    /// libarchive bsdtar ZIP creation.
    public static func libarchiveZipArguments(output: String,
                                              inputs: [String],
                                              options: OperationOptions) -> [String]? {
        var args = ["-a", "-cf", output]
        var zipOptions: [String] = []
        if let level = options.compressionLevel {
            zipOptions.append("zip:compression-level=\(level)")
        }
        if let method = options.zipCompressionMethod {
            zipOptions.append("zip:compression=\(method)")
        }
        if let encryption = options.zipEncryptionType {
            zipOptions.append("zip:encryption=\(encryption)")
        }
        if !zipOptions.isEmpty {
            args.append(contentsOf:["--options", zipOptions.joined(separator:",")])
        }
        if let password = options.password, !password.isEmpty {
            args.append(contentsOf: ["--passphrase", password])
        }
        if let level = options.compressionLevel {
            args.append(contentsOf: ["--options", "zip:compression-level=\(level)"])
        }
        if options.macMetadata == true { args.append("--mac-metadata") }
        if options.excludeVCS == true { args.append("--exclude-vcs") }
        if options.symlinks == true { args.append("-L") }
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["--exclude", pattern])
        }
        args.append(contentsOf: inputs)
        return args
    }

    /// libarchive bsdtar 7-Zip creation. libarchive supports 7zip writer
    /// on macOS when selected via `-a/--format`.
    public static func libarchiveSevenZipArguments(output: String,
                                                   inputs: [String],
                                                   options: OperationOptions) -> [String]? {
        var args = ["-a", "-cf", output, "--format", "7zip"]
        if let password = options.password, !password.isEmpty {
            args.append(contentsOf: ["--passphrase", password])
        }
        if let level = options.compressionLevel {
            args.append(contentsOf: ["--options", "7zip:compression-level=\(level)"])
        }
        if options.macMetadata == true { args.append("--mac-metadata") }
        if options.symlinks == true { args.append("-L") }
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["--exclude", pattern])
        }
        args.append(contentsOf: inputs)
        return args
    }

    /// libarchive bsdtar ISO creation.
    public static func libarchiveIsoArguments(output: String,
                                              inputs: [String],
                                              options: OperationOptions) -> [String]? {
        var args = ["-c", "-f", output, "--format", "iso9660"]
        if let block = options.blockSize {
            args.append(contentsOf: ["-b", String(block)])
        }
        if options.acl == true { args.append("--acls") }
        if options.xattr == true { args.append("--xattrs") }
        if options.macMetadata == true { args.append("--mac-metadata") }
        if options.excludeVCS == true { args.append("--exclude-vcs") }
        if options.symlinks == true { args.append("-L") }
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["--exclude", pattern])
        }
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
        if let compression = options.compressionAlgorithm,
           !compression.isEmpty, compression != "none" {
            switch compression {
            case "gzip": args.append("-z")
            case "bzip2": args.append("-y")
            case "xz": args.append("-J")
            case "lzma": args.append("--lzma")
            case "zstd": args.append("--zstd")
            case "lz4": args.append("--lz4")
            case "lzo": args.append("--lzop")
            default: break
            }
        }
        if options.symlinks == true { args.append("-L") }
        for pattern in options.excludedPaths where !pattern.isEmpty {
            args.append(contentsOf: ["--exclude", pattern])
        }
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
        if let block = options.aaBlockSize {
            args.append(contentsOf: ["-b", formatBytes(block)])
        }
        if options.aaDedup == true { args.append("-enable-dedup") }
        if options.aaHoles == true { args.append("-enable-holes") }
        if options.aaIgnoreEPERM == true { args.append("-ignore-eperm") }
        if let checksum = options.aaChecksum, !checksum.isEmpty {
            args.append(contentsOf: ["-checksum", checksum])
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
        if options.squashfsNoDuplicates == true { args.append("-no-duplicates") }
        if let uid = options.squashfsUID { args.append(contentsOf:["-force-uid", String(uid)]) }
        if let gid = options.squashfsGID { args.append(contentsOf:["-force-gid", String(gid)]) }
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
        if options.wimACL == true { args.append("--strict-acls") }
        if options.wimRPFix == true { args.append("--rpfix") }
        if options.wimWIMBoot == true { args.append("--wimboot") }
        if options.wimDereference == true { args.append("--dereference") }
        if options.wimSnapshot == true { args.append("--snapshot") }
        if let chunkSize = options.wimChunkSize {
            args.append(contentsOf: ["--chunk-size=" + String(chunkSize)])
        }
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
            if options.extreme == true { args.append("-e") }
            args.append(input)
            return args
        case (.zstd, "zstd"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append("-\(level)") }
            if let threads = options.threads { args.append("-T\(threads)") }
            if options.ultra == true { args.append("--ultra") }
            if options.rsyncable == true { args.append("--rsyncable") }
            if let dictionary = options.dictionary, !dictionary.isEmpty {
                args.append(contentsOf:["-D", dictionary])
            }
            args.append(input)
            return args
        case (.brotli, "brotli"):
            var args = ["-c"]
            if let level = options.compressionLevel { args.append(contentsOf: ["-q", String(level)]) }
            if let lgwin = options.lgwin { args.append(contentsOf:["-w", String(lgwin)]) }
            if let dictionary = options.dictionary, !dictionary.isEmpty {
                args.append(contentsOf:["-D", dictionary])
            }
            if options.largeWindow == true { args.append("--large_window") }
            if options.concatenated == true { args.append("-K") }
            if options.copyStat == false { args.append("-n") }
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
    public var compressionLevel: Int?
    public var solid: Bool?
    public var dictionarySize: Int64?
    public var headerEncryption: Bool?
    public var tarFormat: String?
    public var blockSize: Int?
    public var isoVolumeID: String?
    public var isoSystemID: String?
    public var isoPublisherID: String?
    public var isoApplicationID: String?
    public var isoPreparerID: String?
    public var isoCopyrightFile: String?
    public var isoAbstractFile: String?
    public var isoBiblioFile: String?
    public var isoLevel: String?
    public var joliet: Bool?
    public var rockRidge: Bool?
    public var hfsPlus: Bool?
    public var bootIndex: Int?
    public var wimCompression: String?
    public var wimChunkSize: Int64?
    public var squashfsCompression: String?
    public var squashfsBlockSize: Int?
    public var squashfsFragments: Bool?
    public var squashfsExports: Bool?
    public var squashfsXattrs: Bool?
    public var squashfsDuplicates: Bool?

    public init(methods: [String] = [], encrypted: Bool = false,
                compressionLevel: Int? = nil, solid: Bool? = nil,
                dictionarySize: Int64? = nil, headerEncryption: Bool? = nil,
                tarFormat: String? = nil, blockSize: Int? = nil,
                isoVolumeID: String? = nil, isoSystemID: String? = nil,
                isoPublisherID: String? = nil, isoApplicationID: String? = nil,
                isoPreparerID: String? = nil, isoCopyrightFile: String? = nil,
                isoAbstractFile: String? = nil, isoBiblioFile: String? = nil,
                isoLevel: String? = nil,
                joliet: Bool? = nil, rockRidge: Bool? = nil, hfsPlus: Bool? = nil,
                bootIndex: Int? = nil, wimCompression: String? = nil,
                wimChunkSize: Int64? = nil, squashfsCompression: String? = nil,
                squashfsBlockSize: Int? = nil, squashfsFragments: Bool? = nil,
                squashfsExports: Bool? = nil, squashfsXattrs: Bool? = nil,
                squashfsDuplicates: Bool? = nil) {
        self.methods = methods
        self.encrypted = encrypted
        self.compressionLevel = compressionLevel
        self.solid = solid
        self.dictionarySize = dictionarySize
        self.headerEncryption = headerEncryption
        self.tarFormat = tarFormat
        self.blockSize = blockSize
        self.isoVolumeID = isoVolumeID
        self.isoSystemID = isoSystemID
        self.isoPublisherID = isoPublisherID
        self.isoApplicationID = isoApplicationID
        self.isoPreparerID = isoPreparerID
        self.isoCopyrightFile = isoCopyrightFile
        self.isoAbstractFile = isoAbstractFile
        self.isoBiblioFile = isoBiblioFile
        self.isoLevel = isoLevel
        self.joliet = joliet
        self.rockRidge = rockRidge
        self.hfsPlus = hfsPlus
        self.bootIndex = bootIndex
        self.wimCompression = wimCompression
        self.wimChunkSize = wimChunkSize
        self.squashfsCompression = squashfsCompression
        self.squashfsBlockSize = squashfsBlockSize
        self.squashfsFragments = squashfsFragments
        self.squashfsExports = squashfsExports
        self.squashfsXattrs = squashfsXattrs
        self.squashfsDuplicates = squashfsDuplicates
    }
}

public extension ArchiveOptionCommand {
    static func parseArchiveOptionBytes(_ text: String) -> Int64? {
        let normalized = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let number = Int64(normalized.dropLast().isEmpty
                                 ? normalized
                                 : normalized.filter(\.isNumber)) else { return nil }
        if normalized.hasSuffix("g") { return number * 1_073_741_824 }
        if normalized.hasSuffix("m") { return number * 1_048_576 }
        if normalized.hasSuffix("k") { return number * 1024 }
        return number
    }

    /// Parse `7z l -slt` stdout into the facts the pane can reflect.
    /// Pure string parsing — no process involved.
    static func parseAppliedFacts(listOutput: String) -> AppliedArchiveFacts {
        var methods: [String] = []
        var encrypted = false
        var compressionLevel: Int?
        var solid: Bool?
        var dictionarySize: Int64?
        var headerEncryption: Bool?
        for line in listOutput.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[line.startIndex..<eq]
                .trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...]
                .trimmingCharacters(in: .whitespaces)
            switch key {
            case "Method":
                if !methods.contains(value) { methods.append(value) }
                if let colon = value.firstIndex(of: ":") {
                    let suffix = String(value[value.index(after: colon)...])
                        .trimmingCharacters(in: .whitespaces)
                    if let level = Int(suffix) {
                        compressionLevel = level
                    } else if let bytes = parseArchiveOptionBytes(suffix) {
                        dictionarySize = bytes
                    }
                }
            case "Block":
                if value.lowercased().contains("solid") { solid = true }
            case "Solid":
                solid = (value == "+")
            case "Encrypted":
                if value == "+" { encrypted = true }
            case "Dictionary Size":
                if let bytes = Int64(value.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()),
                   bytes > 0 { dictionarySize = bytes }
            case "Header Encryption":
                headerEncryption = (value == "+")
            case "Headers Size":
                break
            default:
                break
            }
        }
        if methods.count > 1 {
            solid = true
        }
        return AppliedArchiveFacts(methods: methods, encrypted: encrypted,
                                   compressionLevel: compressionLevel,
                                   solid: solid,
                                   dictionarySize: dictionarySize,
                                   headerEncryption: headerEncryption)
    }
}