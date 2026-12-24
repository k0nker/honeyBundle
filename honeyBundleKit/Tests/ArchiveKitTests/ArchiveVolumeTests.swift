import Testing
import Foundation
@testable import ArchiveKit

struct ArchiveVolumeTests {

    // MARK: - baseName

    @Test func baseNameStripsVolumeMarkers() {
        #expect(ArchiveVolume.baseName(ofFile: "movie.part2.rar") == "movie")
        #expect(ArchiveVolume.baseName(ofFile: "/some/dir/bundle.7z.003") == "bundle")
        #expect(ArchiveVolume.baseName(ofFile: "data.zip.012") == "data")
        #expect(ArchiveVolume.baseName(ofFile: "disk.z02") == "disk")
        #expect(ArchiveVolume.baseName(ofFile: "plain.rar") == nil)
        #expect(ArchiveVolume.baseName(ofFile: "plain.zip") == nil)
        #expect(ArchiveVolume.baseName(ofFile: ".part1.rar") == nil)
    }

    // MARK: - Detection & validation (temp directories)

    private func withTempDir(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-vol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir,
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func touch(_ dir: URL, _ name: String) throws {
        try Data().write(to: dir.appendingPathComponent(name))
    }

    @Test func rarPartsCompleteSet() throws {
        try withTempDir { dir in
            try touch(dir, "movie.part1.rar")
            try touch(dir, "movie.part2.rar")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("movie.part2.rar"))
            #expect(set?.format == .rar)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "movie.part1.rar")
            #expect(ArchiveVolume.canonicalFirstURL(
                for: dir.appendingPathComponent("movie.part2.rar"))
                .lastPathComponent == "movie.part1.rar")
        }
    }

    @Test func rarPartsMissingVolumeReported() throws {
        try withTempDir { dir in
            try touch(dir, "movie.part1.rar")
            try touch(dir, "movie.part3.rar")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("movie.part1.rar"))
            #expect(set?.missingVolumes == ["movie.part2.rar"])
        }
    }

    @Test func numericSuffixSevenZipSet() throws {
        try withTempDir { dir in
            try touch(dir, "bundle.7z.001")
            try touch(dir, "bundle.7z.002")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("bundle.7z.001"))
            #expect(set?.format == .sevenZip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "bundle.7z.001")
        }
    }

    @Test func winZipSetWithFinalZip() throws {
        try withTempDir { dir in
            try touch(dir, "disk.z01")
            try touch(dir, "disk.z02")
            try touch(dir, "disk.zip")
            // Opening the plain .zip name resolves to the first .zNN.
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("disk.zip"))
            #expect(set?.format == .zip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "disk.z01")
        }
    }

    @Test func winZipMissingMiddleVolume() throws {
        try withTempDir { dir in
            try touch(dir, "disk.z01")
            try touch(dir, "disk.z03")
            try touch(dir, "disk.zip")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("disk.zip"))
            #expect(set?.missingVolumes == ["disk.z02"])
        }
    }

    @Test func plainArchiveIsNotAVolumeSet() throws {
        try withTempDir { dir in
            try touch(dir, "solo.zip")
            try touch(dir, "solo.rar")
            #expect(ArchiveVolume.detect(
                url: dir.appendingPathComponent("solo.zip")) == nil)
            #expect(ArchiveVolume.detect(
                url: dir.appendingPathComponent("solo.rar")) == nil)
            #expect(ArchiveVolume.canonicalFirstURL(
                for: dir.appendingPathComponent("solo.zip")).lastPathComponent
                    == "solo.zip")
        }
    }

    // MARK: - Subfolder naming with volume names

    @Test func subfolderNameCollapsesVolumeNames() {
        #expect(ArchiveFormat.subfolderName(forPath: "/x/movie.part2.rar")
                == "movie")
        #expect(ArchiveFormat.subfolderName(forPath: "/x/bundle.7z.003")
                == "bundle")
        #expect(ArchiveFormat.subfolderName(forPath: "/x/disk.z02")
                == "disk")
    }

    // MARK: - RAR magic

    @Test func rarMagicSniffed() throws {
        // RAR 4: "Rar!\x1A\x07\x00"; RAR 5: "Rar!\x1A\x07\x01\x00".
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-rar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir,
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for byte: UInt8 in [0x00, 0x01] {
            var data = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, byte, 0x00])
            data.append(Data(count: 64))
            let url = dir.appendingPathComponent("file\(byte).rar")
            try data.write(to: url)
            #expect(ArchiveProbe.detect(url: url) == .rar)
        }
    }

    @Test func rarIsExtractionOnly() {
        #expect(ArchiveFormat.rar.isCreatable == false)
        #expect(ArchiveFormat.rar.isContainer == true)
    }
}