import Testing
import Foundation
@testable import ToolRegistry

struct ExtractEngineCommandTests {
    private static func sevenZip(_ mode: FileExistsMode, password: String? = nil) -> [String] {
        ExtractEngine.sevenZipArgs(archive: "/tmp/a.7z",
                                   destination: "/tmp/out",
                                   mode: mode, password: password)
    }
    private static func tar(_ mode: FileExistsMode) -> [String] {
        ExtractEngine.tarArgs(archive: "/tmp/a.tar",
                              destination: "/tmp/out", mode: mode)
    }

    @Test func sevenZipArgsModesAndPassword() {
        #expect(Self.sevenZip(.ask) == ["x", "/tmp/a.7z", "-o/tmp/out"])
        #expect(Self.sevenZip(.overwrite) == ["x", "/tmp/a.7z", "-o/tmp/out", "-aoa"])
        #expect(Self.sevenZip(.skip) == ["x", "/tmp/a.7z", "-o/tmp/out", "-aos"])
        #expect(Self.sevenZip(.rename) == ["x", "/tmp/a.7z", "-o/tmp/out", "-aot"])
        // No `-p` flag for reads: any `-p` form sets a password
        // silently (the suffix becomes the literal password), so the
        // prompt never happens. The password travels on stdin instead
        // via `ArchiveWriter.sevenZipReadPasswordInput`.
        #expect(Self.sevenZip(.ask, password: "secret")
                == ["x", "/tmp/a.7z", "-o/tmp/out"])
    }

    @Test func tarArgsExtractOnlyFlags() {
        #expect(ExtractEngine.tarArgs(archive: "/tmp/a.tar",
                                      destination: "/tmp/out", mode: .ask,
                                      keepOldFiles: true,
                                      keepNewerFiles: true,
                                      safeWrites: true)
                == ["--keep-old-files", "--keep-newer-files", "--safe-writes",
                    "-x", "-p", "--mac-metadata", "--xattrs", "-v", "-f", "/tmp/a.tar", "-C", "/tmp/out"])
        // `.skip` implies keep-old-files without duplicating it.
        #expect(ExtractEngine.tarArgs(archive: "/tmp/a.tar",
                                      destination: "/tmp/out", mode: .skip,
                                      keepOldFiles: true)
                == ["--keep-old-files",
                    "-x", "-p", "--mac-metadata", "--xattrs", "-v", "-f", "/tmp/a.tar", "-C", "/tmp/out"])
    }

    @Test func xorrisoArgsEnablesImageToDiskAndExtractsRoot() {
        let args = ExtractEngine.xorrisoArgs(archive: "/tmp/a.iso",
                                             destination: "/tmp/out")
        #expect(args == ["-osirrox", "on", "-indev", "/tmp/a.iso",
                         "-extract", "/", "/tmp/out"])
    }

    @Test func bundledExtractBuilders() {
        #expect(ExtractEngine.dittoArgs(archive: "/tmp/a.zip",
                                        destination: "/tmp/out")
                == ["-x", "-k", "/tmp/a.zip", "/tmp/out"])
        #expect(ExtractEngine.unsquashfsArgs(archive: "/tmp/a.squashfs",
                                             destination: "/tmp/out")
                == ["-d", "/tmp/out", "/tmp/a.squashfs"])
        #expect(ExtractEngine.cpioExtractArgs() == ["-i", "-d", "-v"])
    }

    @Test func tarArgsModes() {
        #expect(Self.tar(.ask) == ["-x", "-p", "--mac-metadata", "--xattrs", "-v", "-f", "/tmp/a.tar", "-C", "/tmp/out"])
        #expect(Self.tar(.skip)
                == ["--keep-old-files", "-x", "-p", "--mac-metadata", "--xattrs", "-v", "-f", "/tmp/a.tar", "-C", "/tmp/out"])
    }

    @Test func decompressArgsOnlyForStreams() {
        #expect(ExtractEngine.decompressArgs(format: .gzip, archive: "/tmp/f.gz")
                == ["-d", "-c", "/tmp/f.gz"])
        #expect(ExtractEngine.decompressArgs(format: .tar, archive: "/tmp/f.tar") == nil)
    }
}

