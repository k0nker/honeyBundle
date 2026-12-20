import SwiftUI
import AppKit
import ArchiveKit

/// The archive explore window (§1.2). Finder-like browser: folder outline
/// in the sidebar, entries in a detail table, status bar at the bottom.
/// Supports editing: drag to reorganize, drop from Finder to add, export
/// entries via the context menu, plus staged saves (Replace / Save As).
struct ExploreView: View {
    @State private var model: ExploreModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

    init(url: URL) {
        _model = State(initialValue: ExploreModel(url: url))
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            // The status-bar inset belongs on the detail pane: attached to the
            // outer split view it never reserved space inside the Table, so
            // the last row scrolled underneath the bar.
            detail
                .safeAreaInset(edge: .bottom) {
                    statusBar
                }
                // The split view draws no visible divider on this OS version,
                // so paint a seam along the detail pane's leading edge. A
                // bare Divider() would orient horizontally inside the overlay,
                // so draw an explicit vertical hairline instead.
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.22))
                        .frame(width: 1)
                        .allowsHitTesting(false)
                }
        }
        // The title stays the same length whether or not there are pending
        // changes: appending "— Edited" here widened the title and made the
        // trailing toolbar buttons visibly jump during re-layout. The Save
        // button's enabled state already signals dirty-ness.
        .navigationTitle(model.url.lastPathComponent)
        .toolbar(removing: .sidebarToggle)
        .background(
            NativeSplitToolbarInstaller(
                model: model,
                columnVisibility: $columnVisibility,
                onExtract: {
                    ExtractWindowManager.shared.open(
                        session: ExtractSession(archives: [model.url]),
                        title: "Extract — \(model.url.lastPathComponent)")
                },
                onNewFolder: presentNewFolder,
                onAddFiles: addFilesFromPanel,
                onExport: {
                    if let node = model.node(forPath: model.selectedFolderPath) {
                        presentExport(for: node)
                    }
                },
                onSave: { Task { await presentSave() } },
                onReload: { Task { await reload() } })
        )
        .task { await model.load() }
    }

    // MARK: - Add / create flows

    /// Prompts for a folder name and stages the new folder inside the
    /// currently selected folder, then jumps into it so the (empty) result
    /// is obvious.
    @MainActor
    private func presentNewFolder() {
        let alert = NSAlert()
        alert.messageText = "New Folder"
        alert.informativeText = "Name for the new folder. Duplicate names get a number."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = "New Folder"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let created = model.createFolder(in: model.selectedFolderPath,
                                            named: field.stringValue) {
            model.selectedFolderPath = created
        }
    }

    /// Open panel for adding existing files or folders to the current folder.
    @MainActor
    private func addFilesFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.canCreateDirectories = true
        panel.message = "Choose files or folders to add to the archive"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        model.addDroppedFiles(urls: panel.urls,
                              intoFolder: model.selectedFolderPath)
    }

    // MARK: - Save / reload flows

    /// Offers Replace-current vs Save-As when there are pending changes.
    @MainActor
    private func presentSave() async {
        guard model.hasChanges else { return }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(model.url.lastPathComponent)”"
        alert.informativeText = "Replace the original archive, or write the result to a new file?"
        alert.addButton(withTitle: "Save As…")   // default — non-destructive
        alert.addButton(withTitle: "Replace Original")
        let cancel = alert.addButton(withTitle: "Cancel")
        alert.buttons[1].hasDestructiveAction = true
        cancel.hasDestructiveAction = false

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            await saveAsNewFile()
        case .alertSecondButtonReturn:
            await model.save(destination: nil)
            reportSaveFailureIfNeeded()
        default:
            break
        }
    }

    @MainActor
    private func saveAsNewFile() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = model.url.lastPathComponent
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let chosen = panel.url else { return }
            Task { @MainActor in
                // The save panel itself shows the system "Replace?"
                // confirmation when the destination exists, so no second
                // custom prompt is raised here.
                let target = chosen
                let originalURL = self.model.url
                let savedURL = await self.model.save(destination: target)
                self.reportSaveFailureIfNeeded()
                // The window follows the edits: switch this window over to
                // the newly-saved archive and retire the old one.
                if let savedURL {
                    ExploreWindowManager.shared.open(url: savedURL)
                    ExploreWindowManager.shared.close(url: originalURL)
                }
            }
        }
    }

    @MainActor
    private func reportSaveFailureIfNeeded() {
        guard case .failed(let message) = model.savePhase else { return }
        let alert = NSAlert()
        alert.messageText = "Could not save"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @MainActor
    private func reload() async {
        if model.hasChanges {
            let alert = NSAlert()
            alert.messageText = "Discard unsaved changes?"
            alert.informativeText = "Reloading re-reads the archive from disk and throws away your pending changes."
            alert.addButton(withTitle: "Discard & Reload")
            let cancel = alert.addButton(withTitle: "Cancel")
            alert.buttons[0].hasDestructiveAction = true
            cancel.hasDestructiveAction = false
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        await model.discardChanges()
    }

    // MARK: - Sidebar

    @ViewBuilder
    private var sidebar: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("Reading archive…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message, _):
            errorBody(message)
        case .loaded:
            if let root = model.rootNode {
                List(selection: $model.selectedFolderPath) {
                    OutlineGroup([root], children: \.childFoldersOptional) { node in
                        // A bare Label baseline-aligns the title against the
                        // icon in sidebar rows, making the text sit high; an
                        // explicitly centered HStack keeps icon and name on
                        // the same vertical midline.
                        HStack(spacing: 6) {
                            Image(systemName: node.path.isEmpty ? "archivebox" : "folder")
                                .foregroundStyle(.secondary)
                            Text(node.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .tag(node.path)
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch model.state {
        case .idle, .loading:
            Text(" ")
        case .failed(let message, let missingTool):
            errorBody(message, missingTool: missingTool)
        case .loaded:
            VStack(spacing: 0) {
                if model.isReadOnly {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                        Text("RAR archives open read-only — zimZip can browse and extract them, but never writes RAR.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.quaternary.opacity(0.5))
                }
                detailList
            }
                .onChange(of: model.selectedFolderPath) {
                    model.selectedEntryIDs = []
                    model.expandedFolderPaths = []
                }
        }
    }

    private var detailList: some View {
        // The list is a native AppKit NSTableView (see `ExploreTableView`):
        // drag initiation, drop handling, and the insertion-line drop
        // indicator all live in AppKit, so drags never race SwiftUI's
        // selection or gesture machinery.
        let rows = model.visibleRows
        return ZStack {
            ExploreTableView(model: model,
                             rows: rows,
                             currentFolder: model.selectedFolderPath,
                             onRename: { presentRename(for: $0) },
                             onDelete: { presentDelete(for: $0) },
                             onExport: { presentExport(for: $0) })
            if rows.isEmpty {
                Text("This folder is empty.")
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Writes one entry out to a folder chosen by the user (the replacement
    /// for dragging entries out to Finder, which a proxy-only drag payload
    /// cannot serve). Pending renames resolve to the on-disk path and the
    /// result is relabeled; unsaved additions copy their source file.
    @MainActor
    private func presentExport(for node: ArchiveTreeNode) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder to export “\(node.name)” into"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let entryPath = node.path
        let onDiskPath = model.onDiskPath(for: entryPath)
        let unsavedSource = model.unsavedSourceURL(for: entryPath)
        let newFolder = model.isUnsavedNewFolder(entryPath)
        let archivePath = model.url.path

        Task {
            do {
                let produced = try await EntryExporter.export(
                    entryPath: entryPath,
                    onDiskEntryPath: onDiskPath,
                    unsavedSourceURL: unsavedSource,
                    stagesEmptyFolder: newFolder,
                    archivePath: archivePath,
                    to: destination)
                await MainActor.run {
                    NSWorkspace.shared.activateFileViewerSelecting([produced])
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Could not export “\(node.name)”"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }

    /// Rename prompt; commits through the model so the toolbar Save button
    /// is the thing that writes the change to disk.
    private func presentRename(for node: ArchiveTreeNode) {
        let alert = NSAlert()
        alert.messageText = "Rename"
        alert.informativeText = "Enter a new name for “\(node.name)”."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = node.name
        field.placeholderString = "New name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != node.name else { return }
        // Compute the new full path by swapping the final component.
        let parent: String
        if let slash = node.path.lastIndex(of: "/") {
            parent = String(node.path[..<slash])
        } else {
            parent = ""
        }
        let newPath = parent.isEmpty ? newName : parent + "/" + newName
        model.renameEntry(path: node.path, to: newPath)
    }

    /// Delete confirmation for the selected entries.
    private func presentDelete(for nodes: [ArchiveTreeNode]) {
        let alert = NSAlert()
        alert.messageText = nodes.count == 1
            ? "Delete “\(nodes[0].name)”?"
            : "Delete \(nodes.count) items?"
        alert.informativeText = "The items are removed from the archive when you save."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.removeEntries(paths: nodes.map(\.path))
    }

    @ViewBuilder
    private func errorBody(_ message: String, missingTool: Bool = false) -> some View {
        VStack(spacing: 12) {
            if missingTool {
                SevenZipMissingBanner {}
                    .padding(.horizontal, 24)
            }
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Try Again") {
                Task { await model.load() }
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Status bar

    @ViewBuilder
    private var statusBar: some View {
        if case .loaded = model.state, let listing = model.listing {
            HStack(spacing: 12) {
                Text(listing.format.displayName)
                Divider().frame(height: 12)
                Text("\(listing.entries.count) entries")
                Divider().frame(height: 12)
                Text("Compressed: \(Self.formatBytes(listing.totalCompressedSize))")
                Divider().frame(height: 12)
                Text("Uncompressed: \(Self.formatBytes(listing.totalUncompressedSize))")
                Divider().frame(height: 12)
                Text("via \(URL(fileURLWithPath: listing.toolPath).lastPathComponent)")
                if listing.hasEncryptedContent {
                    Image(systemName: "lock.fill")
                        .help("Archive contains encrypted entries")
                }
                Spacer()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .zimGlassChrome()
        }
    }

    private static func formatBytes(_ value: Int64) -> String {
        guard value >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

/// Owns the explore window's real AppKit NSToolbar. SwiftUI's bridged
/// ToolbarItem containers can merge in macOS 26/27, while NSToolbar keeps
/// the requested groups as separate native Liquid Glass items.
private struct NativeSplitToolbarInstaller: NSViewRepresentable {
    let model: ExploreModel
    @Binding var columnVisibility: NavigationSplitViewVisibility
    let onExtract: () -> Void
    let onNewFolder: () -> Void
    let onAddFiles: () -> Void
    let onExport: () -> Void
    let onSave: () -> Void
    let onReload: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        context.coordinator.hostView = view
        DispatchQueue.main.async {
            context.coordinator.installToolbarIfNeeded()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.installToolbarIfNeeded()
        context.coordinator.validateItems()
    }

    @MainActor
    final class Coordinator: NSObject, NSToolbarDelegate {
        var parent: NativeSplitToolbarInstaller
        weak var hostView: NSView?
        private weak var installedWindow: NSWindow?
        private var toolbar: NSToolbar?
        private var sidebarItem: NSToolbarItem?
        private var extractItem: NSToolbarItem?
        private var newFolderItem: NSToolbarItem?
        private var addItem: NSToolbarItem?
        private var exportItem: NSToolbarItem?
        private var saveItem: NSToolbarItem?
        private var reloadItem: NSToolbarItem?

        private static let sidebarID =
            NSToolbarItem.Identifier("zim.sidebar")
        private static let extractID =
            NSToolbarItem.Identifier("zim.extract")
        private static let newFolderID =
            NSToolbarItem.Identifier("zim.newFolder")
        private static let addID =
            NSToolbarItem.Identifier("zim.add")
        private static let exportID =
            NSToolbarItem.Identifier("zim.export")
        private static let saveID =
            NSToolbarItem.Identifier("zim.save")
        private static let reloadID =
            NSToolbarItem.Identifier("zim.reload")
        private static let gapOneID =
            NSToolbarItem.Identifier("zim.gap.one")
        private static let gapTwoID =
            NSToolbarItem.Identifier("zim.gap.two")
        private static let gapThreeID =
            NSToolbarItem.Identifier("zim.gap.three")

        init(parent: NativeSplitToolbarInstaller) {
            self.parent = parent
        }

        func installToolbarIfNeeded() {
            guard let window = hostView?.window,
                  window.identifier?.rawValue == "zimzip.explore",
                  window !== installedWindow
            else { return }

            installedWindow = window
            let toolbar = NSToolbar(identifier: "zimZip.NativeExploreToolbar")
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            toolbar.delegate = self
            toolbar.itemIdentifiers = [
                .flexibleSpace,
                Self.sidebarID,
                Self.gapOneID,
                Self.extractID,
                Self.gapTwoID,
                Self.newFolderID,
                Self.addID,
                Self.exportID,
                Self.gapThreeID,
                Self.saveID,
                Self.reloadID
            ]
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            self.toolbar = toolbar
            validateItems()
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [
                .flexibleSpace,
                Self.sidebarID,
                Self.gapOneID,
                Self.extractID,
                Self.gapTwoID,
                Self.newFolderID,
                Self.addID,
                Self.exportID,
                Self.gapThreeID,
                Self.saveID,
                Self.reloadID
            ]
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarDefaultItemIdentifiers(toolbar)
        }

        func toolbar(
            _ toolbar: NSToolbar,
            itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
            willBeInsertedIntoToolbar flag: Bool
        ) -> NSToolbarItem? {
            if itemIdentifier == Self.gapOneID
                || itemIdentifier == Self.gapTwoID
                || itemIdentifier == Self.gapThreeID {
                let gap = NSToolbarItem(itemIdentifier: itemIdentifier)
                let gapView = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
                //gapView.translatesAutoresizingMaskIntoConstraints = false
                //gapView.widthAnchor.constraint(equalToConstant: 10).isActive = true
                gap.view = gapView
                gap.isBordered = false
                gap.visibilityPriority = .low
                return gap
            }

            let item = makeItem(itemIdentifier)
            switch itemIdentifier {
            case Self.sidebarID:
                item.label = "Toggle Sidebar"
                item.isNavigational = true
                item.toolTip = parent.columnVisibility == .detailOnly
                    ? "Show the folder sidebar"
                    : "Hide the folder sidebar"
                item.image = NSImage(
                    systemSymbolName: "sidebar.left",
                    accessibilityDescription: "Toggle Sidebar")
                item.action = #selector(toggleSidebar)
                sidebarItem = item

            case Self.extractID:
                item.label = "Extract"
                item.toolTip = "Extract files from this archive to a folder"
                item.image = NSImage(
                    systemSymbolName: "arrow.down.to.line.compact",
                    accessibilityDescription: "Extract")
                item.action = #selector(extractArchive)
                extractItem = item

            case Self.newFolderID:
                item.label = "New Folder"
                item.toolTip = "Create a new folder in the current folder"
                item.image = NSImage(
                    systemSymbolName: "folder.badge.plus",
                    accessibilityDescription: "New Folder")
                item.action = #selector(newFolder)
                newFolderItem = item

            case Self.addID:
                item.label = "Add"
                item.toolTip = "Add existing files or folders to the archive"
                item.image = NSImage(
                    systemSymbolName: "plus",
                    accessibilityDescription: "Add")
                item.action = #selector(addFiles)
                addItem = item

            case Self.exportID:
                item.label = "Export"
                item.toolTip = "Export the current folder to a folder on disk"
                item.image = NSImage(
                    systemSymbolName: "square.and.arrow.up",
                    accessibilityDescription: "Export")
                item.action = #selector(exportFolder)
                exportItem = item

            case Self.saveID:
                item.label = "Save"
                item.toolTip = parent.model.hasChanges
                    ? "Save your changes to this archive"
                    : "No changes to save"
                item.image = NSImage(
                    systemSymbolName: "square.and.arrow.down",
                    accessibilityDescription: "Save")
                item.action = #selector(saveArchive)
                saveItem = item

            case Self.reloadID:
                item.label = "Reload"
                item.toolTip = parent.model.hasChanges
                    ? "Discard changes and reload the archive"
                    : "Reload the archive listing"
                item.image = NSImage(
                    systemSymbolName: "arrow.clockwise",
                    accessibilityDescription: "Reload")
                item.action = #selector(reloadArchive)
                reloadItem = item

            default:
                return nil
            }
            return item
        }

        private func makeItem(_ identifier: NSToolbarItem.Identifier) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.isBordered = true
            item.target = self
            item.visibilityPriority = .standard
            return item
        }

        func validateItems() {
            let model = parent.model
            newFolderItem?.isEnabled = model.state == .loaded && !model.isReadOnly
            addItem?.isEnabled = model.state == .loaded && !model.isReadOnly
            exportItem?.isEnabled =
                model.state == .loaded && !model.selectedFolderPath.isEmpty
            saveItem?.isEnabled =
                model.hasChanges && model.savePhase != .saving && !model.isReadOnly
            reloadItem?.isEnabled = model.state != .loading

            sidebarItem?.toolTip = parent.columnVisibility == .detailOnly
                ? "Show the folder sidebar"
                : "Hide the folder sidebar"
            newFolderItem?.toolTip = model.isReadOnly
                ? "RAR archives are read-only"
                : "Create a new folder in the current folder"
            addItem?.toolTip = model.isReadOnly
                ? "RAR archives are read-only"
                : "Add existing files or folders to the archive"
            exportItem?.toolTip = model.selectedFolderPath.isEmpty
                ? "Select a folder to export it"
                : "Export the current folder to a folder on disk"
            saveItem?.toolTip = model.hasChanges
                ? "Save your changes to this archive"
                : "No changes to save"
            reloadItem?.toolTip = model.hasChanges
                ? "Discard changes and reload the archive"
                : "Reload the archive listing"
            toolbar?.validateVisibleItems()
        }

        @objc private func toggleSidebar() {
            withAnimation(.snappy) {
                parent.columnVisibility =
                    parent.columnVisibility == .detailOnly ? .all : .detailOnly
            }
        }

        @objc private func extractArchive() { parent.onExtract() }
        @objc private func newFolder() { parent.onNewFolder() }
        @objc private func addFiles() { parent.onAddFiles() }
        @objc private func exportFolder() { parent.onExport() }
        @objc private func saveArchive() { parent.onSave() }
        @objc private func reloadArchive() { parent.onReload() }
    }
}


