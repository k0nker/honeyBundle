import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArchiveKit
import ToolRegistry
import SharedSettings

// MARK: - Welcome window (§1.1 entry point 2, §1.8 design notes)

struct WelcomeView: View {
    // Shared with the menu-bar commands so both entry points drive one model.
    @ObservedObject private var model = WelcomeModel.shared
    @ObservedObject private var recents = RecentItemsStore.shared

    /// True while a file drag hovers over the window (drop-target highlight).
    @State private var isDropTargeted = false

    /// Recent Items filter; nil shows every kind ("All" chip).
    @State private var recentFilter: RecentItemKind?

    /// Confirms the destructive "Clear" of the whole recent items list.
    @State private var showClearRecentsPrompt = false

    /// Filter chips after the "All" chip: archive, honeyPkg, .pkg.
    private static let kindChips: [RecentItemKind] = [.archive, .honeypkg, .pkg]

    /// Backing for the footer checkbox; written through to settings on change.
    @State private var showOnLaunch = HoneyBundleSettings().showWelcomeOnLaunch

    /// Light amber accent from the honeyBundle logo palette (#FBBF24).
    private static let dropAccent = Color(red: 0xFB / 255, green: 0xBF / 255, blue: 0x24 / 255)

    /// The welcome hero artwork (icon_welcome_logo.svg rendered to PDF):
    /// the bordered squircle, shown large beside the app name.
    static let appLogoImage: NSImage = {
        if let url = Bundle.main.url(forResource: "HoneyBundleWelcomeLogo", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(size: NSSize(width: 1, height: 1))
    }()

    /// The .honeypkg document icon, used on the honeyPkg action buttons.
    static let honeypkgIconImage: NSImage = {
        if let url = Bundle.main.url(forResource: "HoneyBundlePkg", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(size: NSSize(width: 1, height: 1))
    }()

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    var body: some View {
        HStack(spacing: 0) {
            mainPanel
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)
                .allowsHitTesting(false)

            recentColumn
                .frame(width: 352)
        }
        .zimWindowBackground()
        // The traffic lights float over the hero panel; content starts below
        // them (SwiftUI-AppKit-UI-Architecture-Guide.md).
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 940, minHeight: 580)
        .background(WindowAccessor())
        // Dropping archive files from Finder explores them (§1.1): the drop
        // replaces the welcome window with an explore window, so only the
        // formats the explorer understands are accepted.
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for provider in providers {
                    let url: URL? = await withCheckedContinuation { continuation in
                        // The result is unused; the completion handler delivers the URL.
                        _ = provider.loadObject(ofClass: URL.self) { loaded, _ in
                            continuation.resume(returning: loaded)
                        }
                    }
                    if let url {
                        urls.append(url)
                    }
                }
                model.exploreDroppedFiles(urls)
            }
            return true
        }
        .overlay {
            // Highlight while a drag hovers the window; the stroke sits inside
            // the window bounds so it never clips the traffic lights.
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Self.dropAccent, lineWidth: 3)
                .opacity(isDropTargeted ? 1 : 0)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
                .allowsHitTesting(false)
        }
        .sheet(isPresented: $model.showCreateSheet,
               onDismiss: { model.stagedFiles = [] }) {
            CreateArchiveSheet(model: model)
        }
        .onAppear {
            // Quick action arrived while the welcome window was closed:
            // present the staged create sheet now that the window exists.
            if model.pendingCreateAfterOpen {
                model.pendingCreateAfterOpen = false
                showCreateSheetDeferred()
            }
        }
        .task {
            await model.scanTools()
        }
    }

    /// Flips the sheet binding on the next runloop turn — toggling it inside
    /// onAppear can be swallowed by the window's first layout pass.
    private func showCreateSheetDeferred() {
        DispatchQueue.main.async {
            model.showCreateSheet = true
        }
    }

    // MARK: Left panel — hero, action cards, footer

    private var mainPanel: some View {
        ZStack(alignment: .topLeading) {
            // The purple hero glow now comes from the shared
            // zimWindowBackground() backdrop, so the window's corner glow
            // sits behind the hero without doubling up here.
            VStack(alignment: .leading, spacing: 0) {
                // Clearance for the floating traffic lights.
                Color.clear.frame(height: ZimChrome.trafficLightHeight + 10)

                if model.showSevenZipBanner {
                    SevenZipMissingBanner {
                        model.dismissSevenZipBanner()
                    }
                    .padding(.bottom, 14)
                }

                // Cards keep their natural (mockup) heights; any extra
                // vertical space is distributed evenly between the sections
                // instead of inflating one card.
                heroHeader

                Spacer(minLength: 14)

                archivesSection

                Spacer(minLength: 14)

                packagesSection

                Spacer(minLength: 16)

                if let status = model.statusMessage {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .textSelection(.enabled)
                        .padding(.bottom, 10)
                }

                footer
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)
        }
    }

    private var heroHeader: some View {
        HStack(spacing: 16) {
            Image(nsImage: Self.appLogoImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Text("honeyBundle")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(HoneyPalette.textPrimary)
                    Text("v\(appVersion)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(WelcomeTint.versionText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(WelcomeTint.versionFill)
                        )
                        .overlay {
                            Capsule().strokeBorder(WelcomeTint.versionStroke, lineWidth: 0.9)
                        }
                }
                Text("Archive Suite & macOS Package Studio")
                    .font(.system(size: 13))
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var archivesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Archives")
                .zimMicroLabelStyle()
                .padding(.leading, 2)
            HStack(spacing: 14) {
                WelcomeActionButton(
                    title: "Open Archive",
                    subtitle: "Browse ZIP, 7z, TAR, ISO",
                    icon: .symbol("archivebox", tint: .blue),
                    style: .tonal,
                    action: model.openArchive)
                WelcomeActionButton(
                    title: "New Archive",
                    subtitle: "Compress files or folders",
                    icon: .symbol("plus", tint: .white),
                    style: .archivePrimary,
                    action: {
                        model.prepareCreate()
                        model.showCreateSheet = true
                    })
            }
            .padding(14)
            .zimCard(cornerRadius: 14)
        }
    }

    private var packagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Packages")
                .zimMicroLabelStyle()
                .padding(.leading, 2)
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    WelcomeActionButton(
                        title: "Open honeyPkg",
                        subtitle: "Load existing project bundle",
                        icon: .document(Self.honeypkgIconImage, tint: .purple),
                        style: .tonal,
                        action: model.openPackageProject)
                    WelcomeActionButton(
                        title: "New honeyPkg",
                        subtitle: "Component or Distribution",
                        icon: .symbol("plus", tint: .white),
                        style: .packagePrimary,
                        action: model.newPackageProject)
                }

                // Divider row between the project actions and the .pkg tools.
                HStack(spacing: 10) {
                    Rectangle().fill(HoneyPalette.cardStroke).frame(height: 1)
                    Text("Existing .pkg Tools")
                        .font(.system(size: 10, weight: .semibold))
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(HoneyPalette.microLabel)
                    Rectangle().fill(HoneyPalette.cardStroke).frame(height: 1)
                }

                HStack(spacing: 14) {
                    WelcomeActionButton(
                        title: "Explore .pkg",
                        subtitle: "Inspect BOM, scripts & sigs",
                        icon: .symbol("magnifyingglass", tint: .green),
                        style: .tonal,
                        action: model.explorePackage)
                    WelcomeActionButton(
                        title: "Clone .pkg",
                        subtitle: "Convert flat pkg to honeyPkg",
                        icon: .symbol("square.on.square", tint: .orange),
                        style: .tonal,
                        action: model.clonePackage)
                }
            }
            .padding(14)
            .zimCard(cornerRadius: 14)
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button {
                showOnLaunch.toggle()
                var settings = HoneyBundleSettings()
                settings.showWelcomeOnLaunch = showOnLaunch
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(showOnLaunch ? HoneyBrand.start : HoneyPalette.wellFill)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(showOnLaunch ? Color.clear : HoneyPalette.wellStroke,
                                          lineWidth: 1)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .opacity(showOnLaunch ? 1 : 0)
                    }
                    .frame(width: 16, height: 16)
                    Text("Show this window when HoneyBundle launches")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showOnLaunch ? "On" : "Off")

            Spacer()

            Text("⌘1 – ⌘6 Shortcuts")
                .font(.system(size: 11))
                .foregroundStyle(HoneyPalette.microLabel)
        }
    }

    // MARK: Right column — recent items

    private var recentColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Items")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HoneyPalette.textPrimary)
                Spacer()
                Button("Clear") {
                    showClearRecentsPrompt = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(HoneyPalette.textSecondary)
                .disabled(recents.items.isEmpty)
                .zimTooltip("Clear the recent items list")
                .alert("Clear Recent Items", isPresented: $showClearRecentsPrompt) {
                    Button("Clear Recent Items", role: .destructive) {
                        recents.clear()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes every item from the recent items list. The files themselves are not deleted.")
                }
            }
            .padding(.top, 18)

            HStack(spacing: 6) {
                RecentFilterChip(title: "All",
                                 isSelected: recentFilter == nil) {
                    recentFilter = nil
                }
                ForEach(Self.kindChips, id: \.self) { kind in
                    RecentFilterChip(title: kind.filterLabel,
                                     isSelected: recentFilter == kind) {
                        recentFilter = kind
                    }
                }
                Spacer(minLength: 0)
            }

            let visible = recents.filtered(by: recentFilter)
            if visible.isEmpty {
                Spacer()
                emptyRecentsState
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visible) { item in
                            RecentItemRow(item: item) {
                                openRecent(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // Dashed drop-target card (mockup): a visual affordance for the
            // window-level drop handler — drops land anywhere on the window.
            dropTargetCard
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
        .zimSidebarBackground()
    }

    private var dropTargetCard: some View {
        VStack(spacing: 4) {
            Image(systemName: "arrow.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HoneyBrand.start)
            Text("Drop Archive or .pkg")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(HoneyPalette.textPrimary)
            Text("Opens the explorer or package inspector")
                .font(.system(size: 10))
                .foregroundStyle(HoneyPalette.microLabel)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(HoneyPalette.wellFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(HoneyPalette.textSecondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        }
    }

    private var emptyRecentsState: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 26))
                .foregroundStyle(HoneyPalette.microLabel)
            Text("Nothing opened yet")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HoneyPalette.textSecondary)
            Text("Archives and packages you open\nwill appear here.")
                .font(.system(size: 11))
                .foregroundStyle(HoneyPalette.microLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    /// Reopens a recent item in the window its kind belongs to.
    private func openRecent(_ item: RecentItem) {
        switch item.kind {
        case .archive:
            ExploreWindowManager.shared.open(url: item.url)
        case .honeypkg:
            model.openPackageProject(url: item.url)
        case .pkg:
            PkgWindowManager.shared.open(url: item.url)
        }
    }
}

// MARK: - Welcome tints
//
// Per-action hues from the mockup (blue archive, purple honeyPkg, green
// explore, amber clone). Base surfaces adapt to the appearance; the hues
// stay recognizably theirs in both.

enum WelcomeTint {
    static let versionFill = Color(light: HoneyBrand.start.opacity(0.12),
                                   dark: Color(red: 0x2D / 255, green: 0x2A / 255, blue: 0x42 / 255))
    static let versionStroke = Color(light: HoneyBrand.start.opacity(0.35),
                                     dark: Color(red: 0x5B / 255, green: 0x4B / 255, blue: 0x8A / 255))
    static let versionText = Color(light: HoneyBrand.end,
                                   dark: Color(red: 0xC4 / 255, green: 0xB5 / 255, blue: 0xFD / 255))

    /// Icon-well fill for a hue: tonal dark fill / pale light fill.
    static func well(_ hue: Color) -> Color {
        switch hue {
        case .blue:
            return Color(light: hue.opacity(0.12),
                         dark: Color(red: 0x1E / 255, green: 0x3A / 255, blue: 0x5F / 255))
        case .purple:
            return Color(light: hue.opacity(0.12),
                         dark: Color(red: 0x2E / 255, green: 0x24 / 255, blue: 0x4D / 255))
        case .green:
            return Color(light: hue.opacity(0.13),
                         dark: Color(red: 0x19 / 255, green: 0x34 / 255, blue: 0x2D / 255))
        case .orange:
            return Color(light: hue.opacity(0.14),
                         dark: Color(red: 0x36 / 255, green: 0x2A / 255, blue: 0x1B / 255))
        default:
            return HoneyPalette.wellFill
        }
    }
}

// MARK: - Action button (216×56 mockup row button)

/// What sits in the button's icon well.
enum WelcomeActionIcon {
    case symbol(String, tint: Color)
    case document(NSImage, tint: Color)
}

struct WelcomeActionButton: View {
    enum Style {
        /// Dark/white tonal button with a tinted icon well.
        case tonal
        /// Blue gradient primary (New Archive).
        case archivePrimary
        /// Brand honey-gold gradient primary (New honeyPkg).
        case packagePrimary
    }

    let title: String
    let subtitle: String
    let icon: WelcomeActionIcon
    let style: Style
    let action: () -> Void

    @State private var isHovered = false

    private static let width: CGFloat = 216
    private static let height: CGFloat = 56

    private var isPrimary: Bool { style != .tonal }

    private var primaryGradient: LinearGradient {
        switch style {
        case .archivePrimary:
            return LinearGradient(colors: [Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255),
                                           Color(red: 0x25 / 255, green: 0x63 / 255, blue: 0xEB / 255)],
                                  startPoint: .top, endPoint: .bottom)
        default:
            return HoneyBrand.gradient
        }
    }

    private var subtitleColor: Color {
        switch style {
        case .archivePrimary: return Color.white.opacity(0.85)
        case .packagePrimary: return Color(red: 0xED / 255, green: 0xE9 / 255, blue: 0xFE / 255)
        case .tonal: return HoneyPalette.textSecondary
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                iconWell
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isPrimary ? Color.white : HoneyPalette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: Self.width, maxWidth: .infinity, minHeight: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            if isPrimary {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(primaryGradient)
                    .opacity(isHovered ? 0.9 : 1)
            } else {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isHovered ? HoneyPalette.bubbleFill : HoneyPalette.wellFill)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isHovered ? HoneyBrand.start.opacity(0.5) : HoneyPalette.wellStroke,
                                  lineWidth: 1)
            }
        }
        .zimAnimated(.snappy, value: isHovered)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var iconWell: some View {
        ZStack {
            switch icon {
            case .symbol(let name, let tint):
                Image(systemName: name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            case .document(let image, _):
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
            }
        }
        .frame(width: 32, height: 32)
        .background {
            if isPrimary {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(0.18))
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(WelcomeTint.well(iconTint))
            }
        }
    }

    private var iconTint: Color {
        switch icon {
        case .symbol(_, let tint): return tint
        case .document(_, let tint): return tint
        }
    }
}

// MARK: - Recent items column pieces

struct RecentFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? HoneyPalette.textPrimary : HoneyPalette.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? WelcomeTint.versionFill : Color.clear)
                )
                .overlay {
                    Capsule().strokeBorder(
                        isSelected ? HoneyBrand.start
                            : (isHovered ? HoneyPalette.textSecondary : HoneyPalette.cardStroke),
                        lineWidth: 0.8)
                }
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

