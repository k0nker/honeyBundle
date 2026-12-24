import Foundation
import ArchiveKit

/// What happens when the user double-clicks an archive that honeyBundle handles.
public enum DoubleClickBehavior: String, Sendable, CaseIterable, Codable {
    /// Open the explore window (default).
    case openInHoneyBundle
    /// Extract immediately to the preferred location, then reveal it.
    case extract
}

/// Where extractions land by default.
public enum ExtractLocationMode: String, Sendable, CaseIterable, Codable, Hashable {
    /// Next to the archive itself (default).
    case sameAsArchive
    /// A user-chosen folder, stored as a security-scoped bookmark.
    case customFolder
}

/// How extracted contents are laid out inside the destination.
public enum ExtractLayout: String, Sendable, CaseIterable, Codable {
    /// Create a folder named after the archive (default; prevents file soup).
    case namedFolder
    /// Extract directly into the destination folder.
    case asIs
}

/// App-wide color appearance chosen by the user.
public enum AppTheme: String, Sendable, CaseIterable, Codable {
    /// Follow the system appearance (default).
    case system
    case light
    case dark
}

/// UserDefaults-backed settings shared between the app and the Quick Action
/// extension via an App Group.
///
/// Designed for testability: pass any `UserDefaults` instance (e.g. a
/// `.suite` in tests) instead of relying on the App Group defaults.
public struct HoneyBundleSettings: @unchecked Sendable {

    public static let appGroupIdentifier = "group.com.k0nker.honeybundle"

    /// App Group used before the zimZip → honeyBundle rename. One-time
    /// copy-migration source for existing users.
    public static let legacyAppGroupIdentifier = "group.com.k0nker.zimzip"

    /// Resolves the App Group suite, copying any legacy-suite values into
    /// it on first launch when the new suite is still empty.
    static func resolvedAppGroupDefaults() -> UserDefaults? {
        guard let current = UserDefaults(suiteName: appGroupIdentifier) else {
            return nil
        }
        // dictionaryRepresentation() always includes volatile system
        // keys, so emptiness is judged on settings.* keys only.
        let currentHasSettings = current.dictionaryRepresentation()
            .keys.contains { $0.hasPrefix("settings.") }
        if !currentHasSettings,
           let legacy = UserDefaults(suiteName: legacyAppGroupIdentifier) {
            for (key, value) in legacy.dictionaryRepresentation()
            where key.hasPrefix("settings.") {
                current.set(value, forKey: key)
            }
        }
        return current
    }

    private enum Keys {
        static let doubleClickBehavior = "settings.doubleClickBehavior"
        static let extractLocationMode = "settings.extractLocationMode"
        static let extractLayout = "settings.extractLayout"
        static let extractFolderBookmark = "settings.extractFolderBookmark"
        static let quickArchiveFormat = "settings.quickArchiveFormat"
        static let quickArchiveTool = "settings.quickArchiveTool"
        static let quickArchiveFolderBookmark = "settings.quickArchiveFolderBookmark"
        // JSON blob of OperationOptions written by the app layer (the
        // SharedSettings target deliberately does not depend on ToolRegistry).
        // The password field is always stripped before writing.
        static let quickArchiveOptions = "settings.quickArchiveOptions"
        // SymlinkPolicy rawValue used automatically by Quick Create when a
        // symlink is found. Stored as a String for the same dependency
        // reason as quickArchiveOptions.
        static let quickArchiveSymlinkPolicy = "settings.quickArchiveSymlinkPolicy"
        static let extraSearchDirectories = "settings.extraSearchDirectories"
        static let toolSearchPath = "settings.toolSearchPath"
        static let exploreWindowWidth = "settings.exploreWindowWidth"
        static let exploreWindowHeight = "settings.exploreWindowHeight"
        static let packageWindowWidth = "settings.packageWindowWidth"
        static let packageWindowHeight = "settings.packageWindowHeight"
        static let packageSigningIdentity = "settings.packageSigningIdentity"
        static let packageIdentifierDomain = "settings.packageIdentifierDomain"
        static let theme = "settings.theme"
        static let showWelcomeOnLaunch = "settings.showWelcomeOnLaunch"
        static let hideWelcomeOnArchiveOpen = "settings.hideWelcomeOnArchiveOpen"
        static let showExtractionDetails = "settings.showExtractionDetails"
        static let stripMacOSFiles = "settings.stripMacOSFiles"
        // Mirrors ToolRegistry.ToolPreferences.defaultsKey (the SharedSettings
        // target deliberately does not depend on ToolRegistry).
        static let preferredTools = "settings.preferredTools"
        static let includeBetaUpdates = "settings.includeBetaUpdates"
    }

