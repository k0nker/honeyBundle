import SwiftUI
import AppKit
import PackageKit

/// Build & Receipts pane (honeypkg-window-plan.md §5.7, inspo6): last-build
/// summary banner, receipt database rows read best-effort from
/// /var/db/receipts, MDM export snippets, and the Build card (WP4:
/// Build / Build and Bundle / Share as .zip + activity log; receipts
/// refresh arrives with WP6).
struct ViewerBuildPane: View {
    @Bindable var model: PkgViewerModel

    @State private var mdmTab: MDMTab = .jamf
    @State private var forgetOlderReceipts = true
    @State private var copyFeedback = false

    private var components: [PkgComponent] { model.document?.components ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                receiptsCard
                mdmCard
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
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

}
