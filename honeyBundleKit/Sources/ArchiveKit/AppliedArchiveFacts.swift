import Foundation

/// Facts read back from an archive by its listing tool: codec, solid
/// flag, dictionary size, encryption, and format-specific metadata the
/// options pane reflects. Lives in ArchiveKit so `ArchiveListing` can
/// carry the facts parsed during the same pass that produced the entries.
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
