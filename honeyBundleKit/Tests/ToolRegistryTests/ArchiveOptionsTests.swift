import Testing
import Foundation
@testable import ToolRegistry
import ArchiveKit

struct OptionSchemaTests {
    @Test func replaceOriginalRequiresNativeInPlaceSupport() {
        #expect(ArchiveWriter.canModifyInPlace(format: .sevenZip, toolID: "7z",
                                              optionsDirty: false, formatChanged: false))
        #expect(ArchiveWriter.canModifyInPlace(format: .zip, toolID: "7z",
                                              optionsDirty: false, formatChanged: false))
        #expect(!ArchiveWriter.canModifyInPlace(format: .tar, toolID: "libarchive",
                                               optionsDirty: false, formatChanged: false))
        #expect(!ArchiveWriter.canModifyInPlace(format: .iso, toolID: "xorriso",
                                               optionsDirty: false, formatChanged: false))
        #expect(!ArchiveWriter.canModifyInPlace(format: .sevenZip, toolID: "7z",
                                               optionsDirty: true, formatChanged: false))
    }
    @Test func sevenZipFormatExposesFullOptionSet() {
        let keys = Set(OptionSchema.schemas(for: .sevenZip, toolID: "7z").map(\.key))
        #expect(keys.contains(.compressionLevel))
        #expect(keys.contains(.compressionMethod))
        #expect(keys.contains(.solid))
        #expect(keys.contains(.dictionarySize))
        #expect(keys.contains(.volumeSize))
        #expect(keys.contains(.password))
        #expect(keys.contains(.headerEncryption))
        #expect(keys.contains(.encryptionMethod))
        #expect(keys.contains(.sfx))
        #expect(keys.contains(.storeSymlinks))
        #expect(keys.contains(.storeNTFSTimes))
        #expect(keys.contains(.updateMode))
    }

    @Test func sevenZipZipFormatHasNoSolidHeaderEncOrSplit() {
        let keys = Set(OptionSchema.schemas(for: .zip, toolID: "7z").map(\.key))
        #expect(keys == [.compressionLevel, .password, .encryptionMethod])
    }

    @Test func infoZipExitsRealOptionSet() {
        let keys = Set(OptionSchema.schemas(for: .zip, toolID: "zip").map(\.key))
        #expect(keys == [.compressionLevel, .password, .recurse,
                         .junkPaths, .symlinks, .excludedPaths])
    }

    @Test func tarVariantsOnlyOfferSupportedLevelKeys() {
        // bzip2 has no compression-level key in bsdtar (tar.man).
        let bz2Keys = Set(OptionSchema.schemas(for: .tarBz2, toolID: "tar").map(\.key))
        #expect(!bz2Keys.contains(.compressionLevel))
        let xzKeys = Set(OptionSchema.schemas(for: .tarXz, toolID: "tar").map(\.key))
        #expect(xzKeys.contains(.compressionLevel))
        #expect(xzKeys.contains(.threads))
    }

    @Test func tarNeverOffersPasswordSolidOrSplit() {
        for format in [ArchiveFormat.tar, .tarGz, .tarBz2, .tarXz, .tarZst] {
            let keys = Set(OptionSchema.schemas(for: format, toolID: "tar").map(\.key))
            #expect(!keys.contains(.password))
            #expect(!keys.contains(.solid))
            #expect(!keys.contains(.volumeSize))
        }
    }

    @Test func readOnlyPairsOfferNoOptions() {
        // unar/cabextract are read-only (D6 + matrix §6).
        #expect(OptionSchema.schemas(for: .rar, toolID: "unar").isEmpty)
        #expect(OptionSchema.schemas(for: .cab, toolID: "cabextract").isEmpty)
        // 7z cannot write tar variants in one step.
        #expect(OptionSchema.schemas(for: .tarGz, toolID: "7z").isEmpty)
    }

    @Test func streamLevelRangesMatchTools() {
        func levelRange(_ format: ArchiveFormat, _ tool: String) -> ClosedRange<Int>? {
            guard case .level(let lo, let hi)? =
                    OptionSchema.schemas(for: format, toolID: tool)
                        .first(where: { $0.key == .compressionLevel })?.control
            else { return nil }
            return lo...hi
        }
        #expect(levelRange(.gzip, "gzip") == 1...9)
        #expect(levelRange(.xz, "xz") == 0...9)
        #expect(levelRange(.zstd, "zstd") == 1...19)
        #expect(levelRange(.brotli, "brotli") == 0...11)
    }
}

