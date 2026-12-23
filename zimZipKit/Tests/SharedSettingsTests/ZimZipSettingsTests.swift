import Testing
import Foundation
@testable import SharedSettings

struct ZimZipSettingsTests {

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "zimzip-tests-\(UUID().uuidString)")!
    }

    @Test func defaultsMatchSpec() {
        let settings = ZimZipSettings(defaults: makeDefaults())
        #expect(settings.doubleClickBehavior == .openInZimZip)
        #expect(settings.extractLocationMode == .sameAsArchive)
        #expect(settings.extractLayout == .namedFolder)
        #expect(settings.extractFolder == nil)
        #expect(settings.includeBetaUpdates == false)
    }

    @Test func roundTripsAllSettings() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        settings.doubleClickBehavior = .extract
        settings.extractLocationMode = .customFolder
        settings.extractLayout = .asIs
        settings.includeBetaUpdates = true

        // A second instance over the same store sees the values.
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.doubleClickBehavior == .extract)
        #expect(reopened.extractLocationMode == .customFolder)
        #expect(reopened.extractLayout == .asIs)
        #expect(reopened.includeBetaUpdates == true)
    }

    @Test func invalidStoredValueFallsBackToDefault() {
        let defaults = makeDefaults()
        defaults.set("nonsense", forKey: "settings.doubleClickBehavior")
        let settings = ZimZipSettings(defaults: defaults)
        #expect(settings.doubleClickBehavior == .openInZimZip)
    }

    @Test func saveAndResolveExtractFolder() throws {
        let settings = ZimZipSettings(defaults: makeDefaults())
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("zimzip-extract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder,
                                                withIntermediateDirectories: true)
        let ok = settings.saveExtractFolder(url: folder)
        #expect(ok)
        // Bookmark resolution returns the canonical (/private/var/…) path.
        let realpath = Process()
        realpath.executableURL = URL(fileURLWithPath: "/bin/realpath")
        realpath.arguments = [folder.path]
        let pipe = Pipe()
        realpath.standardOutput = pipe
        try realpath.run()
        realpath.waitUntilExit()
        let canonical = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(),
                               as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(settings.extractFolder?.path == canonical)
        #expect(settings.extractLocationMode == .sameAsArchive) // mode is independent
    }

    @Test func clearExtractFolder() throws {
        let settings = ZimZipSettings(defaults: makeDefaults())
        _ = settings.saveExtractFolder(url: FileManager.default.temporaryDirectory)
        settings.clearExtractFolder()
        #expect(settings.extractFolder == nil)
    }

    @Test func resetToDefaultsClearsEverything() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        settings.doubleClickBehavior = .extract
        settings.extractLayout = .asIs
        _ = settings.saveExtractFolder(url: FileManager.default.temporaryDirectory)
        settings.resetToDefaults()
        #expect(settings.doubleClickBehavior == .openInZimZip)
        #expect(settings.extractLayout == .namedFolder)
        #expect(settings.extractFolder == nil)
    }
    @Test func extraSearchDirectoriesRoundTrip() {
        var settings = ZimZipSettings(defaults: makeDefaults())
        #expect(settings.extraSearchDirectories == [])
        settings.extraSearchDirectories = ["/tmp/a", "/tmp/b"]
        #expect(settings.extraSearchDirectories == ["/tmp/a", "/tmp/b"])
        settings.resetToDefaults()
        #expect(settings.extraSearchDirectories == [])
    }

    @Test func toolSearchPathRoundTripAndReset() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.toolSearchPath == nil) // never configured
        settings.toolSearchPath = ["/tmp/a", "/tmp/b"]
        #expect(ZimZipSettings(defaults: defaults).toolSearchPath == ["/tmp/a", "/tmp/b"])
        // An explicitly empty list is a deliberate user choice, not "unset".
        settings.toolSearchPath = []
        #expect(ZimZipSettings(defaults: defaults).toolSearchPath == [])
        settings.resetToDefaults()
        #expect(settings.toolSearchPath == nil)
    }

    @Test func themeRoundTripAndReset() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.theme == .system)
        settings.theme = .dark
        var reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.theme == .dark)
        reopened.theme = .light
        #expect(ZimZipSettings(defaults: defaults).theme == .light)
        reopened.resetToDefaults()
        #expect(reopened.theme == .system)
    }

    @Test func invalidThemeFallsBackToSystem() {
        let defaults = makeDefaults()
        defaults.set("sepia", forKey: "settings.theme")
        let settings = ZimZipSettings(defaults: defaults)
        #expect(settings.theme == .system)
    }

    @Test func behaviorTogglesDefaultOffAndRoundTrip() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.hideWelcomeOnArchiveOpen == false)
        #expect(settings.showExtractionDetails == false)

        settings.hideWelcomeOnArchiveOpen = true
        settings.showExtractionDetails = true
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.hideWelcomeOnArchiveOpen == true)
        #expect(reopened.showExtractionDetails == true)

        reopened.resetToDefaults()
        #expect(reopened.hideWelcomeOnArchiveOpen == false)
        #expect(reopened.showExtractionDetails == false)
    }

    @Test func stripMacOSFilesDefaultsOnAndRoundTrips() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.stripMacOSFiles == true)

        settings.stripMacOSFiles = false
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.stripMacOSFiles == false)

        reopened.resetToDefaults()
        #expect(reopened.stripMacOSFiles == true)
    }

    @Test func exploreWindowDefaultSizeRoundTrip() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.exploreWindowWidth == ZimZipSettings.defaultExploreWindowWidth)
        #expect(settings.exploreWindowHeight == ZimZipSettings.defaultExploreWindowHeight)
        settings.exploreWindowWidth = 1300
        settings.exploreWindowHeight = 820
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.exploreWindowWidth == 1300)
        #expect(reopened.exploreWindowHeight == 820)
        reopened.resetToDefaults()
        #expect(reopened.exploreWindowWidth == ZimZipSettings.defaultExploreWindowWidth)
        #expect(reopened.exploreWindowHeight == ZimZipSettings.defaultExploreWindowHeight)
    }

    @Test func packageWindowDefaultSizeIsLargerThanExploreAndRoundTrips() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.packageWindowWidth > ZimZipSettings.defaultExploreWindowWidth)
        #expect(settings.packageWindowHeight > ZimZipSettings.defaultExploreWindowHeight)
        #expect(settings.packageWindowWidth == ZimZipSettings.defaultPackageWindowWidth)
        #expect(settings.packageWindowHeight == ZimZipSettings.defaultPackageWindowHeight)
        settings.packageWindowWidth = 1500
        settings.packageWindowHeight = 950
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.packageWindowWidth == 1500)
        #expect(reopened.packageWindowHeight == 950)
        reopened.resetToDefaults()
        #expect(reopened.packageWindowWidth == ZimZipSettings.defaultPackageWindowWidth)
        #expect(reopened.packageWindowHeight == ZimZipSettings.defaultPackageWindowHeight)
    }

    @Test func packageBuildDefaultsRoundTripAndReset() {
        let defaults = makeDefaults()
        var settings = ZimZipSettings(defaults: defaults)
        #expect(settings.packageSigningIdentity == nil)
        #expect(settings.packageIdentifierDomain == "")
        #expect(settings.packageInstallDestination == .automatic)

        settings.packageSigningIdentity = "ABCDEF1234567890"
        settings.packageIdentifierDomain = "com.example"
        settings.packageInstallDestination = .userHome
        let reopened = ZimZipSettings(defaults: defaults)
        #expect(reopened.packageSigningIdentity == "ABCDEF1234567890")
        #expect(reopened.packageIdentifierDomain == "com.example")
        #expect(reopened.packageInstallDestination == .userHome)

        reopened.resetToDefaults()
        #expect(reopened.packageSigningIdentity == nil)
        #expect(reopened.packageIdentifierDomain == "")
        #expect(reopened.packageInstallDestination == .automatic)
    }

    @Test func invalidInstallDestinationFallsBackToAutomatic() {
        let defaults = makeDefaults()
        defaults.set("nonsense", forKey: "settings.packageInstallDestination")
        let settings = ZimZipSettings(defaults: defaults)
        #expect(settings.packageInstallDestination == .automatic)
    }
}