struct RecentItemRow: View {
    let item: RecentItem
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                iconWell
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HoneyPalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(HoneyPalette.microLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? WelcomeTint.versionFill : Color.clear)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? WelcomeTint.versionStroke : Color.clear,
                                  lineWidth: 0.9)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .zimTooltip(item.url.path)
        .zimAnimated(.snappy, value: isHovered)
        .onHover { isHovered = $0 }
    }

    /// "Directory • Today, 5:42 AM" style line (mockup).
    private var subtitle: String {
        let calendar = Calendar.current
        let date = item.openedAt
        if calendar.isDateInToday(date) {
            let time = date.formatted(.dateTime.hour().minute())
            return "\(item.parentDirectory) • Today, \(time)"
        }
        if calendar.isDateInYesterday(date) {
            return "\(item.parentDirectory) • Yesterday"
        }
        return "\(item.parentDirectory) • \(date.formatted(.dateTime.month().day()))"
    }

    /// 32×32 tonal well with the kind's glyph: extension text for archives,
    /// "Z" for honeyPkg, "PKG" for .pkg (mockup).
    private var iconWell: some View {
        ZStack {
            Text(glyph.text)
                .font(.system(size: glyph.size, weight: .bold))
                .foregroundStyle(glyph.tint)
        }
        .frame(width: 32, height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(WelcomeTint.well(glyph.tint == .white ? .purple : glyph.wellHue))
        )
    }

    private var glyph: (text: String, size: CGFloat, tint: Color, wellHue: Color) {
        switch item.kind {
        case .archive:
            let ext = (item.name.split(separator: ".").last.map(String.init) ?? "?").upperPrefix(4)
            return (ext, ext.count > 3 ? 9 : 11, .blue, .blue)
        case .honeypkg:
            return ("Z", 13, Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255), .orange)
        case .pkg:
            return ("PKG", 9.5, Color(red: 0x34 / 255, green: 0xD3 / 255, blue: 0x99 / 255), .green)
        }
    }
}

