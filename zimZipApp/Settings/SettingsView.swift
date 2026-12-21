import SwiftUI
import AppKit
import SharedSettings
import ToolRegistry

// MARK: - Settings window
//
// Built entirely with SwiftUI's native settings API: the `Settings` scene
// renders a `TabView` whose `.tabItem` labels become the preferences-style
// top toolbar (icon + label), per the Apple HIG for settings windows. The
// window title mirrors the active pane, the window resizes to fit each
// pane, and the last-viewed pane is restored when the window reopens.
// Settings take effect immediately; there is no Apply button.

struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general
        case behavior
        case tools
        case updates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .behavior: "Behavior"
            case .tools: "Tools"
            case .updates: "Updates"
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .behavior: "hand.draw"
            case .tools: "wrench.and.screwdriver"
            case .updates: "arrow.triangle.2.circlepath"
            }
        }

        /// Width the settings window keeps for every pane (Safari-style:
        /// one fixed width, so the tab strip never shifts under the mouse).
        static let windowWidth: CGFloat = 800

        /// Panes size themselves to their natural content height (the
        /// window adopts whatever fits), so adding rows to a pane never
        /// requires updating a height table. A pane never shrinks below
        /// this, and a uniform bottom padding keeps content from hugging
        /// the window edge.
        static let minContentHeight: CGFloat = 240
        static let bottomPadding: CGFloat = 16

        @MainActor
        @ViewBuilder
        var content: some View {
            switch self {
            case .general: GeneralSettingsPane()
            case .behavior: BehaviorSettingsPane()
            case .tools: ToolsSettingsPane()
            case .updates: UpdatesSettingsPane()
            }
        }
    }

    // Restore the last-viewed pane when the window reopens (HIG).
    @AppStorage("settings.selectedPane") private var selectedPaneRaw: String = Pane.general.rawValue

    /// Duration of the window's glide between pane heights.
    private static let resizeDuration = 0.25

    /// While false, pane content is hidden so it never appears to slide
    /// around behind the title bar mid-resize; it fades in once the
    /// window has settled at the new pane's final size (Safari-style).
    @State private var contentVisible = true

    /// The pending fade-in for the current pane switch. Each new switch
    /// cancels the previous one: a leftover delayed transaction firing
    /// mid-flight overlaps the next pane's window-resize animation and
    /// can glitch the layout for a frame when tabs are clicked quickly.
    @State private var fadeTask: Task<Void, Never>?

    private var selection: Binding<Pane> {
        Binding(
            get: { Pane(rawValue: selectedPaneRaw) ?? .general },
            set: { newValue in
                guard newValue.rawValue != selectedPaneRaw else { return }
                // Hide the content instantly, let the window glide to the
                // new pane's height (macOS 26 animates content-driven
                // resizes), then fade the content in at its settled
                // position. Opacity doesn't affect layout, so the window
                // still sizes from the new pane's natural frame.
                // Both writes must share one animation transaction — an
                // un-animated write batched into the same update kills the
                // window's resize animation and the window snaps.
                withAnimation(.easeInOut(duration: Self.resizeDuration)) {
                    contentVisible = false
                    selectedPaneRaw = newValue.rawValue
                }
                // Cancellable delayed fade instead of withAnimation(
                // .delay(...)): a delayed transaction can't be cancelled,
                // so rapid clicks would fire a stale fade-in on top of the
                // next pane's in-flight resize animation.
                fadeTask?.cancel()
                fadeTask = Task { @MainActor in
                    try? await Task.sleep(
                        for: .seconds(Self.resizeDuration + 0.05)
                    )
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.2)) {
                        contentVisible = true
                    }
                }
            }
        )
    }

    var body: some View {
        TabView(selection: selection) {
            ForEach(Pane.allCases) { pane in
                ZStack(alignment: .top) {
                    pane.content
                    // Min-height floor via a hidden sizer instead of
                    // .frame(minHeight:): a minHeight frame latches onto the
                    // concrete height TabView proposes (the window's current
                    // content height), so the pane's natural height never
                    // propagates and the window sticks at the floor. The
                    // ZStack reports the max of the content's natural height
                    // and the sizer's, which TabView then passes to the
                    // window — the glide between pane heights keeps working.
                    Color.clear
                        .frame(width: 1, height: Pane.minContentHeight)
                        .fixedSize()
                        .allowsHitTesting(false)
                }
                .frame(width: Pane.windowWidth)
                .padding(.bottom, Pane.bottomPadding)
                .opacity(contentVisible ? 1 : 0)
                    .tabItem {
                        Label(pane.title, systemImage: pane.systemImage)
                    }
                    .tag(pane)
            }
        }
        // Anchor the resize at the top edge so the title bar never moves:
        // the window grows downward / contracts from the bottom, Safari-style.
        .windowResizeAnchor(.top)
    }
}


