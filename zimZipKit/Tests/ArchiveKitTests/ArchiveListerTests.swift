import Testing
import Foundation
@testable import ArchiveKit

struct ArchiveFormatTests {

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
        #expect(ArchiveFormat.format(forFileName: "disk.dmg") == .dmg)
        #expect(ArchiveFormat.format(forFileName: "bundle.pkg") == .pkg)
        #expect(ArchiveFormat.format(forFileName: "archive.xar") == .xar)
        #expect(ArchiveFormat.format(forFileName: "payload.aar") == .aar)
        #expect(ArchiveFormat.format(forFileName: "boot.wim") == .wim)
        #expect(ArchiveFormat.format(forFileName: "root.squashfs") == .squashfs)
        #expect(ArchiveFormat.format(forFileName: "initramfs.cpio") == .cpio)
        #expect(ArchiveFormat.format(forFileName: "package.rpm") == .rpm)
        #expect(ArchiveFormat.format(forFileName: "static.a") == .arDeb)
        #expect(ArchiveFormat.format(forFileName: "classic.sit") == .stuffIt)
        #expect(ArchiveFormat.format(forFileName: "disk.vhdx") == .vhdx)
        #expect(ArchiveFormat.format(forFileName: "disk.qcow2") == .qcow2)
        #expect(ArchiveFormat.format(forFileName: "disk.vmdk") == .vmdk)
        #expect(ArchiveFormat.format(forFileName: "installer.msi") == .msi)
        #expect(ArchiveFormat.format(forFileName: "noext") == nil)
        #expect(ArchiveFormat.format(forFileName: "a.txt") == nil)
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