private extension String {
    /// Uppercased, length-capped prefix (archive glyph wells).
    func upperPrefix(_ max: Int) -> String {
        let upper = uppercased()
        return upper.count <= max ? upper : String(upper.prefix(max))
    }
}

// MARK: - 7z-missing banner (§5 degradation)

struct SevenZipMissingBanner: View {
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("7-Zip was not found")
                    .font(.callout.bold())
                Text("honeyBundle uses 7z for .7z and many other formats. Install it with:")
                    .font(.callout)
                Text("brew install sevenzip")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
            }
            Spacer()
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(.quaternary, in: .rect(cornerRadius: 10))
    }
}

// MARK: - Model

@MainActor
final class WelcomeModel: ObservableObject {
    /// Shared instance used by both the welcome window and the menu commands.
    static let shared = WelcomeModel()

    @Published var showSevenZipBanner = false
    @Published var showCreateSheet = false
    @Published var statusMessage: String?
    @Published var createFormats: [CreateFormatOption] = []
    @Published var selectedFormatID: CreateFormatOption.ID?
    /// Installed tools from the last scan, keyed by descriptor — the
    /// Tool picker shows the resolved binary, provenance, and version
    /// for each candidate instead of a bare display name.
    @Published var createTools: [ToolDescriptor: InstalledTool] = [:]
    /// Tool id picked in the create sheet. Defaults to Quick Archive's
    /// tool for the picked format; the picker may override it.
    @Published var selectedToolID: String?

