import SwiftUI
import AppKit
import PackageKit

/// Build & Receipts pane (honeypkg-window-plan.md §5.7, inspo6): last-build
/// summary banner, receipt database rows read best-effort from
/// /var/db/receipts, MDM export snippets, and the Build card (WP4:
/// Build / Build and Bundle / Share as .zip + activity log; receipts
/// refresh arrives with WP6).
struct BuildPane: View {
    @Bindable var model: PkgEditorModel

    @State private var mdmTab: MDMTab = .jamf
    @State private var forgetOlderReceipts = true
    @State private var copyFeedback = false

    private var components: [PkgComponent] { model.document?.components ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                lastBuildBanner
                receiptsCard
                mdmCard
                buildCard
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Last build summary

    /// Tonal teal banner (inspo6). Shows the last build's summary once
    /// one exists; until then a quiet placeholder keeps the layout
    /// legible.
    @ViewBuilder
    private var lastBuildBanner: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(BuildPalette.teal)
                Image(systemName: "hammer.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                if let summary = model.lastBuildSummary {
                    Text("Last Build")
                        .font(.headline)
                    Text(summary.outputURL.path)
                        .font(.callout)
                        .foregroundStyle(BuildPalette.tealText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        ZimStatusPill(text: summary.signed ? "Signed" : "Unsigned",
                                      systemImage: "pencil.circle",
                                      color: summary.signed ? .green : .gray)
                        ZimStatusPill(text: summary.notarized ? "Notarized" : "Not Notarized",
                                      systemImage: "checkmark.seal",
                                      color: summary.notarized ? .green : .gray)
                        ZimStatusPill(text: summary.verified ? "Verified" : "Unverified",
                                      systemImage: "checkmark.shield",
                                      color: summary.verified ? .green : .gray)
                    }
                } else {
                    Text("No Builds Yet")
                        .font(.headline)
                    Text("Bundle or export the project to produce a signed, notarized artifact — the summary banner appears here afterwards.")
                        .font(.callout)
                        .foregroundStyle(BuildPalette.tealText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(BuildPalette.tealFill,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(BuildPalette.tealStroke, lineWidth: 1)
        }
    }

    // MARK: Receipts

    private var receiptsCard: some View {
        ZimSection("Receipt Database & Upgrade Behavior (/var/db/receipts)") {
            VStack(spacing: 0) {
                ForEach(Array(receiptRows.enumerated()), id: \.offset) { index, row in
                    ZimFieldRow(row.label, value: row.value, mono: true,
                                showsDivider: index < receiptRows.count - 1)
                }

                ZimFieldRow("Installed On This Mac",
                            value: installStateLabel,
                            showsDivider: true)

                if let asOf = model.receiptsAsOf {
                    ZimFieldRow("Receipts As Of",
                                value: asOf.formatted(.dateTime.year()
                                    .month().day().hour().minute()),
                                showsDivider: true)
                }

                HStack(spacing: 12) {
                    Text("Refresh Receipts")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimBubbleGroup {
                        ZimBubbleButton(title: "Refresh",
                                        systemImage: "arrow.clockwise") {
                            model.refreshReceipts()
                        }
                    }
                }
                .padding(.vertical, 9)

                toggleRow("Forget Older Receipt Before Install", isOn: $forgetOlderReceipts)

                HStack(spacing: 12) {
                    Text("Generate Uninstall Script from BOM")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimBubbleGroup {
                        ZimBubbleButton(title: "Export uninstall.sh",
                                        systemImage: "square.and.arrow.up",
                                        enabled: false) {}
                    }
                }
                .padding(.vertical, 9)
            }
        }
    }

    /// Receipt rows for the component identifiers this window tracks
    /// (document components in explore, schema components in editor).
    /// Installed rows append the receipt's version and install date.
    private var receiptRows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if !components.isEmpty {
            for (index, component) in components.enumerated() {
                let label = components.count > 1
                    ? "Receipt ID — \(component.name.isEmpty ? "Component \(index + 1)" : component.name)"
                    : "Component Receipt ID"
                rows.append((label, receiptValue(
                    identifier: component.packageInfo?.identifier)))
            }
        } else {
            for (index, component) in model.projectComponents.enumerated() {
                let label = model.projectComponents.count > 1
                    ? "Receipt ID — \(component.name.isEmpty ? "Component \(index + 1)" : component.name)"
                    : "Component Receipt ID"
                rows.append((label, receiptValue(identifier: component.identifier)))
            }
        }
        return rows
    }

    private func receiptValue(identifier: String?) -> String {
        guard let identifier, !identifier.isEmpty else {
            return "Unknown identifier"
        }
        if let receipt = model.receipts.first(where: { $0.identifier == identifier }) {
            var value = identifier
            if let version = receipt.version { value += " · v\(version)" }
            if let date = receipt.installDate {
                value += " · installed \(date.formatted(.dateTime.year().month().day()))"
            }
            return value
        }
        return identifier
    }

    private var installStateLabel: String {
        let total = receiptRows.count
        let found = model.receipts.count
        if total > 0, found == total { return "All receipts present" }
        return found == 0 ? "No receipts found"
                          : "\(found) of \(total) receipts present"
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer(minLength: 12)
            Toggle(label, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(!model.isEditable)
        }
        .padding(.vertical, 9)
    }

    // MARK: MDM & distribution export

    private enum MDMTab: String, CaseIterable, Identifiable {
        case jamf = "Jamf Pro"
        case munki = "Munki pkginfo"
        case intune = "Microsoft Intune"
        case dmg = "Wrap in DMG"

        var id: String { rawValue }
    }

    private var mdmCard: some View {
        ZimSection("MDM & Distribution Export") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(MDMTab.allCases) { tab in
                        ZimChip(title: tab.rawValue,
                                selected: mdmTab == tab) {
                            mdmTab = tab
                        }
                    }
                    Spacer(minLength: 0)
                }

                VStack(alignment: .trailing, spacing: 8) {
                    ScrollView {
                        Text(mdmSnippet)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(maxHeight: 190)
                    .zimWell()

                    ZimBubbleGroup {
                        ZimBubbleButton(title: copyFeedback ? "Copied!" : "Copy All",
                                        systemImage: copyFeedback ? "checkmark" : "doc.on.doc") {
                            copySnippet()
                        }
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    /// Ready-to-paste commands for the selected platform tab, derived from
    /// the package's first component identifier and file name.
    private var mdmSnippet: String {
        let identifier = components.first?.packageInfo?.identifier ?? "com.example.product.pkg"
        let filename = model.url.lastPathComponent
        let productName = model.displayName

        switch mdmTab {
        case .jamf:
            return """
            # Smart Group / Receipt Verification Command
            /usr/sbin/pkgutil --pkg-info \(identifier)

            # Silent MDM Deployment Command
            /usr/sbin/installer -pkg \(filename) -target / -verboseR
            """
        case .munki:
            return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
              "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>display_name</key><string>\(productName)</string>
                <key>install_location</key><string>/</string>
                <key>pkgid</key><string>\(identifier)</string>
                <key>version</key><string>\(components.first?.packageInfo?.version ?? "0")</string>
            </dict>
            </plist>
            """
        case .intune:
            return """
            # Detection rule (line-of-business app, .intunewin wrapper)
            # Receipt presence check:
            /usr/sbin/pkgutil --pkg-info \(identifier)

            # Install command:
            /usr/sbin/installer -pkg \(filename) -target / -verboseR
            """
        case .dmg:
            return """
            # Wrap the built package in a distributable DMG
            hdiutil create -volname "\(productName)" \\
                -srcfolder staging/ \\
                -ov -format UDZO "\(productName).dmg"
            """
        }
    }

    private func copySnippet() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(mdmSnippet, forType: .string)
        copyFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copyFeedback = false
        }
    }

    // MARK: Build card

    /// WP4: output location well, the three build actions, and the
    /// chronological activity log. Disabled for foreign packages once
    /// explore/editor modes diverge (§5.7).
    private var buildCard: some View {
        ZimSection("Build") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Output Location")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    Text(model.lastBuildSummary?.outputURL.path ?? "Not configured")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(HoneyPalette.wellFill,
                                    in: RoundedRectangle(cornerRadius: 7,
                                                         style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7,
                                             style: .continuous)
                                .strokeBorder(HoneyPalette.wellStroke, lineWidth: 1)
                        }
                }
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) { Divider().opacity(0.5) }

                HStack(spacing: 12) {
                    Text("Create DMGs with diskutil image (macOS 27; replaces hdiutil)")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    Toggle("diskutil image",
                           isOn: Binding(
                               get: { model.buildOptions.useDiskutilImage },
                               set: { value in
                                   model.updateBuildOptions {
                                       $0.useDiskutilImage = value
                                   }
                               }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) { Divider().opacity(0.5) }

                HStack(spacing: 10) {
                    Button { model.startBuild() } label: {
                        Label("Build", systemImage: "hammer")
                    }
                    .buttonStyle(ZimPrimaryPillStyle())
                    .disabled(!model.isEditable || model.isBuilding)

                    Button { model.startBuildAndBundle() } label: {
                        Label("Build and Bundle .DMG", systemImage: "shippingbox")
                    }
                    .buttonStyle(ZimPrimaryPillStyle())
                    .disabled(!model.isEditable || model.isBuilding)

                    Button { model.shareAsZip() } label: {
                        Label("Share as .zip", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(ZimPrimaryPillStyle())
                    .disabled(!model.isEditable || model.isBuilding)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Divider().opacity(0.5) }

                if !model.buildLog.isEmpty {
                    activityLog
                } else {
                    HStack(spacing: 10) {
                        Text("Build, bundle, or share the project — the activity log appears here while a run is in flight.")
                            .font(.callout)
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    /// Chronological build activity: status glyph, title, outcome
    /// detail, and a collapsible exact-command line per step.
    private var activityLog: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Activity Log")
                    .font(.headline)
                Spacer(minLength: 0)
                if model.isBuilding {
                    Button("Cancel") { model.cancelBuild() }
                        .buttonStyle(ZimPrimaryPillStyle())
                }
            }
            .padding(.top, 9)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.buildLog) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: entry.status.systemImage)
                                    .foregroundStyle(entry.status.color)
                                Text(entry.title)
                                    .font(.callout)
                                    .fontWeight(.semibold)
                                if let detail = entry.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(HoneyPalette.textSecondary)
                                        .textSelection(.enabled)
                                        .lineLimit(3)
                                }
                            }
                            if let command = entry.command {
                                DisclosureGroup("Command") {
                                    Text(command)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                        .padding(.top, 4)
                                }
                            }
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 280)
            .zimWell()
            .padding(.bottom, 9)
        }
    }
}

private extension BuildLogEntry.Status {
    var systemImage: String {
        switch self {
        case .running: return "hourglass"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .running: return .orange
        case .succeeded: return .green
        case .failed: return .red
        case .warning: return .orange
        }
    }
}

/// Teal accent family for the build summary banner (inspo6 M3 tonal card).
/// Light/dark pairs keep the tonal card legible in both appearances.
private enum BuildPalette {
    static let teal = Color(light: Color(red: 0.0, green: 0.502, blue: 0.451),
                            dark: Color(red: 0.078, green: 0.722, blue: 0.651))
    static let tealFill = Color(light: Color(red: 0.0, green: 0.502, blue: 0.451).opacity(0.09),
                                dark: Color(red: 0.110, green: 0.180, blue: 0.169))
    static let tealStroke = Color(light: Color(red: 0.0, green: 0.502, blue: 0.451).opacity(0.30),
                                  dark: Color(red: 0.173, green: 0.369, blue: 0.337))
    static let tealText = Color(light: Color(red: 0.0, green: 0.392, blue: 0.353),
                                dark: Color(red: 0.600, green: 0.965, blue: 0.894))
}