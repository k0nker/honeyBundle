import Foundation
import Darwin
import PackageKit
import ArchiveKit

// MARK: - Notices

/// One review-worthy fact surfaced on the General & Metadata pane,
/// in the spirit of package inspector's overview list.
struct PkgNotice: Identifiable {
    enum Severity { case success, info, warning }

    let id = UUID()
    let severity: Severity
    let icon: String
    let text: String
}

// MARK: - Enrichment facts

/// Quarantine provenance, decoded from the `com.apple.quarantine`
/// extended attribute: `flags;hex-timestamp;agent;UUID`.
struct PkgQuarantineInfo: Sendable {
    /// Name (or bundle id) of the app that downloaded the package.
    var downloader: String
    var downloadedAt: Date?
}

/// An install receipt found in `/var/db/receipts` via pkgutil, i.e.
/// evidence the package was installed on this Mac before.
struct PkgInstallReceipt: Sendable {
    var identifier: String
    var version: String
    var volume: String
    var installDate: Date?
}

/// Architecture coverage across the payload's executable items.
struct PkgArchScan: Sendable {
    /// Friendly names ("Apple Silicon", "Intel", …) seen across
    /// every executable Mach-O slice.
    var supportedArchitectures: Set<String> = []
    var executableCount = 0
}

/// Bundle-surfaced facts for a payload item, read from the enclosing
/// bundle's Info.plist in the spirit of package inspector.
struct PkgBundleFacts: Sendable {
    /// CFBundleShortVersionString, e.g. "1.2.3".
    var shortVersion: String?
    /// CFBundleVersion (the build number).
    var buildVersion: String?
    /// LSMinimumSystemVersion, e.g. "10.14".
    var minimumSystem: String?
}

/// One executable's entitlement probe result: the payload-relative
/// BOM path and the entitlement keys it requests.
struct PkgEntitledFile: Sendable {
    var path: String
    var keys: [String]
}

/// Entitlement probe results across the payload's executables.
struct PkgEntitlementScan: Sendable {
    var entitledExecutableCount = 0
    /// Union of every entitlement key requested.
    var requestedKeys: [String] = []
    /// Per-file detail: which executables request what.
    var files: [PkgEntitledFile] = []
}

/// Deep-scan results for a single component's payload.
struct PkgComponentScan: Sendable {
    var arch = PkgArchScan()
    var entitlements = PkgEntitlementScan()
}

/// Everything the General & Metadata pane learns beyond the parsed
/// document: file metadata, quarantine provenance, staple state,
/// install receipts, and the async payload deep-scan results.
struct PkgEnrichment: Sendable {
    var quarantine: PkgQuarantineInfo?
    var sourceURL: String?
    var fileCreated: Date?
    var fileModified: Date?
    /// nil = unknown (stapler unavailable or errored).
    var isStapled: Bool?
    var receipts: [PkgInstallReceipt] = []
    /// Deep-scan results keyed by component index, so a component's
    /// General view can show only its own scan facts.
    var componentScans: [Int: PkgComponentScan] = [:]
    /// True once the fast provenance stage (xattrs + file dates) landed.
    var provenanceLoaded = false
    /// True once the receipt probe has run (empty = genuinely none).
    var receiptsLoaded = false

    static var empty: PkgEnrichment { PkgEnrichment() }

    var isEmpty: Bool {
        !provenanceLoaded && !receiptsLoaded && isStapled == nil
            && componentScans.isEmpty
    }
}

// MARK: - Inspector

/// Gathers the facts the General & Metadata pane surfaces that live
/// outside the package's own files: file-system metadata, quarantine
/// provenance, notarization staple state, install receipts, and a
/// Mach-O / code-signing deep scan of the payload's executables.
///
/// Every entry point is async and best-effort: failures come back as
/// nil/empty and simply omit their row from the pane.
enum PkgInspector {
    /// Cap on per-executable `codesign` probes (each spawns a process).
    private static let maxEntitlementProbes = 100

    private static let runner = ProcessRunner()

    // MARK: Fast file metadata

