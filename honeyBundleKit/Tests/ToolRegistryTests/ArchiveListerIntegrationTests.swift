import Testing
import Foundation
@testable import ToolRegistry

/// End-to-end tests driving real system binaries; skipped gracefully when
/// the required tool is not installed.
struct ArchiveListerIntegrationTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url,
                                                withIntermediateDirectories: true)
        return url
    }

    @Test func listsRealTarGz() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "hello".write(to: dir.appendingPathComponent("alpha.txt"),
                          atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.currentDirectoryURL = dir
        process.arguments = ["-cf", "bundle.tar.gz", "alpha.txt", "sub"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let listing = try ArchiveLister().list(
            dir.appendingPathComponent("bundle.tar.gz"))
        let paths = listing.entries.map(\.path).sorted()
        #expect(paths.contains("alpha.txt"))
        #expect(listing.entries.contains { $0.path == "sub" && $0.isDirectory })
        let alpha = listing.entries.first { $0.path == "alpha.txt" }
        #expect(alpha?.uncompressedSize == 5)
    }

    @Test func listsRealTarXz() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "inside the xz".write(to: dir.appendingPathComponent("gamma.txt"),
                                  atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.currentDirectoryURL = dir
        process.arguments = ["-cf", "bundle.tar.xz", "gamma.txt"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        // 7z sees only the opaque xz stream; the lister must see through
        // the compression with bsdtar and report the tar members.
        let listing = try ArchiveLister().list(
            dir.appendingPathComponent("bundle.tar.xz"))
        let paths = listing.entries.map(\.path)
        #expect(paths.contains("gamma.txt"))
    }

    @Test func listsRealSevenZipWhenInstalled() throws {
        let candidates = ["/opt/homebrew/bin/7z", "/usr/local/bin/7z"]
        guard let tool = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { return } // 7z not installed; nothing to verify.

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "world".write(to: dir.appendingPathComponent("beta.txt"),
                          atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "pack.7z", "beta.txt", "-y"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let listing = try ArchiveLister().list(dir.appendingPathComponent("pack.7z"))
        let beta = listing.entries.first { $0.path == "beta.txt" }
        #expect(beta?.uncompressedSize == 5)
        #expect(beta?.modified != nil)
        #expect(listing.hasEncryptedContent == false)
    }

    @Test func listsHeaderEncryptedSevenZipWithPassword() throws {
        let registry = ToolRegistry()
        guard let tool = registry.locate(ToolCatalog.sevenZip)
        else { return } // 7-Zip not installed; nothing to verify.

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "secret contents".write(to: dir.appendingPathComponent("f.txt"),
                                    atomically: true, encoding: .utf8)
        let archiveURL = dir.appendingPathComponent("enc.7z")

        // Header-encrypted: the file list itself needs the password.
        let create = Process()
        create.executableURL = URL(fileURLWithPath: tool.path)
        create.currentDirectoryURL = dir
        create.arguments = ["a", "-psec123", "-mhe=on",
                            archiveURL.lastPathComponent, "f.txt"]
        try create.run()
        create.waitUntilExit()
        #expect(create.terminationStatus == 0)

        // Without a password the listing fails with a password prompt.
        do {
            _ = try ArchiveLister().list(archiveURL)
            Issue.record("Expected listing without password to fail.")
        } catch let error as ArchiveListError {
            guard case .toolFailed(_, _, let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.lowercased().contains("password"))
        }

        // With the password the entries list normally.
        let listing = try ArchiveLister().list(archiveURL, password: "sec123")
        #expect(listing.entries.contains { $0.path == "f.txt" })

        // A wrong password also fails, detectably.
        do {
            _ = try ArchiveLister().list(archiveURL, password: "nope")
            Issue.record("Expected listing with wrong password to fail.")
        } catch let error as ArchiveListError {
            guard case .toolFailed(_, _, let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.lowercased().contains("password")
                    || message.lowercased().contains("headers error"))
        }
    }
}