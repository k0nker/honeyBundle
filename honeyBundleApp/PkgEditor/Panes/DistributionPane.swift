import SwiftUI
import PackageKit

/// Distribution & UI pane (honeypkg-window-plan.md §5.2, inspo4): installer
/// pages & artwork, install choices, a live Installer.app simulation with a
/// dark/light preview toggle, comments, and a raw XML disclosure. Explore
/// mode is read-only; the editor's mutation controls arrive with WP3.
struct DistributionPane: View {
    @Bindable var model: PkgEditorModel

    /// Appearance used by the live simulation only.
    private enum PreviewMode: CaseIterable {
        case dark, light
    }
    @State private var previewMode: PreviewMode = .dark
    @State private var showsRawXML = false
    /// Project form fields (editor); synced from the schema on appear.
    @State private var projectTitle = ""
    @State private var projectOrganization = ""
    @State private var projectRawXML = ""
    /// User-reordered view of the pkg-refs. Empty until the user drags;
    /// reordering is display-only until the build pipeline persists the
    /// order back into the distribution XML.
    @State private var choiceOrder: [PkgDistribution.ComponentReference] = []

    private var distribution: PkgDistribution? { model.document?.distribution }

    private var orderedChoices: [PkgDistribution.ComponentReference] {
        choiceOrder.isEmpty ? distribution?.components ?? [] : choiceOrder
    }

    var body: some View {
        content
            .task(id: distribution?.components.count) {
                // Reconcile a stale drag order when a different document
                // (or a reloaded one) lands in the window.
                if let comps = distribution?.components,
                   choiceOrder.count != comps.count {
                    choiceOrder = comps
                }
            }
    }

    private var content: some View {
        Group {
            if model.isEditable, model.isDistributionProject, let schema = model.schema {
                projectDistributionView(schema)
            } else {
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
        }
    }

    // MARK: Project distribution (editor)

    /// §5 distribution editing: a clone's Distribution.xml is verbatim
    /// (read, never rewritten); the first form edit marks it generated
    /// and forms rewrite it; the raw-XML editor marks it hand-edited
    /// and forms become read-only summaries.
    private func projectDistributionView(_ schema: HoneySchema) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZimSection("Distribution — \(schema.distributionState ?? "verbatim")") {
                    VStack(spacing: 0) {
                        ZimFieldRow("State",
                                    value: stateLabel(schema.distributionState),
                                    showsDivider: true)
                        ZimFieldRow("Distribution File",
                                    value: schema.productDistribution ?? "—",
                                    mono: true, showsDivider: true)
                        ZimFieldRow("Resources",
                                    value: schema.productResources ?? "—",
                                    mono: true, showsDivider: false)
                    }
                }

                ZimSection("Form") {
                    if schema.distributionState == "hand-edited" {
                        Text("Hand-edited: forms are read-only summaries. Use the raw XML editor below to keep editing.")
                            .font(.callout)
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .padding(.vertical, 8)
                    } else {
                        formField("Title", text: $projectTitle) {
                            model.updateSchema { s in
                                s.setProductTitle(projectTitle)
                                s.setDistributionState("generated")
                            }
                            model.regenerateDistribution()
                        }
                        formField("Organization", text: $projectOrganization,
                                  showsDivider: false) {
                            model.updateSchema { s in
                                s.setProductOrganization(projectOrganization)
                                s.setDistributionState("generated")
                            }
                            model.regenerateDistribution()
                        }
                    }
                }

                ZimSection("Raw Distribution.xml") {
                    TextEditor(text: $projectRawXML)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 220)
                        .zimWell()
                        .padding(.vertical, 8)
                    Button("Save Raw XML") {
                        model.saveDistributionXML(projectRawXML)
                        model.updateSchema { $0.setDistributionState("hand-edited") }
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(HoneyBrand.start)
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            projectTitle = schema.productTitle ?? model.projectDistribution?.title ?? ""
            projectOrganization = schema.productOrganization
                ?? model.projectDistribution?.organization ?? ""
            projectRawXML = model.projectDistribution?.rawText ?? ""
        }
    }