    // MARK: - Behavior

    /// True when a plain launch (no file, no service job) shows the welcome
    /// window. Defaults to true — a plain UserDefaults bool defaults to
    /// false, so an unset key reads as the on default. Toggled from the
    /// welcome window's footer checkbox.
    public var showWelcomeOnLaunch: Bool {
        get { defaults.object(forKey: Keys.showWelcomeOnLaunch) == nil
                || defaults.bool(forKey: Keys.showWelcomeOnLaunch) }
        set { defaults.set(newValue, forKey: Keys.showWelcomeOnLaunch) }
    }

    /// True when opening an archive should close the welcome window.
    /// Defaults to false: the welcome window stays put (Settings → Archives).
    public var hideWelcomeOnArchiveOpen: Bool {
        get { defaults.bool(forKey: Keys.hideWelcomeOnArchiveOpen) }
        set { defaults.set(newValue, forKey: Keys.hideWelcomeOnArchiveOpen) }
    }

    /// True when a finished extraction shows the details/summary window.
    /// Defaults to false: the Finder reveal of the destination folder is
    /// the completion signal, and no summary window is shown (the window
    /// closes itself when the extraction finishes).
    public var showExtractionDetails: Bool {
        get { defaults.bool(forKey: Keys.showExtractionDetails) }
        set { defaults.set(newValue, forKey: Keys.showExtractionDetails) }
    }

    /// True when archives honeyBundle builds or saves have macOS-specific
    /// metadata stripped (.DS_Store, AppleDouble `._*` files, __MACOSX,
    /// .Spotlight-V100, .Trashes, .fseventsd, .TemporaryItems, .apdisk).
    /// Defaults to true — a plain UserDefaults bool defaults to false, so
    /// an unset key reads as the on default.
    public var stripMacOSFiles: Bool {
        get { defaults.object(forKey: Keys.stripMacOSFiles) == nil
                || defaults.bool(forKey: Keys.stripMacOSFiles) }
        set { defaults.set(newValue, forKey: Keys.stripMacOSFiles) }
    }

    // MARK: - Appearance

