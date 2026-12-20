import SwiftUI
import AppKit
import ArchiveKit
import UniformTypeIdentifiers

/// The archive explore window (§1.2). Finder-like browser: folder outline
/// in the sidebar, entries in a detail table, status bar at the bottom.
/// Supports editing: drag to reorganize, drop from Finder to add, drag out
/// to export, plus staged saves (Replace / Save As).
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
        .navigationTitle(model.hasChanges
                         ? model.url.lastPathComponent + " — Edited"
                         : model.url.lastPathComponent)
        .toolbar {
            // Replaces the system sidebar toggle so every toolbar icon can
            // carry its own delayed hover tooltip. All buttons sit in the
            // trailing `.primaryAction` area so the archive title keeps the
            // full left side of the title bar.
            ToolbarItem(placement: .primaryAction) {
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
            ToolbarItem(placement: .primaryAction) {
                Button {
                    ExtractWindowManager.shared.open(
                        session: ExtractSession(archives: [model.url]),
                        title: "Extract — \(model.url.lastPathComponent)")
                } label: {
                    Label("Extract…", systemImage: "arrow.down.to.line.compact")
                }
                .zimTooltip("Extract files from this archive to a folder")
            }
            // Editing controls in their own group: create a folder or add
            // existing files/folders from disk. Both stage a pending change.
            ToolbarItemGroup(placement: .primaryAction) {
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
            }
            // Save + Reload are grouped together (same "file state" function).
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await presentSave() }
                } label: {
                    if model.savePhase == .saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Save", systemImage: "square.and.arrow.down")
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
                // A destination that already exists gets a numbered name so
                // we never clobber an unrelated file silently.
                let target = DestinationNamer.uniqueURL(for: chosen)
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

    private static let rowIndentPerDepth: CGFloat = 16
    private static let disclosureGutterWidth: CGFloat = 14
    private static let rowIconWidth: CGFloat = 14

    /// Finder-style "Kind" text: "Folder" for directories, otherwise the
    /// system type description for the extension, falling back to the
    /// uppercased extension or "Document".
    private static func kindDescription(for node: ArchiveTreeNode) -> String {
        if node.isDirectory { return "Folder" }
        let ext = (node.name as NSString).pathExtension
        if ext.isEmpty { return "Document" }
        if let type = UTType(filenameExtension: ext),
           let description = type.localizedDescription {
            return description
        }
        return ext.uppercased()
    }

    /// macOS system icon for a file by extension (folder icon for dirs).
    private static func fileIcon(named name: String, isDirectory: Bool) -> NSImage {
        if isDirectory {
            return NSWorkspace.shared.icon(for: .folder)
        }
        let ext = (name as NSString).pathExtension
        if ext.isEmpty {
            return NSWorkspace.shared.icon(for: .data)
        }
        if let type = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: type)
        }
        return NSWorkspace.shared.icon(for: .data)
    }

    @ViewBuilder
    private var detailList: some View {
        let rows = model.visibleRows
        // Drops that land on empty space (not a specific folder row) target
        // the currently-open folder.
        let currentFolder = model.selectedFolderPath
        Group {
            if rows.isEmpty {
                Text("This folder is empty.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // A native Table *is* the Finder list view: header titles
                // stay pixel-aligned with their columns, the user can drag
                // column separators to resize, cells truncate instead of
                // wrapping, and the whole table scrolls horizontally when
                // the window is too narrow for the current widths.
                Table(rows, selection: $model.selectedEntryIDs) {
                    TableColumn("Name") { row in
                        EntryNameCell(
                            model: model,
                            row: row,
                            onRename: { presentRename(for: $0) },
                            onDelete: { presentDelete(for: $0) },
                            onDrop: { items in
                                MainActor.assumeIsolated {
                                    applyDrop(items, intoFolder: row.node.path)
                                }
                            })
                    }
                    .width(min: 140, ideal: 280)
                    TableColumn("Kind") { row in
                        Text(Self.kindDescription(for: row.node))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .width(min: 90, ideal: 140)
                    TableColumn("Size") { row in
                        Text(Self.formatBytes(row.node.uncompressedSize))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .width(min: 60, ideal: 90)
                    TableColumn("Compressed") { row in
                        Text(Self.formatBytes(row.node.compressedSize))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .width(min: 70, ideal: 105)
                    TableColumn("Modified") { row in
                        Group {
                            if let modified = row.node.modified {
                                Text(modified, format: .dateTime.year().month().day().hour().minute())
                            } else {
                                Text("—")
                            }
                        }
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    .width(min: 110, ideal: 185)
                }
                // Nudge rows toward Finder's compact list-view density.
                .environment(\.defaultMinListRowHeight, 20)
                .controlSize(.small)
                // Text selection anywhere in the table fights with drag
                // gestures (a failed drag otherwise turns into text
                // highlighting across all columns).
                .textSelection(.disabled)
            }
        }
        .dropDestination(for: ArchiveItemDrag.self) { items, _ in
            guard !model.isReadOnly else { return false }
            MainActor.assumeIsolated {
                applyDrop(items, intoFolder: currentFolder)
            }
            return true
        }
    }

    /// Applies a drop: external files are added, internal entries are moved.
    @MainActor
    private func applyDrop(_ items: [ArchiveItemDrag], intoFolder folder: String) {
        var externalURLs: [URL] = []
        var internalPaths: [String] = []
        for item in items {
            // reimportedEntryPath is only non-nil for external files whose
            // path is a materialized drag temp copy.
            if let entryPath = item.reimportedEntryPath {
                // An internal entry whose drag came back through the file
                // representation is still a move within this archive, not
                // an external add.
                internalPaths.append(entryPath)
            } else if let url = item.externalURL {
                externalURLs.append(url)
            } else if let path = item.entryPath {
                internalPaths.append(path)
            }
        }
        if !externalURLs.isEmpty {
            model.addDroppedFiles(urls: externalURLs, intoFolder: folder)
        }
        if !internalPaths.isEmpty {
            model.moveEntries(paths: internalPaths, toFolder: folder)
        }
    }

    /// The Name column cell for one row: depth indent, disclosure chevron,
    /// system file-type icon, and the (truncating) entry name. Also carries
    /// the row's drag/drop/context-menu behavior; folder rows highlight
    /// while a drag hovers over them.
    private struct EntryNameCell: View {
        let model: ExploreModel
        let row: ExploreModel.DetailRow
        let onRename: (ArchiveTreeNode) -> Void
        let onDelete: ([ArchiveTreeNode]) -> Void
        let onDrop: ([ArchiveItemDrag]) -> Void
        @State private var isDropTargeted = false

        var body: some View {
            let node = row.node
            HStack(spacing: 6) {
                // Depth indent comes first so the disclosure triangle sits
                // right next to the folder it expands, Finder-style.
                if row.depth > 0 {
                    Color.clear.frame(width: CGFloat(row.depth) * ExploreView.rowIndentPerDepth,
                                      height: 1)
                }
                if row.canExpand {
                    Button {
                        model.toggleExpansion(node)
                    } label: {
                        Image(systemName: model.expandedFolderPaths.contains(node.path)
                              ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: ExploreView.disclosureGutterWidth, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: ExploreView.disclosureGutterWidth, height: 14)
                }
                Image(nsImage: ExploreView.fileIcon(named: node.name,
                                                   isDirectory: node.isDirectory))
                    .resizable()
                    .frame(width: ExploreView.rowIconWidth, height: ExploreView.rowIconWidth)
                Text(node.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            // Let the cell fill the whole Name column so drops and drags
            // work anywhere over the row's widest region.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // A drag that fails or leaves must never fall through to text
            // selection — that is what made dragging feel like it was
            // "highlighting stuff".
            .textSelection(.disabled)
            // Visible hover feedback: folders highlight while a drag hovers.
            .background {
                if node.isDirectory && isDropTargeted {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.accentColor.opacity(0.18))
                }
            }
            // Drag: Finder can receive the entry as a real file; the app can
            // receive it as an internal move. Pending (unsaved) mutations
            // are resolved to what actually exists on disk so a drag right
            // after a move/add/create still exports correctly instead of
            // failing and falling back to text selection.
            .draggable(ArchiveItemDrag(
                origin: .internalEntry(archivePath: model.url.path,
                                       entryPath: node.path),
                onDiskEntryPath: model.onDiskPath(for: node.path),
                unsavedSourceURL: model.unsavedSourceURL(for: node.path),
                stagesEmptyFolder: node.isDirectory
                    && model.isUnsavedNewFolder(node.path)
            ))
            // Folders are drop targets for other entries (move-into) and for
            // Finder files (add-to-archive).
            .dropDestination(for: ArchiveItemDrag.self) { items, _ in
                guard node.isDirectory, !model.isReadOnly else { return false }
                onDrop(items)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted && node.isDirectory
                    && !model.isReadOnly
            }
            .contextMenu {
                if !model.isReadOnly {
                    Button("Rename…") {
                        onRename(node)
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        onDelete([node])
                    }
                }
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