struct ArchiveOptionCommandTests {
    @Test func sevenZip7zFormatArguments() {
        var opts = OperationOptions()
        opts.compressionLevel = 7
        opts.solid = true
        opts.dictionarySize = 16 * 1024 * 1024
        opts.password = "secret"
        opts.headerEncryption = true
        opts.encryptionMethod = "AES-256"
        #expect(ArchiveOptionCommand.sevenZipArguments(
            format: .sevenZip, output: "out.7z", inputs: ["a", "b"],
            options: opts)
            == ["a", "out.7z", "-mx7", "-ms=on", "-md16m",
                "-psecret", "-mhe=on", "a", "b"])
    }

    @Test func sevenZipVolumesAndDefaultSolidOff() {
        var opts = OperationOptions()
        opts.volumeSize = 4_700_000_000
        opts.solid = false
        #expect(ArchiveOptionCommand.sevenZipArguments(
            format: .sevenZip, output: "out.7z", inputs: ["a"], options: opts)
            == ["a", "out.7z", "-ms=off", "-v4g", "a"])
    }

    @Test func sevenZipZipFormatNoSolidOrHeaderEncryption() {
        var opts = OperationOptions()
        opts.compressionLevel = 9
        opts.password = "pw"
        // headerEncryption is not offered for zip via 7zz; even if stale
        // values linger, restricted(to:) strips them before building.
        opts.headerEncryption = true
        let offered = OptionSchema.schemas(for: .zip, toolID: "7z").map(\.key)
        opts = opts.restricted(to: offered)
        #expect(ArchiveOptionCommand.sevenZipArguments(
            format: .zip, output: "out.zip", inputs: ["f"], options: opts)
            == ["a", "-tzip", "out.zip", "-mx9", "-ppw", "f"])
    }

    @Test func infoZipArgumentOrder() {
        var opts = OperationOptions()
        opts.recurse = true
        opts.compressionLevel = 9
        opts.junkPaths = true
        opts.password = "pw"
        opts.excludedPaths = ["*.o", "build/"]
        #expect(ArchiveOptionCommand.infoZipArguments(
            output: "out.zip", inputs: ["dir"], options: opts)
            == ["-r", "-9", "-j", "-Ppw", "out.zip", "dir",
                "-x", "*.o", "-x", "build/"])
    }

    @Test func tarGzLevelGoesThroughOptionsKey() {
        var opts = OperationOptions()
        opts.compressionLevel = 6
        opts.tarFormat = "pax"
        #expect(ArchiveOptionCommand.tarArguments(
            format: .tarGz, output: "out.tar.gz", inputs: ["d"], options: opts)
            == ["-c", "-z", "--format", "pax",
                "--options", "gzip:compression-level=6",
                "-f", "out.tar.gz", "d"])
    }

    @Test func tarXzThreadsCombineIntoOneOptionsArg() {
        var opts = OperationOptions()
        opts.compressionLevel = 9
        opts.threads = 4
        #expect(ArchiveOptionCommand.tarArguments(
            format: .tarXz, output: "out.tar.xz", inputs: ["d"], options: opts)?
            .contains("--options") == true)
        let args = ArchiveOptionCommand.tarArguments(
            format: .tarXz, output: "o.tar.xz", inputs: [], options: opts)!
        let optionsValue = args[args.firstIndex(of: "--options")! + 1]
        #expect(optionsValue == "xz:compression-level=9,xz:threads=4")
    }

    @Test func tarCreateOmitsExtractOnlyFlags() {
        var opts = OperationOptions()
        opts.preserveModificationTime = true
        opts.keepOldFiles = true
        opts.keepNewerFiles = true
        opts.safeWrites = true
        let args = ArchiveOptionCommand.tarArguments(
            format: .tar, output: "o.tar", inputs: ["d"], options: opts)!
        #expect(!args.contains("-m"))
        #expect(!args.contains("--keep-old-files"))
        #expect(!args.contains("--keep-newer-files"))
        #expect(!args.contains("--safe-writes"))
        // The libarchive create menu no longer offers the extract-only toggles.
        let keys = Set(OptionSchema.schemas(for: .tar, toolID: "libarchive")
            .map(\.key))
        #expect(!keys.contains(.keepOldFiles))
        #expect(!keys.contains(.keepNewerFiles))
        #expect(!keys.contains(.safeWrites))
    }

    @Test func streamBrotliAndZstdFlags() {
        var opts = OperationOptions()
        opts.compressionLevel = 11
        opts.concatenated = true
        // `-K` is input-only for brotli decompression.
        #expect(ArchiveOptionCommand.streamArguments(
            format: .brotli, toolID: "brotli", input: "f", options: opts)
            == ["-c", "-q", "11", "f"])
        opts.compressionLevel = 22
        opts.ultra = true
        // `--ultra` alone carries levels above 19; no duplicate `-22`.
        #expect(ArchiveOptionCommand.streamArguments(
            format: .zstd, toolID: "zstd", input: "f", options: opts)
            == ["-c", "-22", "--ultra", "f"])
    }

    @Test func tarBz2HasNoLevelFlag() {
        var opts = OperationOptions()
        opts.compressionLevel = 9 // stale; bzip2 offers no level key
        let args = ArchiveOptionCommand.tarArguments(
            format: .tarBz2, output: "o.tar.bz2", inputs: [], options: opts)!
        #expect(!args.contains { $0.contains("compression-level") })
    }

    @Test func streamArguments() {
        var opts = OperationOptions()
        opts.compressionLevel = 9
        opts.threads = 4
        #expect(ArchiveOptionCommand.streamArguments(
            format: .gzip, toolID: "pigz", input: "f", options: opts)
            == ["-c", "-9", "-p4", "f"])
        #expect(ArchiveOptionCommand.streamArguments(
            format: .xz, toolID: "xz", input: "f", options: opts)
            == ["-c", "-9", "-T4", "f"])
        #expect(ArchiveOptionCommand.streamArguments(
            format: .brotli, toolID: "brotli", input: "f", options: opts)
            == ["-c", "-q", "9", "f"])
    }

    @Test func byteFormatting() {
        #expect(ArchiveOptionCommand.formatBytes(16 * 1024 * 1024) == "16m")
        #expect(ArchiveOptionCommand.formatBytes(25_000_000_000) == "25g")
    }

    @Test func encryptionMethodTokens() {
        #expect(ArchiveOptionCommand.encryptionMethodToken("AES-256") == "aes-256")
        #expect(ArchiveOptionCommand.encryptionMethodToken("Plain") == "zipcrypto")
        #expect(ArchiveOptionCommand.encryptionMethodToken("nonsense") == "aes-256")
    }

    @Test func xorrisoAddsPathsThenBootBlocksThenCommit() {
        var opts = OperationOptions()
        opts.isoVolumeID = "HONEYBUNDLE"
        opts.joliet = true
        opts.bootImage = "/stage/boot/isolinux.bin"
        let args = ArchiveOptionCommand.xorrisoArguments(
            format: .iso, output: "out.iso", inputs: ["a", "b"], options: opts)!
        // `-add` first (terminated by `--`), boot blocks after, `-commit` last.
        #expect(args == ["-outdev", "out.iso", "-volid", "HONEYBUNDLE",
                         "-joliet", "on", "-add", "a", "b", "--",
                         "-boot_image", "any", "bin_path=/stage/boot/isolinux.bin",
                         "-boot_image", "any", "emul_type=no_emulation",
                         "-commit"])
        // No inputs: capture the staging cwd itself.
        #expect(ArchiveOptionCommand.xorrisoArguments(
            format: .iso, output: "o.iso", inputs: [], options: OperationOptions())
            == ["-outdev", "o.iso", "-add", ".", "--", "-commit"])
    }

    @Test func xorrisoFullContainerMetadataAndBootArguments() {
        var opts = OperationOptions()
        opts.isoVolumeID = "HONEYBUNDLE"
        opts.isoVolumeSetID = "SET"
        opts.isoPublisherID = "Publisher"
        opts.isoApplicationID = "Application"
        opts.isoLevel = "3"
        opts.rockRidge = true
        opts.joliet = true
        opts.acl = true
        opts.xattr = true
        opts.bootImage = "/stage/boot/isolinux.bin"
        opts.bootEmulation = "no_emulation"
        opts.bootLoadSize = 2048
        opts.bootInfoTable = true
        let args = ArchiveOptionCommand.xorrisoArguments(
            format: .iso, output: "out.iso", inputs: ["a"], options: opts)!
        #expect(args.contains("-volset_id"))
        #expect(args.contains("-publisher"))
        #expect(args.contains("-compliance"))
        #expect(args.contains("-acl"))
        #expect(args.contains("boot_info_table=on"))
        // Boot blocks follow `-add a --` and precede `-commit`.
        #expect(args.firstIndex(of: "-add")! < args.firstIndex(of: "-boot_image")!)
        #expect(args.firstIndex(of: "--")! < args.firstIndex(of: "-boot_image")!)
        #expect(args.last == "-commit")
    }

    @Test func cpioMapsBinToLibarchiveDialect() {
        var opts = OperationOptions()
        opts.tarFormat = "newc"
        #expect(ArchiveOptionCommand.cpioArguments(
            format: .cpio, output: "out.cpio", inputs: ["a"], options: opts)
            == ["--format", "newc", "-cf", "out.cpio", "a"])
        opts.tarFormat = "bin"
        #expect(ArchiveOptionCommand.cpioArguments(
            format: .cpio, output: "out.cpio", inputs: [], options: opts)
            == ["--format", "cpio", "-cf", "out.cpio"])
        // Stale `pwb` stored options map to the same dialect.
        opts.tarFormat = "pwb"
        #expect(ArchiveOptionCommand.cpioArguments(
            format: .cpio, output: "out.cpio", inputs: [], options: opts)
            == ["--format", "cpio", "-cf", "out.cpio"])
        // The libarchive menu offers only dialects bsdtar accepts.
        let cpioMenu = OptionSchema.schemas(for: .cpio, toolID: "libarchive")
            .first { $0.key == .tarFormat }
        if case .menu(let values)? = cpioMenu?.control {
            #expect(values == ["newc", "odc", "cpio", "pax", "ustar"])
        } else {
            Issue.record("expected a menu control for cpio tarFormat")
        }
    }

    @Test func arSkipsSymbolTablePass() {
        #expect(ArchiveOptionCommand.arArguments(
            output: "out.a", inputs: ["a.o", "b.o"], options: OperationOptions())
            == ["-rcS", "out.a", "a.o", "b.o"])
    }

    @Test func aaCapturesCwdWithOptionalAlgorithm() {
        var opts = OperationOptions()
        opts.compressionAlgorithm = "lzma"
        opts.threads = 4
        #expect(ArchiveOptionCommand.aaArguments(
            format: .aar, output: "out.aar", inputs: [], options: opts)
            == ["archive", "-d", ".", "-o", "out.aar", "-a", "lzma", "-t", "4"])
        #expect(ArchiveOptionCommand.aaArguments(
            format: .aar, output: "o.aar", inputs: [], options: OperationOptions())
            == ["archive", "-d", ".", "-o", "o.aar"])
    }

    @Test func squashfsRequiresNonexistentOutputFlag() {
        var opts = OperationOptions()
        opts.compressionAlgorithm = "zstd"
        opts.blockSize = 131072
        #expect(ArchiveOptionCommand.squashfsArguments(
            format: .squashfs, output: "out.squashfs", source: "/stage", options: opts)
            == ["/stage", "out.squashfs", "-noappend", "-comp", "zstd", "-b", "131072"])
    }

    @Test func wimCaptureNamesImageAndPreservesUnixData() {
        var opts = OperationOptions()
        opts.compressionAlgorithm = "maximum"
        opts.threads = 2
        #expect(ArchiveOptionCommand.wimArguments(
            format: .wim, output: "out.wim", source: "/stage", options: opts)
            == ["capture", "/stage", "out.wim", "honeyBundle",
                "--compress=maximum", "--threads=2", "--unix-data"])
        #expect(ArchiveOptionCommand.wimArguments(
            format: .wim, output: "o.wim", source: "s", options: OperationOptions())
            == ["capture", "s", "o.wim", "honeyBundle", "--unix-data"])
    }

    @Test func libarchiveSchemasExposeSupportedCreationKnobs() {
        let zipKeys = Set(OptionSchema.schemas(for: .zip, toolID: "libarchive").map(\.key))
        #expect(zipKeys.contains(.compressionLevel))
        #expect(zipKeys.contains(.password))
        #expect(zipKeys.contains(.macMetadata))

        let sevenKeys = Set(OptionSchema.schemas(for: .sevenZip, toolID: "libarchive").map(\.key))
        #expect(sevenKeys.contains(.compressionLevel))
        #expect(sevenKeys.contains(.password))

        let isoKeys = OptionSchema.schemas(for: .iso, toolID: "libarchive")
        #expect(isoKeys.isEmpty)

        let cpioKeys = Set(OptionSchema.schemas(for: .cpio, toolID: "libarchive").map(\.key))
        #expect(cpioKeys.contains(.tarFormat))
        #expect(cpioKeys.contains(.compressionAlgorithm))
    }

    @Test func libarchiveCommandArgumentsMatchVerifiedForms() {
        var opts = OperationOptions()
        opts.compressionLevel = 6
        opts.password = "secret"
        opts.macMetadata = true
        opts.excludeVCS = true
        let zipArgs = ArchiveOptionCommand.libarchiveZipArguments(
            output: "out.zip", inputs: ["a"], options: opts)!
        #expect(zipArgs.contains("--passphrase"))
        #expect(zipArgs.contains("--mac-metadata"))
        #expect(zipArgs.contains("--exclude-vcs"))
        #expect(zipArgs.last == "a")
        // F5: the level option is emitted once, in the combined
        // --options value — never as a second --options argument.
        #expect(zipArgs.filter { $0 == "--options" }.count == 1)
        #expect(zipArgs.contains("zip:compression-level=6"))

        let sevenArgs = ArchiveOptionCommand.libarchiveSevenZipArguments(
            output: "out.7z", inputs: ["a"], options: opts)!
        #expect(sevenArgs.contains("--format"))
        #expect(sevenArgs.contains("7zip"))
        #expect(sevenArgs.last == "a")

        let isoArgs = ArchiveOptionCommand.libarchiveIsoArguments(
            output: "out.iso", inputs: ["a"], options: opts)!
        #expect(isoArgs.contains("--format"))
        #expect(isoArgs.contains("iso9660"))
        #expect(isoArgs.last == "a")
    }

    @Test func dittoZipSchemaAndArguments() {
        let keys = Set(OptionSchema.schemas(for: .zip, toolID: "ditto").map(\.key))
        #expect(keys.contains(.compressionLevel))
        #expect(keys.contains(.keepParent))
        var opts = OperationOptions()
        opts.compressionLevel = 9
        opts.keepParent = true
        let args = ArchiveOptionCommand.dittoZipArguments(
            output: "out.zip", inputs: ["src"], options: opts)!
        #expect(args == ["-c", "-k", "--zlibCompressionLevel", "9",
                         "--keepParent", "src", "out.zip"])
    }

    @Test func containerSchemasOfferExpectedKeys() {
        let isoKeys = Set(OptionSchema.schemas(for: .iso, toolID: "xorriso").map(\.key))
        #expect(isoKeys.contains(.isoVolumeID))
        #expect(isoKeys.contains(.joliet))
        #expect(isoKeys.contains(.rockRidge))
        #expect(isoKeys.contains(.hfsPlus))
        #expect(isoKeys.contains(.bootImage))
        let aarKeys = Set(OptionSchema.schemas(for: .aar, toolID: "aa").map(\.key))
        #expect(aarKeys.contains(.compressionAlgorithm))
        #expect(aarKeys.contains(.threads))
        #expect(aarKeys.contains(.aaBlockSize))
        #expect(aarKeys.contains(.aaDedup))
        #expect(aarKeys.contains(.aaHoles))
        #expect(aarKeys.contains(.aaChecksum))
        let wimKeys = Set(OptionSchema.schemas(for: .wim, toolID: "wimlib").map(\.key))
        #expect(wimKeys.contains(.compressionAlgorithm))
        #expect(wimKeys.contains(.wimSolid))
        #expect(wimKeys.contains(.wimBoot))
        #expect(wimKeys.contains(.wimVerify))
        #expect(wimKeys.contains(.wimUnixData))
        let sqfsKeys = Set(OptionSchema.schemas(for: .squashfs, toolID: "mksquashfs").map(\.key))
        #expect(sqfsKeys.contains(.compressionAlgorithm))
        #expect(sqfsKeys.contains(.blockSize))
        #expect(sqfsKeys.contains(.squashfsFragments))
        #expect(sqfsKeys.contains(.squashfsXattrs))
        let cpioKeys = Set(OptionSchema.schemas(for: .cpio, toolID: "cpio").map(\.key))
        #expect(cpioKeys == [.tarFormat])
    }

    @Test func containerFormatGuardsRejectWrongFormats() {
        #expect(ArchiveOptionCommand.xorrisoArguments(
            format: .zip, output: "o", inputs: [], options: OperationOptions()) == nil)
        #expect(ArchiveOptionCommand.cpioArguments(
            format: .iso, output: "o", inputs: [], options: OperationOptions()) == nil)
        #expect(ArchiveOptionCommand.aaArguments(
            format: .zip, output: "o", inputs: [], options: OperationOptions()) == nil)
    }

    @Test func restrictedStripsUnsupportedKeys() {
        var opts = OperationOptions()
        opts.password = "pw"
        opts.solid = true
        opts.excludedPaths = ["*.o"]
        let stripped = opts.restricted(to: [.password])
        #expect(stripped.password == "pw")
        #expect(stripped.solid == nil)
        #expect(stripped.excludedPaths.isEmpty)
    }
}

