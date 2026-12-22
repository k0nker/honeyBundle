import SwiftUI
import PackageKit

/// Payload & BOM pane (zimpkg-window-plan.md §5.3, inspo2): destination
/// hierarchy tree on the left, per-file inspector on the right. Explore
/// mode is read-only; ownership/mode editing lands with WP2.
struct PayloadPane: View {
    @Bindable var model: PkgDocumentModel

    /// Toolbar filter (plan §5.3): all entries, entries with any execute
    /// bit, or entries whose expanded file is missing on disk.
    private enum FileFilter: String, CaseIterable, Identifiable {
        case all = "All Files"
        case executables = "Executables"
        case issues = "Issues"
        var id: String { rawValue }
    }

    @State private var filter: FileFilter = .all
    /// Folders start expanded; this tracks the ones the user collapsed.
    @State private var collapsedFolders: Set<PkgNodeID> = []

    private static let inspectorWidth: CGFloat = 300

    var body: some View {
        VStack(spacing: 0) {
            filterRow
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 10)

            HStack(spacing: 14) {
                treeCard
                inspectorCard
                    .frame(width: Self.inspectorWidth)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Filter row

    private var filterRow: some View {
        HStack(spacing: 10) {
            componentChips
            Spacer()
            ZimBubbleGroup {
                ForEach(FileFilter.allCases) { option in
                    filterPill(option)
                }
            }
        }
    }

    /// Component scope chips (plan §6): shown when the product has more
    /// than one sub-package, mirroring the General pane's picker.
    @ViewBuilder
    private var componentChips: some View {
        let components = model.document?.components ?? []
        if components.count > 1 {
            HStack(spacing: 6) {
                ForEach(components.indices, id: \.self) { index in
                    ZimChip(title: components[index].name,
                            selected: model.componentScope == index,
                            systemImage: "shippingbox") {
                        model.componentScope = index
                        model.payloadSelection = nil
                        collapsedFolders = []
                    }
                }
            }
        }
    }

    private func filterPill(_ option: FileFilter) -> some View {
        let isSelected = filter == option
        return Button {
            filter = option
        } label: {
            Text(option.rawValue)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.primary : ZimPalette.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .background(
            isSelected ? ZimBrand.start.opacity(0.30) : Color.clear,
            in: Capsule()
        )
        .zimAnimated(.snappy, value: isSelected)
    }

    // MARK: Tree card

    private var treeCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Destination Hierarchy")
                    .zimMicroLabelStyle()
                Spacer()
                Text("MODE / OWNER")
                    .zimMicroLabelStyle()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(ZimPalette.cardFill.opacity(0.6))

            Divider()

            if let tree = filteredTree {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(flattenedTree(tree).enumerated()), id: \.element.0.id) { index, pair in
                            treeRow(pair.0, depth: pair.1, rowIndex: index)
                        }
                    }
                    .padding(.vertical, 6)
                }
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zimCard()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.title)
                .foregroundStyle(ZimPalette.textSecondary)
            Text("No Bill of Materials entries")
                .font(.callout)
                .foregroundStyle(ZimPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The tree for the scoped component, pruned to the active filter.
    private var filteredTree: PkgNode? {
        guard let root = model.payloadNode(componentIndex: model.componentScope) else {
            return nil
        }
        guard filter != .all else { return root }
        return prune(root)
    }

    private func prune(_ node: PkgNode) -> PkgNode? {
        if case .payloadFile = node.id {
            return matchesFilter(node) ? node : nil
        }
        let children = (node.children ?? []).compactMap { prune($0) }
        guard !children.isEmpty else { return nil }
        return PkgNode(id: node.id, name: node.name, systemImage: node.systemImage,
                       children: children, entry: node.entry)
    }

    private func matchesFilter(_ node: PkgNode) -> Bool {
        switch filter {
        case .all:
            return true
        case .executables:
            // Any execute bit set is a decent v1 heuristic; real Mach-O
            // arch scanning lands with WP4.
            return (node.entry?.mode ?? 0) & 0o111 != 0
        case .issues:
            guard let entry = node.entry else { return false }
            return model.payloadFileURL(path: entry.path) == nil
        }
    }

    /// Depth-first flattening of the visible tree; each row carries its
    /// depth so it can indent. Collapsed folders hide their subtree.
    private func flattenedTree(_ node: PkgNode, depth: Int = 0) -> [(PkgNode, Int)] {
        var rows: [(PkgNode, Int)] = [(node, depth)]
        if let children = node.childrenOptional, !children.isEmpty {
            let isExpanded = filter != .all || !collapsedFolders.contains(node.id)
            if isExpanded {
                for child in children {
                    rows.append(contentsOf: flattenedTree(child, depth: depth + 1))
                }
            }
        }
        return rows
    }

    @ViewBuilder
    private func treeRow(_ node: PkgNode, depth: Int, rowIndex: Int) -> some View {
        // Folders are selectable too — they carry their Bom directory
        // entry, so the inspector can show ownership and mode.
        let path: String? = {
            switch node.id {
            case let .payloadFile(_, filePath): return filePath
            case let .payloadFolder(_, folderPath):
                return node.entry != nil ? folderPath : nil
            }
        }()
        let isSelected = path != nil && path == model.payloadSelection
        let entry = node.entry
        let hue = node.systemImage == "folder" ? Color.blue : ZimBrand.start

        HStack(spacing: 7) {
            if let children = node.childrenOptional, !children.isEmpty {
                Button {
                    if collapsedFolders.contains(node.id) {
                        collapsedFolders.remove(node.id)
                    } else {
                        collapsedFolders.insert(node.id)
                    }
                } label: {
                    Image(systemName: (filter != .all || !collapsedFolders.contains(node.id))
                          ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ZimPalette.textSecondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 14, height: 14)
            }
            Image(systemName: node.systemImage)
                .font(.system(size: 11))
                .foregroundStyle(node.systemImage == "folder"
                                 ? Color.blue
                                 : (entry == nil ? ZimPalette.textSecondary : .green))
            Text(node.name)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 12)
            if let entry {
                Text("\(octalMode(entry)) \(ownerName(entry.uid)):\(groupName(entry.gid))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(isSelected ? ZimBrand.start : ZimPalette.textSecondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .padding(.leading, CGFloat(depth) * 14)
        .background(
            isSelected
                ? AnyShapeStyle(hue.opacity(0.18))
                : AnyShapeStyle(rowIndex.isMultiple(of: 2)
                    ? Color.clear
                    : ZimBrand.start.opacity(0.10)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(hue.opacity(0.5), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let path {
                model.payloadSelection = path
            }
        }
    }

    // MARK: Inspector card

    @ViewBuilder
    private var inspectorCard: some View {
        VStack(spacing: 0) {
            if let path = model.payloadSelection, let entry = model.entry(path: path) {
                inspectorBody(entry)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.title)
                        .foregroundStyle(ZimPalette.textSecondary)
                    Text("Select a file to inspect")
                        .font(.callout)
                        .foregroundStyle(ZimPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .zimCard()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func inspectorBody(_ entry: BomEntry) -> some View {
        let exists = model.payloadFileURL(path: entry.path) != nil

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Identity
                VStack(alignment: .leading, spacing: 2) {
                    Text((entry.path as NSString).lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(entry.isDirectory
                         ? "Folder"
                         : "\(entry.isSymlink ? "Symlink" : "File") • \(GeneralPane.formatBytes(entry.size))")
                        .font(.system(size: 11))
                        .foregroundStyle(ZimPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // On-disk state (payload signature detection lands later)
                HStack(spacing: 6) {
                    Image(systemName: exists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                    Text(exists ? "Present in Expansion" : "Missing from Expansion")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(exists ? Color.green : Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((exists ? Color.green : Color.orange).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder((exists ? Color.green : Color.orange).opacity(0.3), lineWidth: 1)
                }

                if let target = entry.symlinkTarget {
                    ZimFieldRow("Link Target", value: target, mono: true, showsDivider: false)
                }

                // Ownership & POSIX mode (read-only in explore)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Ownership & POSIX Mode")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)

                    VStack(spacing: 0) {
                        ZimFieldRow("Owner", value: "\(ownerName(entry.uid)) (\(entry.uid))",
                                   mono: true)
                        ZimFieldRow("Group", value: "\(groupName(entry.gid)) (\(entry.gid))",
                                   mono: true)
                        ZimFieldRow("Mode", value: "\(entry.permissionString) (\(octalMode(entry)))",
                                   mono: true, showsDivider: false)
                            .padding(.vertical, 2)

                        Divider().opacity(0.5)

                        permissionMatrix(entry)
                            .padding(.vertical, 8)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .zimWell()
                }

                Button {
                    if let url = model.payloadFileURL(path: entry.path) {
                        model.revealInFinder(fileURL: url)
                    }
                } label: {
                    Label("Reveal in Finder", systemImage: "finder")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(ZimBrand.start)
                .disabled(!exists)
            }
            .padding(14)
        }
    }

    /// Read-only R/W/X grid derived from the entry's mode bits.
    private func permissionMatrix(_ entry: BomEntry) -> some View {
        let mode = Int(entry.mode) & 0o777
        let rows: [(String, Int)] = [
            ("Owner", (mode >> 6) & 7),
            ("Group", (mode >> 3) & 7),
            ("Everyone", mode & 7),
        ]
        return VStack(spacing: 6) {
            HStack {
                Text("").frame(width: 64, alignment: .leading)
                Spacer()
                HStack(spacing: 14) {
                    ForEach(["Read", "Write", "Exec"], id: \.self) { title in
                        Text(title)
                            .font(.system(size: 10))
                            .foregroundStyle(ZimPalette.textSecondary)
                            .frame(width: 34)
                    }
                }
            }
            ForEach(rows, id: \.0) { title, bits in
                HStack {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(ZimPalette.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    Spacer()
                    HStack(spacing: 14) {
                        permissionSquare(set: bits & 4 != 0)
                        permissionSquare(set: bits & 2 != 0)
                        permissionSquare(set: bits & 1 != 0)
                    }
                }
            }
        }
    }

    private func permissionSquare(set: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(set ? ZimBrand.start : Color.clear)
                .frame(width: 16, height: 16)
            if !set {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(ZimPalette.cardStroke, lineWidth: 1)
                    .frame(width: 16, height: 16)
            }
            if set {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 34)
    }

    // MARK: Formatting

    private func octalMode(_ entry: BomEntry) -> String {
        String(format: "%04o", entry.mode & 0o7777)
    }

    private func ownerName(_ uid: Int) -> String {
        guard let userInfo = getpwuid(uid_t(uid)) else { return "UID \(uid)" }
        return String(cString: userInfo.pointee.pw_name)
    }

    private func groupName(_ gid: Int) -> String {
        guard let groupInfo = getgrgid(gid_t(gid)) else { return "GID \(gid)" }
        return String(cString: groupInfo.pointee.gr_name)
    }
}