import Foundation

/// What the Quick Action extension asked the main app to do.
public enum QuickActionKind: String, Sendable, CaseIterable, Codable {
    case extractHere
    case extractPerSettings
    case extractTo
    case addToArchive
    /// Open an archive in the honeyBundle explorer window ("honeyBundle: Explore
    /// Archive" service).
    case openArchive
    /// Read-only inspection of a .pkg in the package browser (§1.9).
    case inspectPackage
    /// Clone an existing .pkg into a new .honeypkg project (§1.9).
    case clonePackage
    /// Build an archive directly from the Settings → Quick Archive
    /// defaults ("honeyBundle: Quick Create Archive") — no dialogs, no windows
    /// beyond the progress panel.
    case quickCreateArchive
}

/// A job handed from the sandboxed Quick Action extension to the main app
/// through the `honeybundle-quickaction` URL scheme.
///
/// The extension builds a URL; the main app parses it (§1.6 execution
/// strategy). `transient` implements the §1.7 auto-quit rule: only quit if
/// honeyBundle was cold-launched to perform the job.
public struct QuickActionJob: Sendable, Hashable {
    public static let urlScheme = "honeybundle-quickaction"

    public let kind: QuickActionKind
    public let files: [URL]
    public let transient: Bool

    public init(kind: QuickActionKind, files: [URL], transient: Bool) {
        self.kind = kind
        self.files = files
        self.transient = transient
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = kind.rawValue
        var items = files.map { URLQueryItem(name: "file", value: $0.path) }
        if transient {
            items.append(URLQueryItem(name: "transient", value: "1"))
        }
        components.queryItems = items.isEmpty ? nil : items
        return components.url
    }

    public static func parse(_ url: URL) -> QuickActionJob? {
        // URL hosts are case-insensitive (RFC 3986 §3.2.2), and the host
        // may pass through components that lowercase it, so match kinds
        // case-insensitively.
        guard url.scheme == urlScheme,
              let host = url.host,
              let kind = QuickActionKind.allCases.first(where: {
                  $0.rawValue.caseInsensitiveCompare(host) == .orderedSame
              }),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let files = (components.queryItems ?? [])
            .filter { $0.name == "file" }
            .compactMap { $0.value.map(URL.init(fileURLWithPath:)) }
        let transient = (components.queryItems ?? [])
            .contains { $0.name == "transient" && $0.value == "1" }
        return QuickActionJob(kind: kind, files: files, transient: transient)
    }
}