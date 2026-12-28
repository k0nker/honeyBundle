import SwiftUI
import PackageKit

/// Payload pane for `.honeypkg` projects (honeypkg-window-plan.md §5.3):
/// schema-backed payload items with destination, path mode, and the
/// missing-link detector (§4.3). The read-only tree/inspector view for
/// `.pkg` files lives in the viewer (`ViewerPayloadPane`).
struct PayloadPane: View {
    @Bindable var model: PkgEditorModel

    var body: some View {
        if let component = model.scopedProjectComponent {
            projectPayloadView(component)
        } else {
            ContentUnavailableView("No Component", systemImage: "cube.box", description: Text("Select a component in the sidebar."))
        }
    }

    // MARK: Project payload items (editor)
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

}