    private func stateLabel(_ state: String?) -> String {
        switch state {
        case "verbatim": return "Verbatim (from clone — not rewritten)"
        case "generated": return "Generated (forms rewrite the file)"
        case "hand-edited": return "Hand-edited (forms are summaries)"
        default: return "Verbatim (from clone — not rewritten)"
        }
    }

    struct ProjectFormField: View {
        let label: String
        @Binding var text: String
        let showsDivider: Bool
        let onCommit: () -> Void
        @FocusState private var isFocused: Bool

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(label)
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    TextField("", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 220)
                        .focused($isFocused)
                        .onSubmit(onCommit)
                        .onChange(of: isFocused) { _, focused in
                            if !focused { onCommit() }
                        }
                }
                .padding(.vertical, 7)
                if showsDivider { Divider().opacity(0.5) }
            }
        }
    }

    private func formField(_ label: String, text: Binding<String>,
                           showsDivider: Bool = true,
                           onCommit: @escaping () -> Void) -> some View {
        ProjectFormField(label: label, text: text, showsDivider: showsDivider,
                         onCommit: onCommit)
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
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    Text(distribution.locales.joined(separator: ", "))
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(HoneyPalette.wellFill, in: Capsule())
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
                    .foregroundStyle(HoneyPalette.textSecondary)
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
                    ForEach(Array(orderedChoices.enumerated()), id: \.offset) { index, choice in
                        choiceRow(choice, index: index)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func choiceRow(_ choice: PkgDistribution.ComponentReference,
                           index: Int) -> some View {
        let row = choiceRowBody(choice)
        if model.isEditable {
            // Drag source + drop target for install-order reordering.
            // Active only in editor mode; explore stays read-only.
            row
                .draggable(String(index))
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first,
                          let source = Int(raw),
                          source != index else { return false }
                    moveChoice(from: source, to: index)
                    return true
                }
        } else {
            row
        }
    }

    private func choiceRowBody(_ choice: PkgDistribution.ComponentReference) -> some View {
        HStack(spacing: 10) {
            if model.isEditable {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .help("Drag to reorder install order")
            }
            choiceCheckbox(required: choice.isRequired)

            VStack(alignment: .leading, spacing: 2) {
                Text(choiceTitle(choice))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(choiceSubtitle(choice))
                    .font(.caption)
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(HoneyPalette.wellFill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// Reorder the local display order after a drag lands on a row.
    private func moveChoice(from source: Int, to target: Int) {
        var order = orderedChoices
        guard order.indices.contains(source) else { return }
        let moved = order.remove(at: source)
        order.insert(moved, at: min(target, order.count))
        choiceOrder = order
    }

    /// Checkbox square, visually distinct per state:
    /// - required: solid brand fill — the choice is locked in,
    /// - optional (enabled): outlined well with a quiet check — the user
    ///   can toggle it in the editor,
    /// - optional (disabled): empty outlined well.
    @ViewBuilder
    private func choiceCheckbox(required: Bool, enabled: Bool = true) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(required ? AnyShapeStyle(HoneyBrand.gradient)
                      : AnyShapeStyle(HoneyPalette.wellFill))
            if enabled {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(required ? Color.white : HoneyPalette.success)
            }
        }
        .frame(width: 16, height: 16)
        .overlay {
            if !required {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(HoneyPalette.wellStroke, lineWidth: 1)
            }
        }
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
                                pages: Self.simulationPages(distribution),
                                background: Self.simulationBackground(distribution,
                                                                      dark: previewMode == .dark),
                                dark: previewMode == .dark)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Simulation resources

    /// Maps the Distribution's `<installer-pages>` references onto the
    /// files actually present at the product root's Resources/.
    private static func simulationPages(_ distribution: PkgDistribution)
        -> [SimPage] {
        let order: [(role: String, title: String)] = [
            ("welcome", "Welcome"),
            ("readme", "Read Me"),
            ("license", "License"),
            ("conclusion", "Acknowledgements"),
        ]
        let resources = distribution.resourceIndex
        return order.compactMap { item in
            guard let referenced = distribution.installerPages[item.role] else {
                return nil
            }
            return SimPage(role: item.role,
                           title: item.title,
                           url: resources[Self.resourceKey(referenced)],
                           referencedName: referenced)
        }
    }

    private static func simulationBackground(_ distribution: PkgDistribution,
                                             dark: Bool) -> SimBackground? {
        let page: PkgDistribution.BackgroundPage? = dark
            ? (distribution.backgroundDarkAqua ?? distribution.background)
            : distribution.background
        guard let page,
              let url = distribution.resourceIndex[Self.resourceKey(page.file)],
              let image = NSImage(contentsOf: url)
        else { return nil }
        return SimBackground(image: image,
                             scaling: page.scaling,
                             alignment: page.alignment)
    }

    /// Resource references match loosely: "welcome.rtf", "welcome", and
    /// "welcome.tif" all denote the same base name.
    private static func resourceKey(_ name: String) -> String {
        (name as NSString).deletingPathExtension.lowercased()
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
                .foregroundStyle(HoneyPalette.textSecondary)
        }
    }

    // MARK: Fallback state

    /// Flat packages carry no Distribution script — explain instead of
    /// rendering empty cards.
    private var noDistributionState: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(HoneyBrand.start.opacity(0.14))
                Image(systemName: "macwindow")
                    .font(.system(size: 22))
                    .foregroundStyle(HoneyBrand.start)
            }
            .frame(width: 52, height: 52)
            Text("No Distribution Script")
                .font(.headline)
            Text("This is a flat package. Distribution & UI only applies to product archives built with productbuild.")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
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
                .foregroundStyle(HoneyPalette.textSecondary)
                .padding(.vertical, 14)
            Spacer()
        }
    }
}