struct ProgressObservationTests {
    @Test func sevenZipLinesTrackExtraction() {
        var done = 0
        var current: String?
        var percent: Double?
        ArchiveEngineObserve.observe("Extracting readme.txt", &done, &current, &percent)
        #expect(done == 1)
        #expect(current == "readme.txt")
        ArchiveEngineObserve.observe("50%", &done, &current, &percent)
        #expect(percent == 50)
    }

    @Test func aaLinesTrackedPerTopLevelEntry() {
        var done = 0
        var current: String?
        var percent: Double?
        let family = ExtractEngine.ToolFamily.aa
        ExtractEngine.observe(line: "a.txt", family: family,
                              filesDone: &done, currentFile: &current, percent: &percent)
        #expect(done == 1)
        #expect(current == "a.txt")
        ExtractEngine.observe(line: "", family: family,
                              filesDone: &done, currentFile: &current, percent: &percent)
        #expect(done == 1)
    }

    @Test func unzipVerbsTracked() {
        var done = 0
        var current: String?
        var percent: Double?
        ArchiveEngineObserve.observeUnzip("inflating: docs/notes.md", &done, &current, &percent)
        #expect(done == 1)
        #expect(current == "docs/notes.md")
    }

    @Test func tarDirectoryLinesDoNotCount() {
        var done = 0
        var current: String?
        var percent: Double?
        let family = ExtractEngine.ToolFamily.tar
        ExtractEngine.observe(line: "file.txt", family: family,
                              filesDone: &done, currentFile: &current, percent: &percent)
        #expect(done == 1)
        ExtractEngine.observe(line: "sub/", family: family,
                              filesDone: &done, currentFile: &current, percent: &percent)
        #expect(done == 1) // directories shown, not counted
        #expect(current == "sub/")
    }

    @Test func progressDefaults() {
        let progress = ExtractProgress()
        #expect(progress.phase == .extracting)
        #expect(progress.filesTotal == nil)
    }

    @Test func percentParsingRejectsNoise() {
        #expect(ArchiveEngineObserve.percent("100%") == 100)
        #expect(ArchiveEngineObserve.percent("0% at 12/19") == 0)
        #expect(ArchiveEngineObserve.percent("150%") == nil)
        #expect(ArchiveEngineObserve.percent("no numbers") == nil)
    }
}

private enum ArchiveEngineObserve {
    static func observe(_ line: String, _ done: inout Int,
                        _ current: inout String?, _ percent: inout Double?) {
        ExtractEngine.observe(line: line, family: .sevenZip,
                              filesDone: &done, currentFile: &current,
                              percent: &percent)
    }
    static func observeUnzip(_ line: String, _ done: inout Int,
                             _ current: inout String?, _ percent: inout Double?) {
        ExtractEngine.observe(line: line, family: .unzip,
                              filesDone: &done, currentFile: &current,
                              percent: &percent)
    }
    static func percent(_ line: String) -> Double? {
        ExtractEngine.parsePercent(line)
    }
}

struct ExtractEngineIntegrationTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-extract-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url,
                                                withIntermediateDirectories: true)
        return url
    }

    @Test func extractsRealTarGzWithSevenZip() throws {
        let candidates = ["/opt/homebrew/bin/7z", "/usr/local/bin/7z"]
        guard let tool = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { return }

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "payload".write(to: dir.appendingPathComponent("inner.txt"),
                            atomically: true, encoding: .utf8)
        let pack = Process()
        pack.executableURL = URL(fileURLWithPath: tool)
        pack.currentDirectoryURL = dir
        pack.arguments = ["a", "pack.7z", "inner.txt", "-y"]
        try pack.run()
        pack.waitUntilExit()
        #expect(pack.terminationStatus == 0)

        let out = dir.appendingPathComponent("dest")
        var lastPercent: Double?
        let report = try ExtractEngine().extract(
            ExtractRequest(archiveURL: dir.appendingPathComponent("pack.7z"),
                           destinationURL: out,
                           existingFileMode: .overwrite)) { progress in
                if let p = progress.percent { lastPercent = p }
            }
        #expect(report.filesExtracted >= 1)
        #expect(FileManager.default.fileExists(
            atPath: out.appendingPathComponent("inner.txt").path))
        let text = try String(
            contentsOf: out.appendingPathComponent("inner.txt"), encoding: .utf8)
        #expect(text == "payload")
    }

    @Test func overwriteThenSkipModesOnRealUnzip() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/unzip") else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Build a zip with the `zip` binary if present; otherwise use 7z.
        let zipPath = dir.appendingPathComponent("pack.zip")
        try "v1".write(to: dir.appendingPathComponent("f.txt"),
                       atomically: true, encoding: .utf8)
        let maker = Process()
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/zip") {
            maker.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            maker.currentDirectoryURL = dir
            maker.arguments = ["-j", zipPath.path, "f.txt"]
        } else {
            maker.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/7z")
            maker.currentDirectoryURL = dir
            maker.arguments = ["a", zipPath.path, "f.txt", "-y"]
        }
        try maker.run()
        maker.waitUntilExit()
        #expect(maker.terminationStatus == 0)

        let out = dir.appendingPathComponent("dest")
        // Overwrite mode must replace an existing f.txt.
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try "stale".write(to: out.appendingPathComponent("f.txt"),
                          atomically: true, encoding: .utf8)
        _ = try ExtractEngine().extract(
            ExtractRequest(archiveURL: zipPath, destinationURL: out,
                           existingFileMode: .overwrite))
        #expect(try String(contentsOf: out.appendingPathComponent("f.txt"),
                           encoding: .utf8) == "v1")

        // Skip mode must leave the (already v1) file untouched.
        try "keepme".write(to: out.appendingPathComponent("f.txt"),
                           atomically: true, encoding: .utf8)
        _ = try ExtractEngine().extract(
            ExtractRequest(archiveURL: zipPath, destinationURL: out,
                           existingFileMode: .skip))
        #expect(try String(contentsOf: out.appendingPathComponent("f.txt"),
                           encoding: .utf8) == "keepme")
    }

    @Test func tarVariantExtractsThroughBothLayers() throws {
        // Regression: `7z x x.tar.gz` only strips the compression layer and
        // leaves a `.tar` file behind. Tar variants must be extracted
        // through to the tar's contents (bsdtar sees through the layer).
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/tar") else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "payload".write(to: dir.appendingPathComponent("inner.txt"),
                            atomically: true, encoding: .utf8)
        let pack = Process()
        pack.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        pack.currentDirectoryURL = dir
        pack.arguments = ["-cf", dir.appendingPathComponent("pack.tar.gz").path,
                          "-C", dir.path, "inner.txt"]
        try pack.run()
        pack.waitUntilExit()
        #expect(pack.terminationStatus == 0)

        let out = dir.appendingPathComponent("dest")
        let report = try ExtractEngine().extract(
            ExtractRequest(archiveURL: dir.appendingPathComponent("pack.tar.gz"),
                           destinationURL: out,
                           existingFileMode: .overwrite))
        #expect(report.filesExtracted >= 1)
        let extracted = out.appendingPathComponent("inner.txt")
        #expect(FileManager.default.fileExists(atPath: extracted.path))
        #expect(!FileManager.default.fileExists(
            atPath: out.appendingPathComponent("pack.tar").path))
        #expect(try String(contentsOf: extracted, encoding: .utf8) == "payload")
    }

    @Test func standaloneGzipDecompressesWithoutSevenZip() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/gzip") else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gz = Process()
        gz.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gz.arguments = ["-c", "/etc/hosts"]
        let outData = Pipe()
        gz.standardOutput = outData
        try gz.run()
        let data = outData.fileHandleForReading.readDataToEndOfFile()
        gz.waitUntilExit()
        #expect(gz.terminationStatus == 0)
        try data.write(to: dir.appendingPathComponent("hosts.gz"))

        let out = dir.appendingPathComponent("dest")
        let report = try ExtractEngine().extract(
            ExtractRequest(archiveURL: dir.appendingPathComponent("hosts.gz"),
                           destinationURL: out))
        #expect(report.filesExtracted == 1)
        #expect(FileManager.default.fileExists(
            atPath: out.appendingPathComponent("hosts").path))
    }
}