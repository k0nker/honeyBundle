import SwiftUI
import AppKit
import ArchiveKit
import ToolRegistry

/// The archive explore window (§1.2). Finder-like browser laid out like
/// the package window: sidebar (search pill, archive identity card,
/// inline archive options) beside a file pane with an action bar,
/// breadcrumb drill-down navigation, the entries table, and a status bar.
/// Supports editing: drag to reorganize, drop from Finder to add, export
/// entries via the context menu, plus staged saves (Replace / Save As).
struct ExploreView: View {
    @State private var model: ExploreModel
    @State private var previewController = PreviewController()

    init(url: URL) {
        _model = State(initialValue: ExploreModel(url: url))
    }

    /// Builder mode for the New Archive flow: no file on disk yet.
    init(newArchiveAt url: URL, format: ArchiveFormat,
         initialFiles: [URL] = [],
         initialOptions: OperationOptions = OperationOptions()) {
        _model = State(initialValue:
            ExploreModel(newArchiveAt: url, format: format,
                         initialFiles: initialFiles,
                         initialOptions: initialOptions))
    }

    var body: some View {
        HStack(spacing: 0) {
            ExploreSidebar(model: model)

            Rectangle()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 1)
                .allowsHitTesting(false)

            // Reserve status-bar height inside the file pane so the final
            // table row can scroll above it.
            filePane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) {
                    statusBar
                }
        }
        .zimWindowBackground()
        // Titlebar-less window: content runs to the true top edge so the
        // sidebar and its divider reach the top (ZimChrome.makeTitlebarLess).
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $model.symlinkReview) { review in
            SymlinkDecisionSheet(review: review) { accepted in
                model.finishSymlinkReview(accepted: accepted)
            }
        }
        // Save progress: the sheet tracks the writer's per-file events,
        // same presentation as the create and quick-create flows.
        .sheet(isPresented: Binding(
            get: { model.savePhase == .saving },
            set: { _ in }
        )) {
            VStack(alignment: .leading, spacing: 14) {
                OperationProgressView(
                    title: "Saving…",
                    percent: model.saveProgress.percent,
                    currentFile: model.saveProgress.currentFile,
                    filesDone: model.saveProgress.filesDone,
                    startedAt: model.saveStartedAt,
                    cancelLabel: "Cancel") {
                    model.cancelSave()
                }
            }
            .padding(20)
            .frame(width: 440)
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

    /// Offers a plain Save plus Save As… whenever there are pending
    /// changes. Save writes back to the file that was opened (native
    /// in-place mutation when the format/tool pair allows it, atomic
    /// rollback-safe replace otherwise); Save As… opens the save panel
    /// for a new file. A format change (D3) skips straight to the
    /// panel, since the result must carry the new format's extension.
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
            alert.informativeText = "Save edits the archive in place, or "
                + "write the result to a new file."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Save As…")
        } else {
            alert.informativeText = "The current changes require rebuilding "
                + "the archive. Save replaces the original atomically once "
                + "the rebuild finishes, or write the result to a new file."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Save As…")
        }
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.hasDestructiveAction = false

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if canModifyInPlace {
                await model.save(destination: nil, inPlace: true)
            } else {
                await model.save(destination: nil)
            }
            reportSaveFailureIfNeeded()
        case .alertSecondButtonReturn:
            await saveAsNewFile()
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
            + "honeyBundle must unpack the archive and re-create it with the new "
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
        // Order matters: configuring allowedContentTypes after the name
        // field can make the panel append the extension a second time,
        // so set the types first, then prefill the full correct name
        // (baseName strips every archive extension, so it can't double).
        // isExtensionHidden is left at its default (true); it is a
        // display flag and does not append anything.
        panel.allowedContentTypes = [model.selectedFormat.contentType]
        panel.nameFieldStringValue = ArchiveFormat.baseName(
            forFileName: model.url.lastPathComponent)
            + "." + (model.selectedFormat.fileExtensions.first ?? "zip")
        panel.canCreateDirectories = true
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
        if case .failed(let message) = model.savePhase {
            let alert = NSAlert()
            alert.messageText = "Could not save"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        // The save succeeded but the tool emitted a non-fatal warning.
        if let warning = model.lastSaveWarning {
            model.lastSaveWarning = nil
            let alert = NSAlert()
            alert.messageText = "Saved with a warning"
            alert.informativeText = warning
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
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

    // MARK: - File pane

    @ViewBuilder
    private var filePane: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("Reading archive…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message, let missingTool):
            errorBody(message, missingTool: missingTool)
        case .needsPassword(let message):
            passwordBody(message)
        case .loaded:
            VStack(spacing: 0) {
                actionBar
                breadcrumbBar
                if model.isReadOnly {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                        Text("This format opens read-only — honeyBundle can browse and extract it, but this native format write adapter is not active.")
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
                    model.searchText = ""
                }
        }
    }

    // MARK: Action bar

    /// Floating bubble groups above the file list replace the old
    /// titlebar toolbar; the enabled states carry the same signals.
    private var actionBar: some View {
        HStack(spacing: 8) {
            ZimBubbleGroup {
                ZimBubbleButton(title: "Extract All",
                                systemImage: "square.and.arrow.up.on.square",
                                enabled: !model.isNewArchive) {
                    ExtractWindowManager.shared.open(
                        session: ExtractSession(archives: [model.url]),
                        title: "Extract — \(model.url.lastPathComponent)")
                }
                .help(model.isNewArchive
                      ? "Save the new archive first — there is nothing on disk to extract"
                      : "Extract files from this archive to a folder")

                ZimBubbleButton(title: "Extract Single",
                                systemImage: "square.and.arrow.up",
                                enabled: !model.selectedEntryIDs.isEmpty
                                    && model.listing?.format.supportsSingleExport == true) {
                    presentExport(paths: model.selectedEntryIDs.sorted())
                }
                .help(model.listing?.format.supportsSingleExport == false
                      ? "This archive format doesn't support single file exports"
                      : model.selectedEntryIDs.isEmpty
                        ? "Select a file or folder in the explorer to extract it"
                        : "Extract the selected file or folder to a folder on disk")

                ZimBubbleButton(title: "Preview",
                                systemImage: "eye",
                                enabled: singleSelectedFileNode != nil
                                    && model.listing?.format.supportsSingleExport == true) {
                    if let node = singleSelectedFileNode { previewFile(node) }
                }
                .help(model.listing?.format.supportsSingleExport == false
                      ? "This archive format doesn't support single file previews"
                      : model.selectedEntryIDs.isEmpty
                        ? "Select a file in the explorer to preview it"
                        : model.selectedEntryIDs.count > 1
                          ? "Select a single file to preview it"
                          : singleSelectedFileNode == nil
                            ? "Folders can't be previewed — open them to see their contents"
                            : "Preview the selected file with Quick Look")

                ZimBubbleButton(title: "New Folder",
                                systemImage: "folder.badge.plus",
                                enabled: !model.isReadOnly) {
                    presentNewFolder()
                }
                .help(model.isReadOnly
                      ? "RAR archives are read-only"
                      : "Create a new folder in the current folder")

                ZimBubbleButton(title: "Add",
                                systemImage: "plus",
                                enabled: !model.isReadOnly) {
                    addFilesFromPanel()
                }
                .help(model.isReadOnly
                      ? "RAR archives are read-only"
                      : "Add existing files or folders to the archive")
            }

            Spacer()

            if !model.detectedSymlinks.isEmpty {
                SymlinkDetectedBadge(symlinks: model.detectedSymlinks) {
                    model.revealAllSymlinks()
                }
            }

            ZimBubbleGroup {
                ZimBubbleButton(title: "Save",
                                systemImage: "square.and.arrow.down",
                                enabled: model.hasChanges
                                    && model.savePhase != .saving
                                    && !model.isReadOnly) {
                    Task { await presentSave() }
                }
                .help(!model.hasChanges
                      ? (model.isNewArchive
                         ? "Add a file or folder to create the archive"
                         : "No changes to save")
                      : (model.isNewArchive
                         ? "Create the archive at the chosen location"
                         : "Save your changes to this archive"))

                ZimBubbleButton(title: "Reload",
                                systemImage: "arrow.clockwise",
                                enabled: true) {
                    Task { await reload() }
                }
                .help(model.hasChanges
                      ? "Discard changes and reload the archive"
                      : "Reload the archive listing")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Breadcrumbs

    /// Drill-down path bar: the archive name plus one crumb per folder in
    /// `selectedFolderPath`; the trailing crumb is the current folder.
    private var breadcrumbBar: some View {
        HStack(spacing: 2) {
            crumbButton(title: model.url.lastPathComponent, path: "",
                        isLast: model.selectedFolderPath.isEmpty,
                        icon: "archivebox")
            ForEach(Array(model.breadcrumbComponents.enumerated()),
                    id: \.offset) { index, component in
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(HoneyPalette.textSecondary)
                crumbButton(title: component.name, path: component.path,
                            isLast: index == model.breadcrumbComponents.count - 1,
                            icon: nil)
            }
            Spacer()
            if !model.searchText.isEmpty {
                Text("\(model.searchRows.count) match\(model.searchRows.count == 1 ? "" : "es")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03))
    }

    private func crumbButton(title: String, path: String, isLast: Bool,
                             icon: String?) -> some View {
        Button {
            model.searchText = ""
            model.selectedFolderPath = path
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10))
                }
                Text(title)
                    .font(.callout.weight(isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? Color.primary : HoneyPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLast)
    }

    // MARK: - Detail

    private var detailList: some View {
        // The list is a native AppKit NSTableView (see `ExploreTableView`):
        // drag initiation, drop handling, and the insertion-line drop
        // indicator all live in AppKit, so drags never race SwiftUI's
        // selection or gesture machinery. Search swaps in the flat match
        // list; otherwise the current folder's rows are shown.
        let rows = model.searchText.isEmpty
            ? model.visibleRows
            : model.searchRows
        return ZStack {
            ExploreTableView(model: model,
                             rows: rows,
                             currentFolder: model.selectedFolderPath,
                             onNavigate: { node in
                                 model.selectedFolderPath = node.path
                             },
                             onRename: { presentRename(for: $0) },
                             onDelete: { presentDelete(for: $0) },
                             onExport: { presentExport(paths: [$0.path]) },
                             onOpenFile: { openFile($0) },
                             onPreview: { previewFile($0) })
            if rows.isEmpty {
                if model.searchText.isEmpty {
                    Text("This folder is empty.")
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                } else {
                    Text("No matches for “\(model.searchText)”.")
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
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
            .appendingPathComponent("honeyBundle-open-\(UUID().uuidString)")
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

    /// The node behind a lone file selection, when the current rows
    /// contain it. Used by the Preview button: folders and multiple
    /// selections have nothing to preview.
    private var singleSelectedFileNode: ArchiveTreeNode? {
        guard model.state == .loaded,
              model.selectedEntryIDs.count == 1,
              let id = model.selectedEntryIDs.first else { return nil }
        let rows = model.searchText.isEmpty ? model.visibleRows
                                              : model.searchRows
        guard let row = rows.first(where: { $0.id == id }),
              !row.node.isDirectory else { return nil }
        return row.node
    }

    /// Quick Look preview of one file: stage just that entry into a
    /// fresh temp folder (same extraction as a double-click open, but
    /// the panel shows it instead of launching an app) and hand the
    /// staged file to `PreviewController`. The staging folder is
    /// cleaned up when the panel closes.
    @MainActor
    private func previewFile(_ node: ArchiveTreeNode) {
        guard model.state == .loaded, !node.isDirectory,
              model.listing?.format.supportsSingleExport == true else { return }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeyBundle-preview-\(UUID().uuidString)")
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
                previewController.present(
                    stagedItemURL: try await run(password: knownPassword),
                    stagingDirectory: tempDir)
            } catch {
                // Encrypted archive without a usable password: prompt
                // once and retry, mirroring the open flow.
                if ExtractError.messageLooksPasswordRelated(
                        error.localizedDescription),
                   let password = promptForArchivePassword(
                       subject: "“\(name)”", previous: knownPassword) {
                    model.archivePassword = password
                    do {
                        previewController.present(
                            stagedItemURL: try await run(password: password),
                            stagingDirectory: tempDir)
                        return
                    } catch {
                        // Wrong password again — fall through to alert.
                    }
                }
                let alert = NSAlert()
                alert.messageText = "Could not preview “\(name)”"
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
