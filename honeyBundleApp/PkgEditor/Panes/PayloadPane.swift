import SwiftUI
import AppKit
import PackageKit

/// Payload pane for `.honeypkg` projects (honeypkg-window-plan.md §5.3):
/// a destination hierarchy tree on the left, per-item inspection on
/// the right. Rows show live source facts — size, modified date,
/// ownership, POSIX mode — read at render time; owner/group/perms
/// and the "do not modify" flag edit the schema, but build time is
/// the only place the staged copies actually change (sources are
/// never touched). Folders derive from item destinations, standard
/// install locations, and user-created empty folders. The read-only
/// tree/inspector view for `.pkg` files lives in the viewer
/// (`ViewerPayloadPane`).
struct PayloadPane: View {
    @Bindable var model: PkgEditorModel

    @State private var expandedFolders: Set<String> = []
    @State private var didSeedExpansion = false
    @State private var selectedDestination: String = "/"
    @State private var filter: PayloadFilter = .all

    // Inspector edit state, reset whenever the selection changes.
    @State private var ownerText = ""
    @State private var groupText = ""
    @State private var permissionsText = ""
    @State private var doNotModify = false
    @State private var modeSelection: SourceMode = .absolute
    @State private var ownerCustom = false
    @State private var groupCustom = false
    @FocusState private var focusedField: MetadataField?

    static let detailDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    var body: some View {
        if let component = model.scopedProjectComponent {
            projectPayloadView(component)
        } else {
            ContentUnavailableView("No Component", systemImage: "cube.box",
                                   description: Text("Select a component in the sidebar."))
        }
    }

    private func projectPayloadView(_ component: HoneyComponent) -> some View {
        let nodes = buildPayloadTree(items: component.payloadItems,
                                     userFolders: component.folders)
        let visible = prune(nodes)
        return VStack(alignment: .leading, spacing: 14) {
            headerRow(component)
            HStack(alignment: .top, spacing: 14) {
                treeCard(component: component, nodes: visible)
                inspectorCard(component: component)
                    .frame(width: 360)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            guard !didSeedExpansion else { return }
            didSeedExpansion = true
            // Expand the empty template hierarchy on first
            // open so the standard install locations are visible.
            expandedFolders.formUnion(emptyFolderPaths(in: nodes))
        }
    }

    // MARK: Header

    @ViewBuilder
    private func headerRow(_ component: HoneyComponent) -> some View {
        HStack(spacing: 10) {
            Button("Add Files…") {
                model.pickPayloadSources(defaultDestination: selectedDestination)
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.medium))
            .foregroundStyle(HoneyBrand.start)
            Button("Stage Path Folder…") {
                model.promptAddFolder(parentDestination: selectedDestination)
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.medium))
            .foregroundStyle(HoneyBrand.start)
            Text("Destination: \(selectedDestination)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer()
            ZimBubbleGroup {
                ZimChip(title: "All Files", selected: filter == .all) { filter = .all }
                ZimChip(title: "Executables", selected: filter == .executables) {
                    filter = .executables
                }
                ZimChip(title: "Broken Links", selected: filter == .broken) {
                    filter = .broken
                }
            }
        }
    }

    // MARK: Tree card

