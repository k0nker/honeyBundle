import SwiftUI
import PackageKit

/// Payload & BOM pane (honeypkg-window-plan.md §5.3, inspo2): destination
/// hierarchy tree on the left, per-file inspector on the right. Explore
/// mode is read-only; ownership/mode editing lands with WP2.
struct PayloadPane: View {
    @Bindable var model: PkgDocumentModel

    /// Toolbar filter (plan §5.3): all entries, entries with any execute
    /// bit, or entries whose expanded file is missing on disk.
    @State private var filter: FileFilter = .all

    /// Folders the user has opened. Starts empty (collapsed); the root `/`
    /// folder is seeded open the first time the tree appears.
    @State private var expandedFolders: Set<PkgNodeID> = []
    @State private var expansionSeededFor: Int? = nil

    /// Per-selection inspector extras that can't come from the Bom record.
    private struct DetailFacts {
        var version: String? = nil
        var requires: String? = nil
        var entitlementKeys: [String] = []
    }

    @State private var detailFacts = DetailFacts()

    private static let rowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, y"
        return f
    }()

    private static let detailDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    private static let inspectorWidth: CGFloat = 300

    private func isExpanded(_ node: PkgNode) -> Bool {
        filter != .all || expandedFolders.contains(node.id)
    }

    private func seedExpansion() {
        let scope = model.componentScope ?? 0
        guard expansionSeededFor != scope else { return }
        expandedFolders.insert(.payloadFolder(componentIndex: scope, path: ""))
        expansionSeededFor = scope
    }

    /// "1.2.3 (45)", "1.2.3", or nil — version of the bundle the entry belongs to.
    private nonisolated static func versionString(for url: URL) -> String? {
        guard let facts = PkgInspector.bundleFacts(for: url) else { return nil }
        if let build = facts.buildVersion {
            return "\(facts.shortVersion ?? build) (\(build))"
        }
        return facts.shortVersion
    }

    /// The minimum OS version the file or its bundle requires (e.g. "10.14"), or nil.
    private nonisolated static func requiresString(for url: URL) -> String? {
        PkgInspector.bundleFacts(for: url)?.minimumSystem
            ?? PkgInspector.minimumOSVersion(of: url)
    }

    private enum FileFilter: String, CaseIterable, Identifiable {
        case all = "All Files"
        case executables = "Executables"
        case issues = "Issues"
        var id: String { rawValue }
    }

    var body: some View {
        if model.isEditable, let component = model.scopedProjectComponent {
            projectPayloadView(component)
        } else {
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
            .task(id: model.componentScope) { seedExpansion() }
        }
    }

    // MARK: Project payload items (editor)

    /// Schema-backed payload items for a project component: destination,
    /// path mode, and the missing-link detector (§4.3). Relocate…
    /// re-points a broken link at a picked file; Remove drops the item.
    private func projectPayloadView(_ component: HoneyComponent) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZimSection("Payload Items — \(component.name)") {
                    if component.payloadItems.isEmpty {
                        Text("No payload items yet. Add files at build time (WP4) or clone a package.")
                            .font(.callout)
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .padding(.vertical, 8)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(component.payloadItems.enumerated()),
                                    id: \.offset) { index, item in
                                projectPayloadRow(item, isLast: index == component.payloadItems.count - 1)
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func projectPayloadRow(_ item: HoneyPayloadItem, isLast: Bool) -> some View {
        let check = model.projectLinkChecks.first {
            $0.path == item.path && $0.mode == item.sourceMode
        }
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.destination)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Text(item.sourceMode.rawValue)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(HoneyPalette.wellFill, in: Capsule())
                if check?.isBroken == true {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .help("Source missing: \(item.path)")
                    Button("Relocate…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        panel.prompt = "Relocate"
                        panel.message = "Choose the file for \(item.destination)."
                        if panel.runModal() == .OK, let url = panel.url {
                            model.relocateProjectPayloadItem(destination: item.destination,
                                                            to: url)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(HoneyBrand.start)
                }
                Button("Remove") {
                    model.removeProjectPayloadItem(destination: item.destination)
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(.red)
            }
            .padding(.vertical, 7)
            if !isLast { Divider().opacity(0.5) }
        }
    }

    // MARK: Filter row

    private var filterRow: some View {
        HStack(spacing: 10) {
            Spacer()
            ZimBubbleGroup {
                ForEach(FileFilter.allCases) { option in
                    filterPill(option)
                }
            }
        }
    }

    private func filterPill(_ option: FileFilter) -> some View {
        ZimChip(title: option.rawValue, selected: filter == option) {
            filter = option
        }
    }

    // MARK: Tree card

    private var treeCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Destination Hierarchy")
                    .zimMicroLabelStyle()
                Spacer()
                Text("KIND")
                    .zimMicroLabelStyle()
                    .frame(width: 54, alignment: .trailing)
                Text("SIZE")
                    .zimMicroLabelStyle()
                    .frame(width: 62, alignment: .trailing)
                Text("MODIFIED")
                    .zimMicroLabelStyle()
                    .frame(width: 84, alignment: .trailing)
                Text("MODE / OWNER")
                    .zimMicroLabelStyle()
                    .frame(width: 124, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(HoneyPalette.cardFill.opacity(0.6))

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

            // Finder-style path bar: sits outside the scroll view so rows
            // can never cover it.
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

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.title)
                .foregroundStyle(HoneyPalette.textSecondary)
            Text("No Bill of Materials entries")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The tree for the scoped component, pruned to the active filter.
    private var filteredTree: PkgNode? {
        guard let root = model.payloadNode(componentIndex: model.componentScope ?? 0) else {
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
            if isExpanded(node) {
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
        let hue = node.systemImage == "folder" ? Color.blue : HoneyBrand.start

        HStack(spacing: 7) {
            if let children = node.childrenOptional, !children.isEmpty {
                Button {
                    if expandedFolders.contains(node.id) {
                        expandedFolders.remove(node.id)
                    } else {
                        expandedFolders.insert(node.id)
                    }
                } label: {
                    Image(systemName: isExpanded(node)
                          ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(HoneyPalette.textSecondary)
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
                                 : (entry == nil ? HoneyPalette.textSecondary : .green))
            Text(node.name)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            // Orange flag on executables that request entitlements.
            if let path,
               node.systemImage != "folder",
               model.entitledFilePaths(
                   componentIndex: model.componentScope ?? 0).contains(path) {
                // Native .help() tooltip: the custom bubble overlay does
                // not composite reliably inside LazyVStack rows.
                Image(systemName: "key.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(HoneyPalette.warning)
                    .help("This executable requests entitlements")
            }
            Spacer(minLength: 12)
            Text(kindLabel(entry))
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                .frame(width: 54, alignment: .trailing)
            Text(sizeLabel(entry))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                .frame(width: 62, alignment: .trailing)
            Text(modifiedLabel(entry))
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                .frame(width: 84, alignment: .trailing)
            if let entry {
                Text("\(octalMode(entry)) \(ownerName(entry.uid)):\(groupName(entry.gid))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(isSelected ? HoneyBrand.start : HoneyPalette.textSecondary)
                    .lineLimit(1)
                    .frame(width: 124, alignment: .trailing)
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
                    : HoneyBrand.start.opacity(0.045)),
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
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Text("Select a file to inspect")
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
                        .foregroundStyle(HoneyPalette.textSecondary)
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
                    ZimFieldRow("Link Target", value: target, showsDivider: false, plain: true)
                }

                // Ownership & POSIX mode (read-only in explore)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Ownership & POSIX Mode")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)

                    VStack(spacing: 0) {
                        ZimFieldRow("Owner", value: "\(ownerName(entry.uid)) (\(entry.uid))",
                                   plain: true)
                        ZimFieldRow("Group", value: "\(groupName(entry.gid)) (\(entry.gid))",
                                   plain: true)
                        ZimFieldRow("Mode", value: "\(entry.permissionString) (\(octalMode(entry)))",
                                   showsDivider: false, plain: true)

                        Divider().opacity(0.5)

                        permissionMatrix(entry)
                            .padding(.vertical, 8)
                    }
                    .padding(.horizontal, 2)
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
                .foregroundStyle(HoneyBrand.start)
                .disabled(!exists)

                // Details: version / minimum OS / entitlements, surfaced
                // for the selected item, package-inspector style.
                VStack(alignment: .leading, spacing: 7) {
                    Text("Details")
                        .zimMicroLabelStyle()
                        .padding(.leading, 2)

                    VStack(spacing: 0) {
                        ZimFieldRow("Requires", value: detailFacts.requires ?? "—", plain: true)

                        detailValueRow("Version", value: detailFacts.version)
                        detailValueRow("Modified",
                                       value: entry.modifiedAt.map {
                                           Self.detailDateFormatter.string(from: $0)
                                       })

                        entitlementsRow
                    }
                    .padding(.horizontal, 2)
                }
            }
            .padding(14)
        }
        .task(id: entry.path) {
            loadDetailFacts(for: entry)
        }
    }

    /// §11 details layout: the field name sits on its own row and the
    /// value on the next row, right-aligned across the full row width.
    /// An empty value keeps the inline `-`.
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

    /// Entitlement keys are one-per-line; a single truncated row would
    /// hide them. §11: label on its own row, keys on the next row,
    /// right-aligned.
    private var entitlementsRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Entitlements")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
            if detailFacts.entitlementKeys.isEmpty {
                Text("—")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(detailFacts.entitlementKeys, id: \.self) { key in
                        Text(key)
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .textSelection(.enabled)
                            .help(key)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 7)
    }

    /// Resolves on-disk facts for the selected payload entry. The Bom side
    /// (entitlement scan, disk URL) is main-actor; Info.plist and vtool
    /// probing hop off the main actor.
    private func loadDetailFacts(for entry: BomEntry) {
        let path = entry.path
        let keys = model.entitledFiles(componentIndex: model.componentScope ?? 0)
            .first { $0.path == path }?.keys ?? []
        let url = model.payloadFileURL(path: path)
        detailFacts = DetailFacts(entitlementKeys: keys)
        guard let url else { return }

        Task.detached(priority: .utility) { [path] in
            let facts = DetailFacts(
                version: Self.versionString(for: url),
                requires: Self.requiresString(for: url),
                entitlementKeys: keys)
            guard !Task.isCancelled else { return }
            // Ignore late results if the selection moved on.
            await MainActor.run {
                if model.payloadSelection == path {
                    detailFacts = facts
                }
            }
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
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .frame(width: 34)
                    }
                }
            }
            ForEach(rows, id: \.0) { title, bits in
                HStack {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(HoneyPalette.textSecondary)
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
        .frame(width: 34)
    }

    // MARK: Formatting

    private func kindLabel(_ entry: BomEntry?) -> String {
        guard let entry else { return "Folder" }
        if entry.isDirectory { return "Folder" }
        if entry.isSymlink { return "Symlink" }
        if entry.isRegularFile { return "File" }
        return "Other"
    }

    private func sizeLabel(_ entry: BomEntry?) -> String {
        guard let entry, entry.isRegularFile else { return "—" }
        return GeneralPane.formatBytes(entry.size)
    }

    private func modifiedLabel(_ entry: BomEntry?) -> String {
        guard let entry, let date = entry.modifiedAt else { return "—" }
        return Self.rowDateFormatter.string(from: date)
    }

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