    /// Items pre-staged for the create sheet by the "honeyBundle: Create Archive"
    /// quick action; empty when the sheet is opened from the welcome window.
    @Published var stagedFiles: [URL] = []

    /// State of a direct "Create" run (no builder window): the sheet swaps
    /// its form for a compact progress panel while the build runs.
    @Published private(set) var createRunPhase: CreateRunPhase = .idle
    /// Symlink decisions collected during `.symlinkReview`, before the run
    /// starts. Nil at every other phase.
    @Published var symlinkReview: SymlinkReviewModel?
    /// Live progress of the running create. The pre-create scan supplies
    /// the denominator so the bar is determinate whenever possible.
    let createProgress = CreateProgressModel()
    private let createCancel = CancelFlag()
    private var createTask: Task<Void, Never>?
    /// A prepared direct-create run waiting on the symlink review.
    private var pendingCreateRun: PreparedCreateRun?

    /// Set when the quick action needs the create sheet but the welcome
    /// window is not on screen yet — SwiftUI drops a sheet whose binding
    /// flips before its window exists, so WelcomeView presents it from
    /// onAppear once the window is up.
    var pendingCreateAfterOpen = false

    private var bannerDismissed = false

    func scanTools() async {
        let registry = ToolRegistry()
        let found = await Task.detached(priority: .userInitiated) {
            registry.locateAll()
        }.value

        applyCreateScan(found, preserveExisting: false)

        // Reflect the latest scan in both directions: a rescan that now
        // finds 7z must clear a banner an earlier scan raised (unless the
        // user dismissed it — dismissal stays dismissed).
        let hasSevenZip = found.values.contains { $0.descriptor.id == "7z" }
        showSevenZipBanner = !hasSevenZip && !bannerDismissed
    }