    @ViewBuilder
    private func treeCard(component: HoneyComponent,
                          nodes: [PayloadTreeNode]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Destination Hierarchy")
                    .zimMicroLabelStyle()
                Spacer()
                Text("KIND")
                    .zimMicroLabelStyle()
                    .frame(width: 54, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(HoneyPalette.cardFill.opacity(0.6))

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(flattenedRows(nodes).enumerated()), id: \.offset) {
                        index, pair in
                        treeRow(pair.node, depth: pair.depth, rowIndex: index,
                                component: component)
                    }
                }
                .padding(.vertical, 6)
            }

            // Finder-style path bar: sits outside the scroll view so
            // rows can never cover it.
            Divider()

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 10))
                    .foregroundStyle(HoneyPalette.textSecondary)
                Text(model.payloadSelection ?? "No selection")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(model.payloadSelection == nil
                                     ? HoneyPalette.textSecondary
                                     : HoneyPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(HoneyPalette.cardFill.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zimCard()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Depth-first flattening of the visible tree; collapsed
    /// folders hide their subtree.
    private func flattenedRows(_ nodes: [PayloadTreeNode],
                               depth: Int = 0) -> [(node: PayloadTreeNode, depth: Int)] {
        var rows: [(node: PayloadTreeNode, depth: Int)] = []
        for node in nodes {
            rows.append((node, depth))
            if case .folder(let path, _, _, let children) = node,
               expandedFolders.contains(path) {
                rows.append(contentsOf: flattenedRows(children, depth: depth + 1))
            }
        }
        return rows
    }

    /// Prunes the tree to the active filter. Folders survive when
    /// anything beneath them matches.
    private func prune(_ nodes: [PayloadTreeNode]) -> [PayloadTreeNode] {
        guard filter != .all else { return nodes }
        var kept: [PayloadTreeNode] = []
        for node in nodes {
            switch node {
            case .item(let item):
                if matchesFilter(item) { kept.append(node) }
            case .folder(let path, let kind, let isEmpty, let children):
                let pruned = prune(children)
                if !pruned.isEmpty {
                    kept.append(.folder(path: path, kind: kind,
                                        isEmpty: isEmpty, children: pruned))
                }
            }
        }
        return kept
    }

    private func matchesFilter(_ item: HoneyPayloadItem) -> Bool {
        let facts = model.payloadSourceFacts(for: item)
        switch filter {
        case .all:
            return true
        case .executables:
            return (facts.posixPermissions ?? 0) & 0o111 != 0
        case .broken:
            return !facts.exists
        }
    }

    @ViewBuilder
    private func treeRow(_ node: PayloadTreeNode, depth: Int,
                         rowIndex: Int, component: HoneyComponent) -> some View {
        switch node {
        case .folder(let path, let kind, let isEmpty, let children):
            FolderDropRow(path: path, kind: kind, isEmpty: isEmpty,
                          hasChildren: !children.isEmpty,
                          depth: depth, rowIndex: rowIndex, component: component,
                          model: model,
                          isExpanded: expandedFolders.contains(path),
                          onToggleExpand: {
                if expandedFolders.contains(path) {
                    expandedFolders.remove(path)
                } else {
                    expandedFolders.insert(path)
                }
            }, onSelect: {
                model.payloadSelection = path
                selectedDestination = path
            }, onDrop: { dropped in
                handleDrop(dropped, onto: path, component: component)
            })
        case .item(let item):
            let facts = model.payloadSourceFacts(for: item)
            ItemDropRow(item: item, facts: facts,
                        name: displayName(for: item.destination),
                        kind: kindLabel(facts),
                        depth: depth, rowIndex: rowIndex, model: model,
                        onSelect: {
                model.payloadSelection = item.destination
                // Adding from an item row targets its parent folder.
                selectedDestination = parentDestination(of: item.destination)
            }, onDrop: { dropped in
                handleDrop(dropped,
                           onto: parentDestination(of: item.destination),
                           component: component)
            })
        }
    }

    // MARK: Inspector card

    @ViewBuilder
    private func inspectorCard(component: HoneyComponent) -> some View {
        VStack(spacing: 0) {
            if let selection = model.payloadSelection,
               let item = component.payloadItems
                   .first(where: { $0.destination == selection }) {
                itemInspector(item)
            } else if let selection = model.payloadSelection {
                folderInspector(path: selection, component: component)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.title)
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Text("Select a file or folder to inspect")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .zimCard()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func itemInspector(_ item: HoneyPayloadItem) -> some View {
        let facts = model.payloadSourceFacts(for: item)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Identity
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName(for: item.destination))
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(identitySubtitle(item, facts))
                        .font(.system(size: 11))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // On-disk state
                HStack(spacing: 6) {
                    Image(systemName: facts.exists
                          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                    Text(facts.exists ? "Source file present" : "Source file missing")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(facts.exists ? Color.green : Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((facts.exists ? Color.green : Color.orange).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder((facts.exists ? Color.green : Color.orange).opacity(0.3),
                                      lineWidth: 1)
                }

                // Source
                VStack(alignment: .leading, spacing: 7) {
                    Text("Source")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)
                    VStack(spacing: 0) {
                        ZimFieldRow("Resolved Path", value: facts.resolvedURL.path,
                                    mono: true, plain: true)
                        ZimFieldRow("Stored Path", value: item.path,
                                    mono: true, showsDivider: false, plain: true)
                    }
                    .padding(.horizontal, 2)
                    // Driven through a Binding so every tap runs the
                    // handler, including re-tapping the already-selected
                    // "Bundle" segment (where `onChange` would not fire).
                    Picker("Source Mode", selection: Binding(
                        get: { modeSelection },
                        set: { newValue in
                            modeSelection = newValue
                            if newValue == .bundled {
                                if item.sourceMode != .bundled {
                                    if !model.makePayloadItemBundled(
                                        destination: item.destination) {
                                        modeSelection = item.sourceMode
                                    }
                                } else if model.isPendingBundle(
                                    payloadDestination: item.destination) {
                                    // Already staged: confirm again.
                                    _ = model.reconfirmPendingBundle(
                                        destination: item.destination)
                                } else {
                                    // Saved bundle: locked to bundled.
                                    model.noteAlreadyBundled(
                                        destination: item.destination)
                                }
                            } else if newValue != item.sourceMode {
                                if !model.changePayloadItemMode(
                                    destination: item.destination, mode: newValue) {
                                    modeSelection = item.sourceMode
                                }
                            }
                        }
                    )) {
                        // A saved bundle locks the item to bundled;
                        // a staged (pending) bundle can still switch
                        // away before Save.
                        if !(item.sourceMode == .bundled
                            && !model.isPendingBundle(payloadDestination: item.destination)) {
                            Text("Absolute").tag(SourceMode.absolute)
                            Text("Relative").tag(SourceMode.relative)
                        }
                        Text("Bundle").tag(SourceMode.bundled)
                    }
                    .pickerStyle(.segmented)
                    if model.isPendingBundle(payloadDestination: item.destination) {
                        Text("Staged bundle — copies into the project on Save.")
                            .font(.system(size: 11))
                            .foregroundStyle(HoneyPalette.textSecondary)
                    }
                }

                // Ownership & POSIX mode (build-time only)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Ownership & POSIX Mode")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)
                    VStack(spacing: 0) {
                        ownershipDropdown("Owner", isOwner: true)
                        ownershipDropdown("Group", isOwner: false)
                        metadataField("Permissions", text: $permissionsText,
                                      field: .permissions)
                        Divider().opacity(0.5)
                        Toggle("Do not modify", isOn: $doNotModify)
                            .font(.callout)
                            .padding(.vertical, 7)
                            .onChange(of: doNotModify) { _, _ in
                                commitItemMetadata(item)
                            }
                        Divider().opacity(0.5)
                        permissionMatrix(for: item, facts: facts)
                            .padding(.vertical, 8)
                        ZimFieldRow("Symbolic",
                                    value: permissionsSymbolic(
                                        current: currentMode(for: item, facts: facts),
                                        isDirectory: facts.isDirectory),
                                    mono: true, showsDivider: false, plain: true)
                    }
                    .padding(.horizontal, 2)
                }

                // Details
                VStack(alignment: .leading, spacing: 7) {
                    Text("Details")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)
                    VStack(spacing: 0) {
                        ZimFieldRow("Destination", value: item.destination,
                                    mono: true, plain: true)
                        detailValueRow("Size",
                                       value: facts.size.map {
                                           GeneralPane.formatBytes($0)
                                       })
                        detailValueRow("Modified",
                                       value: facts.modifiedAt.map {
                                           Self.detailDateFormatter.string(from: $0)
                                       })
                    }
                    .padding(.horizontal, 2)
                }

                HStack(spacing: 10) {
                    Button("Remove") {
                        model.removeProjectPayloadItem(destination: item.destination)
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.red)
                    Spacer()
                    Button {
                        model.revealInFinder(fileURL: facts.resolvedURL)
                    } label: {
                        Label("Reveal in Finder", systemImage: "finder")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HoneyBrand.start)
                    .disabled(!facts.exists)
                }
            }
            .padding(14)
        }
        .task(id: model.payloadSelection) {
            syncInspectorState(for: item)
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil && newValue == nil {
                commitItemMetadata(item)
            }
        }
    }

    @ViewBuilder
    private func folderInspector(path: String, component: HoneyComponent) -> some View {
        let info = folderInfo(path: path, component: component)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName(for: path))
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Folder • \(kindLabel(info.kind))")
                        .font(.system(size: 11))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 0) {
                    ZimFieldRow("Destination", value: path,
                                mono: true, showsDivider: false, plain: true)
                }
                .padding(.horizontal, 2)

                if let folder = info.folder {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Ownership & POSIX Mode")
                            .zimMicroLabelStyle()
                            .padding(.leading, 2)
                        VStack(spacing: 0) {
                            ownershipDropdown("Owner", isOwner: true)
                            ownershipDropdown("Group", isOwner: false)
                            metadataField("Permissions", text: $permissionsText,
                                          field: .permissions)
                            Divider().opacity(0.5)
                            Toggle("Do not modify", isOn: $doNotModify)
                                .font(.callout)
                                .padding(.vertical, 7)
                                .onChange(of: doNotModify) { _, _ in
                                    commitFolderMetadata(path)
                                }
                            Divider().opacity(0.5)
                            permissionMatrix(folder: folder)
                                .padding(.vertical, 8)
                            ZimFieldRow("Symbolic",
                                        value: permissionsSymbolic(
                                            current: folderPermissionCurrent(folder: folder),
                                            isDirectory: true),
                                        mono: true, showsDivider: false, plain: true)
                        }
                        .padding(.horizontal, 2)
                    }
                } else {
                    Text("Standard install location. Add a folder or file to place content here.")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                }

                if info.kind == .user {
                    HStack(spacing: 10) {
                        Button("Remove") {
                            model.removeProjectFolder(destination: path)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.red)
                        Spacer()
                    }
                }
            }
            .padding(14)
        }
        .task(id: model.payloadSelection) {
            syncInspectorState(folder: info.folder)
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil && newValue == nil, info.folder != nil {
                commitFolderMetadata(path)
            }
        }
    }

    /// §11 details layout: the field name sits on its own row and
    /// the value on the next row, right-aligned across the full row
    /// width. An empty value keeps the inline `-`.
    @ViewBuilder
    private func detailValueRow(_ label: String, value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
                Text(value)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 7)
            Divider().opacity(0.5)
        } else {
            ZimFieldRow(label, value: "—", plain: true)
        }
    }

    /// Owner/group selector: presets from a dropdown, with a
    /// "Custom…" entry that swaps the control for a free-text field
    /// so any uid/gid or name can be typed. "None" clears the value.
    @ViewBuilder
    private func ownershipDropdown(_ label: String, isOwner: Bool) -> some View {
        let presets: [String] = isOwner
            ? ["None"] + Self.ownerPresets
            : ["None"] + Self.groupPresets
        let field: MetadataField = isOwner ? .owner : .group
        let isCustom = isOwner ? ownerCustom : groupCustom
        VStack(spacing: 0) {
            HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer(minLength: 12)
            if isCustom {
                HStack(spacing: 6) {
                    TextField(label, text: isOwner ? $ownerText : $groupText)
                        .font(.system(.callout, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 110)
                        .focused($focusedField, equals: field)
                    Button {
                        if isOwner { ownerCustom = false } else { groupCustom = false }
                    } label: {
                        Label("Preset", systemImage: "chevron.down")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Picker(label, selection: Binding(
                    get: { (isOwner ? ownerText : groupText).isEmpty ? "None" : (isOwner ? ownerText : groupText) },
                    set: { newValue in
                        if newValue == "Custom…" {
                            if isOwner { ownerCustom = true } else { groupCustom = true }
                        } else if isOwner {
                            ownerText = newValue == "None" ? "" : newValue
                        } else {
                            groupText = newValue == "None" ? "" : newValue
                        }
                    })) {
                    ForEach(presets, id: \.self) { preset in
                        Text(preset).tag(preset)
                    }
                    Text("Custom…").tag("Custom…")
                }
                .pickerStyle(.menu)
                .font(.system(.callout, design: .monospaced))
                .frame(maxWidth: 160)
            }
        }
        .padding(.vertical, 7)
        Divider().opacity(0.5)
    }
    }

    private func metadataField(_ label: String, text: Binding<String>,
                               field: MetadataField) -> some View {
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label)
                    .foregroundStyle(HoneyPalette.textSecondary)
                Spacer(minLength: 12)
                TextField(label, text: text)
                    .font(.system(.callout, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 160)
                    .focused($focusedField, equals: field)
            }
            .padding(.vertical, 7)
            Divider().opacity(0.5)
        }
    }

    /// Editable R/W/X grid. Toggling a square rewrites the octal
    /// permissions and commits immediately.
    @ViewBuilder
    private func permissionMatrix(for item: HoneyPayloadItem,
                                  facts: PkgEditorModel.PayloadSourceFacts) -> some View {
        let current = currentMode(for: item, facts: facts)
        matrixBody(current: current) { newMode in
            permissionsText = String(newMode & 0o777, radix: 8)
            commitItemMetadata(item)
        }
    }

    @ViewBuilder
    private func permissionMatrix(folder: HoneyFolder) -> some View {
        matrixBody(current: folderPermissionCurrent(folder: folder)) { newMode in
            permissionsText = String(newMode & 0o777, radix: 8)
            commitFolderMetadata(folder.destination)
        }
    }

    /// The mode the folder matrix edits: typed permissions first,
    /// then stored, then a plain-directory default.
    private func folderPermissionCurrent(folder: HoneyFolder) -> Int {
        let current = (permissionsText.isEmpty ? nil : Int(permissionsText, radix: 8))
            ?? folder.permissions.flatMap { Int($0, radix: 8) }
            ?? 0o755
        return current & 0o777
    }

    /// Standard 10-character permissions rendering, e.g.
    /// `-rwxr-xr-x` for files and `drwxr-xr-x` for folders.
    private func permissionsSymbolic(current: Int, isDirectory: Bool) -> String {
        let masked = current & 0o777
        var result = isDirectory ? "d" : "-"
        let triplets: [(Int, Character, Character, Character)] = [
            ((masked >> 6) & 7, "r", "w", "x"),
            ((masked >> 3) & 7, "r", "w", "x"),
            (masked & 7, "r", "w", "x"),
        ]
        for (bits, read, write, exec) in triplets {
            result.append(bits & 4 != 0 ? read : "-")
            result.append(bits & 2 != 0 ? write : "-")
            result.append(bits & 1 != 0 ? exec : "-")
        }
        return result
    }

    private func matrixBody(current: Int,
                            onToggle: @escaping (Int) -> Void) -> some View {
        let current = current & 0o777
        // Each row carries its own read/write/exec masks.
        let rows: [(String, Int, Int, Int, Int)] = [
            ("Owner", (current >> 6) & 7, 0o400, 0o200, 0o100),
            ("Group", (current >> 3) & 7, 0o040, 0o020, 0o010),
            ("Everyone", current & 7, 0o004, 0o002, 0o001),
        ]
        return VStack(spacing: 6) {
            HStack {
                Text("").frame(width: 64, alignment: .leading)
                Spacer()
                HStack(spacing: 14) {
                    ForEach(["Read", "Write", "Exec"], id: \.self) { title in
                        Text(title)
                            .font(.system(size: 10))
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .frame(width: 34)
                    }
                }
            }
            ForEach(rows, id: \.0) { title, bits, readMask, writeMask, execMask in
                HStack {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    Spacer()
                    HStack(spacing: 14) {
                        matrixSquare(set: bits & 4 != 0) {
                            onToggle(current ^ readMask)
                        }
                        matrixSquare(set: bits & 2 != 0) {
                            onToggle(current ^ writeMask)
                        }
                        matrixSquare(set: bits & 1 != 0) {
                            onToggle(current ^ execMask)
                        }
                    }
                }
            }
        }
    }

    private func matrixSquare(set: Bool, onTap: @escaping () -> Void) -> some View {
        // Fixed 34×16 cell: the whole cell toggles in both states.
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(set ? HoneyBrand.start : Color.clear)
                .frame(width: 16, height: 16)
            if !set {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
                    .frame(width: 16, height: 16)
            }
            if set {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 34, height: 16)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    // MARK: State sync & commits

    private func syncInspectorState(for item: HoneyPayloadItem) {
        ownerText = item.owner ?? ""
        groupText = item.group ?? ""
        ownerCustom = !Self.ownerPresets.contains(item.owner ?? "")
        groupCustom = !Self.groupPresets.contains(item.group ?? "")
        permissionsText = item.permissions ?? ""
        doNotModify = item.doNotModify
        modeSelection = item.sourceMode
    }

    private func syncInspectorState(folder: HoneyFolder?) {
        ownerText = folder?.owner ?? ""
        groupText = folder?.group ?? ""
        ownerCustom = !Self.ownerPresets.contains(folder?.owner ?? "")
        groupCustom = !Self.groupPresets.contains(folder?.group ?? "")
        permissionsText = folder?.permissions ?? ""
        doNotModify = folder?.doNotModify ?? false
    }

    /// Preset owner/group values offered by the dropdowns (excluding
    /// the "None" sentinel, which maps to an empty value).
    static var ownerPresets: [String] {
        Array(Set(["root", "admin", "_lpadmin", "_www", NSUserName()])).sorted()
    }

    static var groupPresets: [String] {
        ["root", "wheel", "admin", "staff", "_lpadmin"]
    }

    private func commitItemMetadata(_ item: HoneyPayloadItem) {
        model.updatePayloadItemMetadata(
            destination: item.destination,
            owner: ownerText.isEmpty ? nil : ownerText,
            group: groupText.isEmpty ? nil : groupText,
            permissions: permissionsText.isEmpty ? nil : permissionsText,
            doNotModify: doNotModify)
    }

    private func commitFolderMetadata(_ destination: String) {
        model.updateFolderMetadata(
            destination: destination,
            owner: ownerText.isEmpty ? nil : ownerText,
            group: groupText.isEmpty ? nil : groupText,
            permissions: permissionsText.isEmpty ? nil : permissionsText,
            doNotModify: doNotModify)
    }

    /// The mode the matrix edits: stored permissions first, then
    /// the live source mode, then a plain-file default.
    private func currentMode(for item: HoneyPayloadItem,
                             facts: PkgEditorModel.PayloadSourceFacts) -> Int {
        if !permissionsText.isEmpty, let text = Int(permissionsText, radix: 8) {
            return text & 0o777
        }
        if let stored = item.permissions.flatMap({ Int($0, radix: 8) }) {
            return stored & 0o777
        }
        if let live = facts.posixPermissions {
            return live & 0o777
        }
        return 0o644
    }

    // MARK: Formatting

    /// The folder a destination lives in (`/` for top-level).
    private func parentDestination(of destination: String) -> String {
        let segments = destination.split(separator: "/")
        guard segments.count > 1 else { return "/" }
        return "/" + segments.dropLast().joined(separator: "/")
    }

    /// Drag placement: drop an item or user folder onto a folder
    /// row to re-plan its destination beneath that folder. Drops
    /// keep the source; only the planned destination moves.
    private func handleDrop(_ dropped: String, onto target: String,
                            component: HoneyComponent) {
        selectedDestination = target
        guard let name = dropped.split(separator: "/").last,
              !name.isEmpty else { return }
        let newDestination = target == "/"
            ? String("/") + String(name)
            : target + "/" + String(name)
        if component.payloadItems.contains(where: { $0.destination == dropped }) {
            guard parentDestination(of: dropped) != target else { return }
            model.movePayloadItem(destination: dropped, to: newDestination)
        } else if component.folders.contains(where: { $0.destination == dropped }) {
            // Never move a folder into itself or a descendant.
            guard dropped != target, !target.hasPrefix(dropped + "/") else { return }
            model.moveFolder(destination: dropped, to: newDestination)
        }
    }

    private func displayName(for path: String) -> String {
        String(path.split(separator: "/").last ?? "")
    }

    private func kindLabel(_ facts: PkgEditorModel.PayloadSourceFacts) -> String {
        if facts.isDirectory { return "Folder" }
        if facts.isSymlink { return "Symlink" }
        return "File"
    }

    private func identitySubtitle(_ item: HoneyPayloadItem,
                                  _ facts: PkgEditorModel.PayloadSourceFacts) -> String {
        if facts.isDirectory { return "Folder" }
        if facts.isSymlink { return "Symlink" }
        if let size = facts.size {
            return "File • \(GeneralPane.formatBytes(size))"
        }
        return "File"
    }

    private func kindLabel(_ kind: PayloadFolderKind) -> String {
        switch kind {
        case .template: return "Standard location"
        case .user: return "User-created folder"
        case .derived: return "Derived folder"
        }
    }

    private func folderInfo(path: String,
                            component: HoneyComponent) -> (kind: PayloadFolderKind,
                                                            folder: HoneyFolder?) {
        if let folder = component.folders.first(where: { $0.destination == path }) {
            return (.user, folder)
        }
        if payloadTemplateFolders.contains(path) {
            return (.template, nil)
        }
        return (.derived, nil)
    }

}

