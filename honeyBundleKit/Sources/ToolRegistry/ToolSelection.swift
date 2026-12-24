import Foundation
import ArchiveKit

/// User-selected tool per archive format (Settings → Tools).
///
/// Stored as a `format raw value → tool id` dictionary under the shared
/// App Group defaults so both the app and its Quick Action extension see
/// the same choices. Reads/writes go through `HoneyBundleSettings.preferredTools`
/// on the settings side; engines construct this type to consult them.
public struct ToolPreferences: Sendable {

    /// App Group defaults identifier — mirrored from `HoneyBundleSettings`
    /// (the SharedSettings target deliberately does not depend on
    /// ToolRegistry, so the constant lives in both places).
    public static let appGroupIdentifier = "group.com.k0nker.honeybundle"

    /// Pre-rename App Group, copied into `appGroupIdentifier` once (see
    /// `HoneyBundleSettings.resolvedAppGroupDefaults`).
    public static let legacyAppGroupIdentifier = "group.com.k0nker.zimzip"

    static func resolvedAppGroupDefaults() -> UserDefaults? {
        guard let current = UserDefaults(suiteName: appGroupIdentifier) else {
            return nil
        }
        if current.dictionaryRepresentation().isEmpty,
           let legacy = UserDefaults(suiteName: legacyAppGroupIdentifier),
           !legacy.dictionaryRepresentation().isEmpty {
            for (key, value) in legacy.dictionaryRepresentation() {
                current.set(value, forKey: key)
            }
        }
        return current
    }

    /// UserDefaults key holding the dictionary (mirrors `HoneyBundleSettings`).
    public static let defaultsKey = "settings.preferredTools"

    private let map: [String: String]

    /// - Parameter map: `ArchiveFormat.rawValue → ToolDescriptor.id`.
    public init(map: [String: String] = [:]) {
        self.map = map
    }

    /// Loads from an explicit defaults store (tests).
    public init(defaults: UserDefaults) {
        self.map = (defaults.dictionary(forKey: Self.defaultsKey)
            as? [String: String]) ?? [:]
    }

    /// Loads from the app's shared App Group defaults — the same store the
    /// settings UI writes. Falls back to standard defaults when the suite
    /// is unavailable (e.g. unit tests without provisioning).
    public static let stored = ToolPreferences(
        defaults: resolvedAppGroupDefaults() ?? .standard)

    /// The tool id the user picked for `format`, if any.
    public func preferredToolID(for format: ArchiveFormat) -> String? {
        map[format.rawValue]
    }

    /// The user's preferred descriptor for `format`, or nil when unset or
    /// when the stored id no longer exists in the catalog.
    public func preferredDescriptor(for format: ArchiveFormat) -> ToolDescriptor? {
        guard let id = preferredToolID(for: format) else { return nil }
        return ToolCatalog.all.first { $0.id == id }
    }
}

/// Which tools can handle each archive format, in default preference order.
///
/// This is the single source of truth for the Tools settings pane (the
/// per-format dropdown) and for engine tool resolution when the user has
/// not expressed a preference.
public enum FormatToolSupport {

    /// Tools that can handle `format`, first entry being the default.
    ///
    /// Notable choices:
    /// - RAR is The Unarchiver's exclusive domain (proprietary format).
    /// - tar variants default to bsdtar: it sees through the compression
    ///   layer to the tar inside, while 7-Zip only strips the outer layer.
    /// - ISO is xorriso's exclusive domain per the project's ISO policy;
    ///   7-Zip can only list/extract it and serves as a fallback reader.
    /// - Standalone streams default to 7-Zip with the format's dedicated
    ///   decompressor as the alternative.
    public static func tools(for format: ArchiveFormat) -> [ToolDescriptor] {
        switch format {
        case .sevenZip:
            return [ToolCatalog.sevenZip, ToolCatalog.libarchive]
        case .zip:
            // D11: 7zz is the preferred creator; the macOS built-in
            // Info-ZIP zip is the fallback, then ditto/unzip.
            return [ToolCatalog.sevenZip, ToolCatalog.zip,
                    ToolCatalog.libarchive, ToolCatalog.ditto, ToolCatalog.unzip]
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            return [ToolCatalog.tar, ToolCatalog.sevenZip]
        case .cab:
            return [ToolCatalog.cabextract, ToolCatalog.libarchive, ToolCatalog.sevenZip]
        case .iso:
            return [ToolCatalog.xorriso, ToolCatalog.sevenZip]
        case .rar:
            return [ToolCatalog.unar, ToolCatalog.libarchive]
        case .gzip:
            return [ToolCatalog.gzip, ToolCatalog.pigz, ToolCatalog.bsdcat, ToolCatalog.sevenZip]
        case .bzip2:
            return [ToolCatalog.bzip2, ToolCatalog.pbzip2, ToolCatalog.bsdcat, ToolCatalog.sevenZip]
        case .xz, .lzma:
            // xz also decodes legacy .lzma streams.
            return [ToolCatalog.xz, ToolCatalog.bsdcat, ToolCatalog.sevenZip]
        case .zstd:
            return [ToolCatalog.zstd, ToolCatalog.bsdcat, ToolCatalog.sevenZip]
        case .brotli:
            return [ToolCatalog.brotli, ToolCatalog.sevenZip]
        case .diskImage:
            // 7-Zip only — filesystem-dependent access, never hdiutil/diskutil.
            return [ToolCatalog.sevenZip]
        case .pkg:
            return [ToolCatalog.pkgutil, ToolCatalog.sevenZip]
        case .aar:
            return [ToolCatalog.aa]
        case .wim:
            return [ToolCatalog.wimlib, ToolCatalog.sevenZip]
        case .squashfs:
            return [ToolCatalog.mksquashfs, ToolCatalog.sevenZip]
        case .cpio:
            return [ToolCatalog.cpio, ToolCatalog.libarchive]
        case .rpm:
            return [ToolCatalog.libarchive, ToolCatalog.cpio, ToolCatalog.sevenZip]
        case .arDeb:
            return [ToolCatalog.ar, ToolCatalog.libarchive, ToolCatalog.sevenZip]
        case .stuffIt:
            return [ToolCatalog.unar]
        case .vhd, .vhdx, .qcow, .qcow2, .vmdk, .vdi, .msi, .msp, .nsis:
            return [ToolCatalog.sevenZip]
        }
    }

    /// Resolves which installed tool should operate on `format`: the user's
    /// preference when installed, otherwise the first installed tool in the
    /// default preference order. Nil when no candidate is installed.
    public static func resolve(for format: ArchiveFormat,
                               installed: [ToolDescriptor: InstalledTool],
                               preferences: ToolPreferences) -> InstalledTool? {
        let candidates = tools(for: format)
        if let preferred = preferences.preferredDescriptor(for: format),
           let tool = installed[preferred] {
            return tool
        }
        return candidates.compactMap { installed[$0] }.first
    }

    /// The first tool in the format-specific default order is the premier
    /// choice. It is marked with an asterisk in Settings.
    public static func isPremier(_ descriptor: ToolDescriptor,
                                 for format: ArchiveFormat) -> Bool {
        tools(for: format).first?.id == descriptor.id
    }

    /// Select the first detected tool in the format-specific default order.
    /// If the premier tool is missing, this falls through to the next
    /// detected tool rather than an arbitrary or stale preference.
    public static func detectedDefaultToolID(
        for format: ArchiveFormat,
        installed: [ToolDescriptor: InstalledTool]
    ) -> String? {
        tools(for: format).compactMap { tool in
            installed[tool] == nil ? nil : tool.id
        }.first
    }
}