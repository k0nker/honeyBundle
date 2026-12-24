import AppKit
import UniformTypeIdentifiers

/// One-click default-handler registration (§1.5).
///
/// macOS 12+ lets an app ask LaunchServices to become the default handler
/// for content types via `NSWorkspace.setDefaultApplication(at:toOpen:)`
/// (UTType-based). The file-based `toOpenFileAt` variant completes without
/// error but is silently ignored on recent macOS, so we resolve each
/// supported extension to its concrete UTType and register per type.
enum FileTypeAssociations {

    /// Extensions honeyBundle can open; used to derive the content types whose
    /// default handler we offer to claim.
    static let supportedExtensions = [
        "zip", "7z", "7za",
        "tar", "tar.gz", "tgz", "tar.bz2", "tbz2",
        "tar.xz", "txz", "tar.zst", "tzst",
        "gz", "bz2", "xz", "zst", "lzma", "br",
        "cab", "iso",
        // RAR: open/read only (via The Unarchiver's unar/lsar).
        "rar",
        "cpio", "rpm", "ar", "a", "deb", "lib",
        "sit", "sitx", "hqx", "bin",
        "wim", "swm", "esd", "squashfs", "sqfs", "snap",
        "vhdx", "qcow", "qcow2", "vmdk", "vdi",
        "msi", "msp",
        // Deliberately omitted:
        // - Apple-owned formats: dmg, pkg, aar.
        // - img: indistinguishable from dmg/udif (same content type);
        //   claiming it would steal DiskImageMounter's files.
        // - raw: resolves to a third-party Panasonic camera format.
        // - vhd: an empty probe file resolves to BBEdit's Verilog HDL
        //   source type; claiming would steal source files. Still listed
        //   in Info.plist so real .vhd images open with honeyBundle.
    ]

    /// Content types honeyBundle must never claim, even if a probe resolves to
    /// them. Guards against stealing Apple- or third-party-owned territory.
    static let neverClaimTypes: Set<String> = [
        "com.apple.disk-image-udif",   // .dmg/.udif — DiskImageMounter's
        "public.disk-image",           // umbrella disk-image family
        "com.panasonic.raw-image",     // Panasonic RAW camera files
        "com.barebones.bbedit.vhdl-source", // Verilog source files
    ]

    /// Asks macOS to make honeyBundle the default app for the supported archive
    /// types. Returns whether every type was claimed (nil message on
    /// success).
    static func makeDefault() async -> (success: Bool, message: String?) {
        let appURL = Bundle.main.bundleURL
        let fileManager = FileManager.default

        // Resolve every supported extension to a concrete UTType. macOS
        // resolves compound extensions (tar.gz, tar.xz, …) by asking
        // LaunchServices about a real file, so stage an empty probe file
        // per extension and read its dynamic content type; a plain
        // UTType(filenameExtension:) lookup cannot see compound names.
        let staging = fileManager.temporaryDirectory
            .appendingPathComponent("honeybundle-associations-\(UUID().uuidString)")
        try? fileManager.createDirectory(at: staging,
                                         withIntermediateDirectories: true)
        var types: [(ext: String, type: UTType)] = []
        for ext in supportedExtensions {
            let probe = staging.appendingPathComponent("probe.\(ext)")
            fileManager.createFile(atPath: probe.path, contents: Data())
            let values = try? probe.resourceValues(forKeys: [.contentTypeKey])
            let type = values?.contentType ?? UTType(filenameExtension: ext)
            try? fileManager.removeItem(at: probe)
            if let type, !neverClaimTypes.contains(type.identifier) {
                types.append((ext, type))
            }
        }
        try? fileManager.removeItem(at: staging)
        guard !types.isEmpty else {
            return (false, "Could not determine the content types for the supported archive formats.")
        }

        // LaunchServices offers no batch variant, so request each type in
        // turn. The UTType-based API is the one that actually sticks; the
        // file-based variant completes without error but is ignored.
        var failures: [String] = []
        for (ext, type) in types {
            let failed = await withCheckedContinuation {
                (continuation: CheckedContinuation<Bool, Never>) in
                NSWorkspace.shared.setDefaultApplication(
                    at: appURL, toOpen: type) { error in
                        if let error {
                            NSLog("honeyBundle: setDefault failed for .\(ext) [\(type.identifier)]: \(error.localizedDescription)")
                        }
                        continuation.resume(returning: error != nil)
                    }
            }
            if failed {
                failures.append(ext)
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard failures.isEmpty else {
            return (false, "macOS did not make honeyBundle the default for: \(failures.map { ".\($0)" }.joined(separator: ", ")). You can still set a type manually: right-click a file → Open With → Other… → honeyBundle.")
        }
        return (true, nil)
    }
}