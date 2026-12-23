import Testing
import Foundation
@testable import ToolRegistry

/// Symlink discovery, policy-aware staging copies, and the writer's
/// handling of symlink decisions during a new-archive create. The
/// end-to-end test drives the real 7z binary and skips when it is
/// missing.
struct SymlinkHandlingTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("zimzip-symlinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url,
                                                withIntermediateDirectories: true)
        return url
    }

    private func sevenZipPath() -> String? {
        let candidates = ["/opt/homebrew/bin/7z", "/usr/local/bin/7z",
                          "/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    // MARK: - Scanner

    @Test func scannerFindsLiveBrokenAndNestedLinks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        try "real file".write(to: dir.appendingPathComponent("real.txt"),
                              atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("realdir"),
                               withIntermediateDirectories: true)
        try "nested".write(to: dir.appendingPathComponent("realdir/nested.txt"),
                           atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("realdir/nestedlink"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try "plain".write(to: dir.appendingPathComponent("plain.txt"),
                          atomically: true, encoding: .utf8)

        try fm.createSymbolicLink(at: dir.appendingPathComponent("filelink"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("dirlink"),
                                  withDestinationURL: dir.appendingPathComponent("realdir"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("broken"),
                                  withDestinationURL: dir.appendingPathComponent("missing.txt"))

        let result = try SymlinkScanner.scan(sources: [dir])
        let found = Set(result.symlinks.map(\.path))

        #expect(found.contains(dir.appendingPathComponent("filelink").path))
        #expect(found.contains(dir.appendingPathComponent("dirlink").path))
        #expect(found.contains(dir.appendingPathComponent("broken").path))
        // The nested link is discovered through whichever walk reaches it.
        #expect(found.contains(dir.appendingPathComponent("realdir/nestedlink").path)
                || found.contains(dir.appendingPathComponent("dirlink/nestedlink").path))

        let broken = result.symlinks.filter(\.isBroken)
        #expect(broken.count == 1)
        #expect(broken.first?.displayName == "broken")
        let dirLink = result.symlinks.first { $0.displayName == "dirlink" }
        #expect(dirLink?.resolvesToDirectory == true)
        let fileLink = result.symlinks.first { $0.displayName == "filelink" }
        #expect(fileLink?.resolvesToDirectory == false)

        // Every entry counts once per walk path that reaches it:
        // plain, real.txt, nested.txt (×2 walks of realdir), two nestedlink
        // discoveries, filelink, dirlink, broken — nine in total.
        #expect(result.fileCount == 9)
        #expect(result.liveSymlinks.count == 4)
    }

    @Test func scannerDoesNotLoopOnAncestorLinks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "x".write(to: dir.appendingPathComponent("x.txt"),
                      atomically: true, encoding: .utf8)
        // A link pointing at its own ancestor directory.
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("up"),
                                                   withDestinationURL: dir)
        let result = try SymlinkScanner.scan(sources: [dir])
        #expect(result.symlinks.count == 1)
        #expect(result.fileCount == 2)
    }

    // MARK: - Staging copy

    @Test func stagingCopyHonorsPolicies() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        try "real file".write(to: dir.appendingPathComponent("real.txt"),
                              atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("realdir"),
                               withIntermediateDirectories: true)
        try "nested".write(to: dir.appendingPathComponent("realdir/nested.txt"),
                           atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("keep"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("drop"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("pullfile"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("pulldir"),
                                  withDestinationURL: dir.appendingPathComponent("realdir"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("broken"),
                                  withDestinationURL: dir.appendingPathComponent("missing.txt"))

        // Staging must live outside the source tree — production keeps it
        // in a separate work directory. Nesting it inside `dir` would make
        // the copy walk its own output forever.
        let staging = dir.deletingLastPathComponent()
            .appendingPathComponent("zimzip-symlinks-staging-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var cycleGuard = Set<String>()
        try StagingCopy.copy(source: dir,
                             destination: staging,
                             policies: [
                                 dir.appendingPathComponent("keep").path: .retainAsFile,
                                 dir.appendingPathComponent("drop").path: .remove,
                                 dir.appendingPathComponent("pullfile").path: .pullIn,
                                 dir.appendingPathComponent("pulldir").path: .pullIn,
                             ],
                             cycleGuard: &cycleGuard)

        let names = try fm.contentsOfDirectory(atPath: staging.path).sorted()
        // Broken link skipped, "drop" removed, "keep" became a placeholder.
        #expect(names.contains("keep_symlink"))
        #expect(!names.contains("keep"))
        #expect(!names.contains("drop"))
        #expect(!names.contains("broken"))
        // The placeholder is an empty file.
        let size = try fm.attributesOfItem(atPath:
            staging.appendingPathComponent("keep_symlink").path)[.size] as? Int
        #expect(size == 0)
        // Pulled-in file carries the real contents under the link's name.
        #expect(try String(contentsOf: staging.appendingPathComponent("pullfile"),
                           encoding: .utf8) == "real file")
        // Pulled-in directory carries the real tree.
        #expect(try String(contentsOf: staging.appendingPathComponent("pulldir/nested.txt"),
                           encoding: .utf8) == "nested")
    }

    // MARK: - Argument building

    @Test func sevenZipArgumentsInsertExtraSwitchesBeforeInputs() throws {
        let args = ArchiveOptionCommand.sevenZipArguments(
            format: .sevenZip,
            output: "/tmp/out.7z",
            inputs: ["/in/a", "/in/b"],
            options: OperationOptions(),
            extraSwitches: ["-xr!.DS_Store", "-bb3"])
        #expect(args == ["a", "/tmp/out.7z", "-xr!.DS_Store", "-bb3",
                         "/in/a", "/in/b"])
    }

    // MARK: - Writer end-to-end

    /// A create over a tree with symlinks must honor the decisions: the
    /// scanned path disables the no-staging fast path, broken links are
    /// skipped, and retainAsFile lands as asked.
    @Test func createAppliesSymlinkDecisions() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        let source = dir.appendingPathComponent("source")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try "real file".write(to: source.appendingPathComponent("real.txt"),
                              atomically: true, encoding: .utf8)
        try "plain".write(to: source.appendingPathComponent("plain.txt"),
                          atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: source.appendingPathComponent("placeholder"),
                                  withDestinationURL: source.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: source.appendingPathComponent("gone"),
                                  withDestinationURL: source.appendingPathComponent("missing.txt"))

        let archive = dir.appendingPathComponent("fresh.7z")
        let plan = ArchiveRebuildPlan(targetFormat: .sevenZip,
                                      tool: ToolCatalog.sevenZip,
                                      options: OperationOptions())
        let policies = [source.appendingPathComponent("placeholder").path:
                        SymlinkPolicy.retainAsFile]
        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: source, targetPath: "source")],
            to: archive,
            rebuildPlan: plan,
            symlinkPolicies: policies)

        let paths = try ArchiveLister().list(saved).entries.map(\.path).sorted()
        #expect(paths.contains("source/plain.txt"))
        #expect(paths.contains("source/placeholder_symlink"))
        #expect(!paths.contains("source/placeholder"))
        // The broken link is skipped, not fatal.
        #expect(!paths.contains(where: { ($0 as NSString).lastPathComponent == "gone" }))
    }
}