// MARK: - Settings model
//
// ZimZipSettings is a struct of computed UserDefaults accessors. Binding
// views directly at its properties (`$settings.someProp` on a `@State`
// struct copy) writes through to UserDefaults but never invalidates the
// view, so radio pickers and text fields appear frozen. This observable
// mirror holds the live values in @Published storage and pushes every
// change back into ZimZipSettings.

@MainActor
final class SettingsModel: ObservableObject {
    @Published var theme: AppTheme {
        didSet {
            settings.theme = theme
            AppThemeManager.apply(theme)
        }
    }
    @Published var doubleClickBehavior: DoubleClickBehavior {
        didSet { settings.doubleClickBehavior = doubleClickBehavior }
    }
    @Published var extractLocationMode: ExtractLocationMode {
        didSet { settings.extractLocationMode = extractLocationMode }
    }
    @Published var extractLayout: ExtractLayout {
        didSet { settings.extractLayout = extractLayout }
    }
    @Published var exploreWindowWidth: Double {
        didSet {
            let clamped = min(max(exploreWindowWidth,
                                   Double(ZimZipSettings.minExploreWindowWidth)),
                              Double(ZimZipSettings.maxExploreWindowWidth))
            settings.exploreWindowWidth = CGFloat(clamped)
            if clamped != exploreWindowWidth { exploreWindowWidth = clamped }
        }
    }
    @Published var exploreWindowHeight: Double {
        didSet {
            let clamped = min(max(exploreWindowHeight,
                                   Double(ZimZipSettings.minExploreWindowHeight)),
                              Double(ZimZipSettings.maxExploreWindowHeight))
            settings.exploreWindowHeight = CGFloat(clamped)
            if clamped != exploreWindowHeight { exploreWindowHeight = clamped }
        }
    }
    @Published var extraSearchDirectories: [String] {
        didSet { settings.extraSearchDirectories = extraSearchDirectories }
    }
    @Published var hideWelcomeOnArchiveOpen: Bool {
        didSet { settings.hideWelcomeOnArchiveOpen = hideWelcomeOnArchiveOpen }
    }
    @Published var showExtractionDetails: Bool {
        didSet { settings.showExtractionDetails = showExtractionDetails }
    }
    /// Per-format tool choices (`ArchiveFormat.rawValue → tool id`).
    @Published var preferredTools: [String: String] {
        didSet { settings.preferredTools = preferredTools }
    }

    private var settings = ZimZipSettings()

    init() {
        theme = settings.theme
        doubleClickBehavior = settings.doubleClickBehavior
        extractLocationMode = settings.extractLocationMode
        extractLayout = settings.extractLayout
        exploreWindowWidth = Double(settings.exploreWindowWidth)
        exploreWindowHeight = Double(settings.exploreWindowHeight)
        extraSearchDirectories = settings.extraSearchDirectories
        hideWelcomeOnArchiveOpen = settings.hideWelcomeOnArchiveOpen
        showExtractionDetails = settings.showExtractionDetails
        preferredTools = settings.preferredTools
    }