enum PayloadFilter {
    case all
    case executables
    case broken
}

enum MetadataField: Hashable {
    case owner
    case group
    case permissions
}

/// How a folder node came to exist: a built-in standard install
/// location, a folder the user created, or an ancestor implied by
/// a payload item's destination.
enum PayloadFolderKind {
    case template
    case user
    case derived
}

/// One destination-tree node: a folder, or a payload item itself.
enum PayloadTreeNode {
    case folder(path: String, kind: PayloadFolderKind, isEmpty: Bool,
                children: [PayloadTreeNode])
    case item(HoneyPayloadItem)
}

/// Standard install locations shown in every payload tree. They
/// are display templates only: nothing is persisted for them until
/// a file or user folder lands beneath them.
let payloadTemplateFolders: [String] = [
    "/Applications",
    "/Library",
    "/Library/Application Support",
    "/Library/Automator",
    "/Library/Documentation",
    "/Library/Extensions",
    "/Library/Filesystems",
    "/Library/Frameworks",
    "/Library/Input Methods",
    "/Library/Internet Plug-Ins",
    "/Library/Keyboard Layouts",
    "/Library/LaunchAgents",
    "/Library/LaunchDaemons",
    "/Library/PreferencePanes",
    "/Library/Preferences",
    "/Library/Printers",
    "/Library/PrivilegedHelperTools",
    "/Library/QuickLook",
    "/Library/QuickTime",
    "/Library/Screen Savers",
    "/Library/Scripts",
    "/Library/Services",
    "/Library/Widgets",
    "/Users",
    "/Users/Shared",
]

