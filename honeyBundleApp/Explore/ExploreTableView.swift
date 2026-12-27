import AppKit
import SwiftUI
import ArchiveKit
import UniformTypeIdentifiers

// MARK: - Drag payload

extension NSPasteboard.PasteboardType {
    /// Internal entry-drag payload: line 1 is the archive path, following
    /// lines are entry paths being moved.
    static let honeybundleEntry = NSPasteboard.PasteboardType("com.honeybundle.explore.entry")
}

// MARK: - SwiftUI wrapper

/// The detail list: a native AppKit `NSTableView` (the same machinery
/// Finder-list-style) wrapped for SwiftUI. Drag
/// initiation, drop handling, and the drop indicator all live in AppKit, so
/// drag gestures never race SwiftUI selection machinery.
struct ExploreTableView: NSViewRepresentable {
    let model: ExploreModel
    let rows: [ExploreModel.DetailRow]
    let currentFolder: String
    /// Double-click on a folder: drill into it (breadcrumb navigation).
    let onNavigate: (ArchiveTreeNode) -> Void
    let onRename: (ArchiveTreeNode) -> Void
    let onDelete: ([ArchiveTreeNode]) -> Void
    let onExport: (ArchiveTreeNode) -> Void
    let onOpenFile: (ArchiveTreeNode) -> Void
    let onPreview: (ArchiveTreeNode) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let table = ExploreTableNSView()
        table.model = model
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let table = scrollView.documentView as? ExploreTableNSView else { return }
        table.onNavigate = onNavigate
        table.onRename = onRename
        table.onDelete = onDelete
        table.onExport = onExport
        table.onOpenFile = onOpenFile
        table.onPreview = onPreview
        table.currentFolder = currentFolder
        let signature = Self.signature(of: rows)
        if table.rowsSignature != signature {
            table.rows = rows
            table.rowsSignature = signature
            table.reloadData()
        }
        table.syncSelection()
    }

    private static func signature(of rows: [ExploreModel.DetailRow]) -> [String] {
        rows.map(\.id)
    }
}

// MARK: - Table