    func saveExtractFolder(url: URL) -> Bool {
        settings.saveExtractFolder(url: url)
    }

    func clearExtractFolder() {
        settings.clearExtractFolder()
    }

    var extractFolder: URL? { settings.extractFolder }
}

// MARK: - Settings layout helpers
//
// Classic settings-window rows (à la SketchUp/Safari): the option name sits
// right-aligned on the left followed by a colon, the control sits to its
// right, optional secondary notes are indented under the control, and a
// faint divider spanning ~90% of the window width separates groups. No
// grouped-form backgrounds or alternating colors.

private enum SettingsLayout {
    static let labelWidth: CGFloat = 150
    static let spacing: CGFloat = 12
    static let groupSpacing: CGFloat = 12
    static let dividerSpacing: CGFloat = 16
}

private struct SettingsRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsLayout.spacing) {
            Text("\(label):")
                .frame(width: SettingsLayout.labelWidth, alignment: .trailing)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Secondary helper text, indented to line up under a row's control.
private struct SettingsNote: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, SettingsLayout.labelWidth + SettingsLayout.spacing)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Faint divider spanning ~90% of the window width between option groups.
private struct SettingsDivider: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 32)
            .padding(.horizontal, 24)
            .padding(.vertical, SettingsLayout.dividerSpacing)
    }
}

private struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayout.groupSpacing) {
            content
        }
    }
}

// MARK: - Settings help text
//
// Long option descriptions no longer render inline; they surface as hover
// tooltips on the corresponding toggle or button instead.

private enum SettingsHelp {
    static let hideWelcome = """
    Close the welcome window automatically whenever an archive is opened. Reopen it any time from the Window menu → Show Welcome Screen.
    """

    static let extractionDetails = """
    Keep the extraction window open with a summary when an extraction finishes. When off, the window closes itself — opening the destination folder in Finder is the completion signal.
    """

    static let defaultHandler = """
    macOS opens an archive with whichever app is the default for its type. zimZip asks the system to claim supported archive/container types at once; the system shows its own confirmation. Apple-owned disk images and installer/package formats (DMG, PKG, XAR, AAR) are intentionally excluded. Supported types include zip, 7z, tar variants, plain compression streams, cab, iso, rar (read-only), WIM, SquashFS, CPIO, RPM, Unix AR/DEB, Classic Mac archives, virtual disks, and installer containers that zimZip can read.
    """
}

// MARK: - General pane (appearance, default handler & window size)