// MARK: - Installer simulation

/// One `<installer-pages>` entry resolved against the product's Resources/.
/// `url` is nil when the Distribution references a file that is missing.
private struct SimPage {
    let role: String
    let title: String
    let url: URL?
    let referencedName: String
}

/// A resolved `<background>` element: the image plus the `scaling` and
/// `alignment` attributes from the Distribution XML that tell Installer.app
/// how to draw it behind the whole window.
private struct SimBackground {
    let image: NSImage
    let scaling: String
    let alignment: String
}

/// Draws a Distribution `<background>` image the way Installer.app does:
/// behind the whole window, scaled per the `scaling` attribute
/// ("proportional" covers the window, "tofit" scales down oversized
/// images but never enlarges, "none" draws at natural size) and anchored
/// per `alignment`.
private struct SimBackgroundView: View {
    let background: SimBackground

    var body: some View {
        GeometryReader { geo in
            image(in: geo.size)
                .frame(width: geo.size.width, height: geo.size.height,
                       alignment: alignment)
        }
        .clipped()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func image(in box: CGSize) -> some View {
        let natural = background.image.size
        switch background.scaling.lowercased() {
        case "none":
            // Natural size, anchored at the alignment; the window clips it.
            Image(nsImage: background.image)
                .frame(width: natural.width, height: natural.height)
        case "proportional":
            // Cover the window proportionally — but only downward.
            // Installer.app never enlarges small artwork: e.g. Microsoft
            // Remote Help ships a 184×220 PNG with scaling="proportional"
            // alignment="bottomleft" and the real Installer draws it at
            // natural size in the corner.
            let scaleX = natural.width > 0 ? box.width / natural.width : 1
            let scaleY = natural.height > 0 ? box.height / natural.height : 1
            let scale = min(1, max(scaleX, scaleY))
            Image(nsImage: background.image)
                .resizable()
                .frame(width: natural.width * scale,
                       height: natural.height * scale)
        default:
            // "tofit", matching Installer.app: scale down only when the
            // image is larger than the window; a smaller image keeps its
            // natural size and is anchored at the alignment (this is why
            // corner-artwork backgrounds declare e.g. alignment="bottomleft").
            let scaleX = natural.width > 0 ? box.width / natural.width : 1
            let scaleY = natural.height > 0 ? box.height / natural.height : 1
            let scale = min(1, min(scaleX, scaleY))
            Image(nsImage: background.image)
                .resizable()
                .frame(width: natural.width * scale,
                       height: natural.height * scale)
        }
    }

    private var alignment: Alignment {
        switch background.alignment.lowercased() {
        case "top": return .top
        case "topleft": return .topLeading
        case "topright": return .topTrailing
        case "left": return .leading
        case "bottom": return .bottom
        case "bottomleft": return .bottomLeading
        case "bottomright": return .bottomTrailing
        case "right": return .trailing
        default: return .center
        }
    }
}

/// A read-only SwiftUI mock of the macOS Installer window (plan §5.2 —
/// no WKWebView for v1). `dark` selects the simulated appearance; it does
/// not affect honeyBundle's own chrome. When the Distribution defines
/// installer pages, they render for real (images scaled to the content
/// area, text shown inline); paging arrows step through them.
private struct InstallerSimulation: View {
    let distribution: PkgDistribution
    let title: String
    let pages: [SimPage]
    let background: SimBackground?
    let dark: Bool