final class ExploreTableNSView: NSTableView,
                                 NSTableViewDataSource, NSTableViewDelegate {
    static let indentPerDepth: CGFloat = 16
    static let disclosureGutterWidth: CGFloat = 14
    static let rowIconWidth: CGFloat = 14

    var model: ExploreModel!
    var rows: [ExploreModel.DetailRow] = []
    /// Ids of the rows behind the current data, for cheap reload detection.
    var rowsSignature: [String] = []
    var currentFolder: String = ""
    var onNavigate: ((ArchiveTreeNode) -> Void)?
    var onRename: ((ArchiveTreeNode) -> Void)?
    var onDelete: (([ArchiveTreeNode]) -> Void)?
    var onExport: ((ArchiveTreeNode) -> Void)?
    var onOpenFile: ((ArchiveTreeNode) -> Void)?
    var onPreview: ((ArchiveTreeNode) -> Void)?

    /// Accent line shown where the dragged item will land, plus the small
    /// diamond marking the exact landing point at the line's left end.
    private let dropLine = NSView()
    private let dropDiamond = DropDiamondView()
    /// Row highlighted as a folder drop target, with the color to restore.
    private weak var highlightedRow: NSTableRowView?
    private var highlightedRowColor: NSColor = .controlBackgroundColor

    /// Folder the current drag would target, resolved on every update.
    private var dragTargetFolder: String?

    init() {
        super.init(frame: .zero)
        dataSource = self
        delegate = self
        style = .automatic
        rowSizeStyle = .small
        rowHeight = 22
        intercellSpacing = NSSize(width: 0, height: 1)
        allowsMultipleSelection = true
        allowsEmptySelection = true
        usesAlternatingRowBackgroundColors = true
        backgroundColor = .controlBackgroundColor
        columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.title = "Name"
        name.width = 280
        name.minWidth = 140
        name.resizingMask = .autoresizingMask
        addTableColumn(name)
        for (title, width, min) in [("Kind", 140, 90), ("Size", 90, 60),
                                    ("Compressed", 105, 70), ("Modified", 185, 110)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
            column.title = title
            column.width = CGFloat(width)
            column.minWidth = CGFloat(min)
            addTableColumn(column)
        }

        // Internal entry drags plus files dragged in from Finder.
        registerForDraggedTypes([.honeybundleEntry, .fileURL])

        // Double-click: folders expand inline, files open (Finder-style).
        let doubleClick = NSClickGestureRecognizer(
            target: self, action: #selector(handleDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        addGestureRecognizer(doubleClick)

        dropLine.wantsLayer = true
        dropLine.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dropLine.isHidden = true
        addSubview(dropLine)

        // Hollow diamond: an outlined square rotated 45°. The insertion
        // line connects to its right point.
        dropDiamond.isHidden = true
        addSubview(dropDiamond)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { true }

    /// Finder-style Quick Look: Space previews the single selected
    /// file. The format gate (single-entry extraction support) is
    /// checked by the view, which owns the listing; folders are
    /// never previewed.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
           selectedRowIndexes.count == 1,
           let row = selectedRowIndexes.first,
           let node = rowAt(row)?.node,
           !node.isDirectory {
            onPreview?(node)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Selection sync

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectionDidChange()
    }

    /// Pushes the AppKit selection into the model.
    func selectionDidChange() {
        let paths = Set(selectedRowIndexes.compactMap { rowAt($0)?.node.path })
        MainActor.assumeIsolated {
            model.selectedEntryIDs = paths
        }
    }

    /// Aligns the AppKit selection with the model without fighting the user.
    func syncSelection() {
        let desired = MainActor.assumeIsolated { model.selectedEntryIDs }
        let current = Set(selectedRowIndexes.compactMap { rowAt($0)?.node.path })
        guard current != desired else { return }
        let indexes = IndexSet(rows.enumerated().compactMap { offset, row in
            desired.contains(row.id) ? offset : nil
        })
        selectRowIndexes(indexes, byExtendingSelection: false)
    }

    private func rowAt(_ index: Int) -> ExploreModel.DetailRow? {
        guard index >= 0, index < rows.count else { return nil }
        return rows[index]
    }

    // MARK: Double-click

    @objc private func handleDoubleClick(_ gesture: NSClickGestureRecognizer) {
        let point = gesture.location(in: self)
        guard let row = rowAt(row(at: point)) else { return }
        MainActor.assumeIsolated {
            if row.node.isDirectory {
                // Drill-down: folders navigate (breadcrumb bar updates);
                // the disclosure chevron still expands inline.
                onNavigate?(row.node)
            } else {
                onOpenFile?(row.node)
            }
        }
    }

    // MARK: Data source

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard let row = rowAt(row) else { return nil }
        let identifier = tableColumn?.identifier.rawValue ?? ""
        switch identifier {
        case "name":
            return nameCell(for: row)
        case "Kind":
            if row.node.isSymbolicLink {
                return textCell(tableView, identifier: identifier,
                                value: "SYMLINK", row: row,
                                tint: .systemOrange)
            }
            return textCell(tableView, identifier: identifier,
                            value: Self.kindDescription(for: row.node), row: row)
        case "Size":
            return textCell(tableView, identifier: identifier,
                            value: Self.formatBytes(row.node.uncompressedSize), row: row)
        case "Compressed":
            return textCell(tableView, identifier: identifier,
                            value: Self.formatBytes(row.node.compressedSize), row: row)
        default:
            let value = row.node.modified.map {
                Self.modifiedFormatter.string(from: $0)
            } ?? "—"
            return textCell(tableView, identifier: identifier, value: value, row: row)
        }
    }

    /// Drag payload for a row: the archive path plus every selected entry
    /// (or just this row when nothing is selected).
    func tableView(_ tableView: NSTableView,
                   pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let target = rowAt(row) else { return nil }
        let selected = Set(selectedRowIndexes.compactMap { rowAt($0)?.node.path })
        let paths = selected.isEmpty || !selected.contains(target.node.path)
            ? [target.node.path]
            : rows.map(\.node.path).filter { selected.contains($0) }
        let data = ([model.url.path] + paths).joined(separator: "\n")
            .data(using: .utf8)!
        let item = NSPasteboardItem()
        item.setData(data, forType: .honeybundleEntry)
        return item
    }

    func tableView(_ tableView: NSTableView,
                   draggingSession session: NSDraggingSession,
                   sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }

    private func nameCell(for row: ExploreModel.DetailRow) -> NSView {
        let cell: ExploreNameCellView
        if let reused = makeView(withIdentifier: NSUserInterfaceItemIdentifier("name"),
                                 owner: self) as? ExploreNameCellView {
            cell = reused
        } else {
            cell = ExploreNameCellView()
            cell.identifier = NSUserInterfaceItemIdentifier("name")
            addSubview(cell)
        }
        let node = row.node
        let expanded = MainActor.assumeIsolated {
            model.expandedFolderPaths.contains(node.path)
        }
        cell.configure(row: row,
                      expanded: expanded,
                      toggleHandler: { [weak self] in
                          guard let self else { return }
                          MainActor.assumeIsolated {
                              self.model.toggleExpansion(node)
                          }
                      })
        return cell
    }

    private func textCell(_ tableView: NSTableView, identifier: String,
                          value: String, row: ExploreModel.DetailRow,
                          tint: NSColor? = nil) -> NSView {
        let cell: NSTableCellView
        if let reused = makeView(withIdentifier: NSUserInterfaceItemIdentifier(identifier),
                                 owner: self) as? NSTableCellView {
            cell = reused
        } else {
            // Silent cell: only the Name column contributes to the drag
            // image, so a dragged row shows just its file name.
            cell = DragSilentCellView()
            cell.identifier = NSUserInterfaceItemIdentifier(identifier)
            let field = NSTextField(labelWithString: value)
            field.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingMiddle
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            addSubview(cell)
        }
        if let field = cell.textField ?? cell.subviews.first as? NSTextField {
            field.stringValue = value
            field.textColor = tint ?? .secondaryLabelColor
        }
        return cell
    }

    // MARK: Drop handling

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedOperation operation: NSDragOperation, dropRow: Int) -> Bool {
        let readOnly = MainActor.assumeIsolated { model.isReadOnly }
        return !readOnly && hasDropPayload(info.draggingPasteboard)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        operation(for: sender.draggingPasteboard)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard operation(for: sender.draggingPasteboard) != [] else { return [] }
        updateDropIndicator(sender)
        return operation(for: sender.draggingPasteboard)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropIndicator()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragTargetFolder != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let folder = dragTargetFolder else { return false }
        let pasteboard = sender.draggingPasteboard
        if let data = pasteboard.data(forType: .honeybundleEntry),
           let text = String(data: data, encoding: .utf8) {
            let parts = text.split(separator: "\n", omittingEmptySubsequences: true)
                .map(String.init)
            guard parts.count >= 2 else { return false }
            let paths = Array(parts.dropFirst())
            var conflicts: [String] = []
            MainActor.assumeIsolated {
                conflicts = model.internalMoveConflicts(paths: paths, intoFolder: folder)
            }
            if !conflicts.isEmpty {
                let name = (conflicts[0] as NSString).lastPathComponent
                let message = conflicts.count == 1
                    ? "“\(name)” already exists in the destination folder."
                    : "\(conflicts.count) of the moved items already exist in the destination folder."
                presentReplacePrompt(message: message,
                                     detail: "Replace the existing \(conflicts.count == 1 ? "file" : "files"), or cancel the move?",
                                     onReplace: { [weak self] in
                    guard let self else { return }
                    MainActor.assumeIsolated {
                        self.model.removeEntries(paths: conflicts)
                        self.model.moveEntries(paths: paths, toFolder: folder)
                    }
                })
                return true
            }
            MainActor.assumeIsolated {
                model.moveEntries(paths: paths, toFolder: folder)
            }
            return true
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true])
            as? [URL], !urls.isEmpty {
            var conflicts: [String] = []
            MainActor.assumeIsolated {
                conflicts = model.droppedFileConflicts(urls: urls, intoFolder: folder)
            }
            if !conflicts.isEmpty {
                let name = (conflicts[0] as NSString).lastPathComponent
                let message = conflicts.count == 1
                    ? "“\(name)” already exists in this archive."
                    : "\(conflicts.count) of the dropped items already exist in this archive."
                presentReplacePrompt(message: message,
                                     detail: "Replace the existing \(conflicts.count == 1 ? "file" : "files"), or cancel the drop?",
                                     onReplace: { [weak self] in
                    guard let self else { return }
                    MainActor.assumeIsolated {
                        self.model.removeEntries(paths: conflicts)
                        self.model.addDroppedFiles(urls: urls, intoFolder: folder)
                    }
                })
                return true
            }
            MainActor.assumeIsolated {
                model.addDroppedFiles(urls: urls, intoFolder: folder)
            }
            return true
        }
        return false
    }

    /// Asks whether colliding dropped/moved items should replace their
    /// existing counterparts, or whether the operation should be cancelled.
    private func presentReplacePrompt(message: String, detail: String,
                                      onReplace: @escaping () -> Void) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            alert.addButton(withTitle: "Replace")
            let cancel = alert.addButton(withTitle: "Cancel")
            alert.buttons[0].hasDestructiveAction = true
            cancel.hasDestructiveAction = false
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            onReplace()
        }
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        clearDropIndicator()
    }

    private func hasDropPayload(_ pasteboard: NSPasteboard) -> Bool {
        // The internal type is checked first because it is plain data;
        // file URLs are checked after it for Finder drops.
        if pasteboard.availableType(from: [.honeybundleEntry]) != nil { return true }
        return pasteboard.canReadObject(forClasses: [NSURL.self],
                                        options: [.urlReadingFileURLsOnly: true])
    }

    private func operation(for pasteboard: NSPasteboard) -> NSDragOperation {
        guard validateDropDummy else { return [] }
        if pasteboard.availableType(from: [.honeybundleEntry]) != nil { return .move }
        return pasteboard.canReadObject(forClasses: [NSURL.self],
                                        options: [.urlReadingFileURLsOnly: true])
            ? .copy : []
    }

    /// Cheap stand-in so `operation(for:)` can respect read-only state.
    private var validateDropDummy: Bool {
        !MainActor.assumeIsolated { model.isReadOnly }
    }

    // MARK: Drop indicator

    /// Resolves the destination folder from the row under the drag and
    /// draws the insertion line / folder highlight.
    private func updateDropIndicator(_ sender: NSDraggingInfo) {
        let point = convert(sender.draggingLocation, from: nil)
        let rowIndex = row(at: point)
        let folder: String
        let lineY: CGFloat
        var folderRow: Int?
        // Folder rows show only the highlight, no insertion line.
        var showLine = true

        if rowIndex >= 0, rowIndex < rows.count {
            let node = rows[rowIndex].node
            if node.isDirectory {
                folder = node.path
                folderRow = rowIndex
                showLine = false
                lineY = 0
            } else {
                // A file row targets its containing folder; the line marks
                // the row's top edge.
                folder = (node.path as NSString).deletingLastPathComponent
                let rect = rect(ofRow: rowIndex)
                lineY = rect.minY - 1
            }
        } else {
            // Empty space: the folder being browsed; line at the bottom.
            folder = currentFolder
            lineY = bounds.height - 1
        }
        dragTargetFolder = folder

        // Insertion line, indented so it starts exactly where entry names
        // render (indent + chevron gutter + icon + gap), with a small
        // diamond marking the landing point at the line's left end.
        dropLine.isHidden = !showLine
        dropDiamond.isHidden = !showLine
        if showLine {
            let lineX = CGFloat(indentDepth(ofFolder: folder)) * ExploreTableNSView.indentPerDepth
                + ExploreTableNSView.disclosureGutterWidth + 2
                + ExploreTableNSView.rowIconWidth + 4
            let diamondSize: CGFloat = 10
            // The diamond is drawn inset within its frame, so its right point
            // sits slightly inside the frame's right edge. Center the diamond
            // vertically on the line and start the line exactly at that point.
            dropDiamond.frame = NSRect(x: lineX,
                                       y: lineY + 1 - diamondSize / 2,
                                       width: diamondSize, height: diamondSize)
            let lineStartX = lineX + diamondSize - 1.25
            dropLine.frame = NSRect(x: lineStartX, y: max(0, lineY),
                                    width: max(0, bounds.width - lineStartX), height: 2)
        }

        // Folder highlight (replaces any previous one).
        if let previous = highlightedRow {
            previous.backgroundColor = highlightedRowColor
            highlightedRow = nil
        }
        if let folderRow,
           let rowView = rowView(atRow: folderRow, makeIfNecessary: true) {
            highlightedRowColor = rowView.backgroundColor
            rowView.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.35)
            highlightedRow = rowView
        }
    }

    /// Outline depth at which `folder`'s children render: 0 for the folder
    /// being browsed, +1 per path component below it.
    private func indentDepth(ofFolder folder: String) -> Int {
        let prefix = currentFolder.isEmpty ? "" : currentFolder + "/"
        guard folder.hasPrefix(prefix) else { return 0 }
        let relative = folder.dropFirst(prefix.count)
        return relative.split(separator: "/", omittingEmptySubsequences: true).count
    }

    private func clearDropIndicator() {
        dragTargetFolder = nil
        dropLine.isHidden = true
        dropDiamond.isHidden = true
        if let previous = highlightedRow {
            previous.backgroundColor = highlightedRowColor
            highlightedRow = nil
        }
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let rowIndex = row(at: point)
        guard rowIndex >= 0, rowIndex < rows.count else { return nil }
        lastMenuRow = rowIndex
        let menu = NSMenu()
        let formatSupportsPreview = MainActor.assumeIsolated {
            model.listing?.format.supportsSingleExport == true
        }
        if formatSupportsPreview, let node = rowAt(rowIndex)?.node,
           !node.isDirectory {
            menu.addItem(withTitle: "Preview",
                         action: #selector(previewMenuAction), keyEquivalent: "")
                .target = self
            menu.addItem(.separator())
        }
        let readOnly = MainActor.assumeIsolated { model.isReadOnly }
        if !readOnly {
            menu.addItem(withTitle: "Export…",
                         action: #selector(exportMenuAction), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Rename…",
                         action: #selector(renameMenuAction), keyEquivalent: "").target = self
            menu.addItem(.separator())
            let delete = menu.addItem(withTitle: "Delete",
                                      action: #selector(deleteMenuAction), keyEquivalent: "")
            delete.target = self
        }
        return menu.items.isEmpty ? nil : menu
    }

    private var lastMenuRow: Int?

    private var menuNode: ArchiveTreeNode? {
        lastMenuRow.flatMap { rowAt($0)?.node }
    }

    @objc private func previewMenuAction() {
        guard let node = menuNode else { return }
        onPreview?(node)
    }

    @objc private func exportMenuAction() {
        guard let node = menuNode else { return }
        onExport?(node)
    }

    @objc private func renameMenuAction() {
        guard let node = menuNode else { return }
        onRename?(node)
    }

    @objc private func deleteMenuAction() {
        guard let node = menuNode else { return }
        onDelete?([node])
    }

    // MARK: Helpers

    private static let modifiedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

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

    static func formatBytes(_ value: Int64) -> String {
        guard value >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func fileIcon(named name: String, isDirectory: Bool) -> NSImage {
        if isDirectory { return NSWorkspace.shared.icon(for: .folder) }
        let ext = (name as NSString).pathExtension
        if ext.isEmpty { return NSWorkspace.shared.icon(for: .data) }
        if let type = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: type)
        }
        return NSWorkspace.shared.icon(for: .data)
    }
}

// MARK: - Name cell

/// A text cell that contributes nothing to the drag image, so Kind/Size/…
/// columns never add themselves to a row drag's image.
private final class DragSilentCellView: NSTableCellView {
    override var draggingImageComponents: [NSDraggingImageComponent] { [] }
}

/// One Name-column row: depth indent, disclosure chevron, system file icon,
/// and the truncating entry name. Laid out manually because the indent
/// changes per row.
final class ExploreNameCellView: NSTableCellView {
    private let indentView = NSView()
    private let chevron = NSButton()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var indentWidth: CGFloat = 0
    private var onToggle: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        indentView.wantsLayer = true

        chevron.isBordered = false
        chevron.imagePosition = .imageOnly
        chevron.imageScaling = .scaleProportionallyDown
        chevron.target = self
        chevron.action = #selector(toggleClicked)
        chevron.setButtonType(.momentaryChange)

        iconView.imageScaling = .scaleProportionallyDown

        label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = .labelColor

        addSubview(indentView)
        addSubview(chevron)
        addSubview(iconView)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(row: ExploreModel.DetailRow, expanded: Bool,
                   toggleHandler: @escaping () -> Void) {
        indentWidth = CGFloat(row.depth) * ExploreTableNSView.indentPerDepth
        onToggle = toggleHandler
        let node = row.node
        chevron.isHidden = !row.canExpand
        chevron.image = NSImage(systemSymbolName: expanded
                                ? "chevron.down" : "chevron.right",
                                accessibilityDescription: nil)
        chevron.contentTintColor = .secondaryLabelColor
        iconView.image = ExploreTableNSView.fileIcon(named: node.name,
                                                     isDirectory: node.isDirectory)
        label.stringValue = node.name
        needsLayout = true
    }

    @objc private func toggleClicked() {
        onToggle?()
    }

    /// Custom drag image: just the entry name (no full-row snapshot).
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let name = label.stringValue
        guard !name.isEmpty else { return [] }
        let font = label.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ]
        let textSize = (name as NSString).size(withAttributes: attributes)
        let imageSize = NSSize(width: ceil(textSize.width) + 12,
                               height: ceil(textSize.height) + 8)
        let image = NSImage(size: imageSize)
        image.lockFocus()
        let box = NSRect(origin: .zero, size: imageSize)
        let border = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5),
                                  xRadius: 5, yRadius: 5)
        NSColor.windowBackgroundColor.setFill()
        border.fill()
        NSColor.separatorColor.setStroke()
        border.stroke()
        (name as NSString).draw(
            at: NSPoint(x: 6, y: (imageSize.height - textSize.height) / 2),
            withAttributes: attributes)
        image.unlockFocus()
        let component = NSDraggingImageComponent(key: .label)
        component.frame = NSRect(origin: .zero, size: imageSize)
        component.contents = image
        return [component]
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let gutter = ExploreTableNSView.disclosureGutterWidth
        let iconWidth = ExploreTableNSView.rowIconWidth
        var x = indentWidth
        chevron.frame = NSRect(x: x, y: (height - 14) / 2, width: gutter, height: 14)
        x += gutter + 2
        iconView.frame = NSRect(x: x, y: (height - iconWidth) / 2,
                                width: iconWidth, height: iconWidth)
        x += iconWidth + 4
        label.frame = NSRect(x: x, y: (height - label.intrinsicContentSize.height) / 2,
                             width: max(0, bounds.width - x - 4),
                             height: label.intrinsicContentSize.height)
    }
}


// MARK: - Drop-line diamond marker

/// Hollow accent-outlined diamond marking the exact drop point at the left
/// end of the insertion line. Draws its path directly instead of rotating a
/// square layer: setting a layer's frame while a transform is active is
/// undefined behavior, which previously left the marker rendering as a
/// square every time the indicator geometry was recomputed.
private final class DropDiamondView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 1.25, dy: 1.25)
        guard inset.width > 0, inset.height > 0 else { return }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: inset.midX, y: inset.minY))
        path.line(to: NSPoint(x: inset.maxX, y: inset.midY))
        path.line(to: NSPoint(x: inset.midX, y: inset.maxY))
        path.line(to: NSPoint(x: inset.minX, y: inset.midY))
        path.close()
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}