    /// App-wide color appearance; defaults to following the system.
    public var theme: AppTheme {
        get {
            guard let raw = defaults.string(forKey: Keys.theme),
                  let value = AppTheme(rawValue: raw) else {
                return .system
            }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.theme) }
    }

    // MARK: - Explore window default size

    /// Factory defaults for the explore window content size.
    public static let defaultExploreWindowWidth: CGFloat = 1200
    public static let defaultExploreWindowHeight: CGFloat = 800
    /// Hard bounds accepted from the settings UI.
    public static let minExploreWindowWidth: CGFloat = 720
    public static let minExploreWindowHeight: CGFloat = 420
    public static let maxExploreWindowWidth: CGFloat = 4000
    public static let maxExploreWindowHeight: CGFloat = 3000

    /// Default content width of explore windows for newly opened archives.
    /// Raw stored value; callers that create windows should clamp between
    /// `minExploreWindowWidth` and `maxExploreWindowWidth`.
    public var exploreWindowWidth: CGFloat {
        get {
            let stored = defaults.double(forKey: Keys.exploreWindowWidth)
            return stored > 0 ? stored : Self.defaultExploreWindowWidth
        }
        set { defaults.set(newValue, forKey: Keys.exploreWindowWidth) }
    }

    /// Default content height of explore windows for newly opened archives.
    /// Raw stored value; callers that create windows should clamp between
    /// `minExploreWindowHeight` and `maxExploreWindowHeight`.
    public var exploreWindowHeight: CGFloat {
        get {
            let stored = defaults.double(forKey: Keys.exploreWindowHeight)
            return stored > 0 ? stored : Self.defaultExploreWindowHeight
        }
        set { defaults.set(newValue, forKey: Keys.exploreWindowHeight) }
    }

    // MARK: - Package window default size

    /// Factory defaults for the package explorer window content size.
    /// Package windows open at the same default size as explore windows.
    public static let defaultPackageWindowWidth: CGFloat = 1200
    public static let defaultPackageWindowHeight: CGFloat = 800

    /// Default content width of package explorer windows. Raw stored
    /// value; callers that create windows should clamp between
    /// `minExploreWindowWidth` and `maxExploreWindowWidth`.
    public var packageWindowWidth: CGFloat {
        get {
            let stored = defaults.double(forKey: Keys.packageWindowWidth)
            return stored > 0 ? stored : Self.defaultPackageWindowWidth
        }
        set { defaults.set(newValue, forKey: Keys.packageWindowWidth) }
    }

    /// Default content height of package explorer windows. Raw stored
    /// value; callers that create windows should clamp between
    /// `minExploreWindowHeight` and `maxExploreWindowHeight`.
    public var packageWindowHeight: CGFloat {
        get {
            let stored = defaults.double(forKey: Keys.packageWindowHeight)
            return stored > 0 ? stored : Self.defaultPackageWindowHeight
        }
        set { defaults.set(newValue, forKey: Keys.packageWindowHeight) }
    }

    // MARK: - Package defaults (build-time preferences)

    /// SHA-1 hash of the code-signing identity new package builds should
    /// sign with, or nil when the user has not picked one (builds then
    /// sign ad-hoc or ask at build time).
    public var packageSigningIdentity: String? {
        get { defaults.string(forKey: Keys.packageSigningIdentity) }
        set { defaults.set(newValue, forKey: Keys.packageSigningIdentity) }
    }

    /// Reverse-DNS prefix (e.g. "com.example") offered as the default for
    /// new package identifier fields. Empty when unset.
    public var packageIdentifierDomain: String {
        get { defaults.string(forKey: Keys.packageIdentifierDomain) ?? "" }
        set { defaults.set(newValue, forKey: Keys.packageIdentifierDomain) }
    }

    private let defaults: UserDefaults

    /// - Parameter defaults: backing store. Defaults to the App Group suite
    ///   (falls back to standard defaults if the suite is unavailable, e.g.
    ///   in unit tests without provisioning).
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? Self.resolvedAppGroupDefaults()
            ?? .standard
    }

    // MARK: - Double-click behavior

    public var doubleClickBehavior: DoubleClickBehavior {
        get {
            guard let raw = defaults.string(forKey: Keys.doubleClickBehavior),
                  let value = DoubleClickBehavior(rawValue: raw) else {
                return .openInHoneyBundle
            }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.doubleClickBehavior) }
    }

    // MARK: - Extract location

    public var extractLocationMode: ExtractLocationMode {
        get {
            guard let raw = defaults.string(forKey: Keys.extractLocationMode),
                  let value = ExtractLocationMode(rawValue: raw) else {
                return .sameAsArchive
            }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.extractLocationMode) }
    }

    /// Stores a security-scoped bookmark for the chosen extract folder.
    /// Returns false if the bookmark could not be created.
    @discardableResult
    public func saveExtractFolder(url: URL) -> Bool {
        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            defaults.set(data, forKey: Keys.extractFolderBookmark)
            return true
        } catch {
            return false
        }
    }

    /// The bookmarked extract folder, or nil when unset/unresolvable.
    /// Resolving does not itself grant security-scoped access; callers must
    /// `startAccessingSecurityScopedResource()` on the returned URL.
    public var extractFolder: URL? {
        guard let data = defaults.data(forKey: Keys.extractFolderBookmark) else {
            return nil
        }
        var stale = false
        guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale {
            // Re-save the refreshed bookmark so future resolutions succeed.
            _ = saveExtractFolder(url: url)
        }
        return url
    }

    public func clearExtractFolder() {
        defaults.removeObject(forKey: Keys.extractFolderBookmark)
    }

    // MARK: - Quick Archive (§ quick-create defaults)

    /// ArchiveFormat rawValue for the Quick Create flow. Defaults to "zip".
    public var quickArchiveFormat: String {
        get { defaults.string(forKey: Keys.quickArchiveFormat) ?? "zip" }
        set { defaults.set(newValue, forKey: Keys.quickArchiveFormat) }
    }

    /// Tool id for the Quick Create flow. Empty means "best installed tool"
    /// (resolved at run time in the FormatToolSupport preference order).
    public var quickArchiveTool: String {
        get { defaults.string(forKey: Keys.quickArchiveTool) ?? "" }
        set { defaults.set(newValue, forKey: Keys.quickArchiveTool) }
    }

    /// ~/Documents — the Quick Create folder when the user has not picked
    /// one. Falls back to the home directory if Documents is unavailable.
    public var defaultQuickArchiveFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    /// Stores a security-scoped bookmark for the chosen Quick Create folder.
    /// Returns false if the bookmark could not be created.
    @discardableResult
    public func saveQuickArchiveFolder(url: URL) -> Bool {
        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            defaults.set(data, forKey: Keys.quickArchiveFolderBookmark)
            return true
        } catch {
            return false
        }
    }

    /// The bookmarked Quick Create folder, or nil when unset/unresolvable
    /// (callers fall back to `defaultQuickArchiveFolder`). Resolving does
    /// not itself grant security-scoped access; callers must
    /// `startAccessingSecurityScopedResource()` on the returned URL.
    public var quickArchiveFolder: URL? {
        guard let data = defaults.data(forKey: Keys.quickArchiveFolderBookmark) else {
            return nil
        }
        var stale = false
        guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale {
            _ = saveQuickArchiveFolder(url: url)
        }
        return url
    }

    public func clearQuickArchiveFolder() {
        defaults.removeObject(forKey: Keys.quickArchiveFolderBookmark)
    }

    /// Opaque JSON blob of the Quick Create OperationOptions, written by
    /// the app layer. nil when unset.
    public var quickArchiveOptionsData: Data? {
        get { defaults.data(forKey: Keys.quickArchiveOptions) }
        set { defaults.set(newValue, forKey: Keys.quickArchiveOptions) }
    }

    /// SymlinkPolicy rawValue Quick Create applies automatically when it
    /// finds symlinks. Defaults to "retainAsFile".
    public var quickArchiveSymlinkPolicy: String {
        get { defaults.string(forKey: Keys.quickArchiveSymlinkPolicy) ?? "retainAsFile" }
        set { defaults.set(newValue, forKey: Keys.quickArchiveSymlinkPolicy) }
    }

    // MARK: - Extract layout

    public var extractLayout: ExtractLayout {
        get {
            guard let raw = defaults.string(forKey: Keys.extractLayout),
                  let value = ExtractLayout(rawValue: raw) else {
                return .namedFolder
            }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.extractLayout) }
    }

    // MARK: - Extract destination resolution

    /// Resolves the destination folder for extracting `archiveURL` from the
    /// stored settings (location mode + layout), seeding the Extract
    /// dialog's defaults and driving batch "Extract Here"/service extractions.
    ///
    /// Returns nil when the location is a custom folder that has not been
    /// chosen yet (or whose bookmark no longer resolves).
    ///
    /// Note: when the result points inside the bookmarked folder, callers
    /// must `startAccessingSecurityScopedResource()` on it before use.
    public func resolveExtractDestination(for archiveURL: URL) -> URL? {
        let base: URL
        switch extractLocationMode {
        case .sameAsArchive:
            base = archiveURL.deletingLastPathComponent()
        case .customFolder:
            guard let folder = extractFolder else { return nil }
            base = folder
        }
        switch extractLayout {
        case .namedFolder:
            return base.appendingPathComponent(
                ArchiveFormat.subfolderName(forPath: archiveURL.lastPathComponent))
        case .asIs:
            // deletingLastPathComponent can leave a trailing slash;
            // normalize so callers get a canonical directory URL.
            return URL(fileURLWithPath: base.path)
        }
    }

    // MARK: - Tool search

    /// User-configured extra directories searched for tool binaries before
    /// the standard locations (Homebrew, MacPorts, system, CLT).
    ///
    /// Superseded by `toolSearchPath`; kept only so the one-shot migration
    /// at first launch can prepend its entries to the new unified list.
    public var extraSearchDirectories: [String] {
        get { defaults.stringArray(forKey: Keys.extraSearchDirectories) ?? [] }
        set { defaults.set(newValue, forKey: Keys.extraSearchDirectories) }
    }

    /// The full directory list honeyBundle searches for tool binaries *and*
    /// hands to spawned tools as their `PATH` (Settings → Tools → Search
    /// paths). Ordered: the first entry that contains a tool wins,
    /// POSIX-style.
    ///
    /// `nil` means "never configured" — the app seeds the list from a
    /// discovery scan on first launch. An empty (non-nil) array is a
    /// deliberate user choice and is respected as-is.
    public var toolSearchPath: [String]? {
        get { defaults.stringArray(forKey: Keys.toolSearchPath) }
        set { defaults.set(newValue, forKey: Keys.toolSearchPath) }
    }

    // MARK: - Per-format tool preferences

    /// Per-format tool choices (Settings → Tools) as
    /// `ArchiveFormat.rawValue → ToolDescriptor.id`. Engines read the same
    /// store via `ToolPreferences`; consult `FormatToolSupport` for the
    /// valid tool ids per format.
    public var preferredTools: [String: String] {
        get { defaults.dictionary(forKey: Keys.preferredTools) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Keys.preferredTools) }
    }

    // MARK: - Update channel

    /// Whether Sparkle may offer appcast items tagged for the beta channel.
    /// Stable/default-channel items remain eligible in both modes.
    public var includeBetaUpdates: Bool {
        get { defaults.bool(forKey: Keys.includeBetaUpdates) }
        set { defaults.set(newValue, forKey: Keys.includeBetaUpdates) }
    }

    // MARK: - Reset

    /// Restore all settings to their defaults (useful in tests and
    /// for a future "Reset settings" affordance).
    public func resetToDefaults() {
        defaults.removeObject(forKey: Keys.doubleClickBehavior)
        defaults.removeObject(forKey: Keys.extractLocationMode)
        defaults.removeObject(forKey: Keys.extractLayout)
        defaults.removeObject(forKey: Keys.extractFolderBookmark)
        defaults.removeObject(forKey: Keys.quickArchiveFormat)
        defaults.removeObject(forKey: Keys.quickArchiveTool)
        defaults.removeObject(forKey: Keys.quickArchiveFolderBookmark)
        defaults.removeObject(forKey: Keys.quickArchiveOptions)
        defaults.removeObject(forKey: Keys.quickArchiveSymlinkPolicy)
        defaults.removeObject(forKey: Keys.extraSearchDirectories)
        defaults.removeObject(forKey: Keys.toolSearchPath)
        defaults.removeObject(forKey: Keys.exploreWindowWidth)
        defaults.removeObject(forKey: Keys.exploreWindowHeight)
        defaults.removeObject(forKey: Keys.packageWindowWidth)
        defaults.removeObject(forKey: Keys.packageWindowHeight)
        defaults.removeObject(forKey: Keys.packageSigningIdentity)
        defaults.removeObject(forKey: Keys.packageIdentifierDomain)
        defaults.removeObject(forKey: Keys.theme)
        defaults.removeObject(forKey: Keys.showWelcomeOnLaunch)
        defaults.removeObject(forKey: Keys.hideWelcomeOnArchiveOpen)
        defaults.removeObject(forKey: Keys.showExtractionDetails)
        defaults.removeObject(forKey: Keys.stripMacOSFiles)
        defaults.removeObject(forKey: Keys.preferredTools)
        defaults.removeObject(forKey: Keys.includeBetaUpdates)
    }
}