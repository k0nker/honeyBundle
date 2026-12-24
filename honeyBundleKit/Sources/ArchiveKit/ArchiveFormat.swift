import Foundation

/// The archive/compression formats honeyBundle understands.
public enum ArchiveFormat: String, Sendable, CaseIterable, Codable, Identifiable {
    case sevenZip = "7z"
    case zip
    case tar
    case tarGz = "tar.gz"
    case tarBz2 = "tar.bz2"
    case tarXz = "tar.xz"
    case tarZst = "tar.zst"
    case cab
    case iso
    /// Generic raw disk images (`.img`, `.raw`). Supported only through
    /// 7-Zip's filesystem-dependent listing/extraction — never via
    /// hdiutil/diskutil. Apple disk images (.dmg & friends) are not handled.
    case diskImage
    /// RAR — extraction only, handled exclusively by The Unarchiver
    /// (`unar`/`lsar`). honeyBundle never creates RAR archives and never routes
    /// RAR through 7-Zip.
    case rar
    /// Single-file streams (no container listing — one pseudo entry).
    case gzip
    case bzip2
    case xz
    case zstd
    case lzma
    case brotli
    case pkg
    case aar
    case wim
    case squashfs
    case cpio
    case rpm
    case arDeb = "ar-deb"
    case stuffIt = "sit"
    case vhd
    case vhdx
    case qcow
    case qcow2
    case vmdk
    case vdi
    case msi
    case msp
    case nsis

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sevenZip: return "7-Zip"
        case .zip: return "ZIP"
        case .tar: return "tar"
        case .tarGz: return "tar.gz"
        case .tarBz2: return "tar.bz2"
        case .tarXz: return "tar.xz"
        case .tarZst: return "tar.zst"
        case .cab: return "Cab"
        case .iso: return "ISO"
        case .diskImage: return "Disk Image"
        case .rar: return "RAR"
        case .gzip: return "gzip"
        case .bzip2: return "bzip2"
        case .xz: return "xz"
        case .zstd: return "zstd"
        case .lzma: return "LZMA"
        case .brotli: return "Brotli"
        case .pkg: return "macOS Package"
        case .aar: return "Apple Archive"
        case .wim: return "Windows Imaging"
        case .squashfs: return "SquashFS"
        case .cpio: return "CPIO"
        case .rpm: return "RPM"
        case .arDeb: return "AR/Deb"
        case .stuffIt: return "StuffIt"
        case .vhd: return "VHD"
        case .vhdx: return "VHDX"
        case .qcow: return "QCOW"
        case .qcow2: return "QCOW2"
        case .vmdk: return "VMDK"
        case .vdi: return "VDI"
        case .msi: return "MSI"
        case .msp: return "MSP"
        case .nsis: return "NSIS"
        }
    }

    /// True for formats that contain multiple entries (containers).
    public var isContainer: Bool {
        switch self {
        case .sevenZip, .zip, .tar, .tarGz, .tarBz2, .tarXz, .tarZst,
             .cab, .iso, .diskImage, .rar, .pkg, .aar, .wim, .squashfs,
             .cpio, .rpm, .arDeb, .stuffIt, .vhd, .vhdx, .qcow, .qcow2,
             .vmdk, .vdi, .msi, .msp, .nsis:
            return true
        case .gzip, .bzip2, .xz, .zstd, .lzma, .brotli:
            return false
        }
    }

    /// True when honeyBundle can create archives of this format. RAR is
    /// extraction-only (proprietary creator; no supported tooling path).
    public var isCreatable: Bool {
        switch self {
        case .rar, .diskImage, .rpm, .stuffIt, .vhd, .vhdx, .qcow, .qcow2,
             .vmdk, .vdi, .msi, .msp, .nsis:
            return false
        default:
            return true
        }
    }

    public var isTarVariant: Bool {
        switch self {
        case .tar, .tarGz, .tarBz2, .tarXz, .tarZst: return true
        default: return false
        }
    }

    /// Extensions (lowercase, without dot) commonly used for this format.
    public var fileExtensions: [String] {
        switch self {
        case .sevenZip: return ["7z"]
        case .zip: return ["zip"]
        case .tar: return ["tar"]
        case .tarGz: return ["tar.gz", "tgz"]
        case .tarBz2: return ["tar.bz2", "tbz", "tbz2"]
        case .tarXz: return ["tar.xz", "txz"]
        case .tarZst: return ["tar.zst", "tzst"]
        case .cab: return ["cab"]
        case .iso: return ["iso"]
        case .diskImage: return ["img", "raw"]
        case .rar: return ["rar"]
        case .gzip: return ["gz"]
        case .bzip2: return ["bz2"]
        case .xz: return ["xz"]
        case .zstd: return ["zst"]
        case .lzma: return ["lzma"]
        case .brotli: return ["br"]
        case .pkg: return ["pkg"]
        case .aar: return ["aar"]
        case .wim: return ["wim", "swm", "esd"]
        case .squashfs: return ["squashfs", "sqfs", "snap", "appimage"]
        case .cpio: return ["cpio"]
        case .rpm: return ["rpm"]
        case .arDeb: return ["ar", "a", "deb", "lib"]
        case .stuffIt: return ["sit", "sitx", "hqx", "bin"]
        case .vhd: return ["vhd"]
        case .vhdx: return ["vhdx"]
        case .qcow: return ["qcow"]
        case .qcow2: return ["qcow2"]
        case .vmdk: return ["vmdk"]
        case .vdi: return ["vdi"]
        case .msi: return ["msi"]
        case .msp: return ["msp"]
        case .nsis: return ["exe", "nsis"]
        }
    }

    /// Detect a format from the file name's extension(s).
    /// Handles compound extensions like `tar.gz` by trying longest first.
    public static func format(forFileName fileName: String) -> ArchiveFormat? {
        let lower = fileName.lowercased()
        // Match against the END of the name, not the tail after the first
        // dot — filenames like `app.3.72.1.tar.bz2` have dots before the
        // archive extension. Longest suffixes first (tar.gz before gz).
        let suffixes: [(String, ArchiveFormat)] = [
            (".tar.gz", .tarGz), (".tar.bz2", .tarBz2),
            (".tar.xz", .tarXz), (".tar.zst", .tarZst),
            (".tgz", .tarGz), (".tbz", .tarBz2), (".tbz2", .tarBz2),
            (".txz", .tarXz), (".tzst", .tarZst),
        ]
        for (suffix, format) in suffixes where lower.hasSuffix(suffix) {
            return format
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        return ArchiveFormat.allCases.first { $0.fileExtensions.contains(ext) }
    }

    /// Name the decompressed output produces when the compression layer is
    /// stripped: `notes.txt.gz` → `notes.txt`, `x.tar.gz` → `x.tar`.
    /// For tar variants only the compression suffix is removed, never the
    /// `tar` part.
    public static func standaloneOutputName(forPath path: String) -> String {
        let name = (path as NSString).lastPathComponent
        guard let format = format(forFileName: name) else { return name }
        let lower = name.lowercased()

        // Short aliases collapse a full tar archive into a single extension;
        // the standalone result is the tar archive itself.
        for alias in [".tgz", ".tbz2", ".tbz", ".txz", ".tzst"]
        where lower.hasSuffix(alias) {
            let stripped = String(name.dropLast(alias.count))
            return stripped.isEmpty ? name : stripped + ".tar"
        }

        let suffix: String
        switch format {
        case .gzip, .tarGz: suffix = ".gz"
        case .bzip2, .tarBz2: suffix = ".bz2"
        case .xz, .tarXz: suffix = ".xz"
        case .zstd, .tarZst: suffix = ".zst"
        case .lzma: suffix = ".lzma"
        case .brotli: suffix = ".br"
        case .sevenZip, .zip, .tar, .cab, .iso, .diskImage, .rar, .pkg,
             .aar, .wim, .squashfs, .cpio, .rpm, .arDeb, .stuffIt, .vhd,
             .vhdx, .qcow, .qcow2, .vmdk, .vdi, .msi, .msp, .nsis:
            return name
        }
        if lower.hasSuffix(suffix) {
            let stripped = String(name.dropLast(suffix.count))
            return stripped.isEmpty ? name : stripped
        }
        return name
    }

    /// Name for the "extract to `<name>`" subfolder 7-Zip-style: every
    /// archive extension is stripped, so `bundle.tar.gz` → `bundle` but
    /// `notes.txt.gz` → `notes.txt` (`.txt` is not an archive extension).
    /// A trailing `.app` is stripped as well so archives named after an
    /// app bundle (`Foo.app.tar.bz2`) don't produce a `Foo.app` folder.
    public static func subfolderName(forPath path: String) -> String {
        var name = (path as NSString).lastPathComponent
        // Multi-volume names collapse to the volume-set base:
        // `bundle.part2.rar` → `bundle`, `bundle.7z.002` → `bundle`,
        // `bundle.z03` → `bundle`.
        if let base = ArchiveVolume.baseName(ofFile: name) {
            return base
        }
        let extensions = [
            ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst",
            ".tgz", ".tbz2", ".tbz", ".txz", ".tzst",
            ".7z", ".zip", ".rar", ".tar", ".gz", ".bz2", ".xz", ".zst",
            ".cab", ".iso", ".lzma", ".br", ".img", ".raw", ".pkg", ".aar",
            ".wim", ".swm", ".esd", ".squashfs", ".sqfs", ".snap",
            ".appimage", ".cpio", ".rpm", ".deb", ".sit", ".sitx", ".hqx",
            ".vhd", ".vhdx", ".qcow", ".qcow2", ".vmdk", ".vdi", ".msi",
            ".msp", ".exe", ".nsis",
        ]
        var changed = true
        while changed {
            changed = false
            let lower = name.lowercased()
            // Longest match first so ".tar.gz" beats ".gz".
            for ext in extensions.sorted(by: { $0.count > $1.count })
            where lower.hasSuffix(ext) {
                let stripped = String(name.dropLast(ext.count))
                if !stripped.isEmpty {
                    name = stripped
                    changed = true
                    break
                }
            }
        }
        if name.isEmpty { return (path as NSString).lastPathComponent }
        // Strip a trailing ".app": an extraction folder named `Foo.app`
        // would masquerade as an app bundle.
        if name.lowercased().hasSuffix(".app"), name.count > 4 {
            name = String(name.dropLast(4))
        }
        return name
    }
}

