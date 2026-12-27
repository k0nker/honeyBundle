import Testing
import Foundation
@testable import ArchiveKit

struct ArchiveFormatTests {

    @Test func singleExportSupport() {
        // 7zz member extraction covers every format except the two
        // with no 7zz handler: .aar (aa extracts whole archives)
        // and .brotli (whole-file brotli -d -c only).
        #expect(ArchiveFormat.aar.supportsSingleExport == false)
        #expect(ArchiveFormat.brotli.supportsSingleExport == false)
        for format in ArchiveFormat.allCases
        where format != .aar && format != .brotli {
            #expect(format.supportsSingleExport, "unexpectedly unsupported: \(format.rawValue)")
        }
    }

    @Test func supportsStoredSymlinks() {
        // Every container format keeps links natively; the six
        // single-entry stream formats dereference.
        let streams: [ArchiveFormat] = [.gzip, .bzip2, .xz, .zstd, .lzma, .brotli]
        for stream in streams {
            #expect(stream.supportsStoredSymlinks == false,
                    "unexpectedly supported: \(stream.rawValue)")
        }
        for format in ArchiveFormat.allCases
        where !streams.contains(format) {
            #expect(format.supportsStoredSymlinks,
                    "unexpectedly unsupported: \(format.rawValue)")
        }
    }

    @Test func extensionDetection() {
        #expect(ArchiveFormat.format(forFileName: "a.7z") == .sevenZip)
        #expect(ArchiveFormat.format(forFileName: "a.zip") == .zip)
        #expect(ArchiveFormat.format(forFileName: "a.tar") == .tar)
        #expect(ArchiveFormat.format(forFileName: "a.tar.gz") == .tarGz)
        #expect(ArchiveFormat.format(forFileName: "a.TGZ") == .tarGz)
        #expect(ArchiveFormat.format(forFileName: "a.tbz2") == .tarBz2)
        #expect(ArchiveFormat.format(forFileName: "a.tar.xz") == .tarXz)
        #expect(ArchiveFormat.format(forFileName: "a.txz") == .tarXz)
        #expect(ArchiveFormat.format(forFileName: "a.tar.zst") == .tarZst)
        #expect(ArchiveFormat.format(forFileName: "a.gz") == .gzip)
        #expect(ArchiveFormat.format(forFileName: "a.bz2") == .bzip2)
        #expect(ArchiveFormat.format(forFileName: "a.xz") == .xz)
        #expect(ArchiveFormat.format(forFileName: "a.zst") == .zstd)
        #expect(ArchiveFormat.format(forFileName: "disk.img") == .diskImage)
        #expect(ArchiveFormat.format(forFileName: "disk.raw") == .diskImage)
        #expect(ArchiveFormat.format(forFileName: "disk.dmg") == .sevenZipAlias)
        #expect(ArchiveFormat.format(forFileName: "bundle.pkg") == .pkg)
        #expect(ArchiveFormat.format(forFileName: "archive.xar") == .sevenZipAlias)
        #expect(ArchiveFormat.format(forFileName: "payload.aar") == .aar)
        #expect(ArchiveFormat.format(forFileName: "boot.wim") == .wim)
        #expect(ArchiveFormat.format(forFileName: "root.squashfs") == .squashfs)
        #expect(ArchiveFormat.format(forFileName: "initramfs.cpio") == .cpio)
        #expect(ArchiveFormat.format(forFileName: "package.rpm") == .rpm)
        #expect(ArchiveFormat.format(forFileName: "static.a") == .arDeb)
        #expect(ArchiveFormat.format(forFileName: "classic.sit") == nil)
        #expect(ArchiveFormat.format(forFileName: "disk.vhdx") == .vhdx)
        #expect(ArchiveFormat.format(forFileName: "disk.qcow2") == .qcow2)
        #expect(ArchiveFormat.format(forFileName: "disk.vmdk") == .vmdk)
        #expect(ArchiveFormat.format(forFileName: "installer.msi") == .msi)
        #expect(ArchiveFormat.format(forFileName: "noext") == nil)
        #expect(ArchiveFormat.format(forFileName: "a.txt") == nil)
    }

    @Test func baseNameStripsEveryArchiveExtension() {
        // Save prefills and Save As normalization both build on this so a
        // name like test.tar.bz2 can never come back doubled.
        #expect(ArchiveFormat.baseName(forFileName: "test.tar.bz2") == "test")
        #expect(ArchiveFormat.baseName(forFileName: "test.tar.bz2.tar.bz2") == "test")
        #expect(ArchiveFormat.baseName(forFileName: "test.tar.gz") == "test")
        #expect(ArchiveFormat.baseName(forFileName: "test.7z") == "test")
        #expect(ArchiveFormat.baseName(forFileName: "test.zip") == "test")
        #expect(ArchiveFormat.baseName(forFileName: "app.3.72.1.tar.bz2") == "app.3.72.1")
        #expect(ArchiveFormat.baseName(forFileName: "notes.txt.gz") == "notes.txt")
        #expect(ArchiveFormat.baseName(forFileName: "notes.txt") == "notes.txt")
        #expect(ArchiveFormat.baseName(forFileName: "noext") == "noext")
        #expect(ArchiveFormat.baseName(forFileName: "UPPER.TAR.BZ2") == "UPPER")
    }

    @Test func contentTypeUTIs() {
        #expect(ArchiveFormat.tarBz2.contentType.identifier == "public.bzip2-archive")
        #expect(ArchiveFormat.tarGz.contentType.identifier == "org.gnu.gnu-zip-tar-archive")
        #expect(ArchiveFormat.tarXz.contentType.identifier == "org.tukaani.xz-archive")
        #expect(ArchiveFormat.tarZst.contentType.identifier == "org.zstd.zstd-archive")
        #expect(ArchiveFormat.gzip.contentType.identifier == "org.gnu.gnu-zip-archive")
        #expect(ArchiveFormat.zip.contentType.identifier == "public.zip-archive")
        #expect(ArchiveFormat.sevenZip.contentType.identifier == "org.7-zip.7-zip-archive")
        #expect(ArchiveFormat.tar.contentType.identifier == "public.tar-archive")
        #expect(ArchiveFormat.iso.contentType.identifier == "public.iso-image")
        #expect(ArchiveFormat.aar.contentType.identifier == "com.apple.archive")
    }

    @Test func sevenZipAliasExtensions() {
        for name in ["comic.cb7", "comic.cbt", "comic.cbz", "book.epub",
                     "doc.docx", "sheet.xlsx", "slides.pptx", "app.apk",
                     "app.aab", "app.ipa", "app.xapk", "pkg.jar",
                     "pkg.war", "pkg.whl", "pkg.gem", "pkg.nupkg",
                     "img.udf", "img.hfs", "img.ext4", "img.qcow2c",
                     "img.ova", "img.dmg", "img.pet", "img.slp",
                     "sys.dll", "sys.sys", "doc.ods", "doc.odt",
                     "doc.odp", "doc.ott", "doc.stw", "doc.sxc",
                     "doc.sxd", "doc.sxi", "doc.sxw", "doc.dot",
                     "doc.xls", "doc.ppt", "doc.pps", "doc.pot",
                     "doc.mpp", "doc.iwa", "doc.pages", "doc.key",
                     "doc.numbers", "movie.flv", "app.swf", "app.fla",
                     "app.xpi", "app.crx", "app.msix", "app.appx",
                     "app.vsix", "app.air", "app.imf", "app.chm",
                     "app.hxs", "app.pak", "app.pk3", "app.iwd",
                     "app.u3p", "app.kmz", "app.mslz", "app.bsz",
                     "app.rmskin", "app.wal", "app.wsz", "app.wmz",
                     "app.xip", "app.mub",                      "app.dwfx", "app.3mf",
                     "app.vsdx", "app.mmzx", "app.aasx", "app.slx",
                     "app.scdoc", "app.xps", "app.oxps", "app.jtx",
                     "app.cddx", "app.familyx", "app.fdix",
                     "app.semblio", "app.cspkg", "app.ipk",
                     "app.smpk", "app.zim", "app.xzm", "app.mlc",
                     "app.mui", "app.appv", "app.appxbundle",
                     "app.dwfx", "app.smzip", "app.ppmd",
                     "app.pmdx", "app.pmvx", "app.tmdx",
                     "app.prdx", "app.gnm", "app.man", "app.lit",
                     "app.pcv", "app.maff", "app.scap", "app.uefif",
                     "app.chi", "app.chq", "app.chw", "app.hxi",
                     "app.hxr", "app.hxq", "app.hxw", "app.ima",
                     "app.imz", "app.mdf", "app.gpt", "app.fat",
                     "app.ntfs", "app.sfs", "app.cramfs", "app.image",
                     "app.hfsx", "app.apm", "app.ext", "app.ext2",
                     "app.ext3", "app.pk4", "app.sxc", "app.stc",
                     "app.std", "app.sti", "app.sxg", "app.sxm",
                     "app.ots", "app.odm", "app.oth", "app.oxt",
                     "app.odb", "app.odf", "app.odg", "app.otg",
                     "app.dotx", "app.xltx", "app.pptx", "app.xlt",
                     "app.pmdx"] {
            #expect(ArchiveFormat.format(forFileName: name) == .sevenZipAlias,
                    "expected .sevenZipAlias for \(name)")
        }
        // Real formats keep their own case; the alias never shadows them.
        #expect(ArchiveFormat.format(forFileName: "a.7z") == .sevenZip)
        #expect(ArchiveFormat.format(forFileName: "a.zip") == .zip)
        #expect(ArchiveFormat.format(forFileName: "a.tar") == .tar)
        #expect(ArchiveFormat.format(forFileName: "a.wim") == .wim)
        #expect(ArchiveFormat.format(forFileName: "a.cab") == .cab)
        #expect(ArchiveFormat.format(forFileName: "a.rar") == .rar)
        #expect(ArchiveFormat.format(forFileName: "a.pkg") == .pkg)
        #expect(ArchiveFormat.format(forFileName: "a.qcow") == .qcow)
        #expect(ArchiveFormat.format(forFileName: "a.vhdx") == .vhdx)
        #expect(ArchiveFormat.format(forFileName: "a.msi") == .msi)
        #expect(ArchiveFormat.format(forFileName: "a.zst") == .zstd)
        #expect(ArchiveFormat.format(forFileName: "a.txt") == nil)
    }

    @Test func sevenZipAliasIsReadOnly() {
        #expect(ArchiveFormat.sevenZipAlias.isCreatable == false)
        #expect(ArchiveFormat.sevenZipAlias.isContainer == true)
        #expect(ArchiveFormat.standaloneOutputName(forPath: "comic.cbz")
                == "comic.cbz")
        #expect(ArchiveFormat.standaloneOutputName(forPath: "app.apk")
                == "app.apk")
    }

    @Test func dottedNamesStillMatchCompoundSuffixes() {
        // Dots before the archive extension (version numbers, dates, app
        // bundles) must not defeat compound suffix detection.
        #expect(ArchiveFormat.format(forFileName: "FileZilla_3.72.1_macos-arm64.app.tar.bz2") == .tarBz2)
        #expect(ArchiveFormat.format(forFileName: "honeybundle-1.0.tar.bz2") == .tarBz2)
        #expect(ArchiveFormat.format(forFileName: "backup.2024-12-21.tar.gz") == .tarGz)
        #expect(ArchiveFormat.format(forFileName: "app.v2.tar.xz") == .tarXz)
        #expect(ArchiveFormat.format(forFileName: "release.1.0.0.tar.zst") == .tarZst)
        #expect(ArchiveFormat.format(forFileName: "notes.2024.txt.gz") == .gzip)
        #expect(ArchiveFormat.format(forFileName: "data.1.bz2") == .bzip2)
    }

    @Test func standaloneOutputName() {
        #expect(ArchiveFormat.standaloneOutputName(forPath: "notes.txt.gz") == "notes.txt")
        #expect(ArchiveFormat.standaloneOutputName(forPath: "/tmp/a/b.TGZ") == "b.tar")
        #expect(ArchiveFormat.standaloneOutputName(forPath: "x.tar.gz") == "x.tar")
        #expect(ArchiveFormat.standaloneOutputName(forPath: "weird") == "weird")
    }

    @Test func magicSniffing() {
        #expect(ArchiveProbe.sniff(data: Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) == .sevenZip)
        #expect(ArchiveProbe.sniff(data: Data([0x50, 0x4B, 0x03, 0x04])) == .zip)
        #expect(ArchiveProbe.sniff(data: Data([0x1F, 0x8B])) == .gzip)
        #expect(ArchiveProbe.sniff(data: Data("BZh9".utf8)) == .bzip2)
        #expect(ArchiveProbe.sniff(data: Data([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) == .xz)
        #expect(ArchiveProbe.sniff(data: Data([0x28, 0xB5, 0x2F, 0xFD])) == .zstd)
        #expect(ArchiveProbe.sniff(data: Data("plain text".utf8)) == nil)
    }

    @Test func tarMagicAtOffset257() {
        var data = Data(count: 512)
        data.replaceSubrange(257..<262, with: Data("ustar".utf8))
        #expect(ArchiveProbe.sniff(data: data) == .tar)
    }

    @Test func arMagic() {
        #expect(ArchiveProbe.sniff(data: Data("!<arch>\ndebian-binary".utf8)) == .arDeb)
    }

    @Test func isoMagicAtOffset32768() {
        // ISO 9660: type 0x01 + "CD001" at offset 32768.
        var iso = Data(count: 40_000)
        iso[32768] = 0x01
        iso.replaceSubrange(32769..<32774, with: Data("CD001".utf8))
        #expect(ArchiveProbe.sniff(data: iso) == .iso)

        // UDF: "BEA01" at the same offset.
        var udf = Data(count: 40_000)
        udf.replaceSubrange(32769..<32774, with: Data("BEA01".utf8))
        #expect(ArchiveProbe.sniff(data: udf) == .iso)

        // Arbitrary junk at the offset is not an image.
        #expect(ArchiveProbe.sniff(data: Data(count: 40_000)) == nil)
    }

    @Test func isoFileSniffSeeksToOffset32768() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mystery.bin")
        var data = Data(count: 40_000)
        data[32768] = 0x01
        data.replaceSubrange(32769..<32774, with: Data("CD001".utf8))
        try data.write(to: url)
        // The default 512-byte head read must not miss the offset-32768 PVD.
        #expect(ArchiveProbe.sniff(contentsOf: url) == .iso)
    }

    @Test func detectPrefersTarVariantOverGzipMagic() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tarGz = dir.appendingPathComponent("bundle.tar.gz")
        // gzip magic inside a .tar.gz name → tar.gz wins.
        try? Data([0x1F, 0x8B]).write(to: tarGz)
        #expect(ArchiveProbe.detect(url: tarGz) == .tarGz)

        // Extension lies (says .txt), magic says gzip → gzip wins.
        let liar = dir.appendingPathComponent("mystery.txt")
        try? Data([0x1F, 0x8B]).write(to: liar)
        #expect(ArchiveProbe.detect(url: liar) == .gzip)

        // No magic, no known extension → nil.
        let nothing = dir.appendingPathComponent("mystery.qqq")
        try? Data("hello".utf8).write(to: nothing)
        #expect(ArchiveProbe.detect(url: nothing) == nil)
    }
}


