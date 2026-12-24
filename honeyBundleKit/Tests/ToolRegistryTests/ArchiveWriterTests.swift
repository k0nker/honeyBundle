import Testing
import Foundation
@testable import ToolRegistry

/// End-to-end tests for ArchiveWriter driving the real 7z binary; skipped
/// gracefully when 7z is not installed.
struct ArchiveWriterTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-writer-\(UUID().uuidString)")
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

    // MARK: - Rebuild plan (W9)

    /// D3: a format change can never replace the original file. The guard
    /// must fire before any tool is invoked, so a dummy file suffices.
    @Test func rebuildFormatChangeRequiresSaveAs() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = dir.appendingPathComponent("base.7z")
        try Data("not really an archive".utf8).write(to: archive)

        let plan = ArchiveRebuildPlan(targetFormat: .zip,
                                      tool: ToolCatalog.sevenZip,
                                      options: OperationOptions())
        do {
            _ = try ArchiveWriter().apply(mutations: [], to: archive,
                                          destinationURL: nil,
                                          rebuildPlan: plan)
            Issue.record("expected a format-change error")
        } catch let error as ArchiveWriteError {
            guard case .failed(let message) = error else {
                Issue.record("expected .failed, got \(error)")
                return
            }
            #expect(message.contains("Save As"))
        }
    }

    /// An options-only save (no mutations) must still run: the plan alone
    /// is enough to trigger the extract → re-create path.
    @Test func rebuildConvertsToZipWithPlan() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let destination = dir.appendingPathComponent("converted.zip")
        let plan = ArchiveRebuildPlan(targetFormat: .zip,
                                      tool: ToolCatalog.sevenZip,
                                      options: OperationOptions(compressionLevel: 9))
        let saved = try ArchiveWriter().apply(mutations: [.remove(targetPath: "alpha.txt")],
                                              to: archive,
                                              destinationURL: destination,
                                              rebuildPlan: plan)
        #expect(saved == destination)

        let paths = try listedPaths(destination)
        #expect(paths.contains("beta.txt"))
        #expect(paths.contains("sub/gamma.txt"))
        #expect(!paths.contains("alpha.txt"))
        // The original is untouched by a Save As rebuild.
        #expect(try listedPaths(archive).contains("alpha.txt"))
    }

    /// New Archive flow: a rebuild plan may target a file that does not
    /// exist yet — the writer creates it from the staged mutations alone.
    @Test func createNewArchiveWithRebuildPlan() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fresh = dir.appendingPathComponent("fresh.7z")
        #expect(!FileManager.default.fileExists(atPath: fresh.path))
        let payload = dir.appendingPathComponent("payload.txt")
        try "payload".write(to: payload, atomically: true, encoding: .utf8)

        let plan = ArchiveRebuildPlan(targetFormat: .sevenZip,
                                      tool: ToolCatalog.sevenZip,
                                      options: OperationOptions())
        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: payload, targetPath: "payload.txt")],
            to: fresh,
            rebuildPlan: plan)
        #expect(saved == fresh)
        #expect(FileManager.default.fileExists(atPath: fresh.path))
        #expect(try listedPaths(fresh) == ["payload.txt"])
    }

    /// Container creation flows through the same rebuild-plan path:
    /// xorriso writes an ISO from the staging directory with clean
    /// relative entry paths.
    @Test func createIsoWithXorrisoRebuildPlan() throws {
        guard let xorriso = ["/opt/homebrew/bin/xorriso", "/usr/local/bin/xorriso"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let sevenZip = sevenZipPath() else { return }
        _ = sevenZip
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = dir.appendingPathComponent("notes.txt")
        try "container payload".write(to: payload, atomically: true, encoding: .utf8)

        let plan = ArchiveRebuildPlan(targetFormat: .iso,
                                      tool: ToolCatalog.xorriso,
                                      options: OperationOptions(isoVolumeID: "HONEYBUNDLE"))
        let destination = dir.appendingPathComponent("disc.iso")
        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: payload, targetPath: "notes.txt")],
            to: destination,
            rebuildPlan: plan)
        #expect(saved == destination)

        let paths = try listedPaths(destination)
        #expect(paths.contains("notes.txt"))
    }

    /// Editing an existing ISO: the rebuild's unpack step must go through
    /// xorriso (the project's ISO manager), not 7-Zip.
    @Test func editIsoInPlaceUnpacksWithXorriso() throws {
        guard ["/opt/homebrew/bin/xorriso", "/usr/local/bin/xorriso"]
            .contains(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              sevenZipPath() != nil else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = dir.appendingPathComponent("notes.txt")
        try "container payload".write(to: notes, atomically: true, encoding: .utf8)
        let iso = dir.appendingPathComponent("disc.iso")

        let plan = ArchiveRebuildPlan(targetFormat: .iso,
                                      tool: ToolCatalog.xorriso,
                                      options: OperationOptions(isoVolumeID: "HONEYBUNDLE"))
        _ = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: notes, targetPath: "notes.txt")],
            to: iso, rebuildPlan: plan)

        // Now edit the ISO in place: unpack with xorriso, add one file.
        let extra = dir.appendingPathComponent("extra.txt")
        try "second payload".write(to: extra, atomically: true, encoding: .utf8)
        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: extra, targetPath: "extra.txt")],
            to: iso, rebuildPlan: plan)
        #expect(saved == iso)

        let paths = try listedPaths(iso)
        #expect(paths.contains("notes.txt"))
        #expect(paths.contains("extra.txt"))
    }

    /// SquashFS creation: mksquashfs takes the staging directory as its
    /// source and refuses to append, so the writer rebuilds into a fresh
    /// work directory each time.
    @Test func createSquashfsWithMksquashfsRebuildPlan() throws {
        guard let mksquashfs = ["/opt/homebrew/bin/mksquashfs", "/usr/local/bin/mksquashfs"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let sevenZip = sevenZipPath() else { return }
        _ = mksquashfs
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = dir.appendingPathComponent("notes.txt")
        try "squashfs payload".write(to: payload, atomically: true, encoding: .utf8)

        let plan = ArchiveRebuildPlan(targetFormat: .squashfs,
                                      tool: ToolCatalog.mksquashfs,
                                      options: OperationOptions())
        let destination = dir.appendingPathComponent("disc.squashfs")
        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: payload, targetPath: "notes.txt")],
            to: destination,
            rebuildPlan: plan)
        #expect(saved == destination)

        let paths = try listedPaths(destination)
        #expect(paths.contains("notes.txt"))
    }

    /// Editing without a rebuild plan still requires the original file.
    @Test func editingMissingArchiveWithoutPlanFails() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.appendingPathComponent("gone.7z")
        #expect(throws: ArchiveWriteError.self) {
            try ArchiveWriter().apply(mutations: [.remove(targetPath: "x")],
                                      to: missing)
        }
    }

    /// Stream compressors only compress one file; a multi-entry archive
    /// must be rejected with guidance instead of silently truncating.
    @Test func rebuildStreamToolRejectsMultiEntry() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let destination = dir.appendingPathComponent("converted.gz")
        let plan = ArchiveRebuildPlan(targetFormat: .gzip,
                                      tool: ToolCatalog.gzip,
                                      options: OperationOptions())
        do {
            _ = try ArchiveWriter().apply(mutations: [], to: archive,
                                          destinationURL: destination,
                                          rebuildPlan: plan)
            Issue.record("expected a single-file error")
        } catch let error as ArchiveWriteError {
            guard case .failed(let message) = error else {
                Issue.record("expected .failed, got \(error)")
                return
            }
            #expect(message.contains("single file"))
        }
    }

    /// A single-entry archive can be rebuilt through a stream compressor.
    @Test func rebuildSingleEntryToGzipStream() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "only contents".write(to: dir.appendingPathComponent("beta.txt"),
                                  atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sevenZip)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "-y", "single.7z", "beta.txt"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let destination = dir.appendingPathComponent("single.gz")
        let plan = ArchiveRebuildPlan(targetFormat: .gzip,
                                      tool: ToolCatalog.gzip,
                                      options: OperationOptions(compressionLevel: 6))
        let saved = try ArchiveWriter().apply(mutations: [],
                                              to: dir.appendingPathComponent("single.7z"),
                                              destinationURL: destination,
                                              rebuildPlan: plan)
        #expect(saved == destination)
        // gzip magic number 1f 8b — real compressed output landed.
        let data = try Data(contentsOf: destination)
        #expect(data.count > 2)
        #expect(data[data.startIndex] == 0x1f)
        #expect(data[data.startIndex + 1] == 0x8b)
    }

    // MARK: - Strip macOS Files

    /// Builds a folder payload containing normal files plus macOS junk.
    private func makeJunkPayloadFolder(in dir: URL) throws -> URL {
        let folder = dir.appendingPathComponent("payload")
        try FileManager.default.createDirectory(at: folder,
                                                withIntermediateDirectories: true)
        try "keep me".write(to: folder.appendingPathComponent("keep.txt"),
                            atomically: true, encoding: .utf8)
        try "junk".write(to: folder.appendingPathComponent(".DS_Store"),
                         atomically: true, encoding: .utf8)
        try "junk".write(to: folder.appendingPathComponent("._keep.txt"),
                         atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("__MACOSX"),
            withIntermediateDirectories: true)
        try "junk".write(to: folder.appendingPathComponent("__MACOSX/._keep.txt"),
                         atomically: true, encoding: .utf8)
        return folder
    }

    /// Create-from-scratch: junk inside an added folder must be absent when
    /// stripping is on, and preserved when it is off.
    @Test func createFromScratchStripsMacOSJunk() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try makeJunkPayloadFolder(in: dir)

        for strip in [true, false] {
            let fresh = dir.appendingPathComponent("fresh-\(strip).7z")
            let plan = ArchiveRebuildPlan(targetFormat: .sevenZip,
                                          tool: ToolCatalog.sevenZip,
                                          options: OperationOptions())
            let saved = try ArchiveWriter(stripMacOSFiles: strip).apply(
                mutations: [.add(sourceURL: folder, targetPath: "payload")],
                to: fresh,
                rebuildPlan: plan)
            #expect(saved == fresh)

            let paths = try listedPaths(fresh)
            #expect(paths.contains("payload/keep.txt"))
            if strip {
                #expect(paths.allSatisfy {
                    !ArchiveWriter.isMacOSMetadata(name: ($0 as NSString).lastPathComponent)
                })
            } else {
                #expect(paths.contains("payload/.DS_Store"))
                #expect(paths.contains("payload/._keep.txt"))
                #expect(paths.contains { $0.contains("__MACOSX") })
            }
        }
    }

    /// In-place edit: an archive that already contains junk must have it
    /// removed when stripping is on (and left alone when off). Junk that
    /// arrives from the original extraction, not from a fresh add.
    @Test func inPlaceEditStripsExistingMacOSJunk() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Build an archive that already carries junk entries.
        try "alpha contents".write(to: dir.appendingPathComponent("alpha.txt"),
                                   atomically: true, encoding: .utf8)
        try "junk".write(to: dir.appendingPathComponent(".DS_Store"),
                         atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sevenZip)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "-y", "dirty.7z", "alpha.txt", ".DS_Store"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let archive = dir.appendingPathComponent("dirty.7z")
        #expect(try listedPaths(archive).contains(".DS_Store"))

        // In-place mutation with stripping enabled.
        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)
        _ = try ArchiveWriter(stripMacOSFiles: true).apply(
            mutations: [.add(sourceURL: extra, targetPath: "delta.txt")],
            to: archive)
        let after = try listedPaths(archive)
        #expect(after.contains("delta.txt"))
        #expect(!after.contains(".DS_Store"))

        // Stripping disabled: an unrelated archive keeps its junk.
        let keepJunk = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: keepJunk) }
        let archive2 = try makeJunkArchive(in: keepJunk, sevenZip: sevenZip)
        _ = try ArchiveWriter(stripMacOSFiles: false).apply(
            mutations: [.add(sourceURL: extra, targetPath: "delta.txt")],
            to: archive2)
        #expect(try listedPaths(archive2).contains(".DS_Store"))
    }

    /// Creates a password-encrypted 7z (content + header) containing the
    /// same layout as `makeBaseArchive`.
    @discardableResult
    private func makeEncryptedArchive(in dir: URL,
                                      sevenZip: String,
                                      password: String) throws -> URL {
        try "alpha contents".write(to: dir.appendingPathComponent("alpha.txt"),
                                   atomically: true, encoding: .utf8)
        try "beta contents".write(to: dir.appendingPathComponent("beta.txt"),
                                  atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sevenZip)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "-y", "-p" + password, "-mhe=on",
                             "locked.7z", "alpha.txt", "beta.txt"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return dir.appendingPathComponent("locked.7z")
    }

    /// In-place edits of an encrypted archive need the source password on
    /// every 7z call, or 7zz stalls on its interactive prompt.
    @Test func encryptedArchiveEditsInPlaceWithSourcePassword() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeEncryptedArchive(in: dir, sevenZip: sevenZip,
                                               password: "s3cret")

        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)

        let saved = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: extra, targetPath: "delta.txt"),
                        .remove(targetPath: "beta.txt")],
            to: archive,
            sourcePassword: "s3cret")
        #expect(saved == archive)

        let paths = try ArchiveLister().list(archive,
                                             password: "s3cret").entries.map(\.path)
        #expect(paths.contains("alpha.txt"))
        #expect(paths.contains("delta.txt"))
        #expect(!paths.contains("beta.txt"))
    }

    /// The rebuild path unpacks the encrypted original with the source
    /// password and verifies the rebuilt (new-password) archive.
    @Test func encryptedArchiveRebuildsWithSourcePassword() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeEncryptedArchive(in: dir, sevenZip: sevenZip,
                                               password: "s3cret")

        let plan = ArchiveRebuildPlan(targetFormat: .sevenZip,
                                      tool: ToolCatalog.sevenZip,
                                      options: OperationOptions(password: "n3wpass"))
        let saved = try ArchiveWriter().apply(
            mutations: [.remove(targetPath: "beta.txt")],
            to: archive,
            rebuildPlan: plan,
            sourcePassword: "s3cret")
        #expect(saved == archive)

        let paths = try ArchiveLister().list(archive,
                                             password: "n3wpass").entries.map(\.path)
        #expect(paths.contains("alpha.txt"))
        #expect(!paths.contains("beta.txt"))
    }

    // MARK: - True in-place editing

    /// `inPlace: true` mutates the original file directly: every mutation
    /// lands at the original path.
    @Test func inPlaceEditMutatesOriginalDirectly() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)

        let saved = try ArchiveWriter().apply(
            mutations: [
                .add(sourceURL: extra, targetPath: "delta.txt"),
                .rename(fromPath: "beta.txt", toPath: "renamed-beta.txt"),
                .remove(targetPath: "sub/gamma.txt"),
            ],
            to: archive,
            inPlace: true)

        #expect(saved == archive)
        let paths = try listedPaths(archive)
        #expect(paths.contains("alpha.txt"))
        #expect(paths.contains("delta.txt"))
        #expect(paths.contains("renamed-beta.txt"))
        #expect(!paths.contains("beta.txt"))
        #expect(!paths.contains("sub/gamma.txt"))
    }

    /// 7z replaces the file while updating it, which would reset the
    /// creation date to "now". The in-place path must restore the date
    /// the archive had before the save.
    @Test func inPlaceEditRestoresCreationDate() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        // Backdate the archive to 1993, like a file with history.
        let old = Date(timeIntervalSince1970: 725818000)
        try FileManager.default.setAttributes([.creationDate: old],
                                              ofItemAtPath: archive.path)

        let extra = dir.appendingPathComponent("delta.txt")
        try "delta contents".write(to: extra, atomically: true, encoding: .utf8)
        _ = try ArchiveWriter().apply(
            mutations: [.add(sourceURL: extra, targetPath: "delta.txt")],
            to: archive,
            inPlace: true)

        let after = try FileManager.default
            .attributesOfItem(atPath: archive.path)[.creationDate] as? Date
        #expect(after != nil)
        if let after {
            #expect(abs(after.timeIntervalSince(old)) < 2)
        }
    }

    /// A "Save As" destination wins over `inPlace`: the original stays
    /// untouched and the mutated result lands at the destination.
    @Test func inPlaceWithDestinationWritesToDestination() throws {
        guard let sevenZip = sevenZipPath() else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeBaseArchive(in: dir, sevenZip: sevenZip)

        let destination = dir.appendingPathComponent("saved.7z")
        let saved = try ArchiveWriter().apply(
            mutations: [.remove(targetPath: "alpha.txt")],
            to: archive,
            destinationURL: destination,
            inPlace: true)

        #expect(saved == destination)
        let destPaths = try listedPaths(destination)
        #expect(!destPaths.contains("alpha.txt"))
        // The original is untouched.
        let originalPaths = try listedPaths(archive)
        #expect(originalPaths.contains("alpha.txt"))
    }

    /// tar variants are a single compressed stream — 7z cannot edit them
    /// in place, so `inPlace: true` must throw instead of no-oping.
    @Test func inPlaceEditRejectsTarVariant() throws {
        guard sevenZipPath() != nil else { return }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try makeTarXzArchive(in: dir)

        #expect(throws: ArchiveWriteError.self) {
            _ = try ArchiveWriter().apply(
                mutations: [.remove(targetPath: "alpha.txt")],
                to: archive,
                inPlace: true)
        }
        // The archive is untouched after the rejection.
        #expect(try listedPaths(archive).contains("alpha.txt"))
    }

    private func makeJunkArchive(in dir: URL, sevenZip: String) throws -> URL {
        try "alpha contents".write(to: dir.appendingPathComponent("alpha.txt"),
                                   atomically: true, encoding: .utf8)
        try "junk".write(to: dir.appendingPathComponent(".DS_Store"),
                         atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sevenZip)
        process.currentDirectoryURL = dir
        process.arguments = ["a", "-y", "dirty.7z", "alpha.txt", ".DS_Store"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return dir.appendingPathComponent("dirty.7z")
    }
}