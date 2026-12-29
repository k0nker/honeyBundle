import SwiftUI
import PackageKit

/// General & Metadata pane (honeypkg-window-plan.md §5.1): package
/// identity, project asset storage, at-a-glance stats, a review-style
/// status list, and provenance facts (quarantine, receipts, dates).
///
/// Distribution packages have two views of this pane: the product-level
/// row (whole-product overview: title, organization, every component
/// with its authorization, document-wide totals) and each component's
/// own row (that component's identity and stats only). Explore mode
/// renders read-only wells; the editor's mutation controls land with
/// WP1/WP3.
struct GeneralPane: View {
    @Bindable var model: PkgEditorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.isEditable, let schema = model.schema {
                    projectIdentityCard(schema)
                    if let component = model.scopedProjectComponent {
                        componentSettingsCard(component)
                    }
                }
                if model.isProductLevelGeneral,
                   let distribution = model.document?.distribution {
                    productIdentityCard(distribution)
                    componentListCard
                    productStatRow
                } else if !model.isEditable {
                    componentIdentityCard
                    componentStatRow
                }

                assetStorageCard

                statusNoticesCard

                provenanceCard
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            model.loadEnrichmentIfNeeded()
        }
    }

    // MARK: Product-level identity

    private func productIdentityCard(_ distribution: PkgDistribution) -> some View {
        ZimSection("Product Identity") {
            VStack(spacing: 0) {
                ZimFieldRow("Title",
                            value: distribution.title.isEmpty
                                ? model.displayName : distribution.title)
                if !distribution.organization.isEmpty {
                    ZimFieldRow("Organization", value: distribution.organization,
                                mono: true)
                }
                ZimFieldRow("Format", value: "Product Archive")
                ZimFieldRow("Minimum macOS",
                            value: distribution.minOSVersion.isEmpty
                                ? "—" : distribution.minOSVersion)
                ZimFieldRow("Architectures",
                            value: distribution.hostArchitectures.isEmpty
                                ? "—"
                                : distribution.hostArchitectures.joined(separator: ", "),
                            mono: true)
                ZimFieldRow("Customization", value: customizeLabel(
                    distribution.customize))
                if distribution.hasAuthorization {
                    ZimFieldRow("Authorization",
                                value: "Requests an authorization prompt",
                                showsDivider: false)
                }
            }
        }
    }

    private func customizeLabel(_ customize: String) -> String {
        switch customize {
        case "allow": return "Offered — destination and component choices"
        case "require-default": return "Required default install"
        case "never": return "Never — default install only"
        default: return "—"
        }
    }

    // MARK: Component list

    /// One row per installed package: identifier + version (machine-true,
    /// monospace) and the authorization each component requests.
    private var componentListCard: some View {
        ZimSection("Components") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("COMPONENT")
                        .zimMicroLabelStyle()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("VERSION")
                        .zimMicroLabelStyle()
                        .frame(width: 130, alignment: .trailing)
                    Text("AUTHORIZATION")
                        .zimMicroLabelStyle()
                        .frame(width: 170, alignment: .trailing)
                }
                .padding(.vertical, 6)
                Divider().opacity(0.5)

                let indices = Array(0..<model.packageCount)
                ForEach(indices, id: \.self) { index in
                    componentListRow(index, isLast: index == indices.last)
                }
            }
        }
    }

    private func componentListRow(_ index: Int, isLast: Bool) -> some View {
        let component = model.document?.components[safe: index]
        let info = component?.packageInfo
        let reference = model.document?.distribution?.components[safe: index]
        let identifier = info?.identifier ?? reference?.identifier ?? "—"
        let version = info?.version ?? reference?.version ?? ""
        let auth = info?.auth ?? ""
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(identifier)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if model.isComponentHidden(index) {
                        Text("HIDDEN")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(HoneyPalette.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(HoneyPalette.warning.opacity(0.14),
                                        in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(
                                    HoneyPalette.warning.opacity(0.35), lineWidth: 1)
                            }
                            .help("Hidden from the customize panel; "
                                + "its payload always installs.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(version.isEmpty ? "—" : "v\(version)")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(version.isEmpty
                                     ? HoneyPalette.textSecondary : Color.primary)
                    .lineLimit(1)
                    .frame(width: 130, alignment: .trailing)
                Text(auth.isEmpty ? "—" : auth)
                    .font(.callout)
                    .lineLimit(1)
                    .frame(width: 170, alignment: .trailing)
            }
            .padding(.vertical, 7)
            if !isLast {
                Divider().opacity(0.5)
            }
        }
    }

    // MARK: Component-scoped identity

    private var componentIdentityCard: some View {
        ZimSection("Package Identity") {
            if let info = model.scopedComponent?.packageInfo {
                identityRows(info)
            } else {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        Text("No PackageInfo found in this package.")
                            .font(.callout)
                            .foregroundStyle(HoneyPalette.textSecondary)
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

    // MARK: Project identity (editor)

    /// Editable identity for a .honeypkg project. Fields commit on
    /// end-editing through the schema; the per-project install
    /// location (§8.2) defaults to "/".
    private func projectIdentityCard(_ schema: HoneySchema) -> some View {
        ZimSection("Project Identity") {
            VStack(spacing: 0) {
                editableField("Name", value: schema.projectName ?? "") { value in
                    model.updateSchema { $0.setProjectName(value) }
                }
                editableField("Identifier", value: schema.identifier ?? "",
                              mono: true) { value in
                    model.updateSchema { $0.setIdentifier(value) }
                }
                editableField("Version", value: schema.version ?? "",
                              mono: true) { value in
                    model.updateSchema { $0.setVersion(value) }
                }
                editableField("Install Location", value: schema.installLocation,
                              mono: true) { value in
                    model.updateSchema { $0.setInstallLocation(value) }
                }
                if let component = model.scopedProjectComponent {
                    editableField("Component Identifier",
                                  value: component.identifier, mono: true) { value in
                        model.updateSchema { $0.setComponentIdentity(
                            component.name, identifier: value,
                            version: component.version) }
                    }
                    editableField("Component Version", value: component.version,
                                  mono: true, showsDivider: false) { value in
                        model.updateSchema { $0.setComponentIdentity(
                            component.name, identifier: component.identifier,
                            version: value) }
                    }
                } else {
                    ZimFieldRow("Kind",
                                value: schema.kind?.rawValue ?? "—",
                                mono: true, showsDivider: false)
                }
            }
        }
    }

    /// Build settings for the scoped component — the fields
    /// `pkgbuild` consumes. Commits write through `updateSchema`
    /// and stay off disk until SAVE.
    private func componentSettingsCard(_ component: HoneyComponent) -> some View {
        ZimSection("Component Settings — \(component.name)") {
            VStack(spacing: 0) {
                editableField("Install Location", value: component.installLocation,
                              mono: true) { value in
                    model.updateSchema { $0.updateComponentSettings(
                        component.name, installLocation: value,
                        ownership: component.ownership,
                        compression: component.compression,
                        minOSVersion: component.minOSVersion,
                        largePayload: component.largePayload,
                        componentPlist: component.componentPlist) }
                }
                settingPickerRow("Ownership",
                                 selection: Binding(
                                     get: { component.ownership },
                                     set: { value in
                                         model.updateSchema { $0.updateComponentSettings(
                                             component.name,
                                             installLocation: component.installLocation,
                                             ownership: value,
                                             compression: component.compression,
                                             minOSVersion: component.minOSVersion,
                                             largePayload: component.largePayload,
                                             componentPlist: component.componentPlist) }
                                     }),
                                 options: Ownership.allCases.map { ($0.rawValue, $0) })
                settingPickerRow("Compression",
                                 selection: Binding(
                                     get: { component.compression },
                                     set: { value in
                                         model.updateSchema { $0.updateComponentSettings(
                                             component.name,
                                             installLocation: component.installLocation,
                                             ownership: component.ownership,
                                             compression: value,
                                             minOSVersion: component.minOSVersion,
                                             largePayload: component.largePayload,
                                             componentPlist: component.componentPlist) }
                                     }),
                                 options: [("None", nil as Compression?)] +
                                     Compression.allCases.map { ($0.rawValue, $0 as Compression?) })
                editableField("Min macOS Version",
                              value: component.minOSVersion ?? "", mono: true) { value in
                    model.updateSchema { $0.updateComponentSettings(
                        component.name, installLocation: component.installLocation,
                        ownership: component.ownership,
                        compression: component.compression,
                        minOSVersion: value.isEmpty ? nil : value,
                        largePayload: component.largePayload,
                        componentPlist: component.componentPlist) }
                }
                settingToggleRow("Large Payload",
                                 isOn: Binding(
                                     get: { component.largePayload },
                                     set: { value in
                                         model.updateSchema { $0.updateComponentSettings(
                                             component.name,
                                             installLocation: component.installLocation,
                                             ownership: component.ownership,
                                             compression: component.compression,
                                             minOSVersion: component.minOSVersion,
                                             largePayload: value,
                                             componentPlist: component.componentPlist) }
                                     }))
                editableField("Component Plist", value: component.componentPlist ?? "",
                              mono: true, showsDivider: false) { value in
                    model.updateSchema { $0.updateComponentSettings(
                        component.name, installLocation: component.installLocation,
                        ownership: component.ownership,
                        compression: component.compression,
                        minOSVersion: component.minOSVersion,
                        largePayload: component.largePayload,
                        componentPlist: value.isEmpty ? nil : value) }
                }
                Text("Component plists may set BundlePreviousNames (macOS 27+) and BundleIsRelocatable (defaults to false for packages built on macOS 27+).")
                    .font(.caption)
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .padding(.vertical, 9)
            }
        }
    }

    private func settingPickerRow<Value: Hashable>(_ label: String,
                                                   selection: Binding<Value>,
                                                   options: [(String, Value)]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label).foregroundStyle(HoneyPalette.textSecondary)
                Spacer(minLength: 12)
                Picker("", selection: selection) {
                    ForEach(options, id: \.1) { option in
                        Text(option.0).tag(option.1)
                    }
                }
                .pickerStyle(.menu)
                .frame(minWidth: 220)
            }
            .padding(.vertical, 7)
            Divider().opacity(0.5)
        }
    }

    private func settingToggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label).foregroundStyle(HoneyPalette.textSecondary)
                Spacer(minLength: 12)
                Toggle("", isOn: isOn).labelsHidden()
            }
            .padding(.vertical, 7)
            Divider().opacity(0.5)
        }
    }

    private struct EditableField: View {
        let label: String
        let mono: Bool
        let showsDivider: Bool
        let onCommit: (String) -> Void
        @State private var text: String
        @FocusState private var isFocused: Bool

        init(_ label: String, initialValue: String, mono: Bool = false,
             showsDivider: Bool = true, onCommit: @escaping (String) -> Void) {
            self.label = label
            self.mono = mono
            self.showsDivider = showsDivider
            self.onCommit = onCommit
            _text = State(initialValue: initialValue)
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(label)
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    TextField("", text: $text)
                        .font(mono ? .system(.callout, design: .monospaced) : .callout)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 220)
                        .focused($isFocused)
                        .onSubmit { onCommit(text) }
                        .onChange(of: isFocused) { _, focused in
                            if !focused { onCommit(text) }
                        }
                }
                .padding(.vertical, 7)
                if showsDivider { Divider().opacity(0.5) }
            }
        }
    }

    private func editableField(_ label: String, value: String, mono: Bool = false,
                               showsDivider: Bool = true,
                               onCommit: @escaping (String) -> Void) -> some View {
        EditableField(label, initialValue: value, mono: mono,
                      showsDivider: showsDivider, onCommit: onCommit)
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
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .zimTooltip("Reveal in Finder")
                }
            } else {
                ZimFieldRow("Expanded Bundle", value: "—",
                            mono: true, showsDivider: false)
            }
        }
    }

    // MARK: Stats

    /// Document-wide totals, shown on the product-level view.
    private var productStatRow: some View {
        HStack(spacing: 12) {
            ZimStatCard(icon: "shippingbox",
                        value: "\(model.packageCount)",
                        label: "Components")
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

    /// A component's own General view shows only that component's facts;
    /// flat packages (a single component) keep the payload-root framing.
    @ViewBuilder
    private var componentStatRow: some View {
        if model.isProduct, let scope = model.componentScope {
            HStack(spacing: 12) {
                ZimStatCard(icon: "doc",
                            value: "\(model.payloadFileCount(componentIndex: scope))",
                            label: "Files")
                ZimStatCard(icon: "internaldrive",
                            value: model.componentInstallKBytes(scope) > 0
                                ? Self.formatBytes(Int64(model.componentInstallKBytes(scope)) * 1024)
                                : "—",
                            label: "Install size")
                ZimStatCard(icon: "terminal",
                            value: "\(model.componentScriptCount(scope))",
                            label: "Scripts")
            }
        } else {
            HStack(spacing: 12) {
                ZimStatCard(icon: "shippingbox",
                            value: "\(model.packageCount)",
                            label: "Payload root")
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
    }

    // MARK: Status & notices

    /// Review-style status list (overview): signing, notarization,
    /// distribution-declared warnings, deep-scan summaries.
    private var statusNoticesCard: some View {
        let notices = model.generalNotices
        return ZimSection("Status & Notices") {
            if notices.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(.green)
                    Text("No issues found for review.")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .padding(.vertical, 10)
            } else {
                ForEach(Array(notices.enumerated()), id: \.element.id) { index, notice in
                    noticeRow(notice, isLast: index == notices.count - 1)
                }
            }
        }
    }

    /// Green for verified facts (signed, notarized), the standard
    /// warning orange for anything unverified or problematic.
    private func noticeGlyphColor(_ severity: PkgNotice.Severity) -> Color {
        switch severity {
        case .success: return .green
        case .warning: return .orange
        case .info: return HoneyPalette.textSecondary
        }
    }

    private func noticeRow(_ notice: PkgNotice, isLast: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: notice.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(noticeGlyphColor(notice.severity))
                    .frame(width: 16, alignment: .center)
                Text(notice.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            if !isLast {
                Divider().opacity(0.5)
            }
        }
    }

    // MARK: Provenance

    /// Where this file has been: quarantine download record, source URL,
    /// file-system dates, and any install receipts found on this Mac.
    /// The package format itself embeds no build dates, so file dates
    /// are labeled for what they are.
    @ViewBuilder
    private var provenanceCard: some View {
        let enrichment = model.enrichment
        if !enrichment.isEmpty {
            ZimSection("Provenance & History") {
                VStack(spacing: 0) {
                    if enrichment.provenanceLoaded {
                        if let quarantine = enrichment.quarantine {
                            ZimFieldRow(
                                "Downloaded by",
                                value: quarantineLabel(quarantine))
                        } else {
                            ZimFieldRow(
                                "Quarantine",
                                value: "Not quarantined — created locally or "
                                    + "transferred without a download flag")
                        }
                        if let source = enrichment.sourceURL {
                            ZimFieldRow("Download Source", value: source, mono: true)
                        }
                        if let created = enrichment.fileCreated {
                            ZimFieldRow("Added to this Mac",
                                        value: PkgInspector.dateTime(created))
                        }
                        if let modified = enrichment.fileModified {
                            ZimFieldRow("Modified",
                                        value: PkgInspector.dateTime(modified))
                        }
                    }
                    if enrichment.receiptsLoaded {
                        let receipts = model.generalReceipts
                        if receipts.isEmpty {
                            let scopeText = model.isProduct && model.componentScope != nil
                                ? "this component" : "these components"
                            ZimFieldRow("Install History",
                                        value: "No install receipts for \(scopeText) "
                                            + "on this Mac",
                                        showsDivider: false)
                        } else {
                            ForEach(Array(receipts.enumerated()),
                                    id: \.offset) { index, receipt in
                                receiptRow(receipt, isLast: index == receipts.count - 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func quarantineLabel(_ info: PkgQuarantineInfo) -> String {
        let agent = info.downloader.isEmpty ? "an unnamed app" : info.downloader
        if let date = info.downloadedAt {
            return "\(agent) — \(PkgInspector.shortDate(date))"
        }
        return agent
    }

    private func receiptRow(_ receipt: PkgInstallReceipt, isLast: Bool) -> some View {
        var detail = ""
        if !receipt.version.isEmpty { detail += "v\(receipt.version) — " }
        if let date = receipt.installDate {
            detail += "installed \(PkgInspector.dateTime(date))"
        } else {
            detail += "installed on \(receipt.volume)"
        }
        return VStack(spacing: 0) {
            ZimFieldRow("Installed — \(receipt.identifier)",
                        value: detail,
                        mono: false,
                        showsDivider: false)
            if !isLast {
                Divider().opacity(0.5)
            }
        }
    }

    static func formatBytes(_ value: Int64) -> String {
        guard value >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}