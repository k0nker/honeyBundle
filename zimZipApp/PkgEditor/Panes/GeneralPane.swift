import SwiftUI
import PackageKit

/// General & Metadata pane (zimpkg-window-plan.md §5.1): package identity,
/// project asset storage, and at-a-glance stats. Explore mode renders
/// read-only wells; the editor's mutation controls land with WP1/WP3.
struct GeneralPane: View {
    @Bindable var model: PkgDocumentModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.packageCount > 1 {
                    componentChips
                }

                identityCard

                assetStorageCard

                statRow
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Component scope

    /// Chip row selecting which component the pane shows (plan §6).
    private var componentChips: some View {
        HStack(spacing: 6) {
            let components = model.document?.components ?? []
            ForEach(components.indices, id: \.self) { index in
                ZimChip(title: components[index].name,
                        selected: model.componentScope == index) {
                    model.componentScope = index
                    model.payloadSelection = nil
                    model.scriptSelection = nil
                }
            }
        }
    }

    // MARK: Identity

    private var identityCard: some View {
        ZimSection("Package Identity") {
            if let info = model.scopedComponent?.packageInfo {
                identityRows(info)
            } else {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(ZimPalette.textSecondary)
                        Text("No PackageInfo found in this package.")
                            .font(.callout)
                            .foregroundStyle(ZimPalette.textSecondary)
                    }
                    .padding(.vertical, 18)
                }
            }
        }
    }

    private func identityRows(_ info: PkgPackageInfo) -> some View {
        VStack(spacing: 0) {
            ZimFieldRow("Identifier", value: info.identifier, mono: true)
            ZimFieldRow("Version", value: info.version.isEmpty ? "—" : info.version, mono: true)
            ZimFieldRow("Install Location", value: info.installLocation, mono: true)
            ZimFieldRow("Authorization", value: info.auth)
            ZimFieldRow("Format", value: formatLabel, showsDivider: false)
        }
    }

    /// Package-kind badge: explore renders this read-only (plan §7).
    private var formatLabel: String {
        if model.isProduct { return "Product Archive" }
        return model.document?.distribution != nil ? "Distribution" : "Flat Package"
    }

    // MARK: Asset storage

    /// Explore variant (plan §5.1): where the content lives on disk, with
    /// a Reveal action. The editor's path-mode chips (§3.3) arrive with WP1.
    private var assetStorageCard: some View {
        ZimSection("Project Asset Storage") {
            if let expansionURL = model.document?.expansionURL {
                ZimFieldRow("Expanded Bundle",
                            value: expansionURL.path,
                            mono: true,
                            showsDivider: false) {
                    Button {
                        model.revealInFinder(fileURL: expansionURL)
                    } label: {
                        Image(systemName: "arrow.right.circle")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ZimPalette.textSecondary)
                    .zimTooltip("Reveal in Finder")
                }
            } else {
                ZimFieldRow("Expanded Bundle", value: "—",
                            mono: true, showsDivider: false)
            }
        }
    }

    // MARK: Stats

    private var statRow: some View {
        HStack(spacing: 12) {
            ZimStatCard(icon: "shippingbox",
                        value: "\(model.packageCount)",
                        label: model.isProduct ? "Components" : "Payload root")
            ZimStatCard(icon: "doc",
                        value: "\(model.totalPayloadFileCount)",
                        label: "Files")
            ZimStatCard(icon: "internaldrive",
                        value: model.totalInstallKBytes > 0
                            ? Self.formatBytes(Int64(model.totalInstallKBytes) * 1024)
                            : "—",
                        label: "Install size")
        }
    }

    static func formatBytes(_ value: Int64) -> String {
        guard value >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}