import Foundation

/// One installed-package receipt from `/var/db/receipts`
/// (WP6, plan §9). The Installer writes one `<identifier>.plist`
/// (+ `.bom`) per package at install time; nothing streams, so
/// freshness is "as of" the last read.
public struct ReceiptInfo: Sendable, Equatable {
    public let identifier: String
    public let version: String?
    public let installDate: Date?
    /// `InstallPrefixPath` — empty string installs at `/`.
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
    public static let defaultDirectory = URL(fileURLWithPath: "/var/db/receipts")

    /// Read one receipt plist, or nil when absent/unreadable.
    public static func readReceipt(identifier: String,
                                   from directory: URL = defaultDirectory)
        -> ReceiptInfo? {
        let url = directory.appendingPathComponent(identifier + ".plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return ReceiptInfo(
            identifier: plist["PackageIdentifier"] as? String ?? identifier,
            version: plist["PackageVersion"] as? String,
            installDate: plist["InstallDate"] as? Date,
            installPrefix: plist["InstallPrefixPath"] as? String ?? "")
    }

    /// Read receipts for `identifiers`, preserving request order.
    public static func refresh(identifiers: [String],
                               from directory: URL = defaultDirectory)
        -> [ReceiptInfo] {
        identifiers.compactMap { readReceipt(identifier: $0, from: directory) }
    }
}
