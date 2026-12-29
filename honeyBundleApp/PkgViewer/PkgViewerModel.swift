import Foundation
import AppKit
import ArchiveKit
import PackageKit

/// Drives the read-only .pkg window (honeypkg-window-plan.md). The
/// document is a `PkgDocument` expanded on disk; the window never
/// modifies it. .honeypkg projects use `PkgEditorModel` instead.
@MainActor
@Observable
final class PkgViewerModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    /// The seven sidebar destinations (plan §2.2/§4). Explore and editor
    /// modes show the same set.
    enum Destination: Int, CaseIterable, Hashable, Identifiable {
        case general
        case distribution
        case payload
        case entitlements
        case scripts
        case requirements
        case signing
        case build

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .general: return "General & Metadata"
            case .distribution: return "Distribution & UI"
            case .payload: return "Payload & BOM"
            case .entitlements: return "Entitlements"
            case .scripts: return "Scripts & Actions"
            case .requirements: return "Requirements & Checks"
            case .signing: return "Signing & Notarization"
            case .build: return "Build & Receipts"
            }
        }

        var subtitle: String {
            switch self {
            case .general: return "Identity, storage, and at-a-glance facts"
            case .distribution: return "Presentation, requirements summary, and comments"
            case .payload: return "What this package installs, and how"
            case .entitlements: return "Entitlements requested by executable items"
            case .scripts: return "Installation scripts and the build pipeline"
            case .requirements: return "What this product needs in order to install"
            case .signing: return "Signature state, identities, and notarization"
            case .build: return "Building, bundling, and installation receipts"
            }
        }

        var systemImage: String {
            switch self {
            case .general: return "info.circle"
            case .distribution: return "macwindow"
            case .payload: return "shippingbox"
            case .entitlements: return "lock.shield"
            case .scripts: return "terminal"
            case .requirements: return "checklist"
            case .signing: return "checkmark.seal"
            case .build: return "hammer"
            }
        }

        var hue: ZimSectionHue {
            switch self {
            case .general: return .general
            case .distribution: return .distribution
            case .payload: return .payload
            case .entitlements: return .entitlements
            case .scripts: return .scripts
            case .requirements: return .requirements
            case .signing: return .signing
            case .build: return .build
            }
        }

        /// Destinations shown below the sidebar divider (pipeline group).
        var isPipelineDestination: Bool {
            self == .signing || self == .build
        }

        /// Destinations scoped to a single component: product packages
        /// show these under each component's collapsible sidebar group,
        /// while product-level destinations (distribution, requirements,
        /// signing, build) stay outside the groups.
        var isComponentScoped: Bool {
            self == .general || self == .payload || self == .entitlements
                || self == .scripts
        }

        /// Words the sidebar search matches against.
        var searchTerms: [String] {
            switch self {
            case .general: return ["general", "metadata", "identity", "overview", "settings", "info"]
            case .distribution: return ["distribution", "ui", "presentation", "comments", "welcome", "xml"]
            case .payload: return ["payload", "bom", "files", "contents"]
            case .entitlements: return ["entitlements", "capabilities", "sandbox", "codesign"]
            case .scripts: return ["scripts", "actions", "preinstall", "postinstall", "build"]
            case .requirements: return ["requirements", "checks", "os", "architecture"]
            case .signing: return ["signing", "notarization", "signature", "identity"]
            case .build: return ["build", "receipts", "bundle", "export", "pkgbuild"]
            }
        }
    }

    private(set) var url: URL
    private(set) var state: LoadState = .idle
    private(set) var document: PkgDocument?

    /// Active sidebar destination and component scope (plan §4/§6).
    /// `nil` scope means product-level: for distribution packages the
    /// top-level General & Metadata row describes the whole product.
    var destination: Destination = .general
    var componentScope: Int? = 0

    /// Pane-local selection (payload tree row, script tab, …). Managed by
    /// the individual panes; kept on the model so panes stay stateless.
    var payloadSelection: String?
    var scriptSelection: String?

    /// Facts the General & Metadata pane gathers beyond the parsed
    /// document (quarantine provenance, staple state, receipts, deep
    /// scan). Loaded once per document, lazily, on pane appear.
    var enrichment = PkgEnrichment.empty
    @ObservationIgnored private var enrichmentTask: Task<Void, Never>?

    /// The temp expansion directory, mirrored into a box outside actor
    /// isolation so `deinit` can remove it (the MainActor-isolated
    /// `document` can't be touched from a nonisolated deinit). The box
    /// sidesteps the @Observable macro, which rewrites every mutable
    /// stored property and makes isolation modifiers ineffective.
    private let expansionPathBox = ExpansionPathBox()

    init(url: URL) {
        self.url = url
    }

    /// True until `load()` has placed the sidebar on its default pane.
    private var hasSetInitialDestination = false

    deinit {
        // PkgDocument owns a temp expansion directory; remove it when the
        // model goes away so closing the window doesn't leak temp trees.
        if let path = expansionPathBox.path {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Thread-safe holder for the temp expansion path; written once from
    /// the main actor after load, read only by `deinit`.
    private final class ExpansionPathBox: @unchecked Sendable {
        var path: String?
    }

    // MARK: - Loading

    /// Point this window at a different file (e.g. a clone's
    /// .honeypkg) and load it fresh, first-open destination again.
    func retarget(to newURL: URL) async {
        url = newURL
        hasSetInitialDestination = false
        await load()
    }

    func load() async {
        if state == .loading { return }
        state = .loading
        document?.cleanup()
        document = nil
        payloadSelection = nil
        scriptSelection = nil

        let target = url
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try PkgDocument.load(pkgURL: target)
            }.value
            document = loaded
            expansionPathBox.path = loaded.expansionURL?.path
            componentScope = 0
            payloadSelection = nil
            // First open lands on General & Metadata for every package
            // kind. Distribution packages open on the product-level view
            // (nil scope); flat packages use component 0.
            if !hasSetInitialDestination {
                hasSetInitialDestination = true
                destination = .general
                if loaded.isProduct {
                    componentScope = nil
                }
            }
            enrichmentTask?.cancel()
            enrichmentTask = nil
            enrichment = .empty
            // Canonical install order: preinstall before postinstall,
            // not the directory's alphabetical order.
            let names = loaded.components.first?.scriptNames ?? []
            scriptSelection = ["preinstall", "postinstall"].first(where: names.contains)
                ?? names.first
            refreshReceipts()
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Re-expands from disk (the Reload action).
    func reload() async {
        await load()
    }

    // MARK: - Derived facts

    var signature: PkgSignature? { document?.signature }
    var isProduct: Bool { document?.isProduct ?? false }
    var packageCount: Int { document?.components.count ?? 0 }

    var scopedComponent: PkgComponent? {
        componentScope.flatMap { document?.components[safe: $0] }
    }

    /// True when the sidebar sits on the product-level General &
    /// Metadata row of a distribution package (vs. a component's own).
    var isProductLevelGeneral: Bool {
        destination == .general && isProduct && componentScope == nil
    }

    var totalPayloadFileCount: Int {
        document?.components.reduce(0) { count, component in
            count + component.bomEntries.filter(\.isRegularFile).count
        } ?? 0
    }

    /// Regular-file payload count for one component (sidebar group badges).
    func payloadFileCount(componentIndex: Int) -> Int {
        document?.components[safe: componentIndex]?
            .bomEntries.filter(\.isRegularFile).count ?? 0
    }

    /// Install size (kB) declared by one component's PackageInfo.
    func componentInstallKBytes(_ index: Int) -> Int {
        document?.components[safe: index]?.packageInfo?.payloadInstallKBytes ?? 0
    }

    /// Number of install scripts shipped with one component.
    func componentScriptCount(_ index: Int) -> Int {
        document?.components[safe: index]?.scriptNames.count ?? 0
    }

    /// Display names of the product's components, in order.
    var componentNames: [String] {
        document?.components.map { component in
            component.name.isEmpty ? "Component" : component.name
        } ?? []
    }

    var totalInstallKBytes: Int {
        document?.components.reduce(0) { count, component in
            count + (component.packageInfo?.payloadInstallKBytes ?? 0)
        } ?? 0
    }

    /// Sidebar identity card subtitle: type • version.
    var identitySubtitle: String {
        var parts: [String] = []
        parts.append(document?.distribution != nil ? "Distribution" : "Package")
        if let version = document?.components.lazy.compactMap({ $0.packageInfo?.version })
            .first(where: { !$0.isEmpty }) {
            parts.append("v\(version)")
        }
        return parts.joined(separator: " • ")
    }

    var displayName: String {
        url.deletingPathExtension().lastPathComponent
    }

    // MARK: - Receipts (WP6)

    /// Receipts found for this package's components, read from
    /// /var/db/receipts on window open and on Refresh (§9). The
    /// Installer writes them at install time only, so freshness is
    /// "as of" `receiptsAsOf`.
    private(set) var receipts: [ReceiptInfo] = []
    private(set) var receiptsAsOf: Date?

    func refreshReceipts() {
        let identifiers = (document?.components ?? []).compactMap {
            $0.packageInfo?.identifier
        }
        receipts = HoneyReceipts.refresh(identifiers: identifiers,
                                         runner: ProcessRunner())
            .filter { !$0.identifier.isEmpty }
        receiptsAsOf = Date()
    }

    // MARK: - Payload tree (destination pane)

    /// Builds the payload folder tree for a component from its Bom entries.
    func payloadNode(componentIndex: Int) -> PkgNode? {
        guard let component = document?.components[safe: componentIndex] else { return nil }
        let nodes = buildPayloadFolders(componentIndex: componentIndex,
                                        component: component,
                                        folderPath: "")
        guard !nodes.isEmpty else { return nil }
        return PkgNode(id: .payloadFolder(componentIndex: componentIndex, path: ""),
                       name: "/",
                       systemImage: "shippingbox",
                       children: nodes)
    }

    private func buildPayloadFolders(componentIndex: Int,
                                     component: PkgComponent,
                                     folderPath: String) -> [PkgNode] {
        let prefix = folderPath.isEmpty ? "" : folderPath + "/"
        var folderNames: [String: Bool] = [:]
        var files: [PkgNode] = []

        for entry in component.bomEntries {
            guard entry.path.hasPrefix(prefix), entry.path != folderPath else { continue }
            let remainder = String(entry.path.dropFirst(prefix.count))
            guard !remainder.isEmpty else { continue }
            // Directory entries are structural only: the tree derives its
            // folders from child paths, so listing them as files would
            // create phantom rows that shadow every folder name.
            if entry.isDirectory { continue }
            if let slash = remainder.firstIndex(of: "/") {
                folderNames[String(remainder[remainder.startIndex..<slash])] = true
            } else {
                files.append(PkgNode(id: .payloadFile(componentIndex: componentIndex,
                                                      path: entry.path),
                                     name: remainder,
                                     systemImage: entry.isSymlink ? "link" : "doc",
                                     entry: entry))
            }
        }

        var nodes: [PkgNode] = folderNames.keys.sorted().map { folderName in
            let childPath = folderPath.isEmpty ? folderName
                                               : folderPath + "/" + folderName
            return PkgNode(id: .payloadFolder(componentIndex: componentIndex,
                                              path: childPath),
                           name: folderName,
                           systemImage: "folder",
                           children: buildPayloadFolders(componentIndex: componentIndex,
                                                         component: component,
                                                         folderPath: childPath),
                           // Folders carry their Bom directory entry too,
                           // so they can be selected and inspected.
                           entry: component.bomEntries.first { $0.path == childPath })
        }
        nodes += files.sorted { $0.name < $1.name }
        return nodes
    }

    /// The Bom entry for a payload path, within the scoped component.
    func entry(path: String) -> BomEntry? {
        scopedComponent?.bomEntries.first { $0.path == path }
    }

    // MARK: - Scripts

    var scriptNames: [String] {
        scopedComponent?.scriptNames ?? []
    }

    func scriptText(_ name: String) -> String? {
        guard let component = scopedComponent else { return nil }
        return try? String(contentsOf: component.scriptURL(name), encoding: .utf8)
    }

    /// On-disk URL of a Scripts-directory file (install scripts and any
    /// helper files/packages some products ship alongside them).
    func scriptFileURL(_ name: String) -> URL? {
        guard let component = scopedComponent else { return nil }
        let url = component.scriptURL(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Size of a Scripts-directory file in bytes, or nil if missing.
    func scriptFileSize(_ name: String) -> Int64? {
        guard let url = scriptFileURL(name),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    // MARK: - General enrichment

    /// Status list for the General & Metadata pane. Component-scoped
    /// views only receive facts about that component.
    var generalNotices: [PkgNotice] {
        PkgInspector.notices(document: document,
                             enrichment: enrichment,
                             componentScope: componentScope)
    }

    /// Install receipts narrowed to the visible component; the
    /// product-level view sees every receipt.
    var generalReceipts: [PkgInstallReceipt] {
        guard isProduct, let scope = componentScope,
              let identifier = document?.components[safe: scope]?
                .packageInfo?.identifier,
              !identifier.isEmpty else { return enrichment.receipts }
        return enrichment.receipts.filter { $0.identifier == identifier }
    }

    // MARK: - Entitlements

    /// Entitled executables found by one component's deep scan.
    func entitledFiles(componentIndex: Int) -> [PkgEntitledFile] {
        enrichment.componentScans[componentIndex]?.entitlements.files ?? []
    }

    /// Whether one component's deep scan found entitled executables.
    func componentHasEntitlements(_ index: Int) -> Bool {
        !entitledFiles(componentIndex: index).isEmpty
    }

    /// Whether the deep scan found entitled executables anywhere in the
    /// document (product or flat). Gates the Entitlements sidebar rows.
    var documentHasEntitlements: Bool {
        enrichment.componentScans.values.contains { !$0.entitlements.files.isEmpty }
    }

    /// Normalized payload paths of entitled executables in one component,
    /// for the orange glyph in the Payload & BOM tree.
    func entitledFilePaths(componentIndex: Int) -> Set<String> {
        Set(entitledFiles(componentIndex: componentIndex).map(\.path))
    }

    /// Component indices whose scan found entitled executables.
    var entitledComponentIndices: [Int] {
        guard let document else { return [] }
        return document.components.indices.filter { componentHasEntitlements($0) }
    }

    /// Whether a distribution `<choice>` hides this component from the
    /// customize panel — the payload still installs regardless.
    func isComponentHidden(_ index: Int) -> Bool {
        let hiddenIDs = document?.distribution?.choices
            .filter { !$0.isVisible }
            .map(\.identifier) ?? []
        guard !hiddenIDs.isEmpty else { return false }
        let identifier = document?.components[safe: index]?.packageInfo?.identifier
            ?? document?.distribution?.components[safe: index]?.identifier
            ?? ""
        guard !identifier.isEmpty else { return false }
        return hiddenIDs.contains { id in
            identifier == id || identifier.hasPrefix(id + ".")
        }
    }

    /// Kicks off the one-per-document provenance/staple/receipt/deep-scan
    /// gather. Repeated calls (pane re-appear) are no-ops; the task
    /// cancels when the pane goes away mid-gather.
    func loadEnrichmentIfNeeded() {
        guard state == .loaded, enrichmentTask == nil else { return }
        let pkgURL = url
        enrichmentTask = Task { [weak self] in
            guard let self else { return }
            let provenance = await PkgInspector.fileProvenance(pkgURL: pkgURL)
            guard !Task.isCancelled else { return }
            self.enrichment.quarantine = provenance.0
            self.enrichment.sourceURL = provenance.1
            self.enrichment.fileCreated = provenance.2
            self.enrichment.fileModified = provenance.3
            self.enrichment.provenanceLoaded = true

            let identifiers = (self.document?.components ?? [])
                .compactMap { $0.packageInfo?.identifier }
                .filter { !$0.isEmpty }
            let receipts = await PkgInspector.installReceipts(identifiers: identifiers)
            guard !Task.isCancelled else { return }
            self.enrichment.receipts = receipts
            self.enrichment.receiptsLoaded = true

            let staple = await PkgInspector.stapleState(pkgURL: pkgURL)
            guard !Task.isCancelled else { return }
            self.enrichment.isStapled = staple

            let scan = await PkgInspector.scanPayload(
                components: self.document?.components ?? [])
            guard !Task.isCancelled else { return }
            self.enrichment.componentScans = scan
        }
    }

    // MARK: - Actions

    /// On-disk URL of an extracted payload entry (Payload/ already
    /// decompressed by `--expand-full`).
    func payloadFileURL(path: String) -> URL? {
        guard let component = scopedComponent else { return nil }
        let url = component.payloadURL(atPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Reveals a file in Finder.
    func revealInFinder(fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    /// Reveals the expansion directory in Finder (explore mode).
    func revealExpansion() {
        guard let path = document?.expansionURL?.path else { return }
        revealInFinder(fileURL: URL(fileURLWithPath: path))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Tree node

/// Identifies a node inside the payload tree.
enum PkgNodeID: Hashable {
    case payloadFolder(componentIndex: Int, path: String)
    case payloadFile(componentIndex: Int, path: String)
}

/// One payload-tree outline node.
struct PkgNode: Identifiable {
    let id: PkgNodeID
    let name: String
    let systemImage: String
    var children: [PkgNode]?
    /// For payload file rows: the Bom entry backing it.
    var entry: BomEntry?

    init(id: PkgNodeID, name: String, systemImage: String,
         children: [PkgNode]? = nil, entry: BomEntry? = nil) {
        self.id = id
        self.name = name
        self.systemImage = systemImage
        self.children = children
        self.entry = entry
    }

    var childrenOptional: [PkgNode]? { children }
}