    /// Quarantine + Where-Froms + file dates: pure attribute reads, no
    /// subprocesses.
    static func fileProvenance(pkgURL: URL) async -> (PkgQuarantineInfo?, String?, Date?, Date?) {
        await Task.detached(priority: .utility) {
            let quarantine = decodeQuarantine(xattrValue(pkgURL.path, "com.apple.quarantine"))
            let source = decodeWhereFroms(xattrValue(pkgURL.path,
                                                     "com.apple.metadata:kMDItemWhereFroms"))
            let values = try? pkgURL.resourceValues(forKeys: [.creationDateKey,
                                                              .contentModificationDateKey])
            return (quarantine, source, values?.creationDate, values?.contentModificationDate)
        }.value
    }

    /// `flags;hex-timestamp;agent;UUID` — the timestamp is hex epoch
    /// seconds and the agent is the downloading app's name or bundle id.
    private static func decodeQuarantine(_ data: Data?) -> PkgQuarantineInfo? {
        guard let data,
              let raw = String(data: data, encoding: .utf8) else { return nil }
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        var info = PkgQuarantineInfo(downloader: String(parts[2]), downloadedAt: nil)
        if let hexEpoch = UInt64(parts[1], radix: 16) {
            info.downloadedAt = Date(timeIntervalSince1970: TimeInterval(hexEpoch))
        }
        return info
    }

    /// `kMDItemWhereFroms` is a binary-plist array of URL strings,
    /// newest first.
    private static func decodeWhereFroms(_ data: Data?) -> String? {
        guard let data,
              let list = try? PropertyListSerialization.propertyList(from: data,
                                                                     options: [],
                                                                     format: nil),
              let urls = list as? [String],
              let first = urls.first, !first.isEmpty else { return nil }
        return first
    }

    private static func xattrValue(_ path: String, _ name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = buffer.withUnsafeMutableBytes {
            getxattr(path, name, $0.baseAddress, size, 0, 0)
        }
        guard read == size else { return nil }
        return Data(buffer)
    }

    // MARK: Staple state

    /// `stapler validate` succeeds when a notarization ticket is
    /// stapled into the package. nil when the check cannot run.
    static func stapleState(pkgURL: URL) async -> Bool? {
        await Task.detached(priority: .utility) {
            guard let result = try? runner.run(executable: "/usr/bin/stapler",
                                               arguments: ["validate", pkgURL.path],
                                               timeout: .seconds(10)) else {
                return nil
            }
            return result.succeeded
        }.value
    }

    // MARK: Install receipts

    /// Look up install receipts for the package's component
    /// identifiers. Only packages installed on this Mac have receipts;
    /// everything else comes back absent.
    static func installReceipts(identifiers: [String]) async -> [PkgInstallReceipt] {
        await Task.detached(priority: .utility) {
            identifiers.compactMap { identifier in
                guard let result = try? runner.run(executable: "/usr/sbin/pkgutil",
                                                   arguments: ["--pkg-info", identifier],
                                                   timeout: .seconds(5)),
                      result.succeeded else { return nil }
                return parseReceipt(identifier: identifier, text: result.outputText)
            }
        }.value
    }

