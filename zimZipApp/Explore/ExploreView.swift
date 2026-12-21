import SwiftUI
import AppKit
import ArchiveKit
import SharedSettings
import ToolRegistry

/// The archive explore window (§1.2). Finder-like browser: folder outline
/// in the sidebar, entries in a detail table, status bar at the bottom.
/// Supports editing: drag to reorganize, drop from Finder to add, export
/// entries via the context menu, plus staged saves (Replace / Save As).
struct ExploreView: View {
    @State private var model: ExploreModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var showOptionsPane = false

    init(url: URL) {
        _model = State(initialValue: ExploreModel(url: url))
        _showOptionsPane = State(initialValue: ZimZipSettings().showArchiveOptions)
    }

    /// Builder mode for the New Archive flow: no file on disk yet.
    init(newArchiveAt url: URL, format: ArchiveFormat, toolID: String,
         initialFiles: [URL] = []) {
        _model = State(initialValue:
            ExploreModel(newArchiveAt: url, format: format, toolID: toolID,
                         initialFiles: initialFiles))
        _showOptionsPane = State(initialValue: ZimZipSettings().showArchiveOptions)
    }

    var body: some View {
        HStack(spacing: 0) {
            if columnVisibility != .detailOnly {
                sidebar
                    .frame(minWidth: 200, idealWidth: 240, maxWidth: 300)
                    .frame(maxHeight: .infinity)

                Rectangle()
                    .fill(Color.primary.opacity(0.22))
                    .frame(width: 1)
                    .allowsHitTesting(false)
            }

            // Reserve status-bar height inside the detail pane so the final
            // table row can scroll above it.
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) {
                    statusBar
                }
        }
        .background(
            ExploreOptionsShelf(model: model, isPresented: $showOptionsPane)
                .frame(width: 0, height: 0)
        )
        // The title stays the same length whether or not there are pending
        // changes: appending "— Edited" here widened the title and made the
        // trailing toolbar buttons visibly jump during re-layout. The Save
        // button's enabled state already signals dirty-ness.
        .navigationTitle(model.url.lastPathComponent)
.toolbar {
    // Pushes everything that follows to the trailing edge (keep title on the left)
    ToolbarSpacer(.flexible)

    // Bubble 1: Toggle Sidebar
    ToolbarItem {
        Button {
            withAnimation(.snappy) {
                columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
            }
        } label: {
            Label("Toggle Sidebar", systemImage: "sidebar.left")
        }
        .help(columnVisibility == .detailOnly
              ? "Show the folder sidebar"
              : "Hide the folder sidebar")
    }

    ToolbarSpacer(.fixed)

    // Bubble 2: Archive options
    ToolbarItem {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                showOptionsPane.toggle()
            }
        } label: {
            Label("Archive Options", systemImage: "slider.horizontal.3")
        }
        .help(showOptionsPane
              ? "Hide archive options"
              : "Show archive options")
    }

    ToolbarSpacer(.fixed)

    // Bubble 3: Extract
    ToolbarItem {
        Button {
            ExtractWindowManager.shared.open(
                session: ExtractSession(archives: [model.url]),
                title: "Extract — \(model.url.lastPathComponent)")
        } label: {
            Label("Extract", systemImage: "arrow.down.to.line.compact")
        }
        .disabled(model.isNewArchive)
        .help(model.isNewArchive
              ? "Save the new archive first — there is nothing on disk to extract"
              : "Extract files from this archive to a folder")
    }

    ToolbarSpacer(.fixed)

    // Bubble 3: New Folder, Add, Export
    ToolbarItemGroup {
        Button(action: presentNewFolder) {
            Label("New Folder", systemImage: "folder.badge.plus")
        }
        .disabled(model.state != .loaded || model.isReadOnly)
        .help(model.isReadOnly
              ? "RAR archives are read-only"
              : "Create a new folder in the current folder")

        Button(action: addFilesFromPanel) {
            Label("Add", systemImage: "plus")
        }
        .disabled(model.state != .loaded || model.isReadOnly)
        .help(model.isReadOnly
              ? "RAR archives are read-only"
              : "Add existing files or folders to the archive")

        Button {
            presentExport(paths: model.selectedEntryIDs.sorted())
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .disabled(model.state != .loaded || model.selectedEntryIDs.isEmpty)
        .help(model.selectedEntryIDs.isEmpty
              ? "Select a file or folder in the explorer to export it"
              : "Export the selected file or folder to a folder on disk")
    }

    ToolbarSpacer(.fixed)

    // Bubble 4: Save & Reload
    ToolbarItemGroup {
        Button {
            Task { await presentSave() }
        } label: {
            Label("Save", systemImage: "square.and.arrow.down")
        }
        .disabled(!model.hasChanges || model.savePhase == .saving || model.isReadOnly)
        .help(!model.hasChanges
              ? (model.isNewArchive
                 ? "Add a file or folder to create the archive"
                 : "No changes to save")
              : (model.isNewArchive
                 ? "Create the archive at the chosen location"
                 : "Save your changes to this archive"))

        Button {
            Task { await reload() }
        } label: {
            Label("Reload", systemImage: "arrow.clockwise")
        }
        .disabled(model.state == .loading)
        .help(model.hasChanges
              ? "Discard changes and reload the archive"
              : "Reload the archive listing")
    }
}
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

    /// Offers Save-As plus an atomic Replace-current whenever there are
    /// pending changes. When the format/tool pair can edit natively, an
    /// extra "Modify In Place" option mutates the original file directly
    /// (no working copy, no swap). A format change (D3) skips the Replace
    /// options entirely: the result is always a new file with the new
    /// format's extension.
    @MainActor
    private func presentSave() async {
        guard model.hasChanges else { return }
        // D4: a save that rebuilds/extracts/recreates the archive warns first.
        // Native in-place modifications do not.
        if !model.isNewArchive, model.requiresRebuild, !confirmRebuild() { return }
        if model.formatChanged {
            await saveAsNewFile()
            return
        }
        if model.isNewArchive {
            // Builder mode: the location was already picked in the New
            // Archive sheet, so creating it there is the default action.
            let alert = NSAlert()
            alert.messageText = "Create “\(model.url.lastPathComponent)”?"
            alert.informativeText = "Write the new archive to the location you "
                + "chose, or pick a different file."
            alert.addButton(withTitle: "Create")
            alert.addButton(withTitle: "Save As…")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                await model.save(destination: nil)
                reportSaveFailureIfNeeded()
            case .alertSecondButtonReturn:
                await saveAsNewFile()
            default:
                break
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(model.url.lastPathComponent)”"
        // Captured once so the modal's button layout and its handling
        // below can never disagree.
        let canModifyInPlace = model.canModifyInPlace
        if canModifyInPlace {
            alert.informativeText = model.pendingMutations.isEmpty
                ? "The archive can be modified in place."
                : "Edit the archive in place, replace the original atomically, or write the result to a new file?"
            alert.addButton(withTitle: "Save As…")
            alert.addButton(withTitle: "Modify In Place")
            alert.addButton(withTitle: "Replace Original")
        } else {
            alert.informativeText = "The current changes require rebuilding the archive. zimZip will atomically replace the original, or you can Save As a separate file."
            alert.addButton(withTitle: "Save As…")
            alert.addButton(withTitle: "Replace Original")
            alert.buttons[1].hasDestructiveAction = true
        }
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.hasDestructiveAction = false

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            await saveAsNewFile()
        case .alertSecondButtonReturn:
            if canModifyInPlace {
                await model.save(destination: nil, inPlace: true)
            } else {
                await model.save(destination: nil)
            }
            reportSaveFailureIfNeeded()
        case .alertThirdButtonReturn where canModifyInPlace:
            // Atomic replace: copy, mutate, rollback-safe swap.
            await model.save(destination: nil)
            reportSaveFailureIfNeeded()
        default:
            break
        }
    }

    /// D4 confirmation: options/format changes mean the archive gets
    /// unpacked and re-created rather than edited in place.
    @MainActor
    private func confirmRebuild() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Rebuild required to save"
        alert.informativeText = "The format, tool, or options changed, so "
            + "zimZip must unpack the archive and re-create it with the new "
            + "settings. The original file stays untouched until the rebuild "
            + "finishes successfully."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    private func saveAsNewFile() async {
        let panel = NSSavePanel()
        // Suggest the current base name with the *selected* format's
        // extension — a format change renames the file accordingly (D3).
        let baseName = model.url.deletingPathExtension().lastPathComponent
        let extensionName = model.selectedFormat.fileExtensions.first ?? "zip"
        panel.nameFieldStringValue = baseName + "." + extensionName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let chosen = panel.url else { return }
            Task { @MainActor in
                // The save panel itself shows the system "Replace?"
                // confirmation when the destination exists, so no second
                // custom prompt is raised here.
                let wasNewArchive = self.model.isNewArchive
                let savedURL = await self.model.save(destination: chosen)
                self.reportSaveFailureIfNeeded()
                if let savedURL {
                    // A builder window edits a file that never existed on
                    // disk; retire it once the archive is saved elsewhere.
                    if wasNewArchive {
                        ExploreWindowManager.shared.close(url: self.model.url)
                    }
                    // D3/D12: keep this window on the original archive, open
                    // the saved result in a new explore window, and reveal it
                    // in Finder with the file selected.
                    ExploreWindowManager.shared.open(url: savedURL)
                    NSWorkspace.shared.activateFileViewerSelecting([savedURL])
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
        case .needsPassword(let message):
            passwordBody(message)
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
        case .needsPassword(let message):
            passwordBody(message)
        case .loaded:
            VStack(spacing: 0) {
                if model.isReadOnly {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                        Text("This format opens read-only — zimZip can browse and extract it, but this native format write adapter is not active.")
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
                             onExport: { presentExport(paths: [$0.path]) },
                             onOpenFile: { openFile($0) })
            if rows.isEmpty {
                Text("This folder is empty.")
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Double-click on a file: extract just that entry into a freshly
    /// generated temp folder and ask macOS to open it with its default
    /// app. The temp folder is left behind on purpose — the receiving app
    /// may read lazily — and the system cleans stale temp files itself.
    @MainActor
    private func openFile(_ node: ArchiveTreeNode) {
        guard model.state == .loaded else { return }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zimZip-open-\(UUID().uuidString)")
        let spec = (entryPath: node.path,
                    onDiskPath: model.onDiskPath(for: node.path),
                    unsavedSource: model.unsavedSourceURL(for: node.path),
                    newFolder: model.isUnsavedNewFolder(node.path))
        let archivePath = model.url.path
        let knownPassword = model.archivePassword
        let name = node.name

        Task { @MainActor in
            func run(password: String?) async throws -> URL {
                try await EntryExporter.export(
                    entryPath: spec.entryPath,
                    onDiskEntryPath: spec.onDiskPath,
                    unsavedSourceURL: spec.unsavedSource,
                    stagesEmptyFolder: spec.newFolder,
                    archivePath: archivePath,
                    password: password,
                    to: tempDir)
            }
            do {
                NSWorkspace.shared.open(try await run(password: knownPassword))
            } catch {
                // Encrypted archive without a usable password: prompt once
                // and retry, mirroring the export flow.
                if ExtractError.messageLooksPasswordRelated(
                        error.localizedDescription),
                   let password = promptForArchivePassword(
                       subject: "“\(name)”", previous: knownPassword) {
                    model.archivePassword = password
                    do {
                        NSWorkspace.shared.open(try await run(password: password))
                        return
                    } catch {
                        // Wrong password again — fall through to alert.
                    }
                }
                let alert = NSAlert()
                alert.messageText = "Could not open “\(name)”"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }

    /// Writes the selected entries out to a folder chosen by the user.
    /// Pending renames resolve to the on-disk path and the result is
    /// relabeled; unsaved additions copy their source file.
    @MainActor
    private func presentExport(paths: [String]) {
        guard !paths.isEmpty else { return }
        let names = paths.map { ($0 as NSString).lastPathComponent }
        let subject = names.count == 1 ? "“\(names[0])”"
                                       : "\(names.count) items"
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder to export \(subject) into"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let specs = paths.map { path in
            (entryPath: path,
             onDiskPath: model.onDiskPath(for: path),
             unsavedSource: model.unsavedSourceURL(for: path),
             newFolder: model.isUnsavedNewFolder(path))
        }
        let archivePath = model.url.path
        let knownPassword = model.archivePassword

        Task { @MainActor in
            func runExport(password: String?) async throws -> [URL] {
                var produced: [URL] = []
                for spec in specs {
                    produced.append(try await EntryExporter.export(
                        entryPath: spec.entryPath,
                        onDiskEntryPath: spec.onDiskPath,
                        unsavedSourceURL: spec.unsavedSource,
                        stagesEmptyFolder: spec.newFolder,
                        archivePath: archivePath,
                        password: password,
                        to: destination))
                }
                return produced
            }

            do {
                let produced = try await runExport(password: knownPassword)
                NSWorkspace.shared.activateFileViewerSelecting(produced)
            } catch {
                // The archive is encrypted and we have no password (or the
                // one on file is wrong): prompt once and retry.
                if ExtractError.messageLooksPasswordRelated(
                        error.localizedDescription) {
                    if let password = promptForArchivePassword(
                            subject: subject, previous: knownPassword) {
                        model.archivePassword = password
                        do {
                            let produced = try await runExport(password: password)
                            NSWorkspace.shared
                                .activateFileViewerSelecting(produced)
                            return
                        } catch {
                            // Wrong password again — fall through to alert.
                        }
                    }
                }
                let alert = NSAlert()
                alert.messageText = "Could not export \(subject)"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }

    /// Secure password prompt for encrypted-archive exports. Returns nil
    /// when cancelled.
    @MainActor
    private func promptForArchivePassword(subject: String,
                                          previous: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = "Password Required"
        alert.informativeText =
            "\(subject) is in an encrypted archive. Enter its password."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(
            frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = previous ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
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
    /// Encrypted-archive prompt: ask for the password and retry the load.
    private func passwordBody(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("This archive is encrypted. Enter its password to browse it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(3)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
            Button("Enter Password…") {
                guard let password = promptForArchivePassword(
                        subject: "This archive", previous: nil) else { return }
                model.archivePassword = password
                Task { await model.load() }
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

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

/// A floating utility panel attached to the right edge of an Explore window.
/// It is intentionally external to the SwiftUI sidebar/detail HStack, so it
/// behaves like an inspector shelf rather than covering the file list.
private struct ExploreOptionsShelf: NSViewRepresentable {
    let model: ExploreModel
    @Binding var isPresented: Bool

    final class ShelfView: NSView {
        var panel: NSPanel?
        var observations: [NSObjectProtocol] = []
        var parentWindow: NSWindow?

        deinit {
        }

        func update(model: ExploreModel, isPresented: Bool) {
            guard let parentWindow = window ?? parentWindow else { return }
            self.parentWindow = parentWindow

            if isPresented {
                if let existing = self.panel {
                    _ = existing
                } else {
                    let rect = NSRect(x: parentWindow.frame.maxX,
                                      y: parentWindow.frame.minY,
                                      width: 310,
                                      height: parentWindow.frame.height)
                    let created = NSPanel(
                        contentRect: rect,
                        styleMask: [.titled, .closable, .utilityWindow,
                                    .resizable, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false)
                    created.title = "Archive Options"
                    created.titleVisibility = .hidden
                    created.titlebarAppearsTransparent = true
                    created.isFloatingPanel = true
                    created.hidesOnDeactivate = false
                    created.becomesKeyOnlyIfNeeded = true
                    created.level = .floating
                    created.collectionBehavior = [.moveToActiveSpace,
                                                  .fullScreenAuxiliary]
                    created.isReleasedWhenClosed = false
                    created.contentViewController = NSHostingController(
                        rootView: ArchiveOptionsPane(model: model))
                    created.minSize = NSSize(width: 310, height: 300)
                    created.contentMinSize = NSSize(width: 310, height: 300)

                    let panel = created
                    self.panel = panel
                    observations.forEach(NotificationCenter.default.removeObserver)
                    observations.removeAll()
                    // Notifications are delivered on .main, so MainActor
                    // isolation is guaranteed here.
                    observations.append(NotificationCenter.default.addObserver(
                        forName: NSWindow.didMoveNotification,
                        object: parentWindow,
                        queue: .main) { [weak self] _ in
                            MainActor.assumeIsolated {
                                self?.positionPanel()
                            }
                        })
                    observations.append(NotificationCenter.default.addObserver(
                        forName: NSWindow.didResizeNotification,
                        object: parentWindow,
                        queue: .main) { [weak self] _ in
                            MainActor.assumeIsolated {
                                self?.positionPanel()
                            }
                        })
                    observations.append(NotificationCenter.default.addObserver(
                        forName: NSWindow.willCloseNotification,
                        object: parentWindow,
                        queue: .main) { [weak self] _ in
                            MainActor.assumeIsolated {
                                self?.panel?.close()
                            }
                        })
                }
                positionPanel()
                if let panel = self.panel, !panel.isVisible {
                    panel.orderFrontRegardless()
                }
            } else {
                panel?.orderOut(nil)
            }
        }

        func positionPanel() {
            guard let parentWindow, let panel else { return }
            let width = max(310, panel.frame.width)
            let frame = NSRect(
                x: parentWindow.frame.maxX + 8,
                y: parentWindow.frame.minY,
                width: width,
                height: parentWindow.frame.height)
            panel.setFrame(frame, display: true)
        }
    }

    func makeNSView(context: Context) -> ShelfView {
        ShelfView(frame: .zero)
    }

    func updateNSView(_ view: ShelfView, context: Context) {
        view.update(model: model, isPresented: isPresented)
    }
}


