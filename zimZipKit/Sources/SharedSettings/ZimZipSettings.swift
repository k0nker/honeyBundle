import Foundation

/// What happens when the user double-clicks an archive that zimZip handles.
public enum DoubleClickBehavior: String, Sendable, CaseIterable, Codable {
    /// Open the explore window (default).
    case openInZimZip
    /// Extract immediately to the preferred location, then reveal it.
    case extract
}

/// Where extractions land by default.
public enum ExtractLocationMode: String, Sendable, CaseIterable, Codable {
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

/// UserDefaults-backed settings shared between the app and the Quick Action
/// extension via an App Group.
///
/// Designed for testability: pass any `UserDefaults` instance (e.g. a
/// `.suite` in tests) instead of relying on the App Group defaults.
public struct ZimZipSettings: @unchecked Sendable {

    public static let appGroupIdentifier = "group.com.k0nker.zimzip"

    private enum Keys {
        static let doubleClickBehavior = "settings.doubleClickBehavior"
        static let extractLocationMode = "settings.extractLocationMode"
        static let extractLayout = "settings.extractLayout"
        static let extractFolderBookmark = "settings.extractFolderBookmark"
        static let extraSearchDirectories = "settings.extraSearchDirectories"
    }

    private let defaults: UserDefaults

    /// - Parameter defaults: backing store. Defaults to the App Group suite
    ///   (falls back to standard defaults if the suite is unavailable, e.g.
    ///   in unit tests without provisioning).
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? UserDefaults(suiteName: Self.appGroupIdentifier)
            ?? .standard
    }

    // MARK: - Double-click behavior

    public var doubleClickBehavior: DoubleClickBehavior {
        get {
            guard let raw = defaults.string(forKey: Keys.doubleClickBehavior),
                  let value = DoubleClickBehavior(rawValue: raw) else {
                return .openInZimZip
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

    // MARK: - Tool search

    /// User-configured extra directories searched for tool binaries before
    /// the standard locations (Homebrew, system, CLT).
    public var extraSearchDirectories: [String] {
        get { defaults.stringArray(forKey: Keys.extraSearchDirectories) ?? [] }
        set { defaults.set(newValue, forKey: Keys.extraSearchDirectories) }
    }

    // MARK: - Reset

    /// Restore all settings to their defaults (useful in tests and
    /// for a future "Reset settings" affordance).
    public func resetToDefaults() {
        defaults.removeObject(forKey: Keys.doubleClickBehavior)
        defaults.removeObject(forKey: Keys.extractLocationMode)
        defaults.removeObject(forKey: Keys.extractLayout)
        defaults.removeObject(forKey: Keys.extractFolderBookmark)
        defaults.removeObject(forKey: Keys.extraSearchDirectories)
    }
}