struct GeneralSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var isSettingDefault = false
    @State private var associationStatus: AssociationStatus?
    @State private var showDefaultHandlerHelp = false

    private struct AssociationStatus {
        let success: Bool
        let message: String?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow(label: "Appearance") {
                    Picker("", selection: $model.theme) {
                        Text("System").tag(AppTheme.system)
                        Text("Light").tag(AppTheme.light)
                        Text("Dark").tag(AppTheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsDivider()

            SettingsGroup {
                SettingsRow(label: "Default handler") {
                    HStack(spacing: 8) {
                        Button {
                            makeDefault()
                        } label: {
                            Label("Make zimZip the Default App",
                                  systemImage: "app.badge.checkmark")
                        }
                        .disabled(isSettingDefault)
                        .help(SettingsHelp.defaultHandler)
                    }
                    .fixedSize()
                }

                if isSettingDefault {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Waiting for the macOS confirmation dialog…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, SettingsLayout.labelWidth + SettingsLayout.spacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let status = associationStatus {
                    SettingsNote(text: status.success
                                ? "zimZip is now the default for supported archive types."
                                : (status.message ?? "The change did not complete."),
                                 color: status.success ? Color.green : .secondary)
                }

                SettingsRow(label: "Manual setup") {
                    Button("Set types manually…") {
                        showDefaultHandlerHelp = true
                    }
                }

            }

            SettingsDivider()

            SettingsGroup {
                SettingsRow(label: "Window size") {
                    HStack(spacing: 8) {
                        TextField("Width", value: $model.exploreWindowWidth,
                                  format: .number.grouping(.never)
                                      .precision(.fractionLength(0)))
                            .frame(width: 70)
                            .monospacedDigit()
                            .onSubmit { model.exploreWindowWidth = model.exploreWindowWidth }
                        Text("x")
                            .foregroundStyle(.secondary)
                        TextField("Height", value: $model.exploreWindowHeight,
                                  format: .number.grouping(.never)
                                      .precision(.fractionLength(0)))
                            .frame(width: 70)
                            .monospacedDigit()
                            .onSubmit { model.exploreWindowHeight = model.exploreWindowHeight }
                    }
                    .fixedSize()
                }

                SettingsNote(text: """
                Default explore window size, from \(Int(ZimZipSettings.minExploreWindowWidth))×\(Int(ZimZipSettings.minExploreWindowHeight)) up to \(Int(ZimZipSettings.maxExploreWindowWidth))×\(Int(ZimZipSettings.maxExploreWindowHeight)). Applies to windows opened from now on. Archives you have already opened keep the size zimZip last remembered for them.
                """)
            }
        }
        .padding(20)
        .sheet(isPresented: $showDefaultHandlerHelp) {
            DefaultHandlerHelpSheet()
        }
    }

    private func makeDefault() {
        isSettingDefault = true
        associationStatus = nil
        Task {
            let result = await FileTypeAssociations.makeDefault()
            isSettingDefault = false
            associationStatus = AssociationStatus(success: result.success,
                                                  message: result.message)
        }
    }
}

// MARK: - Behavior pane (window feedback & extraction behavior, §1.5)

struct BehaviorSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var extractFolderName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow(label: "Hide Welcome") {
                    Toggle("", isOn: $model.hideWelcomeOnArchiveOpen)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .fixedSize()
                        .help(SettingsHelp.hideWelcome)
                }

                SettingsRow(label: "Extraction details") {
                    Toggle("", isOn: $model.showExtractionDetails)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .fixedSize()
                        .help(SettingsHelp.extractionDetails)
                }

                SettingsDivider()

                SettingsRow(label: "Double-click") {
                    Picker("", selection: $model.doubleClickBehavior) {
                        Text("Open in zimZip").tag(DoubleClickBehavior.openInZimZip)
                        Text("Extract to preferred location")
                            .tag(DoubleClickBehavior.extract)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }

                SettingsRow(label: "Extract to") {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("", selection: $model.extractLocationMode) {
                            Text("Where the archive is")
                                .tag(ExtractLocationMode.sameAsArchive)
                            Text("Specific folder")
                                .tag(ExtractLocationMode.customFolder)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()

                        if model.extractLocationMode == .customFolder {
                            if let name = extractFolderName {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(name)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                    HStack(spacing: 8) {
                                        Button("Change…") { pickExtractFolder() }
                                        Button("Clear", role: .destructive) {
                                            model.clearExtractFolder()
                                            extractFolderName = nil
                                        }
                                    }
                                }
                            } else {
                                Button("Choose folder…") { pickExtractFolder() }
                            }
                        }
                    }
                    .onAppear(perform: refreshExtractFolderName)
                }

                SettingsRow(label: "Extract folder") {
                    Picker("", selection: $model.extractLayout) {
                        Text("Create a folder named after the archive")
                            .tag(ExtractLayout.namedFolder)
                        Text("Extract as-is into the selected folder")
                            .tag(ExtractLayout.asIs)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
            }
        }
        .padding(20)
    }

    private func refreshExtractFolderName() {
        extractFolderName = model.extractFolder?.path
    }

    private func pickExtractFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder where zimZip extracts archives."
        if panel.runModal() == .OK, let url = panel.url {
            if model.saveExtractFolder(url: url) {
                extractFolderName = url.path
            }
        }
    }
}