/// Magic-byte sniffing for archive formats.
///
/// Containers (7z/zip/tar) are identified directly; compression streams
/// (gz/bz2/xz/zstd) are identified by their magic, with the caller expected
/// to reconcile against the file extension (a `.tar.gz` whose content is
/// gzip is a tar variant, not a bare gzip file).
public enum ArchiveProbe {

    /// Read up to the first bytes of `url` and return the format the
    /// magic bytes indicate, or nil when unrecognized.
    public static func sniff(contentsOf url: URL, maxBytes: Int = 512) -> ArchiveFormat? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()
        guard !data.isEmpty else { return nil }
        if let format = sniff(data: data) { return format }
        // ISO 9660 / UDF: the Primary Volume Descriptor sits at logical
        // block 16 (byte offset 32768) — beyond the default head read.
        try? handle.seek(toOffset: 32768)
        if let pvd = try? handle.read(upToCount: 16),
           let format = isoFormat(in: pvd) {
            return format
        }
        return nil
    }

    /// Identify an optical image from the 16 bytes at offset 32768.
    /// ISO 9660 carries descriptor type 0x01 + "CD001"; UDF images
    /// carry "BEA01" (Basic Anchor Volume Descriptor Pointer) there.
    static func isoFormat(in pvd: Data) -> ArchiveFormat? {
        guard pvd.count >= 6 else { return nil }
        let identifier = pvd.subdata(in: 1..<6)
        if identifier == Data("CD001".utf8) || identifier == Data("BEA01".utf8) {
            return .iso
        }
        return nil
    }

    /// Identify a format from a buffer holding the file's first bytes.
    public static func sniff(data: Data) -> ArchiveFormat? {
        func prefix(_ bytes: [UInt8]) -> Bool {
            guard data.count >= bytes.count else { return false }
            return data.prefix(bytes.count) == Data(bytes)
        }
        if prefix([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        if prefix([0x50, 0x4B, 0x03, 0x04]) { return .zip }
        if prefix([0x1F, 0x8B]) { return .gzip }
        if prefix(Array("BZh".utf8)) { return .bzip2 }
        if prefix([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .xz }
        if prefix([0x28, 0xB5, 0x2F, 0xFD]) { return .zstd }
        // RAR 4 (`Rar!\x1a\x07\x00`) and RAR 5 (`Rar!\x1a\x07\x01\x00`)
        // share the "Rar!\x1a\x07" signature.
        if prefix(Array("Rar!\u{1A}\u{07}".utf8)) { return .rar }
        // NB: raw LZMA has no magic number; it is detected by extension only.
        if prefix(Array("MSCF".utf8)) { return .cab }
        if prefix(Array("hsqs".utf8)) || prefix(Array("sqsh".utf8)) { return .squashfs }
        if prefix(Array("MSWIM".utf8)) { return .wim }
        if prefix([0xED, 0xAB, 0xEE, 0xDB]) { return .rpm }
        if prefix(Array("070701".utf8)) || prefix(Array("070702".utf8)) { return .cpio }
        if prefix(Array("!<arch>\n".utf8)) { return .arDeb }
        // tar: "ustar" magic at offset 257 (POSIX/GNU).
        if data.count >= 262 {
            let ustar = data.subdata(in: 257..<262)
            if ustar == Data("ustar".utf8) { return .tar }
        }
        // ISO 9660 / UDF: PVD at offset 32768 (only when the buffer spans it).
        if data.count >= 32774, let format = isoFormat(in: data.subdata(in: 32768..<32784)) {
            return format
        }
        return nil
    }

    /// Combine extension and magic-byte evidence into the best answer.
    ///
    /// Rules:
    /// - Extension wins for tar variants (a gzip body inside `x.tar.gz`
    ///   means tar.gz, not bare gz).
    /// - Otherwise magic bytes win (extension may lie).
    /// - Fall back to whichever evidence exists.
    public static func detect(url: URL) -> ArchiveFormat? {
        let byExtension = ArchiveFormat.format(
            forFileName: url.lastPathComponent)
        let byMagic = sniff(contentsOf: url)
        if let byExtension, byExtension.isTarVariant {
            return byExtension
        }
        return byMagic ?? byExtension
    }
}