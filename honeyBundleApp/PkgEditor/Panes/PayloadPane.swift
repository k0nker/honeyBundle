import SwiftUI
import AppKit
import PackageKit

/// Payload pane for `.honeypkg` projects (honeypkg-window-plan.md §5.3):
/// a destination tree of schema-backed payload items. Folders derive
/// from item destinations; selecting a folder makes it the default
/// destination for the next "Add Files…" pick. Each row shows the
/// source mode (absolute, relative, bundled), the missing-link
/// detector (§4.3), and owner/group/permissions captured at add time.
/// The read-only tree/inspector view for `.pkg` files lives in the
/// viewer (`ViewerPayloadPane`).
struct PayloadPane: View {
    @Bindable var model: PkgEditorModel

    @State private var expandedFolders: Set<String> = []
    @State private var selectedDestination: String = "/"
    @State private var didSeedExpansion = false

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
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZimSection("Payload — \(component.name)") {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Button("Add Files…") {
                                model.pickPayloadSources(defaultDestination: selectedDestination)
                            }
                            .buttonStyle(.plain)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(HoneyBrand.start)
                            Button("Add Folder…") {
                                model.promptAddFolder(parentDestination: selectedDestination)
                            }
                            .buttonStyle(.plain)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(HoneyBrand.start)
                            Text("Destination: \(selectedDestination)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(HoneyPalette.textSecondary)
                            Spacer()
                        }
                        .padding(.vertical, 7)
                        Divider().opacity(0.5)
                        if component.payloadItems.isEmpty && component.folders.isEmpty {
                            Text("No payload yet. Pick a folder below as the destination, then add files or new folders.")
                                .font(.callout)
                                .foregroundStyle(HoneyPalette.textSecondary)
                                .padding(.vertical, 8)
                        }
                        ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                            PayloadTreeNodeView(node: node, depth: 0,
                                                isLast: index == nodes.count - 1,
                                                model: model,
                                                expandedFolders: $expandedFolders,
                                                selectedDestination: $selectedDestination)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {
                guard !didSeedExpansion else { return }
                didSeedExpansion = true
                // Expand the empty template hierarchy on first
                // open so the standard install locations are visible.
                expandedFolders.formUnion(emptyFolderPaths(in: nodes))
            }
        }
    }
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
                      userFolders: [String]) -> [PayloadTreeNode] {
    var byParent: [String: [HoneyPayloadItem]] = [:]
    var folderKinds: [String: PayloadFolderKind] = [:]
    for path in payloadTemplateFolders {
        folderKinds[path] = .template
    }
    var folderPaths: Set<String> = Set(folderKinds.keys)
    for folder in userFolders {
        folderKinds[folder] = .user
        folderPaths.insert(folder)
        // Ancestors of a user folder appear as derived folders.
        let segments = folder.split(separator: "/")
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

struct PayloadTreeNodeView: View {
    let node: PayloadTreeNode
    let depth: Int
    let isLast: Bool
    let model: PkgEditorModel
    @Binding var expandedFolders: Set<String>
    @Binding var selectedDestination: String

    var body: some View {
        switch node {
        case .folder(let path, let kind, let isEmpty, let children):
            let expanded = expandedFolders.contains(path)
            // Standard locations with nothing placed in them yet
            // are greyed out; anything beneath makes the folder
            // render normally.
            let dimmed = kind == .template && isEmpty
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        if expanded {
                            expandedFolders.remove(path)
                        } else {
                            expandedFolders.insert(path)
                        }
                    } label: {
                        Image(systemName: expanded ? "chevron-down" : "chevron-right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HoneyPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(dimmed ? HoneyPalette.textSecondary : HoneyBrand.start)
                    Text(displayName(for: path))
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(dimmed ? HoneyPalette.textSecondary : .primary)
                    Text(path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer()
                    Button("Use as destination") {
                        selectedDestination = path
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(HoneyBrand.start)
                    if kind == .user {
                        Button("Remove") {
                            model.removeProjectFolder(destination: path)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.red)
                    }
                }
                .padding(.leading, CGFloat(depth) * 22)
                .padding(.vertical, 6)
                if expanded {
                    ForEach(Array(children.enumerated()), id: \.offset) { childIndex, child in
                        PayloadTreeNodeView(node: child, depth: depth + 1,
                                            isLast: childIndex == children.count - 1,
                                            model: model,
                                            expandedFolders: $expandedFolders,
                                            selectedDestination: $selectedDestination)
                    }
                }
            }
        case .item(let item):
            itemRow(item)
        }
    }

    private func displayName(for path: String) -> String {
        String(path.split(separator: "/").last ?? "")
    }

    private func itemRow(_ item: HoneyPayloadItem) -> some View {
        let check = model.projectLinkChecks.first {
            $0.path == item.path && $0.mode == item.sourceMode
        }
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc")
                    .font(.system(size: 12))
                    .foregroundStyle(HoneyPalette.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName(for: item.destination))
                        .font(.system(.callout, design: .monospaced))
                    Text(item.destination)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let owner = item.owner, !owner.isEmpty {
                    Text("owner \(owner)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                if let group = item.group, !group.isEmpty {
                    Text("group \(group)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                if let permissions = item.permissions {
                    Text(permissions)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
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
                        model.pickPayloadReplacement(destination: item.destination)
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
            .padding(.leading, CGFloat(depth) * 22)
            .padding(.vertical, 7)
            if !isLast { Divider().opacity(0.5) }
        }
    }
}