struct DefaultHandlerHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make zimZip the default handler")
                .font(.headline)
            Text("""
            Finder routes double-clicks to whichever app is the default for an archive type. The “Make zimZip the default” button asks macOS to claim every supported type at once — use these manual steps only for individual types:

            1. In Finder, right-click an archive (e.g. a .zip file).
            2. Choose Open With → Other…
            3. Select zimZip and check “Always Open With”.

            zimZip declares support for zip, 7z, tar and companions, Cab/ISO, plain compression streams, disk images, and installer packages. RAR archives open read-only via The Unarchiver (brew install unar); zimZip never creates them.
            """)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - Tools pane (detection table, custom paths, re-scan)

@MainActor
final class ToolsModel: ObservableObject {
    @Published var installed: [ToolDescriptor: InstalledTool] = [:]
    @Published var isScanning = false

    func rescan(extraDirectories: [String]) {
        guard !isScanning else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let registry = ToolRegistry(extraDirectories: extraDirectories)
            let found = registry.locateAll()
            await MainActor.run {
                self?.installed = found
                self?.isScanning = false
            }
        }
    }
}

struct ToolsSettingsPane: View {
    @StateObject private var model = ToolsModel()
    @StateObject private var settingsModel = SettingsModel()
    @State private var currentPage = 0

    /// Width of the left "Archive Format" column.
    static let formatColumnWidth: CGFloat = 110
    /// Width of the middle "Tool" picker column.
    static let toolColumnWidth: CGFloat = 160
    /// Width of the resolved-installation column.
    static let installedColumnWidth: CGFloat = 170
    /// Width of the format/tool capability summary at the end.
    static let capabilityColumnWidth: CGFloat = 150
    /// Keep the Tools tab compact even as the format catalog grows.
    static let formatsPerPage = 12

    private var formatPages: [[ArchiveFormat]] {
        stride(from: 0,
               to: ArchiveFormat.allCases.count,
               by: Self.formatsPerPage).map { start in
            Array(ArchiveFormat.allCases[start..<min(start + Self.formatsPerPage,
                                                       ArchiveFormat.allCases.count)])
        }
    }