/// Builds the destination hierarchy from three sources: the
/// standard template locations, the component's user-created
/// folders, and folders implied by item destinations. Folder
/// nodes sort before items, both alphabetically. A folder is
/// `isEmpty` when no payload item sits beneath it.
func buildPayloadTree(items: [HoneyPayloadItem],
                      userFolders: [HoneyFolder]) -> [PayloadTreeNode] {
    var byParent: [String: [HoneyPayloadItem]] = [:]
    var folderKinds: [String: PayloadFolderKind] = [:]
    for path in payloadTemplateFolders {
        folderKinds[path] = .template
    }
    var folderPaths: Set<String> = Set(folderKinds.keys)
    for folder in userFolders {
        folderKinds[folder.destination] = .user
        folderPaths.insert(folder.destination)
        // Ancestors of a user folder appear as derived folders.
        let segments = folder.destination.split(separator: "/")
        for end in 1..<segments.count {
            let ancestor = "/" + segments.prefix(end).joined(separator: "/")
            folderPaths.insert(ancestor)
            if folderKinds[ancestor] == nil { folderKinds[ancestor] = .derived }
        }
    }
    for item in items {
        let segments = item.destination.split(separator: "/")
        // Every ancestor folder of the destination is a tree node.
        for end in 1..<segments.count {
            let ancestor = "/" + segments.prefix(end).joined(separator: "/")
            folderPaths.insert(ancestor)
            if folderKinds[ancestor] == nil { folderKinds[ancestor] = .derived }
        }
        let parent = segments.count > 1
            ? "/" + segments.dropLast().joined(separator: "/")
            : "/"
        byParent[parent, default: []].append(item)
    }
    func hasItemsBeneath(_ path: String) -> Bool {
        let prefix = path == "/" ? "/" : path + "/"
        return items.contains {
            $0.destination == path || $0.destination.hasPrefix(prefix)
        }
    }
    func children(of path: String) -> [PayloadTreeNode] {
        var nodes: [PayloadTreeNode] = []
        let prefix = path == "/" ? "/" : path + "/"
        let subfolders = folderPaths
            .filter { $0 != path && $0.hasPrefix(prefix)
                && !$0.dropFirst(prefix.count).contains("/") }
            .sorted()
        for subfolder in subfolders {
            nodes.append(.folder(path: subfolder,
                                 kind: folderKinds[subfolder] ?? .derived,
                                 isEmpty: !hasItemsBeneath(subfolder),
                                 children: children(of: subfolder)))
        }
        for item in (byParent[path] ?? []).sorted(by: { $0.destination < $1.destination }) {
            nodes.append(.item(item))
        }
        return nodes
    }
    return children(of: "/")
}

