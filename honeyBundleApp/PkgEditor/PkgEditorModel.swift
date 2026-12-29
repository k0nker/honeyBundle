import Foundation
import AppKit
import ArchiveKit
import PackageKit

/// Drives the .honeypkg builder window (honeypkg-window-plan.md). The
/// schema is the source of truth; the window edits it in place and
/// builds through `HoneyBuilder`. .pkg files use `PkgViewerModel`.
@MainActor
@Observable
final class PkgEditorModel {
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
    /// The schema brain of a .honeypkg project (nil for .pkg explore).
    private(set) var schema: HoneySchema?
    /// Distribution.xml parsed for a distribution project.
    private(set) var projectDistribution: PkgDistribution?

    /// Active sidebar destination and component scope (plan §4/§6).
    /// `nil` scope means product-level: for distribution packages the
    /// top-level General & Metadata row describes the whole product.
    var destination: Destination = .general
    var componentScope: Int? = 0

    /// Pane-local selection (payload tree row, script tab, …). Managed by
    /// the individual panes; kept on the model so panes stay stateless.
    var payloadSelection: String?
    var scriptSelection: String?

    /// True when the in-memory project differs from the file on
    /// disk. Mutations touch memory only; `save()` commits them.
    var isDirty: Bool = false
    /// Distribution.xml content staged by a mutation, flushed by
    /// `save()` rather than written immediately.
    private var pendingDistributionText: String?

    /// A bundle conversion chosen but not yet committed. The schema
    /// already shows `.bundled`, but no file has been copied and
    /// schema.json is untouched until `save()` performs the copies —
    /// switching away from a pending bundle is still free, and only
    /// a saved bundle locks the item to bundled.
    struct PendingBundle {
        enum Target: Equatable {
            case payloadItem(destination: String)
            case script(role: ScriptRole)
            case helper(name: String)
        }
        let target: Target
        let source: URL
        let bundledPath: String
    }
    private(set) var pendingBundles: [PendingBundle] = []

    func isPendingBundle(payloadDestination: String) -> Bool {
        pendingBundles.contains {
            $0.target == .payloadItem(destination: payloadDestination)
        }
    }

    func isPendingBundle(scriptRole: ScriptRole) -> Bool {
        pendingBundles.contains { $0.target == .script(role: scriptRole) }
    }

    func isPendingBundle(helperName: String) -> Bool {
        pendingBundles.contains { $0.target == .helper(name: helperName) }
    }

    func pendingSource(payloadDestination: String) -> URL? {
        pendingBundles.first {
            $0.target == .payloadItem(destination: payloadDestination)
        }?.source
    }

    func pendingSource(scriptRole: ScriptRole) -> URL? {
        pendingBundles.first {
            $0.target == .script(role: scriptRole)
        }?.source
    }

    func pendingSource(helperName: String) -> URL? {
        pendingBundles.first {
            $0.target == .helper(name: helperName)
        }?.source
    }

    private func recordPendingBundle(_ bundle: PendingBundle) {
        pendingBundles.removeAll { $0.target == bundle.target }
        pendingBundles.append(bundle)
    }

    private func clearPendingBundle(_ target: PendingBundle.Target) {
        pendingBundles.removeAll { $0.target == target }
    }