    private var safePageIndex: Int {
        min(max(currentPage, 0), max(formatPages.count - 1, 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if safePageIndex > 0 { currentPage = safePageIndex - 1 }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(safePageIndex == 0)
                .accessibilityLabel("Previous tools page")

                Spacer()

                Text("Page \(safePageIndex + 1) of \(formatPages.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Spacer()

                Button {
                    if safePageIndex + 1 < formatPages.count {
                        currentPage = safePageIndex + 1
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(safePageIndex + 1 >= formatPages.count)
                .accessibilityLabel("Next tools page")
            }
            .frame(height: 28)
            .padding(.horizontal, 32)
            .padding(.bottom, 6)

            // Column headers.
            HStack(spacing: SettingsLayout.spacing) {
                Text("Archive Format")
                    .frame(width: Self.formatColumnWidth, alignment: .leading)
                Text("Tool")
                    .frame(width: Self.toolColumnWidth, alignment: .leading)
                Text("Installed")
                    .frame(width: Self.installedColumnWidth, alignment: .leading)
                Text("Capability")
                    .frame(width: Self.capabilityColumnWidth, alignment: .leading)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 32)
            .padding(.bottom, 6)

            Divider()

            // One row per archive format: the tool dropdown lists only the
            // tools that can handle the format (FormatToolSupport), the
            // right column shows the resolved tool's path or — in red —
            // install commands when the chosen tool is not discovered.
            // A plain VStack (instead of Table) so the pane has a real
            // intrinsic height: Table is scroll-view backed and never
            // reports a natural height, which pinned the window at the
            // min-height floor and forced an internal scroll (the title
            // bar flicker during pane transitions).
            ForEach(Array(formatPages[safePageIndex].enumerated()), id: \.element.rawValue) { index, format in
                if index > 0 {
                    Divider()
                        .padding(.horizontal, 32)
                }
                FormatToolRow(format: format,
                              installed: model.installed,
                              preferredTools: settingsModel.preferredTools,
                              formatColumnWidth: Self.formatColumnWidth,
                              toolColumnWidth: Self.toolColumnWidth,
                              installedColumnWidth: Self.installedColumnWidth,
                              capabilityColumnWidth: Self.capabilityColumnWidth) { toolID in
                    settingsModel.preferredTools[format.rawValue] = toolID
                }
            }

            HStack {
                Button {
                    model.rescan(extraDirectories: settingsModel.extraSearchDirectories)
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                }
                .disabled(model.isScanning)

                Spacer()

                if !settingsModel.extraSearchDirectories.isEmpty {
                    Menu {
                        ForEach(settingsModel.extraSearchDirectories, id: \.self) { dir in
                            Button {
                                removeSearchDirectory(dir)
                            } label: {
                                Label(dir, systemImage: "trash")
                            }
                        }
                    } label: {
                        Label("Custom paths (\(settingsModel.extraSearchDirectories.count))",
                              systemImage: "folder.badge.gearshape")
                    }
                }

                Button("Add path…") { addSearchDirectory() }
            }
            .padding(.horizontal, 32)
            .padding(.top, 8)
        }
        .padding(20)
        .onAppear {
            if model.installed.isEmpty {
                model.rescan(extraDirectories: settingsModel.extraSearchDirectories)
            }
        }
    }

    private func addSearchDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = "Add"
        panel.message = "Choose folders zimZip should search first for tool binaries."
        if panel.runModal() == .OK {
            var updated = settingsModel.extraSearchDirectories
            for url in panel.urls where !updated.contains(url.path) {
                updated.append(url.path)
            }
            settingsModel.extraSearchDirectories = updated
            model.rescan(extraDirectories: updated)
        }
    }

    private func removeSearchDirectory(_ dir: String) {
        var updated = settingsModel.extraSearchDirectories
        updated.removeAll { $0 == dir }
        settingsModel.extraSearchDirectories = updated
        model.rescan(extraDirectories: updated)
    }
}

/// One row of the Tools list: format name, tool dropdown (only tools that
/// can handle the format), and the resolved tool's status — path when
/// discovered, red "Not found" plus Homebrew/MacPorts install commands
/// when the chosen tool is missing. Plain stacked views so the row — and
/// therefore the whole pane — has a natural intrinsic height.
private struct FormatToolRow: View {
    let format: ArchiveFormat
    let installed: [ToolDescriptor: InstalledTool]
    let preferredTools: [String: String]
    let formatColumnWidth: CGFloat
    let toolColumnWidth: CGFloat
    let installedColumnWidth: CGFloat
    let capabilityColumnWidth: CGFloat
    let onToolChange: (String) -> Void

    private var tools: [ToolDescriptor] {
        FormatToolSupport.tools(for: format)
    }

    /// Stored choice when still valid, otherwise the default (first).
    private var selectedID: String {
        if let stored = preferredTools[format.rawValue],
           tools.contains(where: { $0.id == stored }) {
            return stored
        }
        return tools.first?.id ?? ""
    }

    private var selectedDescriptor: ToolDescriptor? {
        tools.first { $0.id == selectedID }
    }

    var body: some View {
        HStack(alignment: .top, spacing: SettingsLayout.spacing) {
            Text(format.displayName)
                .frame(width: formatColumnWidth, alignment: .leading)

            Group {
                if tools.count > 1 {
                    Picker("", selection: Binding(
                        get: { selectedID },
                        set: { onToolChange($0) }
                    )) {
                        ForEach(tools) { descriptor in
                            Text(descriptor.displayName)
                                .tag(descriptor.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                } else {
                    // Single-tool format (RAR, 7-Zip, ISO): no choice to make.
                    Text(tools.first?.displayName ?? "—")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: toolColumnWidth, alignment: .leading)

            statusCell
                .frame(width: installedColumnWidth, alignment: .leading)

            capabilityText
                .frame(width: capabilityColumnWidth, alignment: .leading)
        }
        .padding(.horizontal, 0)
        .padding(.leading, 32)
        .padding(.trailing, 32)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var statusCell: some View {
        if let descriptor = selectedDescriptor,
           let tool = installed[descriptor] {
            Text(tool.path)
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Not found")
                    .foregroundStyle(.red)
                if let brew = selectedDescriptor?.brewInstallCommand {
                    Text(brew)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let macports = selectedDescriptor?.macportsInstallCommand {
                    Text(macports)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if selectedDescriptor?.brewInstallCommand == nil,
                   selectedDescriptor?.macportsInstallCommand == nil {
                    Text("Included with macOS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var capabilityText: some View {
        if let descriptor = selectedDescriptor {
            Text(Self.capabilities(for: format, toolID: descriptor.id))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("—")
                .foregroundStyle(.secondary)
        }
    }

    private static func capabilities(for format: ArchiveFormat,
                                     toolID: String) -> String {
        switch toolID {
        case "7z":
            switch format {
            case .rar:
                return "Read/list fallback only"
            case .iso, .dmg, .xar, .pkg, .wim, .squashfs, .cpio, .rpm,
                 .arDeb, .stuffIt, .vhd, .vhdx, .qcow, .qcow2, .vmdk,
                 .vdi, .msi, .msp, .nsis:
                return "List, extract, test"
            default:
                return "List, extract, create, modify, test"
            }
        case "tar":
            return "List, extract, create, modify, test"
        case "xorriso":
            return "List, extract, create, modify, test"
        case "unar":
            return "List, extract, test"
        case "cabextract":
            return "List, extract, test"
        case "wimlib":
            return "List, extract, create, modify, test"
        case "mksquashfs":
            return "List, extract, create, test"
        case "hdiutil":
            return "List, inspect, create, convert, attach"
        case "xar":
            return "List, extract, create"
        case "pkgutil":
            return "List, expand, flatten"
        case "aa":
            return "List, extract, create, append, verify"
        case "cpio":
            return "List, extract, create, modify"
        case "ar":
            return "List, extract, create, modify"
        case "rpm2cpio":
            return "Extract RPM payload"
        case "zip":
            return "Create, modify, test"
        case "unzip":
            return "List, extract, test"
        case "gzip":
            return "Compress, decompress, test"
        case "pigz":
            return "Parallel compress, decompress, test"
        case "bzip2":
            return "Compress, decompress, test"
        case "pbzip2":
            return "Parallel compress, decompress, test"
        case "xz":
            return "Compress, decompress, test"
        case "zstd":
            return "Compress, decompress, test"
        case "brotli":
            return "Compress, decompress"
        case "ditto":
            return "List, extract, create, preserve metadata"
        default:
            return "List, extract"
        }
    }
}

// MARK: - Updates pane (Sparkle, §6.1)

struct UpdatesSettingsPane: View {
    @ObservedObject private var updater = SparkleUpdaterViewModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow(label: "Updates") {
                    Toggle("Automatically check for updates", isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.setAutomaticallyChecksForUpdates($0) }
                    ))
                }

                SettingsRow(label: "Update channel") {
                    Toggle("Include beta updates", isOn: Binding(
                        get: { updater.includeBetaUpdates },
                        set: { updater.setIncludeBetaUpdates($0) }
                    ))
                    .help("When enabled, Sparkle can offer appcast items marked for the beta channel.")
                }

                SettingsRow(label: "Check now") {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)
                }

            }
        }
        .padding(20)
    }
}
