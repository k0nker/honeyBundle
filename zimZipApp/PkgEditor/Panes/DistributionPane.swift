import SwiftUI
import PackageKit

/// Distribution & UI pane (zimpkg-window-plan.md §5.2, inspo4): installer
/// pages & artwork, install choices, a live Installer.app simulation with a
/// dark/light preview toggle, comments, and a raw XML disclosure. Explore
/// mode is read-only; the editor's mutation controls arrive with WP3.
struct DistributionPane: View {
    @Bindable var model: PkgDocumentModel

    /// Appearance used by the live simulation only.
    private enum PreviewMode: CaseIterable {
        case dark, light
    }
    @State private var previewMode: PreviewMode = .dark
    @State private var showsRawXML = false

    private var distribution: PkgDistribution? { model.document?.distribution }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let distribution {
                    headerControls(distribution)
                    twoColumnBody(distribution)
                    commentsCard(distribution)
                    rawXMLDisclosure(distribution)
                } else {
                    noDistributionState
                }
            }
            .padding(24)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Header controls

    /// Dark/Light preview toggle (segmented pill) for the simulation.
    private func headerControls(_ distribution: PkgDistribution) -> some View {
        HStack {
            Spacer()
            ZimBubbleGroup {
                ForEach(PreviewMode.allCases, id: \.self) { mode in
                    ZimBubbleButton(title: mode == .dark ? "Dark Preview" : "Light Preview",
                                    systemImage: mode == .dark ? "moon" : "sun.max",
                                    enabled: previewMode != mode) {
                        previewMode = mode
                    }
                }
            }
        }
    }

    // MARK: Two-column body

    private func twoColumnBody(_ distribution: PkgDistribution) -> some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 18) {
                pagesCard(distribution)
                choicesCard(distribution)
            }
            .frame(width: 380)

            simulationCard(distribution)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Installer pages & artwork

    private func pagesCard(_ distribution: PkgDistribution) -> some View {
        ZimSection("Installer Pages & Artwork") {
            resourceRow("Background Image",
                        distribution.installerPages["background"],
                        showsDivider: true)
            resourceRow("Welcome",
                        distribution.installerPages["welcome"],
                        showsDivider: true)
            resourceRow("Read Me",
                        distribution.installerPages["readme"],
                        showsDivider: true)
            resourceRow("License (SLA)",
                        distribution.installerPages["license"],
                        showsDivider: true)
            resourceRow("Conclusion",
                        distribution.installerPages["conclusion"],
                        showsDivider: distribution.locales.isEmpty)

            if !distribution.locales.isEmpty {
                HStack(spacing: 12) {
                    Text("Localization")
                        .foregroundStyle(ZimPalette.textSecondary)
                    Spacer(minLength: 12)
                    Text(distribution.locales.joined(separator: ", "))
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(ZimPalette.wellFill, in: Capsule())
                }
                .padding(.vertical, 7)
            }
        }
    }

    /// One installer page row: label + trailing well with the resource
    /// filename, or a muted "None (Skip)" when the page is absent.
    private func resourceRow(_ label: String, _ filename: String?,
                             showsDivider: Bool) -> some View {
        ZimFieldRow(label, value: filename ?? "None (Skip)",
                    showsDivider: showsDivider) {
            if filename == nil {
                Image(systemName: "forward")
                    .font(.system(size: 10))
                    .foregroundStyle(ZimPalette.textSecondary)
            }
        }
    }

    // MARK: Install choices

    private func choicesCard(_ distribution: PkgDistribution) -> some View {
        ZimSection("Install Choices (Customize Panel)") {
            if distribution.components.isEmpty {
                emptyLine("No pkg-ref choices declared.")
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(distribution.components.enumerated()), id: \.offset) { _, choice in
                        choiceRow(choice)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func choiceRow(_ choice: PkgDistribution.ComponentReference) -> some View {
        HStack(spacing: 10) {
            choiceCheckbox(required: choice.isRequired)

            VStack(alignment: .leading, spacing: 2) {
                Text(choiceTitle(choice))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(choiceSubtitle(choice))
                    .font(.caption)
                    .foregroundStyle(ZimPalette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(ZimPalette.wellFill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// Checkbox square: muted checked for required installs, brand-filled
    /// checked for enabled optional installs (read-only in explore).
    @ViewBuilder
    private func choiceCheckbox(required: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(required ? ZimPalette.textSecondary.opacity(0.35)
                               : ZimBrand.start)
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 16, height: 16)
    }

    private func choiceTitle(_ choice: PkgDistribution.ComponentReference) -> String {
        if !choice.label.isEmpty { return choice.label }
        return (choice.identifier as NSString).lastPathComponent
    }

    private func choiceSubtitle(_ choice: PkgDistribution.ComponentReference) -> String {
        var parts: [String] = []
        if choice.isRequired {
            parts.append("Required")
        } else {
            parts.append("Optional • Enabled by default")
        }
        if choice.installKBytes > 0 {
            parts.append(GeneralPane.formatBytes(Int64(choice.installKBytes) * 1024))
        }
        return parts.joined(separator: " • ")
    }

    // MARK: Live simulation

    private func simulationCard(_ distribution: PkgDistribution) -> some View {
        ZimSection("Live Installer.app Simulation") {
            InstallerSimulation(distribution: distribution,
                                title: model.displayName,
                                dark: previewMode == .dark)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Comments

    @ViewBuilder
    private func commentsCard(_ distribution: PkgDistribution) -> some View {
        if !distribution.comments.isEmpty {
            ZimSection("Comments") {
                Text(distribution.comments)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
            }
        }
    }

    // MARK: Raw XML

    private func rawXMLDisclosure(_ distribution: PkgDistribution) -> some View {
        DisclosureGroup(isExpanded: $showsRawXML) {
            ScrollView {
                Text(distribution.rawText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: 280)
            .zimWell()
            .padding(.top, 6)
        } label: {
            Text("View raw XML")
                .font(.callout.weight(.medium))
                .foregroundStyle(ZimPalette.textSecondary)
        }
    }

    // MARK: Fallback state

    /// Flat packages carry no Distribution script — explain instead of
    /// rendering empty cards.
    private var noDistributionState: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ZimBrand.start.opacity(0.14))
                Image(systemName: "macwindow")
                    .font(.system(size: 22))
                    .foregroundStyle(ZimBrand.start)
            }
            .frame(width: 52, height: 52)
            Text("No Distribution Script")
                .font(.headline)
            Text("This is a flat package. Distribution & UI only applies to product archives built with productbuild.")
                .font(.callout)
                .foregroundStyle(ZimPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func emptyLine(_ text: String) -> some View {
        HStack {
            Spacer()
            Text(text)
                .font(.callout)
                .foregroundStyle(ZimPalette.textSecondary)
                .padding(.vertical, 14)
            Spacer()
        }
    }
}

// MARK: - Installer simulation

/// A read-only SwiftUI mock of the macOS Installer window (plan §5.2 —
/// no WKWebView for v1). `dark` selects the simulated appearance; it does
/// not affect zimZip's own chrome.
private struct InstallerSimulation: View {
    let distribution: PkgDistribution
    let title: String
    let dark: Bool

    private static let steps = ["Introduction", "Read Me", "Destination",
                                "Installation Type", "Installation", "Summary"]

    private struct Palette {
        var windowFill: Color
        var bannerTop: Color
        var bannerBottom: Color
        var contentFill: Color
        var stroke: Color
        var titleText: Color
        var bodyText: Color
        var stepActive: Color
        var stepInactive: Color
        var whatsNewFill: Color
    }

    private var palette: Palette {
        if dark {
            return Palette(windowFill: Color(red: 0.149, green: 0.149, blue: 0.180),
                           bannerTop: Color(red: 0.192, green: 0.141, blue: 0.361),
                           bannerBottom: Color(red: 0.118, green: 0.106, blue: 0.220),
                           contentFill: Color(red: 0.118, green: 0.118, blue: 0.141),
                           stroke: Color(red: 0.271, green: 0.271, blue: 0.322),
                           titleText: Color(red: 0.957, green: 0.957, blue: 0.973),
                           bodyText: Color(red: 0.706, green: 0.706, blue: 0.761),
                           stepActive: .white,
                           stepInactive: Color(red: 0.62, green: 0.62, blue: 0.675),
                           whatsNewFill: Color(red: 0.118, green: 0.118, blue: 0.141))
        } else {
            return Palette(windowFill: Color(red: 0.949, green: 0.949, blue: 0.965),
                           bannerTop: Color(red: 0.486, green: 0.361, blue: 1.0),
                           bannerBottom: Color(red: 0.369, green: 0.231, blue: 0.933),
                           contentFill: .white,
                           stroke: Color(red: 0.80, green: 0.80, blue: 0.84),
                           titleText: Color(red: 0.12, green: 0.12, blue: 0.15),
                           bodyText: Color(red: 0.35, green: 0.35, blue: 0.40),
                           stepActive: .white,
                           stepInactive: Color.white.opacity(0.7),
                           whatsNewFill: Color(red: 0.96, green: 0.96, blue: 0.975))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            titlebar
            HStack(spacing: 0) {
                banner
                    .frame(width: 112)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .topLeading)
                    .background(palette.contentFill)
            }
            Divider().opacity(0.6)
            buttonBar
        }
        .background(palette.windowFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.stroke, lineWidth: 1)
        }
        .frame(height: 380)
    }

    private var titlebar: some View {
        ZStack {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1.0, green: 0.373, blue: 0.337)).frame(width: 9, height: 9)
                Circle().fill(Color(red: 1.0, green: 0.741, blue: 0.180)).frame(width: 9, height: 9)
                Circle().fill(Color(red: 0.153, green: 0.788, blue: 0.247)).frame(width: 9, height: 9)
                Spacer()
            }
            Text("Install \(title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.bodyText)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
        }
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 6) {
                    Circle()
                        .fill(index == 0 ? ZimBrand.start : palette.stepInactive.opacity(0.55))
                        .frame(width: 7, height: 7)
                    Text(step)
                        .font(.system(size: 9.5, weight: index == 0 ? .semibold : .regular))
                        .foregroundStyle(index == 0 ? palette.stepActive : palette.stepInactive)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(colors: [palette.bannerTop, palette.bannerBottom],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Welcome to the \(title) Installer")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.titleText)
                .fixedSize(horizontal: false, vertical: true)

            Text("You will be guided through the steps necessary to install this software.")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.bodyText)
                .fixedSize(horizontal: false, vertical: true)

            whatsNewBox
                .padding(.top, 6)

            Spacer(minLength: 0)
        }
        .padding(14)
    }

    @ViewBuilder
    private var whatsNewBox: some View {
        let version = distribution.components
            .compactMap(\.version).first(where: { !$0.isEmpty })
        let bullets = distribution.comments
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .prefix(3)

        VStack(alignment: .leading, spacing: 4) {
            Text("What's New in \(version ?? "this version")")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ZimBrand.start)
            if bullets.isEmpty {
                Text("• See the Read Me for details.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.bodyText)
            } else {
                ForEach(Array(bullets), id: \.self) { bullet in
                    Text("• \(bullet)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.bodyText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(palette.whatsNewFill,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.stroke, lineWidth: 0.8)
        }
    }

    private var buttonBar: some View {
        HStack {
            Spacer()
            Text("Go Back")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.bodyText)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(palette.stroke.opacity(0.6), in: Capsule())
            Text("Continue")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color(red: 0.227, green: 0.510, blue: 0.965), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}