    /// Stores a detection scan and (re)seeds the create sheet from Quick
    /// Archive: format and tool only, never the stored options. With
    /// `preserveExisting`, a still-valid user pick survives a rescan.
    private func applyCreateScan(_ found: [ToolDescriptor: InstalledTool],
                                 preserveExisting: Bool) {
        createTools = found
        createFormats = CreateFormatOption.allAvailable(in: found)
        let quickFormat = QuickArchiveDefaults.resolvedFormat()
        let quickFormatID = createFormats.first {
            Self.archiveFormat(forCreateID: $0.id) == quickFormat
        }?.id
        if preserveExisting, let id = selectedFormatID,
           createFormats.contains(where: { $0.id == id }) {
            return
        }
        selectedFormatID = quickFormatID ?? createFormats.first?.id
        guard let id = selectedFormatID,
              let format = createFormats.first(where: { $0.id == id }),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id)
        else {
            selectedToolID = nil
            return
        }
        selectedToolID = QuickArchiveDefaults.resolvedToolID(for: archiveFormat)
            ?? firstInstalledToolID(for: archiveFormat, in: found)
    }

    /// First installed tool for `format` in FormatToolSupport order,
    /// against an already-collected detection snapshot.
    private func firstInstalledToolID(for format: ArchiveFormat,
                                      in found: [ToolDescriptor: InstalledTool]) -> String? {
        FormatToolSupport.tools(for: format).first { found[$0] != nil }?.id
    }

    /// Tool picker rows for the currently picked format: only installed
    /// tools that can create it, labeled with the resolved binary,
    /// provenance, version, and path so Apple vs Homebrew builds of the
    /// same frontend are distinguishable.
    var createToolOptions: [(id: String, label: String)] {
        guard let format = createFormats.first(where: { $0.id == selectedFormatID }),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id)
        else { return [] }
        return FormatToolSupport.tools(for: archiveFormat).compactMap { descriptor in
            guard let tool = createTools[descriptor] else { return nil }
            let version = tool.shortVersion.map { " \($0)" } ?? ""
            let label = "\(tool.binaryName)\(version) (\(tool.provenance.displayName)) — \(tool.path)"
            return (id: descriptor.id, label: label)
        }
    }

    /// Format picker change: retargets the tool pick to Quick Archive's
    /// tool for the new format when it is still offered, otherwise the
    /// first installed tool for the format.
    func selectCreateFormat(_ id: CreateFormatOption.ID?) {
        selectedFormatID = id
        guard let format = createFormats.first(where: { $0.id == id }),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id)
        else {
            selectedToolID = nil
            return
        }
        selectedToolID = QuickArchiveDefaults.resolvedToolID(for: archiveFormat)
            ?? firstInstalledToolID(for: archiveFormat, in: createTools)
    }

    func dismissSevenZipBanner() {
        bannerDismissed = true
        showSevenZipBanner = false
    }

    func openArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = CreateFormatOption.openableContentTypes
        panel.message = "Choose an archive to open in honeyBundle."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ExploreWindowManager.shared.open(url: url)
    }

    /// Explores the archives among files dropped onto the welcome window.
    /// Each supported archive opens in its own explore window (an already
    /// open archive just focuses its window); dropped .pkg files open in
    /// the package inspector; anything else leaves the window untouched
    /// and explains why in the status line.
    func exploreDroppedFiles(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        let archives = existing.filter {
            // ArchiveFormat knows "pkg", but .pkg files must only open in
            // the package inspector — never the archive explorer.
            $0.pathExtension.lowercased() != "pkg"
                && ArchiveFormat.format(forFileName: $0.lastPathComponent) != nil
        }
        let packages = existing.filter {
            $0.pathExtension.lowercased() == "pkg"
        }
        guard !archives.isEmpty || !packages.isEmpty else {
            reportStatus(existing.isEmpty
                         ? "No files were found in the drop."
                         : "Drop an archive or .pkg file to open it.")
            return
        }
        for url in archives {
            ExploreWindowManager.shared.open(url: url)
        }
        for url in packages {
            PkgWindowManager.shared.open(url: url)
        }
    }

    func prepareCreate() {
        applyCreateScan(ToolRegistry().locateAll(), preserveExisting: true)
    }

    /// Stages the given items and presents the create sheet — used by the
    /// "honeyBundle: Create Archive" quick action so the Finder service reuses
    /// the same popup as the welcome window instead of its own picker.
    func stageFilesForCreate(_ files: [URL]) {
        stagedFiles = files
        prepareCreate()
        if Self.isWelcomeWindowVisible {
            showCreateSheet = true
            return
        }
        WelcomeWindowManager.open()
        pendingCreateAfterOpen = true
        watchForWelcomeWindow()
    }

    // The welcome window may already be mid-open when a quick action lands
    // (the launch-alone grace period can race the job), in which case the
    // view's onAppear has fired — or fires — without ever seeing the pending
    // flag. Poll until the window is on screen, then present the sheet from
    // here instead; bounded so a failed open cannot spin forever.
    private func watchForWelcomeWindow() {
        var attempts = 0
        func check() {
            guard pendingCreateAfterOpen else { return }
            if Self.isWelcomeWindowVisible {
                pendingCreateAfterOpen = false
                showCreateSheet = true
                return
            }
            attempts += 1
            guard attempts < 30 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check() }
    }

    // MARK: Package section actions (§1.9)

    func openPackageProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [PackageProjectFlow.projectType]
        panel.canCreateDirectories = true
        panel.message = "Choose a .honeypkg project to open."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openPackageProject(url: url)
    }

    /// Opens a .honeypkg project chosen elsewhere (recent items column),
    /// recording it in the recents history either way.
    func openPackageProject(url: URL) {
        RecentItemsStore.shared.record(url, kind: .honeypkg)
        reportStatus("Opening \(url.lastPathComponent) — the project editor arrives in Milestone 5.")
    }

    func newPackageProject() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NewProject.honeypkg"
        panel.message = "Choose where to create the new package project."
        panel.prompt = "Create"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reportStatus("Creating \(url.lastPathComponent) — package project creation arrives in Milestone 5.")
    }

    func explorePackage() {
        guard let url = PackageProjectFlow.pickPackage(
                prompt: "Choose a package to inspect.") else { return }
        PkgWindowManager.shared.open(url: url)
    }

    func clonePackage() {
        guard let pkg = PackageProjectFlow.pickPackage(
                prompt: "Choose a package to clone into a project.") else { return }
        // §1.9: cloning always asks where the .honeypkg project folder is stored.
        guard let destination = PackageProjectFlow.askCloneDestination(for: pkg) else { return }
        reportStatus("Cloning \(pkg.lastPathComponent) into \(destination.path) — package cloning arrives in Milestone 5.")
    }

    /// Prefilled save-panel name for the staged selection: a single
    /// selection reuses its file name (S.1), otherwise a generic name.
    private func prefillArchiveName(for format: CreateFormatOption) -> String {
        guard stagedFiles.count == 1 else {
            return "NewArchive.\(format.fileExtension)"
        }
        let base = stagedFiles[0].lastPathComponent
        return base.hasSuffix(".\(format.fileExtension)")
            ? base
            : base + ".\(format.fileExtension)"
    }

    /// The first installed tool that can create `format`, in the
    /// FormatToolSupport preference order (7zz first for zip).
    private func bestInstalledToolID(for format: ArchiveFormat) -> String? {
        let installedIDs = Set(ToolRegistry().locateAll().values.map { $0.descriptor.id })
        return FormatToolSupport.tools(for: format)
            .first(where: { installedIDs.contains($0.id) })?.id
    }

    /// "Explore" — pick a location, then open the archive builder window
    /// where every option can be tuned before the first save.
    func createArchive() {
        guard let format = createFormats.first(where: { $0.id == selectedFormatID }) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = prefillArchiveName(for: format)
        panel.allowedContentTypes = [format.contentType]
        panel.message = stagedFiles.isEmpty
            ? "Choose where to create the \(format.displayName) archive."
            : "Choose where to create the \(format.displayName) archive containing \(stagedFiles.count) items."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard Self.writerSupportedCreateIDs.contains(format.id),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id) else {
            showCreateSheet = false
            return
        }

        // The picked tool wins; fall back to the first installed tool
        // when the pick no longer resolves (e.g. tool uninstalled).
        let toolID = selectedToolID ?? bestInstalledToolID(for: archiveFormat) ?? ""

        // When the picked pair is exactly Quick Archive's, the builder
        // starts with Quick Archive's options prefilled; any other pair
        // starts from tool defaults and the user tunes in the explorer.
        var initialOptions = OperationOptions()
        if archiveFormat == QuickArchiveDefaults.resolvedFormat(),
           toolID == QuickArchiveDefaults.resolvedToolID(for: archiveFormat) {
            initialOptions = QuickArchiveDefaults.loadOptions()
                .restricted(to: OptionSchema.schemas(for: archiveFormat,
                                                     toolID: toolID)
                    .map(\.key))
        }

        showCreateSheet = false
        // Quick-action flows stage items to include; the welcome window's
        // own New Archive has none staged.
        let initialFiles = stagedFiles
        stagedFiles = []
        ExploreWindowManager.shared.openNewArchive(url: url,
                                                   format: archiveFormat,
                                                   toolID: toolID,
                                                   initialFiles: initialFiles,
                                                   initialOptions: initialOptions)
    }

    /// "Create" — build directly with the format's default options and the
    /// best installed tool: no builder window, no option tuning. The sheet
    /// shows a progress panel while the run is in flight, then the finished
    /// archive is revealed in Finder.
    func createArchiveNow() {
        guard let format = createFormats.first(where: { $0.id == selectedFormatID }),
              Self.writerSupportedCreateIDs.contains(format.id),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id) else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = prefillArchiveName(for: format)
        panel.allowedContentTypes = [format.contentType]
        panel.message = "Choose where to create the \(format.displayName) archive containing \(stagedFiles.count) items."
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        guard let toolID = selectedToolID ?? bestInstalledToolID(for: archiveFormat),
              let tool = ToolCatalog.all.first(where: { $0.id == toolID }) else {
            reportStatus("No tool is installed that can create \(format.displayName) archives.")
            return
        }

        // Snapshot the staged items; the sheet returns to its form.
        let files = stagedFiles
        stagedFiles = []
        let mutations: [ArchiveMutation] = files
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { .add(sourceURL: $0, targetPath: $0.lastPathComponent) }
        guard !mutations.isEmpty else {
            reportStatus("There is nothing to compress.")
            return
        }

        pendingCreateRun = PreparedCreateRun(destination: destination,
                                             format: archiveFormat,
                                             tool: tool,
                                             mutations: mutations)
        beginCreateScan()
    }

    /// A prepared direct-create run: everything resolved up front so the
    /// symlink review can start it once the decisions are in.
    private struct PreparedCreateRun {
        let destination: URL
        let format: ArchiveFormat
        let tool: ToolDescriptor
        let mutations: [ArchiveMutation]
    }

    /// Walks the source trees before the run: collects the symlinks (live
    /// ones need a decision) and the total file count, which becomes the
    /// progress bar's denominator. A clean tree goes straight into the run
    /// with the writer's fast path intact.
    private func beginCreateScan() {
        guard let run = pendingCreateRun else { return }
        createCancel.reset()
        createRunPhase = .scanning
        let cancelFlag = createCancel
        let sources = run.mutations.compactMap { mutation -> URL? in
            if case .add(let sourceURL, _) = mutation { return sourceURL }
            return nil
        }
        createTask = Task { [weak self] in
            let scan = await Task.detached(priority: .userInitiated) {
                try? SymlinkScanner.scan(sources: sources,
                                         shouldCancel: { cancelFlag.isCancelled })
            }.value
            await MainActor.run { [weak self] in
                guard let self else { return }
                if cancelFlag.isCancelled {
                    self.pendingCreateRun = nil
                    self.createRunPhase = .idle
                    return
                }
                guard let scan, !scan.liveSymlinks.isEmpty else {
                    // No live symlinks (or the scan failed): run with the
                    // fast path — the scan's count is still a useful total.
                    self.startCreateRun(policies: nil,
                                        totalFiles: scan?.fileCount ?? 0)
                    return
                }
                self.symlinkReview = SymlinkReviewModel(scan: scan)
                self.createRunPhase = .symlinkReview
            }
        }
    }

    /// The symlink sheet's Continue: start the run with the resolved
    /// decisions.
    func continueSymlinkReview() {
        guard let review = symlinkReview else { return }
        let policies = review.resolvedPolicies()
        let total = review.scan.archivedFileCount(
            policies: policies, defaultPolicy: .retainAsFile)
        symlinkReview = nil
        startCreateRun(policies: policies, totalFiles: total)
    }

    /// The symlink sheet's Cancel: abandon the prepared run.
    func cancelSymlinkReview() {
        symlinkReview = nil
        pendingCreateRun = nil
        createRunPhase = .idle
    }

    /// Starts the prepared run. `policies == nil` keeps the writer's
    /// no-staging fast path; a non-nil dictionary routes the additions
    /// through the policy-aware staging copy.
    private func startCreateRun(policies: [String: SymlinkPolicy]?,
                                totalFiles: Int) {
        guard let run = pendingCreateRun else { return }
        createProgress.reset(total: totalFiles)
        createRunPhase = .running(startDate: Date())
        let cancelFlag = createCancel
        let progress = createProgress
        let warnings = WarningBox()
        let throttler = ProgressThrottler { event in
            Task { @MainActor in progress.update(event) }
        }
        createTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try ArchiveWriter(stripMacOSFiles: HoneyBundleSettings().stripMacOSFiles)
                        .apply(mutations: run.mutations,
                               to: run.destination,
                               rebuildPlan: ArchiveRebuildPlan(
                                   targetFormat: run.format,
                                   tool: run.tool,
                                   options: OperationOptions()),
                               symlinkPolicies: policies,
                               onProgress: throttler.emit,
                               onWarning: warnings.add,
                               shouldCancel: { cancelFlag.isCancelled })
                }
            }.value
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.pendingCreateRun = nil
                    self.createRunPhase = .idle
                    self.showCreateSheet = false
                    if let warning = warnings.all.first {
                        self.reportStatus("Archive created with a warning: \(warning)")
                    }
                    // The `open -R` completion signal: Finder brings the
                    // finished archive to the front, selected.
                    NSWorkspace.shared.activateFileViewerSelecting([run.destination])
                case .failure(let error):
                    if case ArchiveWriteError.cancelled = error {
                        self.pendingCreateRun = nil
                        self.createRunPhase = .idle
                    } else {
                        self.createRunPhase = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    /// Cancels a direct "Create" run in flight.
    func cancelCreateRun() {
        createCancel.cancel()
    }

    /// Clears a failed direct "Create" run so the sheet returns to its form.
    func dismissCreateRunFailure() {
        createRunPhase = .idle
    }

    /// Create-sheet ids the ArchiveWriter can create from scratch:
    /// classic archives plus the container writers (xorriso ISO, Apple
    /// Archive, WIM, SquashFS, CPIO, ar/deb).
    static let writerSupportedCreateIDs: Set<String> =
        ["7z", "zip", "tar", "targz", "tarbz2", "tarxz", "tarzst",
         "iso", "aar", "wim", "squashfs", "cpio", "ar"]

    /// Maps a create-sheet option id to its ArchiveFormat. The ids use the
    /// shell-friendly spelling ("targz") while ArchiveFormat rawValues use
    /// the file-extension spelling ("tar.gz"), so the mapping is explicit.
    static func archiveFormat(forCreateID id: String) -> ArchiveFormat? {
        switch id {
        case "7z": return .sevenZip
        case "zip": return .zip
        case "tar": return .tar
        case "targz": return .tarGz
        case "tarbz2": return .tarBz2
        case "tarxz": return .tarXz
        case "tarzst": return .tarZst
        case "iso": return .iso
        case "aar": return .aar
        case "wim": return .wim
        case "squashfs": return .squashfs
        case "cpio": return .cpio
        case "ar": return .arDeb
        default: return nil
        }
    }

    /// Shows a status update on the welcome window when it is visible, or as
    /// an alert when the window is closed (e.g. an archive window is open and
    /// the action was triggered from the menu bar).
    private func reportStatus(_ message: String) {
        statusMessage = message
        guard !Self.isWelcomeWindowVisible else { return }
        let alert = NSAlert()
        alert.messageText = "honeyBundle"
        alert.informativeText = message
        alert.runModal()
    }

    /// True when the welcome window is on screen. The window scene is titled
    /// "honeyBundle"; explore windows are titled with the archive's file name.
    static var isWelcomeWindowVisible: Bool {
        NSApp.windows.contains { window in
            window.isVisible
                && (window.identifier?.rawValue == "welcome" || window.title == "honeyBundle")
        }
    }
}

