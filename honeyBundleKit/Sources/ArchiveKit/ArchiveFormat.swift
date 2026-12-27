import Foundation
import UniformTypeIdentifiers

/// The archive/compression formats honeyBundle understands.
public enum ArchiveFormat: String, Sendable, CaseIterable, Codable, Identifiable {
    case sevenZip = "7z"
    /// Containers 7-Zip opens by extension alone: comic-book and
    /// ebook wrappers, Office/OpenDocument packages, disk images,
    /// and other formats with no dedicated tooling path. honeyBundle
    /// detects these by extension and routes them to `7zz` for
    /// listing and extraction; it never creates them.
    case sevenZipAlias = "7z-alias"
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
    /// RAR — extraction only, handled by 7-Zip and libarchive.
    /// honeyBundle never creates RAR archives.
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
        case .sevenZipAlias: return "7-Zip alias"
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
        case .sevenZip, .sevenZipAlias, .zip, .tar, .tarGz, .tarBz2,
             .tarXz, .tarZst, .cab, .iso, .diskImage, .rar, .pkg, .aar,
             .wim, .squashfs,
             .cpio, .rpm, .arDeb, .vhd, .vhdx, .qcow, .qcow2,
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
        case .rar, .diskImage, .rpm, .vhd, .vhdx, .qcow, .qcow2,
             .vmdk, .vdi, .msi, .msp, .nsis, .sevenZipAlias:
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

    /// True when a single member can be extracted on its own — the
    /// Explore window's Extract Single action (and Quick Look staging)
    /// only make sense when this holds. Tar variants use bsdtar
    /// member extraction; everything else rides 7zz's `x` with a
    /// member name, which covers zip, 7z, iso, squashfs, cpio, the
    /// disk-image family, and the standalone streams (gz, bz2, xz,
    /// zst, lzma). `.aar` has no 7zz handler at all (the `aa` tool
    /// only extracts whole archives) and `.brotli` has no 7zz handler
    /// either (whole-file `brotli -d -c` only).
    public var supportsSingleExport: Bool {
        switch self {
        case .aar, .brotli: return false
        default: return true
        }
    }

    /// True when the format's writer stores symlinks natively, so the
    /// `.keepAsSymlink` policy makes sense for it. Every container
    /// format qualifies: 7zz takes `-snl`, ditto, bsdtar, `aa`,
    /// xorriso, and mksquashfs all store links verbatim. The stream
    /// formats are single-entry and their compressors follow the link
    /// instead, so a stored link would come out as the target's bytes.
    public var supportsStoredSymlinks: Bool {
        switch self {
        case .gzip, .bzip2, .xz, .zstd, .lzma, .brotli: return false
        default: return true
        }
    }