/// Paths of every empty folder in a tree, for first-open expansion.
func emptyFolderPaths(in nodes: [PayloadTreeNode]) -> Set<String> {
    var paths: Set<String> = []
    for node in nodes {
        if case .folder(let path, _, let isEmpty, let children) = node {
            if isEmpty { paths.insert(path) }
            paths.formUnion(emptyFolderPaths(in: children))
        }
    }
    return paths
}

/// Drop landing marker: a hollow diamond at the icon column with
/// a hairline running right along the bottom edge of the row,
/// marking the end of the folder the drop will join.
struct DropLandingIndicator: View {
    let depth: Int

    var body: some View {
        HStack(spacing: 4) {
            Rectangle()
                .rotation(.degrees(45))
                .stroke(HoneyBrand.start, lineWidth: 1.5)
                .frame(width: 10, height: 10)
            Rectangle()
                .fill(HoneyBrand.start)
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
        .padding(.leading, CGFloat(depth) * 14)
        .padding(.horizontal, 8)
    }
}

/// One folder row in the destination tree. Owns its drop-target
/// state: a drag hovering over the row highlights the folder and
/// draws the landing diamond and line along its bottom edge,
/// showing the drop joins the end of this folder.
struct FolderDropRow: View {
    let path: String
    let kind: PayloadFolderKind
    let isEmpty: Bool
    let hasChildren: Bool
    let depth: Int
    let rowIndex: Int
    let component: HoneyComponent
    let model: PkgEditorModel
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onSelect: () -> Void
    let onDrop: (String) -> Void