struct AppliedFactsParseTests {
    @Test func parsesMethodAndEncryption() {
        let sample = """
        Listing archive: out.7z

        Path = a.txt
        Method = LZMA2:24
        Encrypted = -

        Path = b.txt
        Method = AES-256
        Encrypted = +

        Attributes = D....
        """
        let facts = ArchiveOptionCommand.parseAppliedFacts(listOutput: sample)
        #expect(facts.methods == ["LZMA2:24", "AES-256"])
        #expect(facts.encrypted)
    }

    @Test func parses7zOptionsForReadback() {
        let sample = """
        Method = LZMA2:24
        Solid = +
        Dictionary Size = 8388608
        Headers Size = 32
        Header Encryption = +
        Encrypted = +
        """
        let facts = ArchiveOptionCommand.parseAppliedFacts(listOutput: sample)
        #expect(facts.compressionLevel == 24)
        #expect(facts.solid == true)
        #expect(facts.dictionarySize == 8388608)
        #expect(facts.headerEncryption == true)
        #expect(facts.encrypted)
    }

    @Test func lzma2DictionarySuffixIsNotCompressionLevel() {
        let facts = ArchiveOptionCommand.parseAppliedFacts(
            listOutput: "Method = LZMA2:96k\nSolid = +\n")
        #expect(facts.compressionLevel == nil)
        #expect(facts.dictionarySize == Int64(96 * 1024))
        #expect(facts.solid == true)
    }

    @Test func plainArchiveIsNotEncrypted() {
        let facts = ArchiveOptionCommand.parseAppliedFacts(
            listOutput: "Path = a.txt\nMethod = Store\nEncrypted = -\n")
        #expect(facts.methods == ["Store"])
        #expect(!facts.encrypted)
    }
}