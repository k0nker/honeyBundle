import Testing
import Foundation
@testable import SharedSettings

struct ExtractDestinationTests {

    private func makeSettings() -> HoneyBundleSettings {
        HoneyBundleSettings(defaults: UserDefaults(suiteName: "honeybundle-dest-\(UUID().uuidString)")!)
    }

    @Test func sameAsArchiveNamedFolder() {
        var settings = makeSettings()
        let dest = settings.resolveExtractDestination(
            for: URL(fileURLWithPath: "/tmp/downloads/bundle.tar.gz"))
        #expect(dest == URL(fileURLWithPath: "/tmp/downloads/bundle"))
    }

    @Test func sameAsArchiveAsIs() {
        var settings = makeSettings()
        settings.extractLayout = .asIs
        let dest = settings.resolveExtractDestination(
            for: URL(fileURLWithPath: "/tmp/downloads/notes.txt.gz"))
        #expect(dest == URL(fileURLWithPath: "/tmp/downloads"))
    }

    @Test func customFolderWithoutBookmarkIsNil() {
        var settings = makeSettings()
        settings.extractLocationMode = .customFolder
        #expect(settings.resolveExtractDestination(
            for: URL(fileURLWithPath: "/tmp/a.zip")) == nil)
    }

    @Test func customFolderWithBookmark() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-dest-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var settings = makeSettings()
        #expect(settings.saveExtractFolder(url: dir))
        settings.extractLocationMode = .customFolder
        let dest = settings.resolveExtractDestination(
            for: dir.appendingPathComponent("thing.7z"))
        // Bookmark resolution rewrites symlinked paths (e.g. /var → /private/var).
        let realDir = dir.path.withCString { realpath($0, nil).map { String(cString: $0) } ?? dir.path }
        #expect(dest?.path == URL(fileURLWithPath: realDir)
            .appendingPathComponent("thing").path)
    }
}