    /// Extensions (lowercase, without dot) commonly used for this format.
    public var fileExtensions: [String] {
        switch self {
        case .sevenZip: return ["7z"]
        case .sevenZipAlias: return [
            // Comic-book, ebook, and reader wrappers
            "cb7", "cbt", "cbz", "smzip", "ppmd",
            // 7-Zip container aliases: CAB-derived, CHM, Flash, and
            // installers/packages that are really ZIP or 7z containers
            "imf", "chm", "chi", "chq", "chw", "hxs", "hxi", "hxr", "hxq",
            "hxw", "lit", "swf", "fla", "air", "xpi", "maff", "pcv", "crx",
            "pak", "pk3", "pk4", "iwd", "u3p", "xar", "kmz", "mslz", "bsz",
            "rmskin", "wal", "wsz", "wmz", "xip", "mub", "dmg", "pet",
            "pup", "slp", "ipa", "ipsw", "jar", "ear", "sar", "war", "xzm",
            "mlc", "mui", "appx", "appxbundle", "appv", "smpk", "nupkg",
            "dwfx", "familyx", "fdix", "semblio", "vsix", "cspkg", "scdoc",
            "xps", "oxps", "jtx", "cddx", "3mf", "vsdx", "mmzx", "aasx",
            "slx", "msix", "ipk", "whl", "gem", "apk", "xapk", "apkm",
            "apks", "aab", "mcaddon", "mcmeta", "mcpack", "mcproject",
            "mcstructure", "mctemplate", "mcworld", "zim",
            // Filesystem and disk images 7-Zip lists directly
            "udf", "hfs", "hfsx", "apm", "ima", "imz", "mdf", "gpt",
            "qcow2c", "ova", "mbr", "fat", "ntfs", "sfs", "image",
            "cramfs", "ext", "ext2", "ext3", "ext4", "scap", "uefif",
            // Executables and document formats that are containers
            "dll", "sys", "sxc", "sxd", "sxi", "sxw", "stc", "std", "sti",
            "stw", "sxg", "sxm", "ods", "ots", "odm", "oth", "oxt", "odb",
            "odf", "odg", "otg", "odp", "otp", "odt", "ott", "gnm", "pmdx",
            "pmvx", "tmdx", "prdx", "doc", "dot", "xls", "xlt", "ppt",
            "pps", "pot", "docx", "dotx", "xlsx", "xltx", "pptx", "mpp",
            "iwa", "numbers", "pages", "key", "flv", "epub", "man",
        ]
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

    /// The UTI the save panel should treat as this format's type.
    /// `UTType(filenameExtension:)` only understands single extensions
    /// (`"tar.bz2"` returns nil), so compound tar variants map to the
    /// compression-layer UTI macOS reports for them in `mdls`
    /// (`public.bzip2-archive`, `public.gzip-archive`, …). No UTI has
    /// a compound preferred extension, so the panel cannot append
    /// `tar.gz` on its own — callers prefill the full name and set
    /// `allowedContentTypes` first; see `baseName(forFileName:)`.
    public var contentType: UTType {
        switch self {
        case .sevenZip: return UTType("org.7-zip.7-zip-archive") ?? .data
        case .zip: return UTType("public.zip-archive") ?? .data
        case .tar: return UTType("public.tar-archive") ?? .data
        case .tarGz: return UTType("org.gnu.gnu-zip-tar-archive") ?? .data
        case .tarBz2: return UTType("public.bzip2-archive") ?? .data
        case .tarXz: return UTType("org.tukaani.xz-archive") ?? .data
        case .tarZst: return UTType("org.zstd.zstd-archive") ?? .data
        case .cab: return UTType("com.microsoft.cab-archive") ?? .data
        case .iso: return UTType("public.iso-image") ?? .data
        case .rar: return UTType("com.rarlab.rar-archive") ?? .data
        case .gzip: return UTType("org.gnu.gnu-zip-archive") ?? .data
        case .bzip2: return UTType("public.bzip2-archive") ?? .data
        case .xz: return UTType("org.tukaani.xz-archive") ?? .data
        case .zstd: return UTType("org.zstd.zstd-archive") ?? .data
        case .lzma: return UTType("org.tukaani.lzma-archive") ?? .data
        case .brotli: return UTType("org.brotli.brotli-archive") ?? .data
        case .pkg: return UTType("com.apple.package") ?? .data
        case .aar: return UTType("com.apple.archive") ?? .data
        case .wim: return UTType("com.microsoft.wim-image") ?? .data
        case .squashfs: return UTType("org.squashfs.squashfs-image") ?? .data
        case .cpio: return UTType("org.gnu.cpio-archive") ?? .data
        case .rpm: return UTType("org.rpm.rpm-package") ?? .data
        case .arDeb: return UTType("org.gnu.ar-archive") ?? .data
        case .diskImage: return UTType("public.disk-image") ?? .data
        default:
            return UTType(filenameExtension: fileExtensions.first ?? "")
                ?? .data
        }
    }

    /// The base name of a file name with every trailing archive
    /// extension removed: `test.tar.bz2` → `test`, `notes.txt.gz` →
    /// `notes.txt`, `app.3.72.1.tar.bz2` → `app.3.72.1`. Longest
    /// suffixes first so compound extensions beat their last
    /// component. Save prefills build on this so a prefill can never
    /// double an extension, and Save As results are normalized from
    /// it before the writer ever sees them.
    public static func baseName(forFileName fileName: String) -> String {
        var name = fileName
        while let detected = format(forFileName: name) {
            let lower = name.lowercased()
            guard let ext = detected.fileExtensions
                .sorted(by: { $0.count > $1.count })
                .first(where: { lower.hasSuffix("." + $0.lowercased()) })
            else { break }
            let stripped = String(name.dropLast(ext.count + 1))
            guard !stripped.isEmpty else { break }
            name = stripped
        }
        return name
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
        case .sevenZip, .sevenZipAlias, .zip, .tar, .cab, .iso,
             .diskImage, .rar, .pkg, .aar, .wim, .squashfs, .cpio, .rpm,
             .arDeb, .vhd, .vhdx, .qcow, .qcow2, .vmdk, .vdi,
             .msi, .msp, .nsis:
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
            ".appimage", ".cpio", ".rpm", ".deb",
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
        // 7-Zip alias extensions are too numerous for the literal list
        // above; strip any single alias extension once.
        if let fmt = ArchiveFormat.format(forFileName: name),
           fmt == .sevenZipAlias {
            let ext = (name as NSString).pathExtension
            if !ext.isEmpty, name.count > ext.count + 1 {
                name = String(name.dropLast(ext.count + 1))
            }
        }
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