    private static func parseReceipt(identifier: String, text: String) -> PkgInstallReceipt {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            fields[parts[0].trimmingCharacters(in: .whitespaces)] =
                parts[1].trimmingCharacters(in: .whitespaces)
        }
        var receipt = PkgInstallReceipt(identifier: identifier,
                                        version: fields["version"] ?? "",
                                        volume: fields["volume"] ?? "/",
                                        installDate: nil)
        if let epoch = fields["install-time"].flatMap(Double.init) {
            receipt.installDate = Date(timeIntervalSince1970: epoch)
        }
        return receipt
    }

    // MARK: Payload deep scan

    /// Scans every payload executable, keeping results per component so
    /// each component's General view can report only its own facts.
    /// Mach-O headers give the architecture slices without spawning
    /// anything; entitlements need one `codesign` probe per executable
    /// (capped).
    static func scanPayload(components: [PkgComponent])
        async -> [Int: PkgComponentScan] {
        await Task.detached(priority: .utility) {
            var scans: [Int: PkgComponentScan] = [:]
            var probes = 0

            for (index, component) in components.enumerated() {
                var scan = PkgComponentScan()
                for entry in component.bomEntries {
                    guard entry.isRegularFile, entry.mode & 0o111 != 0 else { continue }
                    let fileURL = component.payloadURL(for: entry)
                    scan.arch.executableCount += 1
                    for name in machOArchitectureNames(at: fileURL) {
                        scan.arch.supportedArchitectures.insert(name)
                    }
                    guard probes < maxEntitlementProbes else { continue }
                    probes += 1
                    if let keys = entitlementKeys(ofExecutableAt: fileURL), !keys.isEmpty {
                        scan.entitlements.entitledExecutableCount += 1
                        scan.entitlements.files.append(
                            PkgEntitledFile(path: entry.path,
                                            keys: keys.sorted()))
                        for key in keys where !scan.entitlements.requestedKeys.contains(key) {
                            scan.entitlements.requestedKeys.append(key)
                        }
                    }
                }
                scans[index] = scan
            }
            return scans
        }.value
    }

    /// Merges every component's scan into one document-wide view.
    static func mergedScan(_ scans: [Int: PkgComponentScan]) -> PkgComponentScan {
        var arch = PkgArchScan()
        var entitlements = PkgEntitlementScan()
        for scan in scans.values {
            arch.executableCount += scan.arch.executableCount
            arch.supportedArchitectures.formUnion(scan.arch.supportedArchitectures)
            entitlements.entitledExecutableCount += scan.entitlements.entitledExecutableCount
            entitlements.files.append(contentsOf: scan.entitlements.files)
            for key in scan.entitlements.requestedKeys
            where !entitlements.requestedKeys.contains(key) {
                entitlements.requestedKeys.append(key)
            }
        }
        var merged = PkgComponentScan()
        merged.arch = arch
        merged.entitlements = entitlements
        return merged
    }

    /// Reads the Mach-O header of one file and maps its slices to
    /// friendly architecture names. Non-Mach-O files (scripts, data)
    /// contribute nothing.
    ///
    /// Magic constants are matched from a big-endian read of the first
    /// four on-disk bytes: a little-endian file stores e.g. CF FA ED FE,
    /// which reads back byte-swapped as 0xCFFAEDFE (MH_CIGAM_64), so the
    /// swapped values identify little-endian files and the plain magics
    /// identify big-endian ones.
    private static func machOArchitectureNames(at url: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count >= 8 else {
            return []
        }

        func cpuType(in data: Data, offset: Int, littleEndian: Bool) -> UInt32 {
            guard data.count >= offset + 4 else { return 0 }
            let raw = data.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            }
            return littleEndian ? raw.littleEndian : raw.bigEndian
        }

        // Big-endian read of the on-disk magic.
        let magic = cpuType(in: head, offset: 0, littleEndian: false)
        switch magic {
        case 0xCEFAEDFE: return [cpuTypeName(cpuType(in: head, offset: 4,
                                                     littleEndian: true))]   // 32-bit LE
        case 0xFEEDFACE: return [cpuTypeName(cpuType(in: head, offset: 4,
                                                     littleEndian: false))]  // 32-bit BE
        case 0xCFFAEDFE: return [cpuTypeName(cpuType(in: head, offset: 4,
                                                     littleEndian: true))]   // 64-bit LE
        case 0xFEEDFACF: return [cpuTypeName(cpuType(in: head, offset: 4,
                                                     littleEndian: false))]  // 64-bit BE
        case 0xCAFEBABE, 0xBEBAFECA:
            // Fat binary: nfat_arch, then one fat_arch (cputype,
            // cpusubtype, offset, size, align — 20 bytes) per slice.
            let littleEndian = magic == 0xBEBAFECA
            let count = Int(cpuType(in: head, offset: 4, littleEndian: littleEndian))
            guard count > 0, count <= 32 else { return [] }
            let entries = (try? handle.read(upToCount: count * 20)) ?? Data()
            guard entries.count >= count * 20 else { return [] }
            return (0..<count).map { index in
                cpuTypeName(cpuType(in: entries, offset: index * 20,
                                    littleEndian: littleEndian))
            }
        default:
            return []
        }
    }

    private static func cpuTypeName(_ cpuType: UInt32) -> String {
        switch cpuType {
        case 0x0100000C: return "Apple Silicon"     // CPU_TYPE_ARM64
        case 12: return "ARM"                       // CPU_TYPE_ARM (32-bit)
        case 0x01000007: return "Intel"             // CPU_TYPE_X86_64
        case 7: return "Intel 32-bit"               // CPU_TYPE_X86
        case 0x01000012: return "PowerPC 64-bit"
        case 18: return "PowerPC"
        default: return "Other"
        }
    }

    // MARK: Bundle & minimum-OS facts

    /// Bundle extensions whose enclosing directory's Info.plist carries
    /// version facts worth surfacing for a payload item.
    private static let bundleExtensions: Set<String> = [
        "app", "framework", "xpc", "appex", "plugin", "qlplugin",
        "mdimporter", "safariwebextension", "ext", "bundle",
    ]

    /// Info.plist facts for the item itself (when it is a bundle) or its
    /// nearest enclosing bundle, mirroring what package inspector shows
    /// when you select an app inside a payload.
    static func bundleFacts(for fileURL: URL) -> PkgBundleFacts? {
        guard let plistURL = infoPlistURL(for: fileURL),
              let plist = NSDictionary(contentsOf: plistURL) else { return nil }
        var facts = PkgBundleFacts()
        facts.shortVersion = plist["CFBundleShortVersionString"] as? String
        facts.buildVersion = plist["CFBundleVersion"] as? String
        if let minimum = plist["LSMinimumSystemVersion"] {
            if let text = minimum as? String {
                facts.minimumSystem = text
            } else if let number = minimum as? NSNumber {
                facts.minimumSystem = number.stringValue
            }
        }
        return facts.shortVersion == nil && facts.buildVersion == nil
            && facts.minimumSystem == nil ? nil : facts
    }

    /// Locates the Info.plist of the item's bundle: the item itself when
    /// it carries a bundle extension, otherwise the nearest ancestor.
    private static func infoPlistURL(for fileURL: URL) -> URL? {
        let isDirectory = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?
            .isDirectory ?? false
        let candidates = isDirectory
            ? [fileURL]
            : sequence(first: fileURL.deletingLastPathComponent(),
                       next: { $0.path != "/" ? $0.deletingLastPathComponent() : nil })
                .prefix(12).map { $0 } + [fileURL]
        for candidate in candidates {
            guard bundleExtensions.contains(candidate.pathExtension.lowercased())
            else { continue }
            let inside = candidate.appendingPathComponent("Contents/Info.plist")
            if FileManager.default.fileExists(atPath: inside.path) { return inside }
            let top = candidate.appendingPathComponent("Info.plist")
            if FileManager.default.fileExists(atPath: top.path) { return top }
        }
        return nil
    }

    /// The oldest macOS deployment target across every Mach-O slice of a
    /// file (e.g. "10.14"), read via Apple's `vtool -show-build`. Returns
    /// nil for non-Mach-O files, and when the tool is unavailable (it
    /// ships with the Command Line Tools, not base macOS).
    static func minimumOSVersion(of fileURL: URL) -> String? {
        guard let result = try? runner.run(executable: "/usr/bin/vtool",
                                           arguments: ["-show-build",
                                                       fileURL.path],
                                           timeout: .seconds(10)),
              result.succeeded else { return nil }
        var oldest: (Int, Int)?
        for line in result.outputText.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("minos "),
                  let version = trimmed.dropFirst("minos ".count)
                      .split(separator: ".", maxSplits: 1).first,
                  let major = Int(version), major > 0, major < 100 else { continue }
            let minor = trimmed.split(separator: ".", maxSplits: 1)
                .dropFirst().first.flatMap { Int($0) } ?? 0
            if oldest == nil || (major, minor) < oldest! { oldest = (major, minor) }
        }
        guard let (major, minor) = oldest else { return nil }
        return minor > 0 ? "\(major).\(minor)" : "\(major)"
    }

    /// One `codesign` probe per executable; unsigned files fail fast
    /// and contribute nothing.
    private static func entitlementKeys(ofExecutableAt url: URL) -> [String]? {
        guard let result = try? runner.run(executable: "/usr/bin/codesign",
                                           arguments: ["-d", "--entitlements", "-",
                                                       "--xml", url.path],
                                           timeout: .seconds(10)),
              result.succeeded,
              let plist = try? PropertyListSerialization.propertyList(
                from: result.standardOutput, options: [], format: nil),
              let dict = plist as? [String: Any] else { return nil }
        return Array(dict.keys)
    }

    // MARK: Notice derivation

    /// Builds the General & Metadata status list. With a component scope,
    /// only facts about that component are returned (its own scripts,
    /// authorization, and deep-scan results) — file-level signature and
    /// distribution-level facts belong to the product view. Pure over
    /// the document + enrichment; no I/O.
    static func notices(document: PkgDocument?,
                        enrichment: PkgEnrichment,
                        componentScope: Int? = nil) -> [PkgNotice] {
        guard let document else { return [] }

        if let scope = componentScope {
            return componentNotices(document: document,
                                    enrichment: enrichment,
                                    scope: scope)
        }

        var notices: [PkgNotice] = []

        // Signature.
        let signature = document.signature
        switch signature.state {
        case .signed:
            let signer = signature.certificate?.signerName ?? signature.displayText
            notices.append(PkgNotice(severity: .success, icon: "checkmark.seal.fill",
                                     text: "Signed by \(signer)."))
            if let expires = certificateExpiry(signature), expires < Date() {
                notices.append(PkgNotice(
                    severity: .warning, icon: "exclamationmark.shield.fill",
                    text: "The signing certificate expired on \(Self.shortDate(expires))."))
            }
        case .unsigned:
            notices.append(PkgNotice(
                severity: .warning, icon: "xmark.seal.fill",
                text: "This package is not signed. Gatekeeper may still allow it, "
                    + "but installers usually carry a Developer ID signature."))
        case .unknown(let message):
            notices.append(PkgNotice(severity: .info, icon: "questionmark.seal",
                                     text: "Signature could not be determined — \(message)."))
        }

        // Notarization staple.
        switch enrichment.isStapled {
        case .some(true):
            notices.append(PkgNotice(severity: .success, icon: "checkmark.seal",
                                     text: "Notarized by Apple — a stapled ticket is attached."))
        case .some(false):
            notices.append(PkgNotice(
                severity: .warning, icon: "seal",
                text: "No stapled notarization ticket. The package can still be "
                    + "notarized; Gatekeeper checks Apple online at install time."))
        case .none:
            break
        }

        // Distribution-declared facts.
        if let distribution = document.distribution {
            if let minimum = Self.parseVersion(distribution.minOSVersion),
               minimum < Self.hostOSVersionTuple() {
                notices.append(PkgNotice(
                    severity: .info, icon: "desktopcomputer",
                    text: "Minimum macOS \(distribution.minOSVersion) is older than "
                        + "this Mac (\(Self.hostOSVersionString()))."))
            }
            if distribution.customize == "allow" {
                notices.append(PkgNotice(
                    severity: .info, icon: "slider.horizontal.3",
                    text: "The installer offers a customization panel "
                        + "(destination and component choices)."))
            }
            let hidden = distribution.choices.filter { !$0.isVisible }
            if !hidden.isEmpty {
                let ids = hidden.map { $0.identifier.isEmpty ? "unnamed" : $0.identifier }
                notices.append(PkgNotice(
                    severity: .info, icon: "eye.slash",
                    text: "Hidden component\(hidden.count == 1 ? "" : "s") always "
                        + "installed: \(ids.joined(separator: ", "))."))
            }
            if distribution.hasAuthorization {
                notices.append(PkgNotice(
                    severity: .info, icon: "key.fill",
                    text: "Requests an authorization prompt during installation."))
            }
        }

        // Scripts.
        let scriptCount = document.components.reduce(0) { $0 + $1.scriptNames.count }
        if scriptCount > 0 {
            notices.append(PkgNotice(
                severity: .info, icon: "terminal",
                text: "Runs \(scriptCount) install script\(scriptCount == 1 ? "" : "s")."))
        }

        // Document-wide deep-scan summary.
        notices.append(contentsOf: scanNotices(PkgInspector.mergedScan(enrichment.componentScans)))

        return notices
    }

    /// A component's own review list: what it runs, what it requests,
    /// and what its payload executables look like.
    private static func componentNotices(document: PkgDocument,
                                         enrichment: PkgEnrichment,
                                         scope: Int) -> [PkgNotice] {
        var notices: [PkgNotice] = []
        let component = document.components.indices.contains(scope)
            ? document.components[scope] : nil

        if let auth = component?.packageInfo?.auth, !auth.isEmpty {
            notices.append(PkgNotice(
                severity: .info, icon: "key.fill",
                text: "Requests an authorization prompt during installation."))
        }

        let scriptCount = component?.scriptNames.count ?? 0
        if scriptCount > 0 {
            notices.append(PkgNotice(
                severity: .info, icon: "terminal",
                text: "Runs \(scriptCount) install script\(scriptCount == 1 ? "" : "s")."))
        }

        if let scan = enrichment.componentScans[scope] {
            notices.append(contentsOf: scanNotices(scan))
        }

        return notices
    }

    /// Deep-scan summary rows for one scan (component or merged).
    private static func scanNotices(_ scan: PkgComponentScan) -> [PkgNotice] {
        var notices: [PkgNotice] = []
        let arch = scan.arch
        if !arch.supportedArchitectures.isEmpty {
            let host = Self.hostArchitectureName()
            let supported = arch.supportedArchitectures.sorted()
            if arch.supportedArchitectures.contains(host) {
                notices.append(PkgNotice(
                    severity: .info, icon: "cpu",
                    text: "Executable items support \(supported.joined(separator: " and "))."))
            } else {
                notices.append(PkgNotice(
                    severity: .warning, icon: "cpu",
                    text: "No executable item supports this Mac (\(host)). "
                        + "Found: \(supported.joined(separator: ", "))."))
            }
        }
        let ent = scan.entitlements
        if ent.entitledExecutableCount > 0 {
            notices.append(PkgNotice(
                severity: .info, icon: "lock.shield",
                text: "\(ent.entitledExecutableCount) entitled executable item\(ent.entitledExecutableCount == 1 ? "" : "s") "
                    + "— \(ent.requestedKeys.count) entitlement\(ent.requestedKeys.count == 1 ? "" : "s") requested."))
        }
        return notices
    }

    // MARK: Helpers

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().year())
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().year().hour().minute())
    }

    /// The leaf certificate's expiry, as pkgutil prints it
    /// (`yyyy-MM-dd HH:mm:ss Z`).
    private static func certificateExpiry(_ signature: PkgSignature) -> Date? {
        guard let raw = signature.certificate?.expires, !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: raw)
    }

    static func parseVersion(_ text: String) -> (Int, Int, Int)? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count >= 1 else { return nil }
        return (numbers[0],
                numbers.count >= 2 ? numbers[1] : 0,
                numbers.count >= 3 ? numbers[2] : 0)
    }

    static func hostOSVersionTuple() -> (Int, Int, Int) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return (version.majorVersion, version.minorVersion, version.patchVersion)
    }

    static func hostOSVersionString() -> String {
        let (major, minor, patch) = hostOSVersionTuple()
        return "macOS \(major).\(minor)\(patch > 0 ? ".\(patch)" : "")"
    }

    static func hostArchitectureName() -> String {
        #if arch(arm64)
        return "Apple Silicon"
        #elseif arch(x86_64)
        return "Intel"
        #else
        return "this Mac"
        #endif
    }
}