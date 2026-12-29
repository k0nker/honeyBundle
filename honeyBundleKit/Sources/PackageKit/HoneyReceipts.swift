import Foundation

/// One installed-package receipt (WP6, plan §9), read through
/// `pkgutil --pkg-info-plist` — the sanctioned receipt query;
/// `/var/db/receipts` is an implementation detail. The Installer
/// writes receipts at install time only, so freshness is "as of"
/// the last read.
public struct ReceiptInfo: Sendable, Equatable {
    public let identifier: String
    public let version: String?
    public let installDate: Date?
    /// `install-location` from pkgutil — empty string installs
    /// at `/`.
    public let installPrefix: String

    public init(identifier: String, version: String? = nil,
                installDate: Date? = nil, installPrefix: String = "") {
        self.identifier = identifier
        self.version = version
        self.installDate = installDate
        self.installPrefix = installPrefix
    }
}

/// Receipt reader for the Build & Receipts pane.
public enum HoneyReceipts {
    public static let pkgutil = "/usr/sbin/pkgutil"

    /// `pkgutil --pkg-info-plist` argv for one identifier.
    public static func pkgInfoPlistArguments(identifier: String) -> [String] {
        ["--pkg-info-plist", identifier]
    }

    /// Query one receipt, or nil when absent/unreadable.
    public static func readReceipt(identifier: String,
                                   runner: some ProcessRunning)
        -> ReceiptInfo? {
        guard let result = try? runner.run(
                executable: pkgutil,
                arguments: pkgInfoPlistArguments(identifier: identifier),
                currentDirectory: nil, environment: nil,
                timeout: .seconds(30), standardInput: nil,
                shouldCancel: { false }),
              result.succeeded,
              let plist = try? PropertyListSerialization.propertyList(
                  from: result.standardOutput, format: nil) as? [String: Any]
        else { return nil }
        let epoch = (plist["install-time"] as? NSNumber)?.doubleValue
        return ReceiptInfo(
            identifier: plist["pkgid"] as? String ?? identifier,
            version: plist["pkg-version"] as? String,
            installDate: epoch.map {
                Date(timeIntervalSince1970: TimeInterval($0))
            },
            installPrefix: plist["install-location"] as? String ?? "")
    }

    /// Read receipts for `identifiers`, preserving request order.
    public static func refresh(identifiers: [String],
                               runner: some ProcessRunning)
        -> [ReceiptInfo] {
        identifiers.compactMap { readReceipt(identifier: $0, runner: runner) }
    }
}
