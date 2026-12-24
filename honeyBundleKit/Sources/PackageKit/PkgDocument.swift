import Foundation
import ArchiveKit

/// One installable component inside a package: either the whole flat
/// package, or a single `<name>.pkg/` component of a product package.
public struct PkgComponent: Sendable {
    /// Component directory name ("" for a flat package).
    public let name: String
    /// Root of the expanded component (contains Payload/, Scripts/, …).
    public let rootURL: URL
    public let packageInfo: PkgPackageInfo?
    public let bomEntries: [BomEntry]
    /// Names of scripts (preinstall, postinstall, …), sorted.
    public let scriptNames: [String]

    public func scriptURL(_ name: String) -> URL {
        rootURL.appending(path: "Scripts").appending(path: name)
    }

    public func payloadURL(for entry: BomEntry) -> URL {
        payloadURL(atPath: entry.path)
    }

    /// On-disk URL of the payload entry at a normalized BOM path.
    public func payloadURL(atPath path: String) -> URL {
        rootURL.appending(path: "Payload").appending(path: path)
    }
}

/// The full read-only view of a .pkg: signature state, distribution,
/// components, and their expanded contents.
///
/// Loading expands the package with `pkgutil --expand-full` into a
/// temporary directory owned by the document; call `cleanup()` (or drop
/// the last reference through `removeExpansion()`) when the browser
/// closes or reloads.
public struct PkgDocument: Sendable {
    public let packageURL: URL
    public let signature: PkgSignature
    /// True when the package is a product (Distribution + component pkgs).
    public let isProduct: Bool
    public let distribution: PkgDistribution?
    public let components: [PkgComponent]
    /// Files at the product root's Resources/ (backgrounds, welcome, …).
    public let resourceURLs: [URL]
    /// The expansion directory; nil after `cleanup()`.
    public private(set) var expansionURL: URL?

