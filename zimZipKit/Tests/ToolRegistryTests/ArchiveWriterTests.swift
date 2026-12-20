import Testing
import Foundation
@testable import ToolRegistry

/// End-to-end tests for ArchiveWriter driving the real 7z binary; skipped
/// gracefully when 7z is not installed.
struct ArchiveWriterTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("zimzip-writer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url,
                                                withIntermediateDirectories: true)
        return url
    }

    private func sevenZipPath() -> String? {
        let candidates = ["/opt/homebrew/bin/7z", "/usr/local/bin/7z"]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    /// Creates a 7z containing alpha.txt, beta.txt and sub/gamma.txt.
    @discardableResult
    private func makeBaseArchive(in dir: URL, sevenZip: String) throws -> URL {
        try "alpha contents".write(to: dir.appendingPathComponent("alpha.txt"),
                                   atomically: true, encoding: .utf8)
        try "beta contents".write(to: dir.appendingPathComponent("beta.txt"),
                                  atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "gamma contents".write(to: dir.appendingPathComponent("sub/gamma.txt"),
                                   atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: sevenZip)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "-y", "base.7z", "alpha.txt", "beta.txt", "sub"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return dir.appendingPathComponent("base.7z")
    }

    private func listedPaths(_ url: URL) throws -> [String] {
        try ArchiveLister().list(url).entries.map(\.path).sorted()
    }

    @Test func renamesAndRemovesAndSavesAs() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        // Stage a file to add from "outside" the archive.
        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)

        let destination = dir.appendingPathComponent("saved.7z")
        let saved = try ArchiveWriter().apply(
            mutations: [
                .add(sourceURL: extra, targetPath: "delta.txt"),
                .rename(fromPath: "beta.txt", toPath: "renamed-beta.txt"),
                .remove(targetPath: "sub/gamma.txt"),
            ],
            to: archive,
            destinationURL: destination)

        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(saved == destination)

        let paths = try listedPaths(destination)
        #expect(paths.contains("alpha.txt"))
        #expect(paths.contains("delta.txt"))
        #expect(paths.contains("renamed-beta.txt"))
        #expect(!paths.contains("beta.txt"))
        #expect(!paths.contains("sub/gamma.txt"))
        // The sub folder itself should survive the child removal.
        #expect(paths.contains("sub"))

        // Save As must leave the original untouched.
        let originalPaths = try listedPaths(archive)
        #expect(originalPaths.contains("beta.txt"))
        #expect(!originalPaths.contains("delta.txt"))
    }

    @Test func replaceWritesBackAndKeepsOriginalReadable() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let saved = try ArchiveWriter().apply(
            mutations: [.remove(targetPath: "alpha.txt")],
            to: archive)

        #expect(saved == archive)
        let paths = try listedPaths(archive)
        #expect(!paths.contains("alpha.txt"))
        #expect(paths.contains("beta.txt"))
    }

    /// Creates a tar.xz (via bsdtar) containing the same layout as
    /// `makeBaseArchive` and returns its URL.
    @discardableResult
    private func makeTarXzArchive(in dir: URL) throws -> URL {
        try "alpha contents".write(to: dir.appendingPathComponent("alpha.txt"),
                                   atomically: true, encoding: .utf8)
        try "beta contents".write(to: dir.appendingPathComponent("beta.txt"),
                                  atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "gamma contents".write(to: dir.appendingPathComponent("sub/gamma.txt"),
                                   atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.currentDirectoryURL = dir
        process.arguments = ["-cJf", "base.tar.xz",
                             "alpha.txt", "beta.txt", "sub"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return dir.appendingPathComponent("base.tar.xz")
    }

    /// tar.xz is a single compressed stream: 7z cannot edit inside it, so
    /// the writer must rebuild it. Mutations used to no-op silently.
    @Test func tarXzMutationsRebuildArchive() throws {
        guard let sevenZip = sevenZipPath() else { return }
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/tar") else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeTarXzArchive(in: dir)

        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)

        let destination = dir.appendingPathComponent("saved.tar.xz")
        let saved = try ArchiveWriter().apply(
            mutations: [
                .rename(fromPath: "beta.txt", toPath: "renamed-beta.txt"),
                .remove(targetPath: "sub/gamma.txt"),
                .add(sourceURL: extra, targetPath: "delta.txt"),
                .createFolder(targetPath: "newdir"),
            ],
            to: archive,
            destinationURL: destination)

        #expect(saved == destination)
        let paths = try listedPaths(destination)
        #expect(paths.contains("alpha.txt"))
        #expect(paths.contains("renamed-beta.txt"))
        #expect(!paths.contains("beta.txt"))
        #expect(!paths.contains("sub/gamma.txt"))
        #expect(paths.contains("delta.txt"))
        #expect(paths.contains("newdir"))
        // No "./" prefixes leak into stored paths.
        #expect(!paths.contains { $0.hasPrefix("./") })

        // The original must be untouched (Save As).
        let originalPaths = try listedPaths(archive)
        #expect(originalPaths.contains("beta.txt"))
        #expect(!originalPaths.contains("delta.txt"))
    }

    @Test func createFolderStagesEmptyDirectory() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let saved = try ArchiveWriter().apply(
            mutations: [.createFolder(targetPath: "fresh")],
            to: archive,
            destinationURL: nil)
        #expect(saved == archive)
        let paths = try listedPaths(archive)
        #expect(paths.contains("fresh"))
        // Pre-existing entries survive.
        #expect(paths.contains("alpha.txt"))
    }

    @Test func emptyMutationsThrow() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dummy = dir.appendingPathComponent("notanarchive.7z")
        try Data().write(to: dummy)
        #expect(throws: ArchiveWriteError.self) {
            _ = try ArchiveWriter().apply(mutations: [], to: dummy)
        }
    }
}