    @State private var page = 0

    private static let fallbackSteps = ["Introduction", "Read Me", "Destination",
                                        "Installation Type", "Installation", "Summary"]

    private var steps: [String] {
        pages.isEmpty ? Self.fallbackSteps : pages.map(\.title)
    }

    private var currentPage: SimPage? {
        guard !pages.isEmpty, page < pages.count else { return nil }
        return pages[page]
    }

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
        VStack(spacing: 10) {
            window
            if !pages.isEmpty {
                pagingControls
            }
        }
        .onChange(of: pages.count) { _, _ in page = 0 }
    }

    private var window: some View {
        ZStack {
            if let background {
                SimBackgroundView(background: background)
            }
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
        }
        .background(palette.windowFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.stroke, lineWidth: 1)
        }
        .frame(height: 380)
    }

    private var pagingControls: some View {
        HStack(spacing: 10) {
            Button {
                page = max(0, page - 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(page == 0)

            Text("Page \(page + 1) of \(pages.count) · \(steps[page])")
                .font(.caption)
                .foregroundStyle(HoneyPalette.textSecondary)
                .frame(minWidth: 150)

            Button {
                page = min(pages.count - 1, page + 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(page >= pages.count - 1)
        }
        .controlSize(.small)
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
        ZStack(alignment: .topLeading) {
            if background != nil {
                // The window-wide background image shows through here; a
                // scrim keeps the step list legible over it.
                Color.black.opacity(0.25)
            } else {
                LinearGradient(colors: [palette.bannerTop, palette.bannerBottom],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(index == page ? HoneyBrand.start : palette.stepInactive.opacity(0.55))
                            .frame(width: 7, height: 7)
                        Text(step)
                            .font(.system(size: 9.5, weight: index == page ? .semibold : .regular))
                            .foregroundStyle(index == page ? palette.stepActive : palette.stepInactive)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        if let currentPage {
            pageContent(currentPage)
        } else {
            syntheticWelcome
        }
    }

    @ViewBuilder
    private func pageContent(_ page: SimPage) -> some View {
        if let url = page.url {
            let ext = url.pathExtension.lowercased()
            if ext == "txt" || ext == "rtf" {
                ScrollView {
                    pageTextView(url)
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.bodyText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else if let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
            } else {
                missingPage(page)
            }
        } else {
            missingPage(page)
        }
    }

    /// RTF is decoded through NSAttributedString so the simulation shows
    /// the document's text, never its markup.
    private func pageTextView(_ url: URL) -> Text {
        let ext = url.pathExtension.lowercased()
        if ext == "rtf",
           let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return Text(AttributedString(attr))
        }
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let plain = raw.replacingOccurrences(of: "\r\n", with: "\n")
        return Text(plain.isEmpty ? "(empty file)" : plain)
    }

    private func missingPage(_ page: SimPage) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18))
                .foregroundStyle(HoneyPalette.warning)
            Text("\(page.referencedName) is referenced but missing from Resources/")
                .font(.system(size: 10))
                .foregroundStyle(palette.bodyText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private var syntheticWelcome: some View {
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
                .foregroundStyle(HoneyBrand.start)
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
            Button {
                page = max(0, page - 1)
            } label: {
                Text("Go Back")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.bodyText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(palette.stroke.opacity(0.6), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(page == 0)
            Button {
                page = min(max(0, pages.count - 1), page + 1)
            } label: {
                Text("Continue")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.227, green: 0.510, blue: 0.965), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(pages.isEmpty || page >= pages.count - 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}