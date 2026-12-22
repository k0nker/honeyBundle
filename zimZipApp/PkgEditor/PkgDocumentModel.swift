import Foundation
import AppKit
import PackageKit

/// Drives the package window (zimpkg-window-plan.md). One model, two modes:
/// explore (.pkg, read-only) and editor (.zimpkg, mutations enabled — the
/// mutation paths land with the later work packages). The explore document
/// is a `PkgDocument` expanded on disk; the window never modifies it.
@MainActor
@Observable
final class PkgDocumentModel {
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
            self == .general || self == .payload || self == .scripts
        }

        /// Words the sidebar search matches against.
        var searchTerms: [String] {
            switch self {
            case .general: return ["general", "metadata", "identity", "overview", "settings", "info"]
            case .distribution: return ["distribution", "ui", "presentation", "comments", "welcome", "xml"]
            case .payload: return ["payload", "bom", "files", "contents"]
            case .scripts: return ["scripts", "actions", "preinstall", "postinstall", "build"]
            case .requirements: return ["requirements", "checks", "os", "architecture"]
            case .signing: return ["signing", "notarization", "signature", "identity"]
            case .build: return ["build", "receipts", "bundle", "export", "pkgbuild"]
            }
        }
    }

    let url: URL
    private(set) var state: LoadState = .idle
    private(set) var document: PkgDocument?

    /// Active sidebar destination and component scope (plan §4/§6).
    var destination: Destination = .general
    var componentScope: Int = 0

    /// Pane-local selection (payload tree row, script tab, …). Managed by
    /// the individual panes; kept on the model so panes stay stateless.
    var payloadSelection: String?
    var scriptSelection: String?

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
            // First open lands on the top pane of whichever sidebar the
            // package uses: Distribution & UI for product (distribution)
            // packages, General & Metadata for flat packages and projects.
            if !hasSetInitialDestination {
                hasSetInitialDestination = true
                let isProject = url.pathExtension.lowercased() == "zimpkg"
                destination = (!isProject && loaded.isProduct) ? .distribution : .general
            }
            // Canonical install order: preinstall before postinstall,
            // not the directory's alphabetical order.
            let names = loaded.components.first?.scriptNames ?? []
            scriptSelection = ["preinstall", "postinstall"].first(where: names.contains)
                ?? names.first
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
        document?.components[safe: componentScope]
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

    /// True when the window is editing a .zimpkg project rather than
    /// exploring a .pkg; panes use this to gate mutation affordances.
    var isEditable: Bool {
        url.pathExtension.lowercased() == "zimpkg"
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