// MARK: - Create formats (only those a detected binary can produce, §1.1)

struct CreateFormatOption: Identifiable, Hashable {
    let id: String
    let displayName: String
    let fileExtension: String
    let provider: String
    let isAvailable: Bool

    var contentType: UTType { UTType(filenameExtension: fileExtension) ?? .data }

    static func allAvailable(in tools: [ToolDescriptor: InstalledTool]) -> [CreateFormatOption] {
        let installedIDs = Set(tools.values.map { $0.descriptor.id })
        func has(_ id: String) -> Bool { installedIDs.contains(id) }

        var options: [CreateFormatOption] = []
        if has("7z") {
            options.append(CreateFormatOption(
                id: "7z", displayName: "7-Zip", fileExtension: "7z",
                provider: "via 7z", isAvailable: true))
        }
        if has("zip") || has("7z") {
            let provider = has("zip") ? "via zip or 7z" : "via 7z"
            options.append(CreateFormatOption(
                id: "zip", displayName: "Plain zip", fileExtension: "zip",
                provider: provider, isAvailable: true))
        }
        let tarBased: [(String, String, String, String)] = [
            ("tar", "tar", "Tar", "bsdtar"),
            ("targz", "Tar.gz", "tar.gz", "tar + gzip"),
            ("tarbz2", "Tar.bz2", "tar.bz2", "tar + bzip2"),
            ("tarxz", "Tar.xz", "tar.xz", "tar + xz"),
            ("tarzst", "Tar.zst", "tar.zst", "tar + zstd"),
        ]
        for (id, name, ext, provider) in tarBased
        where has("libarchive") && providerComponentsAvailable(provider, tools: tools) {
            options.append(CreateFormatOption(
                id: id, displayName: name, fileExtension: ext,
                provider: "via \(provider)", isAvailable: true))
        }
        if has("xorriso") {
            options.append(CreateFormatOption(id: "iso", displayName: "ISO",
                                              fileExtension: "iso",
                                              provider: "via xorriso", isAvailable: true))
        }
        if has("aa") {
            options.append(CreateFormatOption(id: "aar", displayName: "Apple Archive",
                                              fileExtension: "aar",
                                              provider: "via aa", isAvailable: true))
        }
        if has("wimlib") {
            options.append(CreateFormatOption(id: "wim", displayName: "Windows Imaging",
                                              fileExtension: "wim",
                                              provider: "via wimlib-imagex", isAvailable: true))
        }
        if has("mksquashfs") {
            options.append(CreateFormatOption(id: "squashfs", displayName: "SquashFS",
                                              fileExtension: "squashfs",
                                              provider: "via mksquashfs", isAvailable: true))
        }
        if has("cpio") {
            options.append(CreateFormatOption(id: "cpio", displayName: "CPIO",
                                              fileExtension: "cpio",
                                              provider: "via cpio", isAvailable: true))
        }
        if has("ar") {
            options.append(CreateFormatOption(id: "ar", displayName: "AR",
                                              fileExtension: "ar",
                                              provider: "via ar", isAvailable: true))
        }
        return options
    }