    @State private var isTargeted = false

    var body: some View {
        // Standard locations with nothing placed in them yet are
        // greyed out; anything beneath makes the folder render
        // normally.
        let dimmed = kind == .template && isEmpty
        let isSelected = model.payloadSelection == path
        let hue = Color.blue

        HStack(spacing: 7) {
            if hasChildren {
                Button(action: onToggleExpand) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 14, height: 14)
            }
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(dimmed ? HoneyPalette.textSecondary : Color.blue)
            Text(String(path.split(separator: "/").last ?? ""))
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(dimmed ? HoneyPalette.textSecondary : .primary)
            Spacer(minLength: 12)
            Text("Folder")
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .padding(.leading, CGFloat(depth) * 14)
        .background(
            isTargeted
                ? AnyShapeStyle(HoneyBrand.start.opacity(0.22))
                : isSelected
                    ? AnyShapeStyle(hue.opacity(0.18))
                    : AnyShapeStyle(rowIndex.isMultiple(of: 2)
                        ? Color.clear
                        : HoneyBrand.start.opacity(0.045)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(hue.opacity(0.5), lineWidth: 1)
            }
            if isTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(HoneyBrand.start.opacity(0.6), lineWidth: 1)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if isTargeted {
                DropLandingIndicator(depth: depth)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .draggable(path)
        .dropDestination(for: String.self, action: { dropped, _ in
            if let first = dropped.first {
                onDrop(first)
            }
            return true
        }, isTargeted: { isTargeted = $0 })
    }
}

/// One payload item row in the destination tree. A drop target
/// for its parent folder: dragging over the row highlights it and
/// draws the landing diamond and line along its bottom edge.
struct ItemDropRow: View {
    let item: HoneyPayloadItem
    let facts: PkgEditorModel.PayloadSourceFacts
    let name: String
    let kind: String
    let depth: Int
    let rowIndex: Int
    let model: PkgEditorModel
    let onSelect: () -> Void
    let onDrop: (String) -> Void

    @State private var isTargeted = false

    var body: some View {
        let isSelected = model.payloadSelection == item.destination
        let hue = HoneyBrand.start

        HStack(spacing: 7) {
            Color.clear.frame(width: 14, height: 14)
            Image(systemName: "doc")
                .font(.system(size: 11))
                .foregroundStyle(facts.exists ? .green : HoneyPalette.textSecondary)
            Text(name)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            if !facts.exists {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .help("Source missing: \(item.path)")
            }
            Spacer(minLength: 12)
            Text(kind)
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .padding(.leading, CGFloat(depth) * 14)
        .background(
            isTargeted
                ? AnyShapeStyle(HoneyBrand.start.opacity(0.22))
                : isSelected
                    ? AnyShapeStyle(hue.opacity(0.18))
                    : AnyShapeStyle(rowIndex.isMultiple(of: 2)
                        ? Color.clear
                        : HoneyBrand.start.opacity(0.045)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(hue.opacity(0.5), lineWidth: 1)
            }
            if isTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(HoneyBrand.start.opacity(0.6), lineWidth: 1)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if isTargeted {
                DropLandingIndicator(depth: depth)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .draggable(item.destination)
        .dropDestination(for: String.self, action: { dropped, _ in
            if let first = dropped.first {
                onDrop(first)
            }
            return true
        }, isTargeted: { isTargeted = $0 })
    }
}
