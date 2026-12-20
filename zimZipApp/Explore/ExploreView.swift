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
        .toolbar {
            // Replaces the system sidebar toggle so every toolbar icon can
            // carry its own delayed hover tooltip. All buttons sit in the
            // trailing `.primaryAction` area so the archive title keeps the
            // full left side of the title bar.
            ToolbarItem {
                Button {
                    withAnimation(.snappy) {
                        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                    }
                } label: {
                    Label("Toggle Sidebar", systemImage: "sidebar.left")
                }
                .zimTooltip(columnVisibility == .detailOnly
                            ? "Show the folder sidebar"
                            : "Hide the folder sidebar")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button {
                    ExtractWindowManager.shared.open(
                        session: ExtractSession(archives: [model.url]),
                        title: "Extract — \(model.url.lastPathComponent)")
                } label: {
                    Label("Extract…", systemImage: "arrow.down.to.line.compact")
                }
                .zimTooltip("Extract files from this archive to a folder")
            }
            // macOS 26 renders every trailing toolbar item as one merged
            // glass bubble. A fixed ToolbarSpacer between items breaks the
            // run so each functional group gets its own bubble. Apple's own
            // samples declare the spacer WITHOUT an explicit placement when
            // splitting items that share the same trailing slot; passing
            // .primaryAction here made it render as padding inside the
            // single merged pill instead of a group break.
            ToolbarSpacer(.fixed)
            // Editing controls in their own group: create a folder, add
            // existing files/folders from disk, or export the current
            // folder out of the archive.
            ToolbarItemGroup {
                Button {
                    presentNewFolder()
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .disabled(model.state != .loaded || model.isReadOnly)
                .zimTooltip(model.isReadOnly
                            ? "RAR archives are read-only"
                            : "Create a new folder in the current folder")
                Button {
                    addFilesFromPanel()
                } label: {
                    Label("Add…", systemImage: "plus")
                }
                .disabled(model.state != .loaded || model.isReadOnly)
                .zimTooltip(model.isReadOnly
                            ? "RAR archives are read-only"
                            : "Add existing files or folders to the archive")
                Button {
                    if let node = model.node(forPath: model.selectedFolderPath) {
                        presentExport(for: node)
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(model.state != .loaded
                          || model.selectedFolderPath.isEmpty)
                .zimTooltip(model.selectedFolderPath.isEmpty
                            ? "Select a folder to export it"
                            : "Export the current folder to a folder on disk")
            }
            ToolbarSpacer(.fixed)
            // Save + Reload are grouped together (same "file state" function).
            ToolbarItemGroup {
                Button {
                    Task { await presentSave() }
                } label: {
                    // Always keep the Label so the toolbar item's width is
                    // stable; swapping it for a ProgressView resized the
                    // button and made every trailing button jump during the
                    // layout pass. The spinner is overlaid instead.
                    Label("Save", systemImage: "square.and.arrow.down")
                        .overlay {
                            if model.savePhase == .saving {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 14, height: 14)
                            }
                        }
                }
                .disabled(!model.hasChanges || model.savePhase == .saving
                          || model.isReadOnly)
                .zimTooltip(model.hasChanges
                            ? "Save your changes to this archive"
                            : "No changes to save")
                Button {
                    Task { await reload() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .disabled(model.state == .loading)
                .zimTooltip(model.hasChanges
                            ? "Discard changes and reload the archive"
                            : "Reload the archive listing")
            }
        }
        .toolbar(removing: .sidebarToggle)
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
/// An inert view that fills the Table's frame; it never participates in hit
/// testing so it cannot interfere with the table's own interactions.
private final class TableProbeNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