    static var openableContentTypes: [UTType] {
        var types: [UTType] = []
        for identifier in [
            "public.zip-archive", "public.archive", "public.tar-archive",
            "com.apple.installer-package-archive",
        ] {
            if let type = UTType(identifier) {
                types.append(type)
            }
        }
        // img/raw/vhd omitted on purpose: img is indistinguishable from
        // dmg, raw is a Panasonic camera format, and vhd probes as Verilog
        // source. See FileTypeAssociations.neverClaimTypes.
        for ext in ["7z", "gz", "bz2", "xz", "zst", "tgz", "tbz2", "txz", "tzst",
                    "rar", "cab", "iso", "pkg", "aar", "wim",
                    "swm", "esd", "squashfs", "sqfs", "snap", "appimage",
                    "cpio", "rpm", "ar", "a", "deb", "lib", "sit", "sitx",
                    "hqx", "bin", "vhdx", "qcow", "qcow2", "vmdk",
                    "vdi", "msi", "msp", "exe", "nsis"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    private static func providerComponentsAvailable(_ provider: String,
                                                    tools: [ToolDescriptor: InstalledTool]) -> Bool {
        // Provider strings name their tools, e.g. "bsdtar" or "tar + gzip".
        let mapping = ["bsdtar": "libarchive", "tar": "libarchive", "gzip": "gzip",
                       "bzip2": "bzip2", "xz": "xz", "zstd": "zstd"]
        let installedIDs = Set(tools.values.map { $0.descriptor.id })
        return provider.split(separator: "+").map { component in
            mapping[String(component).trimmingCharacters(in: .whitespaces)] ?? ""
        }.allSatisfy { installedIDs.contains($0) }
    }
}

// MARK: - Create sheet

/// State of a direct "Create" run (no builder window): the sheet swaps its
/// form for a compact progress panel while the build runs.
enum CreateRunPhase: Equatable {
    case idle
    /// Walking the source trees for symlinks and the file count.
    case scanning
    /// Live symlinks found — the sheet shows the decision UI.
    case symlinkReview
    case running(startDate: Date)
    case failed(String)
}

struct CreateArchiveSheet: View {
    @ObservedObject var model: WelcomeModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch model.createRunPhase {
        case .idle, .failed:
            formBody
        case .scanning:
            scanningBody
        case .symlinkReview:
            reviewBody
        case .running(let startDate):
            runningBody(startDate: startDate)
        }
    }

    @ViewBuilder
    private var scanningBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            OperationProgressView(
                title: "Scanning items…",
                percent: nil,
                currentFile: nil,
                filesDone: 0,
                startedAt: nil) {
                model.cancelCreateRun()
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    @ViewBuilder
    private var reviewBody: some View {
        if let review = model.symlinkReview {
            SymlinkDecisionSheet(review: review) { accepted in
                if accepted {
                    model.continueSymlinkReview()
                } else {
                    model.cancelSymlinkReview()
                }
            }
        }
    }

    @ViewBuilder
    private func runningBody(startDate: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            OperationProgressView(
                title: "Compressing…",
                percent: model.createProgress.percent,
                currentFile: model.createProgress.currentFile,
                filesDone: model.createProgress.filesDone,
                startedAt: startDate) {
                model.cancelCreateRun()
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var formBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.stagedFiles.isEmpty
                 ? "Create a new archive"
                 : "Create a new archive with:")
                .font(.headline)

            // Shown when the "honeyBundle: Create Archive" quick action staged
            // Finder selections for the new archive.
            if !model.stagedFiles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.stagedFiles, id: \.self) { url in
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                                .foregroundStyle(.secondary)
                            Text(url.lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary, in: .rect(cornerRadius: 8))
            }

            if model.createFormats.isEmpty {
                Text("No archive formats can be created — no supported tools were detected. Install 7-Zip with `brew install sevenzip`.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Format", selection: Binding(
                    get: { model.selectedFormatID },
                    set: { model.selectCreateFormat($0) })) {
                    ForEach(model.createFormats) { format in
                        Text("\(format.displayName) (.\(format.fileExtension))")
                            .tag(Optional(format.id))
                    }
                }

                Picker("Tool", selection: $model.selectedToolID) {
                    ForEach(model.createToolOptions, id: \.id) { option in
                        Text(option.label).tag(Optional(option.id))
                    }
                }

                if case .failed(let message) = model.createRunPhase {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.tail)
                }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        model.dismissCreateRunFailure()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Explore") { model.createArchive() }
                        .disabled(model.selectedFormatID == nil
                                  || model.selectedToolID == nil)
                    Button("Create") { model.createArchiveNow() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.selectedFormatID == nil
                                  || model.selectedToolID == nil
                                  || model.stagedFiles.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}