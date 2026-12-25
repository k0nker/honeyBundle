import Foundation
import ArchiveKit

/// The one tool that handles each archive format.
///
/// This is the single source of truth for engine tool resolution. The
/// app ships fixed, hash-pinned binaries, so every format maps to
/// exactly one tool; there is no per-format user selection.
public enum FormatToolSupport {

    /// The tool that handles `format`.
    ///
    /// Notable choices:
    /// - tar variants use bsdtar: it sees through the compression
    ///   layer to the tar inside, while 7-Zip only strips the outer layer.
    /// - ISO is xorriso's exclusive domain per the project's ISO policy.
    /// - ZIP uses 7zz; ditto is the macOS-metadata path (the
    ///   "Retain macOS File Features" option), chosen by the engine.
    /// - Standalone streams use their dedicated decompressor: pigz for
    ///   `.gz` (Apple `gzip` fallback), pbzip2 for `.bz2` (Apple
    ///   `bzip2` fallback), xz for `.xz`/`.lzma`, zstd, brotli.
    /// - `.squashfs` names `mksquashfs` (create); extraction uses
    ///   `unsquashfs` via the engine's format dispatch.
    public static func tools(for format: ArchiveFormat) -> [ToolDescriptor] {
        switch format {
        case .sevenZip:
            return [ToolCatalog.sevenZip]
        case .sevenZipAlias:
            // Extension-driven routing only: 7-Zip reads all of these
            // directly. The alias itself is never created.
            return [ToolCatalog.sevenZip]
        case .zip:
            return [ToolCatalog.sevenZip]
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
            return [ToolCatalog.tar]
        case .cab:
            return [ToolCatalog.sevenZip]
        case .iso:
            return [ToolCatalog.xorriso]
        case .rar:
            return [ToolCatalog.sevenZip]
        case .gzip:
            return [ToolCatalog.pigz]
        case .bzip2:
            return [ToolCatalog.pbzip2]
        case .xz, .lzma:
            // xz also decodes legacy .lzma streams.
            return [ToolCatalog.xz]
        case .zstd:
            return [ToolCatalog.zstd]
        case .brotli:
            return [ToolCatalog.brotli]
        case .diskImage:
            // 7-Zip only — filesystem-dependent access, never hdiutil/diskutil.
            return [ToolCatalog.sevenZip]
        case .pkg:
            // `pkgutil` stays for the pkg side only; list/extract via 7-Zip.
            return [ToolCatalog.sevenZip]
        case .aar:
            // Only Apple's `aa` opens .aar — 7-Zip cannot.
            return [ToolCatalog.aa]
        case .wim:
            return [ToolCatalog.sevenZip]
        case .squashfs:
            return [ToolCatalog.mksquashfs]
        case .cpio:
            return [ToolCatalog.cpio]
        case .rpm:
            // Extract only via 7-Zip.
            return [ToolCatalog.sevenZip]
        case .arDeb:
            // /usr/bin/ar creates plain ar archives (-rcS); extraction
            // also falls through to 7-Zip via the engine default.
            return [ToolCatalog.ar]
        case .vhd, .vhdx, .qcow, .qcow2, .vmdk, .vdi, .msi, .msp, .nsis:
            return [ToolCatalog.sevenZip]
        }
    }

    /// The installed tool for `format` — the format's single tool when
    /// present in `installed`, nil otherwise.
    public static func resolve(for format: ArchiveFormat,
                               installed: [ToolDescriptor: InstalledTool]) -> InstalledTool? {
        tools(for: format).compactMap { installed[$0] }.first
    }

    /// The id of the format's tool when it is present in `installed`.
    public static func detectedDefaultToolID(
        for format: ArchiveFormat,
        installed: [ToolDescriptor: InstalledTool]
    ) -> String? {
        tools(for: format).compactMap { tool in
            installed[tool] == nil ? nil : tool.id
        }.first
    }
}