    /// Expands and reads the package at `pkgURL`.
    public static func load(pkgURL: URL,
                            runner: any ProcessRunning = ProcessRunner()) throws -> PkgDocument {
        guard pkgURL.pathExtension.lowercased() == "pkg" else {
            throw PkgError.invalidLayout("not a .pkg file: \(pkgURL.lastPathComponent)")
        }

        let signature = PkgSignatureChecker.check(pkgURL: pkgURL, runner: runner)

        // pkgutil --expand-full creates the destination directory itself,
        // so it must not exist beforehand.
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "honeybundle-expand-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try PkgExpander(runner: runner).expand(pkgURL: pkgURL, into: tempRoot)
            let document = try build(pkgURL: pkgURL, signature: signature, expansionURL: tempRoot)
            return document
        } catch {
            try? FileManager.default.removeItem(at: tempRoot)
            throw error
        }
    }

    private static func build(pkgURL: URL,
                              signature: PkgSignature,
                              expansionURL: URL) throws -> PkgDocument {
        let fileManager = FileManager.default
        let contents = try fileManager.contentsOfDirectory(at: expansionURL,
                                                           includingPropertiesForKeys: [.isDirectoryKey])

        // Flat package: Bom or Payload sits at the expansion root.
        let rootBom = expansionURL.appending(path: "Bom")
        let rootPayload = expansionURL.appending(path: "Payload")
        if fileManager.fileExists(atPath: rootPayload.path) || fileManager.fileExists(atPath: rootBom.path) {
            let component = try loadComponent(name: "", root: expansionURL)
            return PkgDocument(packageURL: pkgURL,
                               signature: signature,
                               isProduct: false,
                               distribution: nil,
                               components: [component],
                               resourceURLs: resourceFiles(in: expansionURL),
                               expansionURL: expansionURL)
        }

        // Product package: component subdirectories (plus a Distribution).
        var componentDirs = contents
            .filter { url in
                url.pathExtension.lowercased() == "pkg"
                    && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        // Tolerate product layouts without the .pkg suffix on directories.
        if componentDirs.isEmpty {
            componentDirs = contents.filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    && fileManager.fileExists(atPath: url.appending(path: "Payload").path)
            }
        }
        guard !componentDirs.isEmpty else {
            throw PkgError.invalidLayout("no package components found under \(expansionURL.path)")
        }

        let components = try componentDirs.map { dir in
            try loadComponent(name: dir.deletingPathExtension().lastPathComponent, root: dir)
        }

        let distributionURL = expansionURL.appending(path: "Distribution")
        var distribution: PkgDistribution? = nil
        if let text = try? String(contentsOf: distributionURL, encoding: .utf8) {
            distribution = PkgDistribution(text: text)
            distribution?.resourceIndex = Self.resourceIndex(in: expansionURL)
        }

        return PkgDocument(packageURL: pkgURL,
                           signature: signature,
                           isProduct: true,
                           distribution: distribution,
                           components: components,
                           resourceURLs: resourceFiles(in: expansionURL),
                           expansionURL: expansionURL)
    }

    private static func loadComponent(name: String, root: URL) throws -> PkgComponent {
        let packageInfo: PkgPackageInfo? = {
            let url = root.appending(path: "PackageInfo")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return PkgPackageInfo(text: text)
        }()

        let bomEntries: [BomEntry] = {
            let url = root.appending(path: "Bom")
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            return (try? BomReader.read(bomURL: url)) ?? []
        }()

        let scriptsURL = root.appending(path: "Scripts")
        let scriptNames = ((try? FileManager.default.contentsOfDirectory(atPath: scriptsURL.path)) ?? [])
            .sorted()

        return PkgComponent(name: name,
                            rootURL: root,
                            packageInfo: packageInfo,
                            bomEntries: bomEntries,
                            scriptNames: scriptNames)
    }

    static func resourceIndex(in directory: URL) -> [String: URL] {
        let resourcesURL = directory.appending(path: "Resources")
        guard let contents = try? FileManager.default.contentsOfDirectory(
                at: resourcesURL,
                includingPropertiesForKeys: [.isDirectoryKey]) else { return [:] }

        // Top-level files win; localized variants (Resources/<locale>.lproj/)
        // are candidates only when the top level has no match — many
        // products (e.g. Microsoft installers) ship welcome/license pages
        // exclusively inside .lproj bundles, which Installer.app resolves
        // against the user's preferred localization.
        var index: [String: URL] = [:]
        var localized: [String: [String: URL]] = [:]
        for url in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let name = url.lastPathComponent
            if isDirectory, name.hasSuffix(".lproj"), name.count > ".lproj".count {
                let locale = String(name.dropLast(".lproj".count)).lowercased()
                guard let files = try? FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: nil) else { continue }
                for file in files {
                    let key = file.deletingPathExtension().lastPathComponent.lowercased()
                    localized[key, default: [:]][locale] = file
                }
            } else if !isDirectory {
                let key = url.deletingPathExtension().lastPathComponent.lowercased()
                if index[key] == nil { index[key] = url }
            }
        }
        let preferred = preferredLocalizations
        for (key, candidates) in localized where index[key] == nil {
            if let best = bestLocalizationMatch(candidates, preferred: preferred) {
                index[key] = best
            }
        }
        return index
    }

    /// Locale codes the running user prefers, normalized for .lproj matching
    /// ("en-US" also tries "en").
    static let preferredLocalizations: [String] = {
        Locale.preferredLanguages
            .map { $0.replacingOccurrences(of: "_", with: "-").lowercased() }
    }()

    static func bestLocalizationMatch(_ candidates: [String: URL],
                                      preferred: [String]) -> URL? {
        for code in preferred {
            if let exact = candidates[code] { return exact }
            // Exact locale, or the .lproj is a region variant of the
            // preferred language ("en-GB" .lproj satisfies preferred "en").
            let base = code.split(separator: "-").first.map(String.init) ?? code
            if let baseMatch = candidates[base] { return baseMatch }
            if let variant = candidates.first(where: { key, _ in
                let variantBase = key.split(separator: "-").first.map(String.init) ?? key
                return variantBase == base
            }) { return variant.value }
        }
        return candidates.values.first
    }

    private static func resourceFiles(in directory: URL) -> [URL] {
        let resourcesURL = directory.appending(path: "Resources")
        guard let urls = try? FileManager.default.contentsOfDirectory(
                at: resourcesURL,
                includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Removes the expansion directory. Safe to call more than once.
    public mutating func cleanup() {
        guard let expansionURL else { return }
        try? FileManager.default.removeItem(at: expansionURL)
        self.expansionURL = nil
    }
}