struct ArchiveListingSizeTests {

    @Test func compressedTotalSumsPackedSizes() {
        let listing = ArchiveListing(
            format: .zip,
            entries: [
                ArchiveEntry(path: "a.txt", uncompressedSize: 1000, compressedSize: 400),
                ArchiveEntry(path: "b.txt", uncompressedSize: 2000, compressedSize: 600),
                ArchiveEntry(path: "dir/", isDirectory: true),
                ArchiveEntry(path: "c.bin", uncompressedSize: 500, compressedSize: -1)
            ],
            toolPath: "/bin/7z",
            archiveSizeOnDisk: 5000)
        #expect(listing.totalCompressedSize == 1000)
        #expect(listing.totalUncompressedSize == 3500)
    }

    @Test func compressedTotalFallsBackToArchiveSizeForTarballs() {
        // tar listing: no per-entry packed sizes; the whole file's size is
        // the compressed figure (tar + gzip/xz/zstd wrapper).
        let listing = ArchiveListing(
            format: .tarGz,
            entries: [
                ArchiveEntry(path: "a.txt", uncompressedSize: 10_240),
                ArchiveEntry(path: "b.txt", uncompressedSize: 20_480)
            ],
            toolPath: "/usr/bin/tar",
            archiveSizeOnDisk: 8192)
        #expect(listing.totalCompressedSize == 8192)
        #expect(listing.totalUncompressedSize == 30_720)
    }

    @Test func compressedTotalUnknownWhenNothingReported() {
        let listing = ArchiveListing(
            format: .tar,
            entries: [ArchiveEntry(path: "a.txt", uncompressedSize: 10)],
            toolPath: "/usr/bin/tar")
        #expect(listing.totalCompressedSize == -1)
    }
}