    /// Performs every staged bundle copy (remove-then-copy, so a
    /// retry is idempotent), then clears the registry. False on the
    /// first failed copy, leaving the registry intact.
    private func performPendingBundles() -> Bool {
        for bundle in pendingBundles {
            let target = url.appendingPathComponent(bundle.bundledPath)
            do {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: bundle.source, to: target)
            } catch { return false }
        }
        pendingBundles.removeAll()
        return true
    }

    /// On Save, makes the on-disk bundled copies match the schema.
    /// A `.bundled` payload item's stored path must mirror its
    /// destination (`Components/<name>/Payload<stripped
    /// destination>`); if a drag or bundle ever left the path
    /// behind, the physical copy moves and the schema is updated.
    /// Then `Payload/` and `Scripts/` are pruned of every file
    /// no longer referenced by a bundled item or script, so
    /// removed payload entries don't leave orphans behind.
    private func reconcileBundledFiles() {
        guard let schema else { return }
        for component in schema.components {
            var expectedPayloadPaths: Set<String> = []
            for item in component.payloadItems where item.sourceMode == .bundled {
                let canonical = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(item.destination))"
                expectedPayloadPaths.insert(canonical)
                if item.path != canonical {
                    let oldURL = url.appendingPathComponent(item.path)
                    let newURL = url.appendingPathComponent(canonical)
                    if FileManager.default.fileExists(atPath: oldURL.path) {
                        try? FileManager.default.createDirectory(
                            at: newURL.deletingLastPathComponent(),
                            withIntermediateDirectories: true)
                        try? FileManager.default.removeItem(at: newURL)
                        try? FileManager.default.moveItem(at: oldURL, to: newURL)
                    }
                    updateSchema { s in
                        s.updatePayloadItem(toComponent: component.name,
                                            destination: item.destination,
                                            mode: .bundled, path: canonical)
                    }
                }
            }
            pruneUnreferencedFiles(
                root: url.appendingPathComponent("Components/\(component.name)/Payload"),
                keep: expectedPayloadPaths)
            // Bundled script copies are keyed by role or file name,
            // so their stored paths are already canonical; only
            // pruning applies.
            let expectedScriptPaths: Set<String> = Set(
                component.scripts.filter { $0.sourceMode == .bundled }
                    .map(\.path))
            pruneUnreferencedFiles(
                root: url.appendingPathComponent("Components/\(component.name)/Scripts"),
                keep: expectedScriptPaths)
        }
    }

    /// Removes every file under `root` whose path relative to the
    /// project root is not in `keep`, then removes directories left
    /// empty by the pruning, deepest first.
    private func pruneUnreferencedFiles(root: URL, keep: Set<String>) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path,
                                             isDirectory: &isDirectory),
              isDirectory.boolValue,
              let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil) else { return }
        var files: [URL] = []
        for case let fileURL as URL in enumerator {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: fileURL.path,
                                               isDirectory: &isDir), !isDir.boolValue {
                files.append(fileURL)
            }
        }
        for fileURL in files {
            let relative = fileURL.path.replacingOccurrences(
                of: url.path + "/", with: "")
            if !keep.contains(relative) {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        var directories: [URL] = []
        if let dirEnumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil) {
            for case let dirURL as URL in dirEnumerator {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dirURL.path,
                                                   isDirectory: &isDir),
                   isDir.boolValue {
                    directories.append(dirURL)
                }
            }
        }
        for dirURL in directories.sorted(by: { $0.path.count > $1.path.count })
        where dirURL != root {
            let contents = try? FileManager.default.contentsOfDirectory(
                atPath: dirURL.path)
            if contents?.isEmpty == true {
                try? FileManager.default.removeItem(at: dirURL)
            }
        }
    }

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
        schema = nil
        projectDistribution = nil
        payloadSelection = nil
        scriptSelection = nil
        isDirty = false
        pendingDistributionText = nil
        pendingBundles.removeAll()

        do {
            let data = try Data(contentsOf: url.appendingPathComponent("schema.json"))
            schema = try HoneySchema(data: data)
            // Restore persisted signing/notarization picks (§6).
            buildOptions = schema?.storedBuildOptions ?? BuildOptions()
            if let distributionURL = distributionFileURL,
               let text = try? String(contentsOf: distributionURL, encoding: .utf8) {
                projectDistribution = PkgDistribution(text: text)
            }
            componentScope = 0
            if !hasSetInitialDestination {
                hasSetInitialDestination = true
                destination = .general
            }
            enrichmentTask?.cancel()
            enrichmentTask = nil
            enrichment = .empty
            refreshSigning()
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

    var signature: PkgSignature? { nil }
    var isProduct: Bool { isDistributionProject }
    var packageCount: Int { projectComponents.count }

    var scopedComponent: PkgComponent? {
        componentScope.flatMap { document?.components[safe: $0] }
    }

    /// Projects always open component-scoped; there is no
    /// product-level General view in the editor.
    var isProductLevelGeneral: Bool { false }

    var totalPayloadFileCount: Int {
        projectComponents.reduce(0) { $0 + $1.payloadItems.count }
    }

    /// Regular-file payload count for one component (sidebar group badges).
    func payloadFileCount(componentIndex: Int) -> Int {
        projectComponents[safe: componentIndex]?.payloadItems.count ?? 0
    }

    /// Install size (kB) declared by one component's PackageInfo.
    func componentInstallKBytes(_ index: Int) -> Int { 0 }

    /// Number of install scripts shipped with one component.
    func componentScriptCount(_ index: Int) -> Int {
        projectComponents[safe: index]?.scripts.count ?? 0
    }

    /// Display names of the product's components, in order.
    var componentNames: [String] {
        projectComponents.map { $0.name.isEmpty ? "Component" : $0.name }
    }

    var totalInstallKBytes: Int { 0 }

    /// Sidebar identity card subtitle: kind • version.
    var identitySubtitle: String {
        var parts: [String] = []
        parts.append(schema?.kind == .distribution ? "Distribution" : "Flat Package")
        if let version = schema?.version, !version.isEmpty {
            parts.append("v\(version)")
        }
        return parts.joined(separator: " • ")
    }

    var displayName: String {
        url.deletingPathExtension().lastPathComponent
    }

    /// The editor only ever opens .honeypkg projects.
    var isEditable: Bool { true }

    // MARK: - Project (editor) state

    var projectComponents: [HoneyComponent] { schema?.components ?? [] }
    var isDistributionProject: Bool { schema?.kind == .distribution }

    var scopedProjectComponent: HoneyComponent? {
        guard let scope = componentScope else { return nil }
        return projectComponents[safe: scope]
    }

    /// Distribution.xml URL inside a distribution project.
    var distributionFileURL: URL? {
        guard isDistributionProject,
              let file = schema?.productDistribution, !file.isEmpty else { return nil }
        return url.appendingPathComponent(file)
    }

    /// Runs every mutation through the schema in memory, so unknown
    /// keys and order survive each edit. Nothing reaches disk until
    /// `save()` is called.
    func updateSchema(_ mutate: (inout HoneySchema) -> Void) {
        guard var schema else { return }
        mutate(&schema)
        self.schema = schema
        isDirty = true
    }

    /// Commits the in-memory project: schema.json written atomically,
    /// then any staged Distribution.xml. Returns false when the
    /// schema write fails, leaving the dirty flag set.
    @discardableResult
    func save() -> Bool {
        guard let schema else { return false }
        // Staged bundle copies land first, so a saved bundle is on
        // disk before the schema that refers to it is written.
        if !pendingBundles.isEmpty, !performPendingBundles() { return false }
        // Reconcile before the write: bundled copies land at their
        // canonical paths and unreferenced copies are pruned, so
        // the schema that lands on disk matches what's on disk.
        reconcileBundledFiles()
        do {
            try schema.data().write(to: url.appendingPathComponent("schema.json"),
                                    options: .atomic)
        } catch { return false }
        if let text = pendingDistributionText, let distributionURL = distributionFileURL {
            try? text.write(to: distributionURL, atomically: true, encoding: .utf8)
            projectDistribution = PkgDistribution(text: text)
            pendingDistributionText = nil
        }
        isDirty = false
        return true
    }

    /// When the project is dirty, asks Save / Don't Save / Cancel
    /// before `action` proceeds (build, window close, quit).
    /// Returns true when the caller may proceed — saved, or the
    /// user chose Don't Save. A failed Save aborts the action.
    func promptSaveIfDirty(action: String) -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Unsaved changes in \(displayName)"
        alert.informativeText = "Save changes before \(action)?"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal().rawValue {
        case 1000: return save()
        case 1001: return true
        default: return false
        }
    }

    /// Copies the project to a new location chosen in a directory
    /// picker: saves pending edits first, then copies every child
    /// of the project root and retargets onto the copy.
    func saveAs() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Save As"
        panel.message = "Choose a new location for this .honeypkg project."
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        save()
        let source = url.resolvingSymlinksInPath().standardizedFileURL
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        guard target.path != source.path,
              !target.path.hasPrefix(source.path + "/") else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                let child = source.appendingPathComponent(name)
                let copy = target.appendingPathComponent(name)
                try? fm.removeItem(at: copy)
                try fm.copyItem(at: child, to: copy)
            }
        } catch { return }
        isDirty = false
        Task { await retarget(to: target) }
    }

    /// Regenerates Distribution.xml from the schema (title,
    /// organization, components, architectures, min OS) and stages
    /// it, so form edits always land in the file.
    func regenerateDistribution() {
        guard let schema, let generated = HoneyDistributionGenerator.generate(schema: schema) else {
            return
        }
        saveDistributionXML(generated)
    }

    /// Stages Distribution.xml text and refreshes the parsed view;
    /// the file itself is written by `save()`.
    func saveDistributionXML(_ text: String) {
        guard distributionFileURL != nil else { return }
        pendingDistributionText = text
        projectDistribution = PkgDistribution(text: text)
        isDirty = true
    }

    /// Missing-link checks for the scoped component's payload items and
    /// scripts (add-time / open-time detector, §4.3). A pending bundle
    /// still lives at its original source, so the check points there.
    var projectLinkChecks: [LinkCheck] {
        guard let component = scopedProjectComponent else { return [] }
        var checks: [LinkCheck] = []
        for item in component.payloadItems {
            if let pending = pendingSource(payloadDestination: item.destination) {
                checks.append(LinkCheck(mode: item.sourceMode, path: item.path,
                                        resolvedURL: pending.standardizedFileURL,
                                        exists: FileManager.default
                                            .fileExists(atPath: pending.path)))
            } else {
                checks.append(PathModeResolver.check(mode: item.sourceMode,
                                                     path: item.path, projectURL: url))
            }
        }
        for script in component.scripts {
            if let pending = pendingSource(scriptRole: script.role) {
                checks.append(LinkCheck(mode: script.sourceMode, path: script.path,
                                        resolvedURL: pending.standardizedFileURL,
                                        exists: FileManager.default
                                            .fileExists(atPath: pending.path)))
            } else {
                checks.append(PathModeResolver.check(mode: script.sourceMode,
                                                     path: script.path, projectURL: url))
            }
        }
        return checks
    }

    /// The script file a role points at, resolved through its stored
    /// source mode (absolute, relative, or bundled). A pending bundle
    /// still lives at its original source until Save copies it.
    func projectScriptURL(_ role: ScriptRole) -> URL? {
        guard let script = scopedProjectComponent?.scripts.first(where: { $0.role == role })
        else { return nil }
        if let pending = pendingSource(scriptRole: role) { return pending }
        return PathModeResolver.resolve(mode: script.sourceMode, path: script.path,
                                        projectURL: url)
    }

    func projectScriptText(_ role: ScriptRole) -> String? {
        guard let fileURL = projectScriptURL(role),
              FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }

    /// Registers a picked script file for a role. Bundle mode stores
    /// the bundled path and stages the copy for `save()`; relative
    /// stores a path against the bundle root; absolute stores as-is.
    /// The staged copy gets `chmod +x` at build time.
    func addProjectScript(_ role: ScriptRole, from source: URL, mode: SourceMode) {
        guard let component = scopedProjectComponent,
              !component.scripts.contains(where: { $0.role == role }) else { return }
        let storedPath: String
        switch mode {
        case .absolute:
            storedPath = source.path
        case .relative:
            storedPath = PathModeResolver.relativePath(from: source, relativeTo: url)
        case .bundled:
            storedPath = "Components/\(component.name)/Scripts/\(role.rawValue)"
        }
        updateSchema { schema in
            schema.appendScript(toComponent: component.name,
                                HoneyScriptItem(role: role, sourceMode: mode, path: storedPath))
        }
        if mode == .bundled {
            recordPendingBundle(PendingBundle(
                target: .script(role: role), source: source, bundledPath: storedPath))
        }
    }

    /// Re-points one script at a picked file, preserving its role.
    /// A re-pick supersedes any staged bundle for the role.
    func relocateProjectScript(_ role: ScriptRole, from source: URL, mode: SourceMode) {
        guard let component = scopedProjectComponent,
              component.scripts.contains(where: { $0.role == role }) else { return }
        clearPendingBundle(.script(role: role))
        let storedPath: String
        switch mode {
        case .absolute:
            storedPath = source.path
        case .relative:
            storedPath = PathModeResolver.relativePath(from: source, relativeTo: url)
        case .bundled:
            storedPath = "Components/\(component.name)/Scripts/\(role.rawValue)"
        }
        updateSchema { schema in
            schema.updateScript(toComponent: component.name, role: role,
                                mode: mode, path: storedPath)
        }
        if mode == .bundled {
            recordPendingBundle(PendingBundle(
                target: .script(role: role), source: source, bundledPath: storedPath))
        }
    }

    /// Registers picked files under a destination. A directory is one
    /// item; the stager copies it whole. Owner/group/permissions are
    /// captured from the source at add time.
    func addProjectPayloadItems(_ sources: [URL], destination: String, mode: SourceMode) {
        guard let component = scopedProjectComponent else { return }
        for source in sources {
            let itemDestination = destination == "/"
                ? "/\(source.lastPathComponent)"
                : destination.hasSuffix("/")
                    ? "\(destination)\(source.lastPathComponent)"
                    : "\(destination)/\(source.lastPathComponent)"
            let attributes = try? FileManager.default.attributesOfItem(atPath: source.path)
            let owner = attributes?[FileAttributeKey(rawValue: "owner")] as? NSNumber
            let group = attributes?[FileAttributeKey(rawValue: "group")] as? NSNumber
            let octal = attributes?[.posixPermissions] as? NSNumber
            let storedPath: String
            switch mode {
            case .absolute:
                storedPath = source.path
            case .relative:
                storedPath = PathModeResolver.relativePath(from: source, relativeTo: url)
            case .bundled:
                // Copy is staged for save(); the stored path is
                // computed now, the file lands on Save.
                storedPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(itemDestination))"
            }
            updateSchema { schema in
                schema.appendPayloadItem(toComponent: component.name,
                                         HoneyPayloadItem(
                                            destination: itemDestination,
                                            sourceMode: mode, path: storedPath,
                                            owner: owner?.stringValue,
                                            group: group?.stringValue,
                                            permissions: octal.map {
                                                String($0.intValue, radix: 8)
                                            }))
            }
            if mode == .bundled {
                recordPendingBundle(PendingBundle(
                    target: .payloadItem(destination: itemDestination),
                    source: source, bundledPath: storedPath))
            }
        }
    }

    func removeProjectScript(_ role: ScriptRole) {
        guard let component = scopedProjectComponent else { return }
        clearPendingBundle(.script(role: role))
        updateSchema { $0.removeScript(toComponent: component.name, role: role) }
    }

    /// After a file is picked, asks how it is added: absolute,
    /// relative to the project, or bundled into the project. Nil on
    /// Cancel. Every add flow asks this second, never defaults.
    func askSourceMode() -> SourceMode? {
        let alert = NSAlert()
        alert.messageText = "How should this file be added?"
        alert.informativeText = "Absolute keeps the picked path as-is. Relative stores it against the .honeypkg bundle. Bundle copies the file into the project."
        alert.addButton(withTitle: "Absolute")
        alert.addButton(withTitle: "Relative to project")
        alert.addButton(withTitle: "Bundle into project")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal().rawValue {
        case 1000: return .absolute
        case 1001: return .relative
        case 1002: return .bundled
        default: return nil
        }
    }

    /// Open panel for adding payload files: files and directories,
    /// multiple selection, with a destination field. The destination
    /// defaults to the tree node the user selected; after picking,
    /// the mode is asked.
    func pickPayloadSources(defaultDestination: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = "Add files or folders to the payload."
        let destinationField = NSTextField()
        destinationField.stringValue = defaultDestination
        destinationField.frame = NSRect(x: 0, y: 0, width: 420, height: 22)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 30))
        accessory.addSubview(destinationField)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let mode = askSourceMode() else { return }
        let destination = destinationField.stringValue.isEmpty
            ? "/" : destinationField.stringValue
        addProjectPayloadItems(panel.urls, destination: destination, mode: mode)
    }

    /// Open panel for picking one script file for a role; after
    /// picking, the mode is asked.
    func pickScript(_ role: ScriptRole) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.message = "Choose a script file for \(role.rawValue)."
        guard panel.runModal() == .OK, let source = panel.url,
              let mode = askSourceMode() else { return }
        addProjectScript(role, from: source, mode: mode)
    }

    /// Re-pick one script's source file; after picking, the mode is asked.
    func pickScriptSource(_ role: ScriptRole) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.message = "Choose a replacement file for \(role.rawValue)."
        guard panel.runModal() == .OK, let source = panel.url,
              let mode = askSourceMode() else { return }
        relocateProjectScript(role, from: source, mode: mode)
    }

    /// Open panel for adding helper files to the Scripts directory
    /// (multiple allowed); after picking, the mode is asked once and
    /// applies to every picked file.
    func pickHelperFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.prompt = "Add"
        panel.message = "Choose files to add to the Scripts directory."
        guard panel.runModal() == .OK, !panel.urls.isEmpty,
              let mode = askSourceMode() else { return }
        for source in panel.urls {
            addProjectHelper(from: source, mode: mode)
        }
    }

    /// Registers a picked helper file under the `.helper` role,
    /// keeping its file name. Bundle mode stores the bundled path
    /// and stages the copy for `save()`.
    func addProjectHelper(from source: URL, mode: SourceMode) {
        guard let component = scopedProjectComponent else { return }
        let storedPath: String
        switch mode {
        case .absolute:
            storedPath = source.path
        case .relative:
            storedPath = PathModeResolver.relativePath(from: source, relativeTo: url)
        case .bundled:
            storedPath = "Components/\(component.name)/Scripts/\(source.lastPathComponent)"
        }
        updateSchema { schema in
            schema.appendScript(toComponent: component.name,
                                HoneyScriptItem(role: .helper, sourceMode: mode,
                                                path: storedPath))
        }
        if mode == .bundled {
            recordPendingBundle(PendingBundle(
                target: .helper(name: source.lastPathComponent),
                source: source, bundledPath: storedPath))
        }
    }

    /// Removes one helper entry, matched by its stored path.
    func removeProjectHelper(named name: String) {
        guard let entry = helperEntry(named: name),
              let component = scopedProjectComponent else { return }
        clearPendingBundle(.helper(name: name))
        updateSchema { $0.removeScript(toComponent: component.name, path: entry.path) }
    }

    /// Helper (`.helper`-role) script entries of the scoped component.
    var helperEntries: [HoneyScriptItem] {
        scopedProjectComponent?.scripts.filter { $0.role == .helper } ?? []
    }

    /// The helper entry whose file name matches, or nil.
    func helperEntry(named name: String) -> HoneyScriptItem? {
        helperEntries.first {
            URL(fileURLWithPath: $0.path).lastPathComponent == name
        }
    }

    /// A helper file's URL, resolved through its stored source mode.
    /// A pending bundle still lives at its original source until Save.
    func helperURL(_ name: String) -> URL? {
        guard let entry = helperEntry(named: name) else { return nil }
        if let pending = pendingSource(helperName: name) { return pending }
        return PathModeResolver.resolve(mode: entry.sourceMode, path: entry.path,
                                        projectURL: url)
    }

    func helperText(_ name: String) -> String? {
        guard let fileURL = helperURL(name),
              FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }

    func helperSize(_ name: String) -> Int64? {
        guard let fileURL = helperURL(name),
              let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    func removeProjectPayloadItem(destination: String) {
        guard let component = scopedProjectComponent else { return }
        clearPendingBundle(.payloadItem(destination: destination))
        updateSchema { $0.removePayloadItem(toComponent: component.name,
                                            destination: destination) }
    }

    /// "Add Folder…": prompts for a folder name under the selected
    /// destination and records it as an empty install path.
    func promptAddFolder(parentDestination: String) {
        guard let component = scopedProjectComponent else { return }
        let alert = NSAlert()
        alert.messageText = "New Empty Folder"
        alert.informativeText =
            "Create an empty install path under \(parentDestination). "
            + "The folder will be made at build time, ready for files to be added later."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        field.placeholderString = "Folder name"
        field.isEditable = true
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal().rawValue == 1000 else { return }
        let name = field.stringValue.trimmingCharacters(
            in: CharacterSet(charactersIn: " /\t\n\r"))
        guard !name.isEmpty, !name.contains("/") else { return }
        let destination = parentDestination.hasSuffix("/")
            ? parentDestination + name
            : parentDestination + "/" + name
        updateSchema { $0.addFolder(toComponent: component.name,
                                    destination: destination) }
    }

    func removeProjectFolder(destination: String) {
        guard let component = scopedProjectComponent else { return }
        updateSchema { $0.removeFolder(toComponent: component.name,
                                       destination: destination) }
    }

    /// Drag placement: re-plans one payload item's destination.
    /// Sources are untouched; selection follows the item.
    func movePayloadItem(destination: String, to newDestination: String) {
        guard let component = scopedProjectComponent,
              destination != newDestination else { return }
        let newBundledPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(newDestination))"
        if let pending = pendingSource(payloadDestination: destination) {
            // Re-key the staged bundle and keep the schema's stored
            // path in lockstep with the copy that lands at Save —
            // otherwise the view resolves the old bundled path.
            clearPendingBundle(.payloadItem(destination: destination))
            recordPendingBundle(PendingBundle(
                target: .payloadItem(destination: newDestination),
                source: pending, bundledPath: newBundledPath))
            updateSchema { schema in
                schema.updatePayloadItem(toComponent: component.name,
                                         destination: destination,
                                         mode: .bundled, path: newBundledPath)
            }
        } else if let item = component.payloadItems.first(
                    where: { $0.destination == destination }),
                  item.sourceMode == .bundled {
            // Saved bundle: move the physical copy so the stored
            // path keeps mirroring the destination.
            let oldPath = url.appendingPathComponent(item.path)
            let newPath = url.appendingPathComponent(newBundledPath)
            if FileManager.default.fileExists(atPath: oldPath.path) {
                try? FileManager.default.createDirectory(
                    at: newPath.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: newPath)
                try? FileManager.default.moveItem(at: oldPath, to: newPath)
            }
            updateSchema { schema in
                schema.updatePayloadItem(toComponent: component.name,
                                         destination: destination,
                                         mode: .bundled, path: newBundledPath)
            }
        }
        updateSchema { $0.movePayloadItem(toComponent: component.name,
                                         from: destination, to: newDestination) }
        payloadSelection = newDestination
    }

    /// Drag placement: re-plans a user folder and everything
    /// beneath it. Selection follows the folder.
    func moveFolder(destination: String, to newDestination: String) {
        guard let component = scopedProjectComponent,
              destination != newDestination else { return }
        let prefix = destination.hasSuffix("/") ? destination : destination + "/"
        // Every bundled item beneath the folder keeps its stored
        // path in lockstep with its new destination: pending
        // bundles re-key and update the schema path; saved bundles
        // move their physical copy and update the schema path.
        var pathUpdates: [(oldDestination: String, newBundledPath: String)] = []
        for bundle in pendingBundles {
            guard case .payloadItem(let oldDestination) = bundle.target,
                  oldDestination.hasPrefix(prefix) else { continue }
            let newItemDestination = newDestination.hasSuffix("/")
                ? newDestination + String(oldDestination.dropFirst(prefix.count))
                : newDestination + "/" + String(oldDestination.dropFirst(prefix.count))
            let newBundledPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(newItemDestination))"
            clearPendingBundle(bundle.target)
            recordPendingBundle(PendingBundle(
                target: .payloadItem(destination: newItemDestination),
                source: bundle.source, bundledPath: newBundledPath))
            pathUpdates.append((oldDestination, newBundledPath))
        }
        for item in component.payloadItems
            where item.sourceMode == .bundled
                && item.destination.hasPrefix(prefix)
                && !isPendingBundle(payloadDestination: item.destination) {
            let newItemDestination = newDestination.hasSuffix("/")
                ? newDestination + String(item.destination.dropFirst(prefix.count))
                : newDestination + "/" + String(item.destination.dropFirst(prefix.count))
            let newBundledPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(newItemDestination))"
            let oldPath = url.appendingPathComponent(item.path)
            let newPath = url.appendingPathComponent(newBundledPath)
            if FileManager.default.fileExists(atPath: oldPath.path) {
                try? FileManager.default.createDirectory(
                    at: newPath.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: newPath)
                try? FileManager.default.moveItem(at: oldPath, to: newPath)
            }
            pathUpdates.append((item.destination, newBundledPath))
        }
        if !pathUpdates.isEmpty {
            updateSchema { schema in
                for update in pathUpdates {
                    schema.updatePayloadItem(toComponent: component.name,
                                             destination: update.oldDestination,
                                             mode: .bundled,
                                             path: update.newBundledPath)
                }
            }
        }
        updateSchema { $0.moveFolder(toComponent: component.name,
                                     from: destination, to: newDestination) }
        payloadSelection = newDestination
    }

    /// Relocate…: pick a replacement file, then ask absolute /
    /// relative / bundle — same two steps as adding.
    func pickPayloadReplacement(destination: String) {
        guard scopedProjectComponent != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = "Choose a replacement file for \(destination)."
        guard panel.runModal() == .OK, let source = panel.url,
              let mode = askSourceMode() else { return }
        relocateProjectPayloadItem(destination: destination, from: source, mode: mode)
    }

    /// Re-points one payload item at a picked file under the chosen mode.
    /// A re-pick supersedes any staged bundle for the destination.
    func relocateProjectPayloadItem(destination: String, from fileURL: URL,
                                   mode: SourceMode) {
        guard let component = scopedProjectComponent else { return }
        clearPendingBundle(.payloadItem(destination: destination))
        let storedPath: String
        switch mode {
        case .absolute:
            storedPath = fileURL.path
        case .relative:
            storedPath = PathModeResolver.relativePath(from: fileURL, relativeTo: url)
        case .bundled:
            storedPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(destination))"
        }
        updateSchema { schema in
            schema.updatePayloadItem(toComponent: component.name, destination: destination,
                                     mode: mode, path: storedPath)
        }
        if mode == .bundled {
            recordPendingBundle(PendingBundle(
                target: .payloadItem(destination: destination),
                source: fileURL, bundledPath: storedPath))
        }
    }

    /// Live facts about a payload item's source file, read from disk
    /// at render time — size, dates, ownership, and POSIX mode.
    struct PayloadSourceFacts {
        var resolvedURL: URL
        var exists: Bool
        var isDirectory: Bool
        var isSymlink: Bool
        var size: Int64?
        var modifiedAt: Date?
        var ownerID: UInt32?
        var groupID: UInt32?
        var posixPermissions: Int?
        var ownerName: String?
        var groupName: String?
    }

    /// Resolves an item's stored source and reads its attributes.
    func payloadSourceFacts(for item: HoneyPayloadItem) -> PayloadSourceFacts {
        // A pending bundle still lives at its original source.
        // Standardize so relative `..` paths resolve before Finder
        // reveal and attribute reads.
        let resolved = (pendingSource(payloadDestination: item.destination)
            ?? PathModeResolver.resolve(mode: item.sourceMode,
                                        path: item.path, projectURL: url))
            .standardized
        var facts = PayloadSourceFacts(resolvedURL: resolved,
                                       exists: false, isDirectory: false,
                                       isSymlink: false, size: nil,
                                       modifiedAt: nil, ownerID: nil,
                                       groupID: nil, posixPermissions: nil,
                                       ownerName: nil, groupName: nil)
        guard FileManager.default.fileExists(atPath: resolved.path) else { return facts }
        facts.exists = true
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: resolved.path,
                                       isDirectory: &isDirectory)
        facts.isDirectory = isDirectory.boolValue
        if let attributes = try? FileManager.default.attributesOfItem(atPath: resolved.path) {
            facts.isSymlink = (attributes[.type] as? String)
                == FileAttributeType.typeSymbolicLink.rawValue
            if let size = attributes[.size] as? NSNumber {
                facts.size = size.int64Value
            }
            facts.modifiedAt = attributes[.modificationDate] as? Date
            if let perms = attributes[.posixPermissions] as? NSNumber {
                facts.posixPermissions = perms.intValue
            }
            if let owner = attributes[FileAttributeKey(rawValue: "owner")] as? NSNumber {
                facts.ownerID = UInt32(owner.intValue)
                facts.ownerName = Self.ownerName(for: facts.ownerID ?? 0)
            }
            if let group = attributes[FileAttributeKey(rawValue: "group")] as? NSNumber {
                facts.groupID = UInt32(group.intValue)
                facts.groupName = Self.groupName(for: facts.groupID ?? 0)
            }
        }
        return facts
    }

    private static func ownerName(for uid: UInt32) -> String? {
        guard let entry = getpwuid(uid), let name = entry.pointee.pw_name else { return nil }
        return String(cString: name)
    }

    private static func groupName(for gid: UInt32) -> String? {
        guard let entry = getgrgid(gid), let name = entry.pointee.gr_name else { return nil }
        return String(cString: name)
    }

    /// Rewrites one payload item's owner/group/permissions and
    /// "do not modify" flag from the inspector.
    func updatePayloadItemMetadata(destination: String, owner: String?,
                                   group: String?, permissions: String?,
                                   doNotModify: Bool) {
        guard let component = scopedProjectComponent else { return }
        updateSchema { $0.updatePayloadItemMetadata(
            toComponent: component.name, destination: destination,
            owner: owner, group: group, permissions: permissions,
            doNotModify: doNotModify) }
    }

    /// Rewrites one empty folder's owner/group/permissions and
    /// "do not modify" flag from the inspector.
    func updateFolderMetadata(destination: String, owner: String?,
                              group: String?, permissions: String?,
                              doNotModify: Bool) {
        guard let component = scopedProjectComponent else { return }
        updateSchema { $0.updateFolder(
            toComponent: component.name, destination: destination,
            owner: owner, group: group, permissions: permissions,
            doNotModify: doNotModify) }
    }

    /// Switches one payload item's source mode from the inspector.
    /// Switching away from a staged bundle re-stores the pending
    /// source under the new mode without re-picking; a saved bundle
    /// locks the item to bundled and returns true. Otherwise the
    /// file is re-picked, then stored under the new mode. Returns
    /// false when the panel is cancelled.
    @discardableResult
    func changePayloadItemMode(destination: String, mode: SourceMode) -> Bool {
        guard let component = scopedProjectComponent,
              let item = component.payloadItems.first(where: { $0.destination == destination }),
              item.sourceMode != mode else { return true }
        if mode == .bundled {
            return makePayloadItemBundled(destination: destination)
        }
        if item.sourceMode == .bundled {
            guard let pending = pendingSource(payloadDestination: destination) else {
                return true
            }
            clearPendingBundle(.payloadItem(destination: destination))
            let storedPath: String
            switch mode {
            case .absolute:
                storedPath = pending.path
            case .relative:
                storedPath = PathModeResolver.relativePath(from: pending,
                                                            relativeTo: url)
            case .bundled:
                return false
            }
            updateSchema { schema in
                schema.updatePayloadItem(toComponent: component.name,
                                         destination: destination,
                                         mode: mode, path: storedPath)
            }
            return true
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = "Choose the file for \(destination) as \(mode.rawValue)."
        guard panel.runModal() == .OK, let source = panel.url else { return false }
        relocateProjectPayloadItem(destination: destination, from: source, mode: mode)
        return true
    }

    /// Confirmation dialog for a "Make Bundled" action: copy the
    /// current source into the project and store its new path.
    /// Returns true when the user confirms.
    func confirmBundleAction(title: String, informative: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = informative
        alert.addButton(withTitle: "Bundle")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal().rawValue == 1000
    }

    /// Stages a payload item's conversion to `.bundled`: the schema
    /// shows the bundled path and the project is marked dirty, but
    /// the copy lands only when `save()` performs the pending
    /// bundles. False on cancel, missing source, or already bundled.
    @discardableResult
    func makePayloadItemBundled(destination: String) -> Bool {
        guard let component = scopedProjectComponent,
              let item = component.payloadItems.first(where: { $0.destination == destination }),
              item.sourceMode != .bundled else { return false }
        guard confirmBundleAction(
            title: "Bundle \(URL(fileURLWithPath: destination).lastPathComponent)?",
            informative: "The file will be copied into the .honeypkg project on Save, and its source will be stored as a bundled path.") else {
            return false
        }
        let source = PathModeResolver.resolve(mode: item.sourceMode, path: item.path,
                                              projectURL: url)
        guard FileManager.default.fileExists(atPath: source.path) else { return false }
        let storedPath = "Components/\(component.name)/Payload\(HoneyStager.strippedDestination(destination))"
        updateSchema { schema in
            schema.updatePayloadItem(toComponent: component.name, destination: destination,
                                     mode: .bundled, path: storedPath)
        }
        recordPendingBundle(PendingBundle(
            target: .payloadItem(destination: destination),
            source: source, bundledPath: storedPath))
        return true
    }

    /// Re-confirms an already-staged payload bundle: shows the
    /// confirmation dialog again and, on confirm, re-records the
    /// pending copy against the original source. Cancel leaves the
    /// staged bundle untouched.
    @discardableResult
    func reconfirmPendingBundle(destination: String) -> Bool {
        guard let pending = pendingSource(payloadDestination: destination),
              let component = scopedProjectComponent,
              let item = component.payloadItems.first(
                where: { $0.destination == destination }),
              item.sourceMode == .bundled else { return false }
        guard confirmBundleAction(
            title: "Bundle \(URL(fileURLWithPath: destination).lastPathComponent)?",
            informative: "The file is already staged for bundling and will be copied into the .honeypkg project on Save.") else {
            return false
        }
        recordPendingBundle(PendingBundle(
            target: .payloadItem(destination: destination),
            source: pending, bundledPath: item.path))
        return true
    }

    /// Shows an informative note when a saved bundle's "Bundle"
    /// segment is tapped: the file was already copied into the
    /// project on Save and stays bundled.
    func noteAlreadyBundled(destination: String) {
        let alert = NSAlert()
        alert.messageText = "Already bundled"
        alert.informativeText = "\(URL(fileURLWithPath: destination).lastPathComponent) was copied into the .honeypkg project on Save. A saved bundle stays bundled."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Stages one lifecycle script's conversion to `.bundled` under
    /// `Components/<name>/Scripts/<role>`: schema shows the bundled
    /// path and the project is marked dirty, but the copy lands only
    /// when `save()` performs the pending bundles. False on cancel,
    /// missing source, or already bundled.
    @discardableResult
    func makeScriptBundled(_ role: ScriptRole) -> Bool {
        guard let component = scopedProjectComponent,
              let script = component.scripts.first(where: { $0.role == role }),
              script.sourceMode != .bundled else { return false }
        guard confirmBundleAction(
            title: "Bundle \(role.rawValue) script?",
            informative: "The script will be copied into the .honeypkg project on Save, and its source will be stored as a bundled path.") else {
            return false
        }
        let source = PathModeResolver.resolve(mode: script.sourceMode, path: script.path,
                                              projectURL: url)
        guard FileManager.default.fileExists(atPath: source.path) else { return false }
        let storedPath = "Components/\(component.name)/Scripts/\(role.rawValue)"
        updateSchema { schema in
            schema.updateScript(toComponent: component.name, role: role,
                                mode: .bundled, path: storedPath)
        }
        recordPendingBundle(PendingBundle(
            target: .script(role: role), source: source, bundledPath: storedPath))
        return true
    }

    /// Re-stores a lifecycle script under a new absolute/relative mode,
    /// keeping the same source file — no re-pick needed. Bundled is
    /// handled by `makeScriptBundled`. A pending bundle still points
    /// at the original source, so switching away before Save re-stores
    /// from it; a saved bundle locks the script to bundled. Returns
    /// false when the relative path cannot be computed.
    @discardableResult
    func changeScriptMode(_ role: ScriptRole, to mode: SourceMode) -> Bool {
        guard mode != .bundled,
              let component = scopedProjectComponent,
              let script = component.scripts.first(where: { $0.role == role }),
              script.sourceMode != mode else { return true }
        // Switching away from a staged bundle uses the pending
        // source, not the not-yet-copied bundled path.
        let pending = pendingSource(scriptRole: role)
        if script.sourceMode == .bundled, pending == nil { return true }
        let resolved = pending ?? PathModeResolver.resolve(
            mode: script.sourceMode, path: script.path, projectURL: url)
        let newPath: String
        switch mode {
        case .absolute:
            newPath = resolved.path
        case .relative:
            newPath = PathModeResolver.relativePath(from: resolved,
                                                     relativeTo: url)
        case .bundled:
            return false
        }
        clearPendingBundle(.script(role: role))
        updateSchema { schema in
            schema.updateScript(toComponent: component.name, role: role,
                                mode: mode, path: newPath)
        }
        return true
    }

    /// Stages one helper file's conversion to `.bundled` under
    /// `Components/<name>/Scripts/<file name>`: schema shows the
    /// bundled path and the project is marked dirty, but the copy
    /// lands only when `save()` performs the pending bundles.
    /// Matched by its stored path. False on cancel, missing source,
    /// or already bundled.
    @discardableResult
    func makeHelperBundled(named name: String) -> Bool {
        guard let component = scopedProjectComponent,
              let entry = helperEntry(named: name),
              entry.sourceMode != .bundled else { return false }
        guard confirmBundleAction(
            title: "Bundle \(name)?",
            informative: "The file will be copied into the .honeypkg project on Save, and its source will be stored as a bundled path.") else {
            return false
        }
        let source = PathModeResolver.resolve(mode: entry.sourceMode, path: entry.path,
                                              projectURL: url)
        guard FileManager.default.fileExists(atPath: source.path) else { return false }
        let storedPath = "Components/\(component.name)/Scripts/\(name)"
        updateSchema { schema in
            schema.updateScript(toComponent: component.name, path: entry.path,
                                mode: .bundled, newPath: storedPath)
        }
        recordPendingBundle(PendingBundle(
            target: .helper(name: name), source: source, bundledPath: storedPath))
        return true
    }

    /// The stored source mode of one helper entry, or nil.
    func helperMode(named name: String) -> SourceMode? {
        helperEntry(named: name)?.sourceMode
    }

    /// The schema entry for one lifecycle role of the scoped component.
    func scriptEntry(for role: ScriptRole) -> HoneyScriptItem? {
        scopedProjectComponent?.scripts.first { $0.role == role }
    }

    // MARK: - Build (WP4)

    /// Chronological activity log of the current/last build run (§3).
    private(set) var buildLog: [BuildLogEntry] = []
    private(set) var isBuilding = false
    private(set) var lastBuildSummary: HoneyBuilder.BuildSummary?
    /// Signing/notarization settings for the next build; the Signing
    /// pane (WP5) owns the picker, the Build card only consumes them.
    var buildOptions = BuildOptions()

    // MARK: - Receipts (WP6)

    /// Receipts found for this package's components, read through
    /// `pkgutil --pkg-info-plist` on window open and on Refresh
    /// (§9). The Installer writes them at install time only, so
    /// freshness is "as of" `receiptsAsOf`.
    private(set) var receipts: [ReceiptInfo] = []
    private(set) var receiptsAsOf: Date?

    func refreshReceipts() {
        let identifiers: [String]
        if schema != nil {
            identifiers = projectComponents.map(\.identifier)
        } else {
            identifiers = (document?.components ?? []).compactMap {
                $0.packageInfo?.identifier
            }
        }
        receipts = HoneyReceipts.refresh(identifiers: identifiers,
                                         runner: ProcessRunner())
            .filter { !$0.identifier.isEmpty }
        receiptsAsOf = Date()
    }

    // MARK: - Signing (WP5)

    /// Valid `security find-identity -v` identities for the picker.
    private(set) var signingIdentities: [SigningIdentity] = []
    /// Last `notarytool history` check for `buildOptions.keychainProfile`
    /// (nil = not validated yet). Profiles are typed by name — the
    /// keychain never enumerates them.
    private(set) var notaryProfileValid: Bool?

    /// Mutate the build options and persist them into the schema
    /// (in memory; written on Save).
    func updateBuildOptions(_ mutate: (inout BuildOptions) -> Void) {
        mutate(&buildOptions)
        updateSchema { $0.setStoredBuildOptions(buildOptions) }
    }

    /// Populate `signingIdentities` from the keychain. Called on
    /// editable-project load and after storing a profile; synchronous
    /// (the call is fast).
    func refreshSigning() {
        guard isEditable else { return }
        signingIdentities = (try? HoneySigning.listIdentities(
            runner: ProcessRunner())) ?? []
    }

    func selectSigningIdentity(_ identity: SigningIdentity?) {
        // Only installer identities can sign a package; a stale
        // non-installer pick falls back to unsigned.
        updateBuildOptions {
            $0.signingIdentity = (identity?.isInstaller ?? true)
                ? identity?.displayName : nil
            // DMGs are signed with codesign, which needs an
            // Application identity — auto-pick the same-team one
            // when no DMG identity is set yet.
            if $0.applicationIdentity == nil, let identity,
               identity.isInstaller, !identity.teamId.isEmpty,
               let match = signingIdentities.first(where: {
                   $0.isApplication && $0.teamId == identity.teamId
               }) {
                $0.applicationIdentity = match.displayName
            }
        }
    }

    /// Pick the Application identity used to `codesign` the DMG in
    /// Build and Bundle. Only application identities sign code.
    func selectApplicationIdentity(_ identity: SigningIdentity?) {
        updateBuildOptions {
            $0.applicationIdentity = (identity?.isApplication ?? true)
                ? identity?.displayName : nil
        }
    }

    func selectNotaryProfile(_ name: String?) {
        updateBuildOptions {
            $0.keychainProfile = name
            // Picking a profile implies notarization; the build gates
            // on both the toggle and the profile.
            if name != nil { $0.notarize = true }
        }
        notaryProfileValid = nil
    }

    private(set) var purgeResult: String?

    /// Purge old policy-scan cache entries (`spctl --purge`,
    /// macOS 27). Runs via `sudo -A` so the password prompt stays
    /// with sudo.
    func purgePolicyCache() {
        do {
            let result = try ProcessRunner().run(
                executable: HoneyBuilder.sudo,
                arguments: ["-A", HoneyBuilder.spctl] +
                    HoneyBuilder.spctlPurgeArguments(),
                timeout: .seconds(30))
            purgeResult = result.succeeded
                ? "Policy cache purged."
                : "Purge failed (exit \(result.exitCode))."
        } catch {
            purgeResult = "Purge failed: \(error.localizedDescription)"
        }
    }

    /// Probe the named profile with `notarytool history`.
    func validateNotaryProfile() {
        guard let name = buildOptions.keychainProfile,
              !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            notaryProfileValid = nil
            return
        }
        notaryProfileValid = HoneySigning.validateProfile(
            name, runner: ProcessRunner())
    }

    /// Store an Apple ID + app-specific password profile (§6.4).
    /// Returns the process result so the sheet can report success.
    func storeAppleIDProfile(profile: String, appleId: String,
                             team: String, password: String) -> ProcessResult? {
        guard let result = try? HoneySigning.storeAppleIDProfile(
            profile: profile, appleId: appleId, team: team,
            password: password, runner: ProcessRunner()),
              result.succeeded else { return nil }
        refreshSigning()
        updateBuildOptions {
            $0.keychainProfile = profile
            $0.notarize = true
        }
        validateNotaryProfile()
        return result
    }

    /// Store an App Store Connect API key profile (§6.4).
    func storeAPIKeyProfile(profile: String, keyId: String,
                            issuer: String, keyURL: URL) -> ProcessResult? {
        guard let result = try? HoneySigning.storeAPIKeyProfile(
            profile: profile, keyId: keyId, issuer: issuer,
            keyURL: keyURL, runner: ProcessRunner()),
              result.succeeded else { return nil }
        refreshSigning()
        updateBuildOptions {
            $0.keychainProfile = profile
            $0.notarize = true
        }
        validateNotaryProfile()
        return result
    }

    @ObservationIgnored private var buildCancelBox = BuildCancelBox()
    @ObservationIgnored private var buildTask: Task<Void, Never>?

    private final class BuildCancelBox: @unchecked Sendable {
        var cancelled = false
    }

    private func appendBuildLog(_ entry: BuildLogEntry) {
        // A step's outcome replaces its own `.running` entry rather
        // than doubling the row.
        if let index = buildLog.lastIndex(where: {
            $0.title == entry.title && $0.status == .running
        }) {
            buildLog[index] = entry
        } else {
            buildLog.append(entry)
        }
    }

    func cancelBuild() {
        buildCancelBox.cancelled = true
    }

    private func pickBuildOutput(extension ext: String,
                                 message: String, prompt: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(displayName).\(ext)"
        panel.message = message
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func beginBuild(
        _ body: @escaping (BuildCancelBox) async throws -> HoneyBuilder.BuildSummary
    ) {
        let box = BuildCancelBox()
        buildCancelBox = box
        isBuilding = true
        buildLog = []
        buildTask = Task { [self] in
            defer { isBuilding = false; buildTask = nil }
            do {
                let summary = try await body(box)
                lastBuildSummary = summary
                appendBuildLog(BuildLogEntry(title: "Build complete",
                                             status: .succeeded,
                                             detail: summary.outputURL.path))
            } catch {
                appendBuildLog(BuildLogEntry(title: "Build failed",
                                             status: .failed, detail: "\(error)"))
            }
        }
    }

    /// Build the project into a `.pkg` at a save-panel destination.
    func startBuild() {
        guard let schema, !isBuilding else { return }
        guard promptSaveIfDirty(action: "building") else { return }
        guard let output = pickBuildOutput(extension: "pkg",
                                           message: "Choose where to save the built package.",
                                           prompt: "Build") else { return }
        beginBuild { box in
            try await HoneyBuilder.build(
                schema: schema, projectURL: self.url, outputURL: output,
                options: self.buildOptions, runner: ProcessRunner(),
                shouldCancel: { box.cancelled },
                onStep: { self.appendBuildLog($0) })
        }
    }

    /// Build, then wrap the `.pkg` in a UDZO `.dmg` (§6.1 #2).
    func startBuildAndBundle() {
        guard let schema, !isBuilding else { return }
        guard promptSaveIfDirty(action: "building") else { return }
        guard let dmg = pickBuildOutput(extension: "dmg",
                                        message: "Choose where to save the built DMG.",
                                        prompt: "Build and Bundle .DMG") else { return }
        beginBuild { box in
            try await HoneyBuilder.buildAndBundle(
                schema: schema, projectURL: self.url, dmgURL: dmg,
                options: self.buildOptions, runner: ProcessRunner(),
                shouldCancel: { box.cancelled },
                onStep: { self.appendBuildLog($0) })
        }
    }

    /// Share as .zip (§6.1 #3): prompt bundle vs. keep-as-is, then a
    /// temp copy, ditto zip, and the native save picker for the zip.
    func shareAsZip() {
        guard let schema, !isBuilding else { return }
        guard promptSaveIfDirty(action: "sharing") else { return }
        let alert = NSAlert()
        alert.messageText = "Share as .zip"
        alert.informativeText = "Bundle everything first into a self-contained copy, or keep the project's relative and absolute links as they are?"
        alert.addButton(withTitle: "Bundle Everything")
        alert.addButton(withTitle: "Keep Links As-Is")
        alert.addButton(withTitle: "Cancel")
        let bundle: Bool
        switch alert.runModal().rawValue {
        case 1000: bundle = true
        case 1001: bundle = false
        default: return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(displayName).honeypkg.zip"
        panel.message = "Choose where to save the shared zip."
        panel.prompt = "Share"
        guard panel.runModal() == .OK, let zipURL = panel.url else { return }

        isBuilding = true
        buildLog = []
        buildTask = Task { [self] in
            defer { isBuilding = false; buildTask = nil }
            do {
                let copy = try HoneyProjectExporter.shareCopy(
                    from: url, schema: schema, bundleLinks: bundle)
                defer { try? FileManager.default.removeItem(
                    at: copy.deletingLastPathComponent()) }
                appendBuildLog(BuildLogEntry(
                    title: bundle ? "Bundled share copy" : "Share copy",
                    status: .succeeded, detail: copy.path))
                let result = try HoneyProjectExporter.zipShare(
                    copy, to: zipURL, runner: ProcessRunner())
                appendBuildLog(BuildLogEntry(
                    title: "Zip with ditto",
                    command: HoneyBuilder.commandLine(
                        executable: HoneyBuilder.ditto,
                        arguments: HoneyBuilder.dittoZipArguments(
                            sourceURL: copy, zipURL: zipURL)),
                    status: result.succeeded ? .succeeded : .failed,
                    detail: result.errorText.isEmpty ? nil
                        : result.errorText.trimmingCharacters(
                            in: .whitespacesAndNewlines)))
            } catch {
                appendBuildLog(BuildLogEntry(title: "Share failed",
                                             status: .failed, detail: "\(error)"))
            }
        }
    }


    // MARK: - Scripts

    var scriptNames: [String] {
        if let scopedComponent { return scopedComponent.scriptNames }
        return scopedProjectComponent?.scripts.map(\.role.rawValue) ?? []
    }

    func scriptText(_ name: String) -> String? {
        if let component = scopedComponent {
            return try? String(contentsOf: component.scriptURL(name), encoding: .utf8)
        }
        guard let role = ScriptRole(rawValue: name) else { return nil }
        return projectScriptText(role)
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
    var generalNotices: [PkgNotice] { [] }

    /// Install receipts narrowed to the visible component; the
    /// product-level view sees every receipt.
    var generalReceipts: [PkgInstallReceipt] { [] }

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
    /// Projects have no expansion to scan; nothing to gather.
    func loadEnrichmentIfNeeded() {}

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
        NSWorkspace.shared.activateFileViewerSelecting([fileURL.standardized])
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

