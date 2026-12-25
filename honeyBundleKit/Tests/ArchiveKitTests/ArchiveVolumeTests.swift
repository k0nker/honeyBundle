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
        #expect(ArchiveVolume.baseName(ofFile: "backup.001") == "backup")
        #expect(ArchiveVolume.baseName(ofFile: "backup.002") == "backup")
        #expect(ArchiveVolume.baseName(ofFile: "archive.split.002")
                == "archive")
        #expect(ArchiveVolume.baseName(ofFile: "bundle.part2.7z")
                == "bundle")
        #expect(ArchiveVolume.baseName(ofFile: "photos.part3.zip")
                == "photos")
        #expect(ArchiveVolume.baseName(ofFile: "photos.part2") == "photos")
        #expect(ArchiveVolume.baseName(ofFile: "photos.ab") == "photos")
        #expect(ArchiveVolume.baseName(ofFile: "photos.aa") == "photos")
        #expect(ArchiveVolume.baseName(ofFile: "plain.rar") == nil)
        #expect(ArchiveVolume.baseName(ofFile: "plain.zip") == nil)
        #expect(ArchiveVolume.baseName(ofFile: ".part1.rar") == nil)
        #expect(ArchiveVolume.baseName(ofFile: "notes.2024") == nil)
        #expect(ArchiveVolume.baseName(ofFile: "data.1") == nil)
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

    @Test func bareNumeric001Set() throws {
        try withTempDir { dir in
            try touch(dir, "backup.001")
            try touch(dir, "backup.002")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("backup.002"))
            #expect(set?.format == .sevenZip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "backup.001")
        }
    }

    @Test func splitExtensionSet() throws {
        try withTempDir { dir in
            try touch(dir, "archive.split.001")
            try touch(dir, "archive.split.002")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("archive.split.002"))
            #expect(set?.format == .sevenZip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent
                    == "archive.split.001")
        }
    }

    @Test func partNumberedSevenZipSet() throws {
        try withTempDir { dir in
            try touch(dir, "bundle.part1.7z")
            try touch(dir, "bundle.part2.7z")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("bundle.part2.7z"))
            #expect(set?.format == .sevenZip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent
                    == "bundle.part1.7z")
        }
    }

    @Test func partNumberedZipSet() throws {
        try withTempDir { dir in
            try touch(dir, "photos.part1.zip")
            try touch(dir, "photos.part2.zip")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("photos.part1.zip"))
            #expect(set?.format == .zip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent
                    == "photos.part1.zip")
        }
    }

    @Test func barePartSet() throws {
        try withTempDir { dir in
            try touch(dir, "photos.part1")
            try touch(dir, "photos.part2")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("photos.part2"))
            #expect(set?.format == .zip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "photos.part1")
        }
    }

    @Test func barePartMissingFirstVolume() throws {
        try withTempDir { dir in
            try touch(dir, "photos.part2")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("photos.part2"))
            #expect(set?.missingVolumes == ["photos.part1"])
        }
    }

    @Test func alphaSplitSet() throws {
        try withTempDir { dir in
            try touch(dir, "photos.aa")
            try touch(dir, "photos.ab")
            try touch(dir, "photos.ac")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("photos.ac"))
            #expect(set?.format == .zip)
            #expect(set?.missingVolumes.isEmpty == true)
            #expect(set?.firstVolumeURL.lastPathComponent == "photos.aa")
        }
    }

    @Test func alphaSplitMissingMiddleVolume() throws {
        try withTempDir { dir in
            try touch(dir, "photos.aa")
            try touch(dir, "photos.ac")
            let set = ArchiveVolume.detect(
                url: dir.appendingPathComponent("photos.ac"))
            #expect(set?.missingVolumes == ["photos.ab"])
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
        #expect(ArchiveFormat.subfolderName(forPath: "/x/backup.002")
                == "backup")
        #expect(ArchiveFormat.subfolderName(forPath: "/x/archive.split.003")
                == "archive")
        #expect(ArchiveFormat.subfolderName(forPath: "/x/bundle.part2.7z")
                == "bundle")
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