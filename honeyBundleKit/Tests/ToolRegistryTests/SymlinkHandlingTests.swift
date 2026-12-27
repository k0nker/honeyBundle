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
            .appendingPathComponent("honeybundle-symlinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url,
                                                withIntermediateDirectories: true)
        return url
    }

    private func sevenZipPath() -> String? {
        let candidates = ["/opt/homebrew/bin/7z", "/usr/local/bin/7z",
                          "/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    // MARK: - Unified single-source walk

    // Serialized: asserts on the shared static `walkCount`, which
    // every other scan test also increments.
    @Test(.serialized) func scanSingleReturnsRelativeEntriesAndSymlinks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try "real".write(to: dir.appendingPathComponent("real.txt"),
                         atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("realdir"),
                               withIntermediateDirectories: true)
        try "nested".write(
            to: dir.appendingPathComponent("realdir/nested.txt"),
            atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("filelink"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("dirlink"),
                                  withDestinationURL: dir.appendingPathComponent("realdir"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("broken"),
                                  withDestinationURL: dir.appendingPathComponent("missing.txt"))

        let (result, walks) = try SymlinkScanner.scanSingleCounting(source: dir)
        #expect(walks == 1)

        let byRelative = Dictionary(uniqueKeysWithValues:
            result.entries.map { ($0.relativePath, $0) })
        // Root, both real entries, and the three links as plain entries.
        #expect(byRelative[""]?.isDirectory == true)
        #expect(byRelative["real.txt"]?.size == Int64("real".utf8.count))
        #expect(byRelative["realdir"]?.isDirectory == true)
        #expect(byRelative["realdir/nested.txt"]?.size == Int64("nested".utf8.count))
        #expect(byRelative["filelink"]?.size == -1)
        #expect(byRelative["dirlink"]?.size == -1)
        #expect(byRelative["broken"]?.size == -1)
        // Descend-only: no entries under the dirlink itself.
        #expect(!byRelative.keys.contains("dirlink/nested.txt"))
        #expect(Set(result.symlinks.map(\.displayName))
                == ["filelink", "dirlink", "broken"])
        #expect(result.liveSymlinks.map(\.displayName).sorted()
                == ["dirlink", "filelink"])
        // real.txt, nested.txt, three links.
        #expect(result.fileCount == 5)
    }

    @Test func scanSingleTerminatesOnLoopFixtures() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        let one = dir.appendingPathComponent("one")
        let two = dir.appendingPathComponent("two")
        try fm.createDirectory(at: one, withIntermediateDirectories: true)
        try fm.createDirectory(at: two, withIntermediateDirectories: true)
        try "one".write(to: one.appendingPathComponent("one.txt"),
                        atomically: true, encoding: .utf8)
        try "two".write(to: two.appendingPathComponent("two.txt"),
                        atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: one.appendingPathComponent("self"),
                                  withDestinationURL: one)
        try fm.createSymbolicLink(at: one.appendingPathComponent("to-two"),
                                  withDestinationURL: two)
        try fm.createSymbolicLink(at: two.appendingPathComponent("to-one"),
                                  withDestinationURL: one)

        let result = try SymlinkScanner.scanSingle(source: dir)
        #expect(Set(result.symlinks.map(\.displayName))
                == ["self", "to-two", "to-one"])
        #expect(result.liveSymlinks.count == 3)
        let relatives = Set(result.entries.map(\.relativePath))
        #expect(relatives.contains("one/one.txt"))
        #expect(relatives.contains("two/two.txt"))
        #expect(relatives.contains("one/self"))
        #expect(relatives.contains("one/to-two"))
        #expect(relatives.contains("two/to-one"))
        // No descended entries under any link.
        #expect(!relatives.contains("one/self/one.txt"))
        #expect(!relatives.contains("one/to-two/two.txt"))
        #expect(!relatives.contains("two/to-one/one.txt"))
    }

    @Test func scanSingleHandlesFileSymlinkAndMissingSources() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try "payload".write(to: dir.appendingPathComponent("payload.txt"),
                            atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("alink"),
                                  withDestinationURL: dir.appendingPathComponent("payload.txt"))

        let fileScan = try SymlinkScanner.scanSingle(
            source: dir.appendingPathComponent("payload.txt"))
        #expect(fileScan.entries.count == 1)
        #expect(fileScan.entries.first?.relativePath == "")
        #expect(fileScan.entries.first?.size == Int64("payload".utf8.count))
        #expect(fileScan.fileCount == 1)

        let linkScan = try SymlinkScanner.scanSingle(
            source: dir.appendingPathComponent("alink"))
        #expect(linkScan.entries.count == 1)
        #expect(linkScan.symlinks.count == 1)
        #expect(linkScan.symlinks.first?.isBroken == false)
        #expect(linkScan.fileCount == 1)

        let missingScan = try SymlinkScanner.scanSingle(
            source: dir.appendingPathComponent("nope"))
        #expect(missingScan.entries.isEmpty)
        #expect(missingScan.symlinks.isEmpty)
        #expect(missingScan.fileCount == 0)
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

        // The per-run visited set descends realdir once: plain, real.txt,
        // nested.txt, nestedlink, filelink, dirlink, broken — seven total.
        #expect(result.fileCount == 7)
        #expect(result.liveSymlinks.count == 3)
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

    /// B3: a directory link into an external tree counts only the link
    /// itself in the raw scan (descend-only), but a `.pullIn` policy
    /// expands it to the target's real contents.
    @Test func archivedFileCountExpandsPullInDirectoryLinks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let external = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: external) }
        let fm = FileManager.default
        try "real".write(to: dir.appendingPathComponent("real.txt"),
                         atomically: true, encoding: .utf8)
        for name in ["a.txt", "b.txt", "c.txt"] {
            try "x".write(to: external.appendingPathComponent(name),
                           atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(
            at: dir.appendingPathComponent("dirlink"),
            withDestinationURL: external)
        let result = try SymlinkScanner.scan(sources: [dir])
        #expect(result.symlinks.map(\.displayName) == ["dirlink"])
        #expect(result.fileCount == 2)
        let linkPath = dir.appendingPathComponent("dirlink").path
        #expect(result.archivedFileCount(policies: [linkPath: .retainAsFile]) == 2)
        #expect(result.archivedFileCount(policies: [linkPath: .keepAsSymlink]) == 2)
        #expect(result.archivedFileCount(policies: [linkPath: .pullIn]) == 4)
        #expect(result.archivedFileCount(policies: [linkPath: .remove]) == 1)
    }

    /// H3 fixtures: self-link, sibling mutual loop, link-to-grandparent.
    /// The scan must terminate, discover each link once, and count each
    /// real file once.
    @Test func scannerHandlesLoopFixtures() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        let one = dir.appendingPathComponent("one")
        let two = dir.appendingPathComponent("two")
        try fm.createDirectory(at: one, withIntermediateDirectories: true)
        try fm.createDirectory(at: two, withIntermediateDirectories: true)
        try "one".write(to: one.appendingPathComponent("one.txt"),
                        atomically: true, encoding: .utf8)
        try "two".write(to: two.appendingPathComponent("two.txt"),
                        atomically: true, encoding: .utf8)
        // Self-link: a directory linked to itself.
        try fm.createSymbolicLink(at: one.appendingPathComponent("self"),
                                  withDestinationURL: one)
        // Sibling mutual loop: one <-> two.
        try fm.createSymbolicLink(at: one.appendingPathComponent("to-two"),
                                  withDestinationURL: two)
        try fm.createSymbolicLink(at: two.appendingPathComponent("to-one"),
                                  withDestinationURL: one)
        // Link-to-grandparent: nested deep inside, pointing at the root.
        let sub = dir.appendingPathComponent("sub")
        let subsub = sub.appendingPathComponent("subsub")
        try fm.createDirectory(at: subsub, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: subsub.appendingPathComponent("grandparent"),
                                  withDestinationURL: dir)

        let result = try SymlinkScanner.scan(sources: [dir])
        let names = Set(result.symlinks.map(\.displayName))
        #expect(names == ["self", "to-two", "to-one", "grandparent"])
        #expect(result.liveSymlinks.count == 4)
        // one.txt and two.txt counted once each, plus the four links.
        #expect(result.fileCount == 6)
    }

    /// H3 for the stager: a `.pullIn` self-loop and a `.pullIn` mutual
    /// loop terminate, and each pulled-in directory lands exactly once.
    @Test func stagingCopyTerminatesOnLoopFixtures() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        let one = dir.appendingPathComponent("one")
        let two = dir.appendingPathComponent("two")
        try fm.createDirectory(at: one, withIntermediateDirectories: true)
        try fm.createDirectory(at: two, withIntermediateDirectories: true)
        try "one".write(to: one.appendingPathComponent("one.txt"),
                        atomically: true, encoding: .utf8)
        try "two".write(to: two.appendingPathComponent("two.txt"),
                        atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: one.appendingPathComponent("self"),
                                  withDestinationURL: one)
        try fm.createSymbolicLink(at: one.appendingPathComponent("to-two"),
                                  withDestinationURL: two)
        try fm.createSymbolicLink(at: two.appendingPathComponent("to-one"),
                                  withDestinationURL: one)

        let staging = dir.deletingLastPathComponent()
            .appendingPathComponent("honeybundle-symlinks-staging-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var visited = Set<String>()
        try StagingCopy.copy(source: dir,
                             destination: staging,
                             policies: [
                                 one.appendingPathComponent("self").path: .pullIn,
                                 one.appendingPathComponent("to-two").path: .pullIn,
                                 two.appendingPathComponent("to-one").path: .pullIn,
                             ],
                             visited: &visited)

        // The real trees land intact under their own names.
        #expect(try String(contentsOf: staging.appendingPathComponent("one/one.txt"),
                           encoding: .utf8) == "one")
        #expect(try String(contentsOf: staging.appendingPathComponent("two/two.txt"),
                           encoding: .utf8) == "two")
        // Each pull-in lands exactly once, on its first descent: the
        // self-link wins the race, so `one` and `two` are both pulled in
        // under `one/self/`, and the outer `to-two` / `to-one` links are
        // deduped by the visited set instead of recursing forever.
        #expect(try String(contentsOf:
            staging.appendingPathComponent("one/self/one.txt"), encoding: .utf8) == "one")
        #expect(try String(contentsOf:
            staging.appendingPathComponent("one/self/to-two/two.txt"),
            encoding: .utf8) == "two")
        #expect(!fm.fileExists(
            atPath: staging.appendingPathComponent("one/self/self").path))
        #expect(!fm.fileExists(
            atPath: staging.appendingPathComponent("one/self/to-two/to-one").path))
        #expect(!fm.fileExists(
            atPath: staging.appendingPathComponent("one/to-two").path))
        #expect(!fm.fileExists(
            atPath: staging.appendingPathComponent("two/to-one").path))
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
        try fm.createSymbolicLink(at: dir.appendingPathComponent("preserved"),
                                  withDestinationURL: dir.appendingPathComponent("real.txt"))
        try fm.createSymbolicLink(at: dir.appendingPathComponent("broken"),
                                  withDestinationURL: dir.appendingPathComponent("missing.txt"))

        // Staging must live outside the source tree — production keeps it
        // in a separate work directory. Nesting it inside `dir` would make
        // the copy walk its own output forever.
        let staging = dir.deletingLastPathComponent()
            .appendingPathComponent("honeybundle-symlinks-staging-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var visited = Set<String>()
        try StagingCopy.copy(source: dir,
                             destination: staging,
                             policies: [
                                 dir.appendingPathComponent("keep").path: .retainAsFile,
                                 dir.appendingPathComponent("drop").path: .remove,
                                 dir.appendingPathComponent("pullfile").path: .pullIn,
                                 dir.appendingPathComponent("pulldir").path: .pullIn,
                                 dir.appendingPathComponent("preserved").path: .keepAsSymlink,
                             ],
                             visited: &visited)

        let names = try fm.contentsOfDirectory(atPath: staging.path).sorted()
        // Broken link skipped, "drop" removed, "keep" became a placeholder.
        #expect(names.contains("keep_symlink"))
        #expect(!names.contains("keep"))
        #expect(!names.contains("drop"))
        #expect(!names.contains("broken"))
        // The placeholder records where the link used to point.
        let placeholder = try String(contentsOf:
            staging.appendingPathComponent("keep_symlink"), encoding: .utf8)
        #expect(placeholder == "This was a symbolic link to: \(dir.appendingPathComponent("real.txt").path)\n")
        // Pulled-in file carries the real contents under the link's name.
        #expect(try String(contentsOf: staging.appendingPathComponent("pullfile"),
                           encoding: .utf8) == "real file")
        // Pulled-in directory carries the real tree.
        #expect(try String(contentsOf: staging.appendingPathComponent("pulldir/nested.txt"),
                           encoding: .utf8) == "nested")
        // Kept link is a real symlink to the same destination.
        let kept = staging.appendingPathComponent("preserved")
        let keptAttrs = try fm.attributesOfItem(atPath: kept.path)
        #expect((keptAttrs[.type] as? String) == FileAttributeType.typeSymbolicLink.rawValue)
        #expect(try fm.destinationOfSymbolicLink(atPath: kept.path)
                == dir.appendingPathComponent("real.txt").path)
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