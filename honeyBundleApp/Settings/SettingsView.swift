import SwiftUI
import AppKit
import SharedSettings
import ToolRegistry

// MARK: - Settings window
//
// Left-side navigation settings window: a frosted sidebar lists the panes
// (icon + label rows with tonal active pills, same vocabulary as the
// explore-window sidebars) beside a fixed-size content pane. The window
// keeps one size for every pane — panes taller than the window scroll —
// and the last-viewed pane is restored when the window reopens. The window
// title mirrors the active pane. Settings take effect immediately; there
// is no Apply button.

struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general
        case archives
        case quickArchive
        case packages
        case tools
        case updates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .archives: "Archives"
            case .quickArchive: "Quick Archive"
            case .packages: "Packages"
            case .tools: "Tools"
            case .updates: "Updates"
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .archives: "archivebox"
            case .quickArchive: "bolt.fill"
            case .packages: "shippingbox"
            case .tools: "wrench.and.screwdriver"
            case .updates: "arrow.triangle.2.circlepath"
            }
        }

        /// One-line description shown under the pane title in the header,
        /// same vocabulary as the package window's pane headers.
        var subtitle: String {
            switch self {
            case .general: "Appearance and file associations"
            case .archives: "Double-click, extraction, and window size"
            case .quickArchive: "Defaults for honeyBundle: Quick Create Archive"
            case .packages: "Signing identity and build defaults"
            case .tools: "External tools and format helpers"
            case .updates: "How honeyBundle checks for updates"
            }
        }

        /// Accent for the sidebar row's glyph and tonal active pill.
        var hue: Color {
            switch self {
            case .general: return HoneyBrand.start
            case .archives: return .blue
            case .quickArchive: return .pink
            case .packages: return .indigo
            case .tools: return .orange
            case .updates: return .teal
            }
        }

        @MainActor
        @ViewBuilder
        var content: some View {
            switch self {
            case .general: GeneralSettingsPane()
            case .archives: ArchivesSettingsPane()
            case .quickArchive: QuickArchiveSettingsPane()
            case .packages: PackagesSettingsPane()
            case .tools: ToolsSettingsPane()
            case .updates: UpdatesSettingsPane()
            }
        }
    }

    // Restore the last-viewed pane when the window reopens (HIG).
    @AppStorage("settings.selectedPane") private var selectedPaneRaw: String = Pane.general.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sidebarWidth: CGFloat = 200
    /// Wide enough for the Tools pane's five columns (format, tool,
    /// installed, version, capability) without truncation.
    private static let contentWidth: CGFloat = 730
    private static let windowHeight: CGFloat = 660

    private var selectedPane: Pane {
        Pane(rawValue: selectedPaneRaw) ?? .general
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            contentPane
        }
        // Minimum frame like the welcome window: the children stretch to
        // fill whatever frame the window ends up with, so the backdrop
        // never leaves a strip below the content, while the window still
        // opens at one fixed size across panes.
        .frame(minWidth: Self.sidebarWidth + Self.contentWidth + 1,
               minHeight: Self.windowHeight)
        .zimWindowBackground()
        // Titlebar-less window: content runs to the true top edge so the
        // sidebar and its divider reach the top. The scene applies
        // `.windowStyle(.hiddenTitleBar)`; ZimChrome.makeTitlebarLess
        // finishes the job on the NSWindow (background dragging, title
        // visibility) exactly like the welcome window.
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowAccessor { window in
            ZimChrome.makeTitlebarLess(window)
            // Never restore the settings window across launches: a closed
            // settings window must stay closed when the app reopens.
            window.isRestorable = false
        })
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 12)
                // Clear the floating traffic lights (ZimChrome.makeTitlebarLess).
                .padding(.top, 34)
                .padding(.bottom, 10)

            VStack(spacing: 2) {
                ForEach(Pane.allCases) { pane in
                    navRow(pane)
                }
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 0)
        }
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .zimSidebarBackground()
    }

    /// Brand-tile header, echoing the package window's identity card.
    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HoneyBrand.gradient)
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("honeyBundle")
                    .font(.callout.weight(.semibold))
                Text("Settings")
                    .font(.system(size: 11))
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .zimCard(cornerRadius: 12)
    }

    private func navRow(_ pane: Pane) -> some View {
        let isActive = selectedPane == pane
        return Button {
            // Explicit transaction: @AppStorage writes otherwise land
            // outside the implicit animation, so the tonal pill would
            // snap instead of gliding like the explore sidebars'.
            withAnimation(reduceMotion ? nil : ZimMotion.snappy.animation) {
                selectedPaneRaw = pane.rawValue
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(pane.hue)
                    .frame(width: 17, alignment: .center)
                Text(pane.title)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                isActive ? pane.hue.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if isActive {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(pane.hue.opacity(0.5), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isActive)
    }

    // MARK: Content

    private var contentPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Pane title, same header vocabulary as the package window.
            ZimPaneHeader(title: selectedPane.title, subtitle: selectedPane.subtitle)
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 6)

            // Each pane brings its own SettingsPaneScaffold: scrolling
            // content on top, "Reset to Defaults" pinned bottom-right.
            selectedPane.content
                .frame(width: Self.contentWidth)
        }
        .frame(width: Self.contentWidth)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}


// MARK: - Settings model
//
// HoneyBundleSettings is a struct of computed UserDefaults accessors. Binding
// views directly at its properties (`$settings.someProp` on a `@State`
// struct copy) writes through to UserDefaults but never invalidates the
// view, so radio pickers and text fields appear frozen. This observable
// mirror holds the live values in @Published storage and pushes every
// change back into HoneyBundleSettings.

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
                                   Double(HoneyBundleSettings.minExploreWindowWidth)),
                              Double(HoneyBundleSettings.maxExploreWindowWidth))
            settings.exploreWindowWidth = CGFloat(clamped)
            if clamped != exploreWindowWidth { exploreWindowWidth = clamped }
        }
    }
    @Published var exploreWindowHeight: Double {
        didSet {
            let clamped = min(max(exploreWindowHeight,
                                   Double(HoneyBundleSettings.minExploreWindowHeight)),
                              Double(HoneyBundleSettings.maxExploreWindowHeight))
            settings.exploreWindowHeight = CGFloat(clamped)
            if clamped != exploreWindowHeight { exploreWindowHeight = clamped }
        }
    }
    @Published var packageWindowWidth: Double {
        didSet {
            let clamped = min(max(packageWindowWidth,
                                   Double(HoneyBundleSettings.minExploreWindowWidth)),
                              Double(HoneyBundleSettings.maxExploreWindowWidth))
            settings.packageWindowWidth = CGFloat(clamped)
            if clamped != packageWindowWidth { packageWindowWidth = clamped }
        }
    }
    @Published var packageWindowHeight: Double {
        didSet {
            let clamped = min(max(packageWindowHeight,
                                   Double(HoneyBundleSettings.minExploreWindowHeight)),
                              Double(HoneyBundleSettings.maxExploreWindowHeight))
            settings.packageWindowHeight = CGFloat(clamped)
            if clamped != packageWindowHeight { packageWindowHeight = clamped }
        }
    }
    /// SHA-1 hash of the default signing certificate; empty means none.
    @Published var packageSigningIdentityHash: String {
        didSet {
            settings.packageSigningIdentity =
                packageSigningIdentityHash.isEmpty ? nil : packageSigningIdentityHash
        }
    }
    @Published var packageIdentifierDomain: String {
        didSet { settings.packageIdentifierDomain = packageIdentifierDomain }
    }
    /// The unified tool search path (Tools pane → Search paths…). Every
    /// mutation persists, applies to the process environment, and updates
    /// `ToolSearchPath` so discovery and spawned-tool PATH stay in sync.
    @Published var toolSearchPath: [String] {
        didSet {
            settings.toolSearchPath = toolSearchPath
            ToolPathManager.apply(toolSearchPath)
        }
    }
    @Published var hideWelcomeOnArchiveOpen: Bool {
        didSet { settings.hideWelcomeOnArchiveOpen = hideWelcomeOnArchiveOpen }
    }
    @Published var showExtractionDetails: Bool {
        didSet { settings.showExtractionDetails = showExtractionDetails }
    }
    @Published var stripMacOSFiles: Bool {
        didSet { settings.stripMacOSFiles = stripMacOSFiles }
    }
    /// Per-format tool choices (`ArchiveFormat.rawValue → tool id`).
    @Published var preferredTools: [String: String] {
        didSet { settings.preferredTools = preferredTools }
    }
    /// Quick Create defaults: the ArchiveFormat rawValue the
    /// "honeyBundle: Quick Create Archive" service builds with.
    @Published var quickArchiveFormatRaw: String {
        didSet { settings.quickArchiveFormat = quickArchiveFormatRaw }
    }
    /// Quick Create tool id; empty means "best installed tool", resolved
    /// at run time in the FormatToolSupport preference order.
    @Published var quickArchiveTool: String {
        didSet { settings.quickArchiveTool = quickArchiveTool }
    }
    /// Quick Create options blob. The password never participates —
    /// QuickArchiveDefaults strips it on both write and read.
    @Published var quickArchiveOptions: OperationOptions {
        didSet { QuickArchiveDefaults.saveOptions(quickArchiveOptions) }
    }
    /// SymlinkPolicy rawValue Quick Create applies automatically when it
    /// finds symlinks in a source tree.
    @Published var quickArchiveSymlinkPolicy: String {
        didSet { settings.quickArchiveSymlinkPolicy = quickArchiveSymlinkPolicy }
    }

    private var settings = HoneyBundleSettings()

    init() {
        theme = settings.theme
        doubleClickBehavior = settings.doubleClickBehavior
        extractLocationMode = settings.extractLocationMode
        extractLayout = settings.extractLayout
        exploreWindowWidth = Double(settings.exploreWindowWidth)
        exploreWindowHeight = Double(settings.exploreWindowHeight)
        packageWindowWidth = Double(settings.packageWindowWidth)
        packageWindowHeight = Double(settings.packageWindowHeight)
        packageSigningIdentityHash = settings.packageSigningIdentity ?? ""
        packageIdentifierDomain = settings.packageIdentifierDomain
        toolSearchPath = ToolPathManager.currentDirectories
        hideWelcomeOnArchiveOpen = settings.hideWelcomeOnArchiveOpen
        showExtractionDetails = settings.showExtractionDetails
        stripMacOSFiles = settings.stripMacOSFiles
        preferredTools = settings.preferredTools
        quickArchiveFormatRaw = settings.quickArchiveFormat
        quickArchiveTool = settings.quickArchiveTool
        quickArchiveOptions = QuickArchiveDefaults.loadOptions()
        quickArchiveSymlinkPolicy = settings.quickArchiveSymlinkPolicy
    }

    func saveExtractFolder(url: URL) -> Bool {
        settings.saveExtractFolder(url: url)
    }

    func clearExtractFolder() {
        settings.clearExtractFolder()
    }

    var extractFolder: URL? { settings.extractFolder }

    @discardableResult
    func saveQuickArchiveFolder(url: URL) -> Bool {
        settings.saveQuickArchiveFolder(url: url)
    }

    func clearQuickArchiveFolder() {
        settings.clearQuickArchiveFolder()
    }

    var quickArchiveFolder: URL? { settings.quickArchiveFolder }

    /// The options the Quick Archive pane offers for the current
    /// format × resolved tool, minus the password (Quick Create never
    /// stores or runs with one).
    var quickArchiveOfferedOptions: [ToolOption] {
        let format = QuickArchiveDefaults.formats
            .first { $0.rawValue == quickArchiveFormatRaw } ?? .zip
        let toolID = QuickArchiveDefaults.resolvedToolID(for: format) ?? ""
        return OptionSchema.schemas(for: format, toolID: toolID)
            .filter { $0.key != .password }
    }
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

/// Common pane frame: the option groups scroll on top while the
/// pane-specific "Reset to Defaults" stays pinned to the bottom-right
/// corner of the window.
private struct SettingsPaneScaffold<Content: View>: View {
    var onReset: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
            }

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button("Reset to Defaults", action: onReset)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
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

    static let stripMacOSFiles = """
    Remove macOS-specific junk files (.DS_Store, AppleDouble ._* sidecars, __MACOSX, .Spotlight-V100, .Trashes and similar) from archives honeyBundle builds or saves.
    """

    static let signingCertificate = """
    The code-signing certificate honeyBundle offers by default when building and signing packages. Choose None to sign ad-hoc or pick a certificate at build time.
    """

    static let defaultHandler = """
    macOS opens an archive with whichever app is the default for its type. honeyBundle asks the system to claim supported archive/container types at once; the system shows its own confirmation. Apple-owned disk images and installer/package formats (DMG, PKG, XAR, AAR) are intentionally excluded. Supported types include zip, 7z, tar variants, plain compression streams, cab, iso, rar (read-only), WIM, SquashFS, CPIO, RPM, Unix AR/DEB, Classic Mac archives, virtual disks, and installer containers that honeyBundle can read.
    """
}

// MARK: - General pane (appearance & default handler)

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
        SettingsPaneScaffold(onReset: { model.theme = .system }) {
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
                            Label("Make honeyBundle the Default App",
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
                                ? "honeyBundle is now the default for supported archive types."
                                : (status.message ?? "The change did not complete."),
                                 color: status.success ? Color.green : .secondary)
                }

                SettingsRow(label: "Manual setup") {
                    Button("Set types manually…") {
                        showDefaultHandlerHelp = true
                    }
                }

            }
        }
        .padding(20)
        }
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

// MARK: - Archives pane (window feedback, window size & extraction behavior, §1.5)

struct ArchivesSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var extractFolderName: String?

    var body: some View {
        SettingsPaneScaffold(onReset: {
            model.hideWelcomeOnArchiveOpen = false
            model.showExtractionDetails = false
            model.doubleClickBehavior = .openInHoneyBundle
            model.extractLocationMode = .sameAsArchive
            model.extractLayout = .namedFolder
            model.stripMacOSFiles = true
            model.exploreWindowWidth = Double(HoneyBundleSettings.defaultExploreWindowWidth)
            model.exploreWindowHeight = Double(HoneyBundleSettings.defaultExploreWindowHeight)
            model.clearExtractFolder()
            extractFolderName = nil
        }) {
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
                        Text("Open in honeyBundle").tag(DoubleClickBehavior.openInHoneyBundle)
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

                SettingsDivider()

                SettingsRow(label: "Strip macOS Files") {
                    Toggle("", isOn: $model.stripMacOSFiles)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .fixedSize()
                        .help(SettingsHelp.stripMacOSFiles)
                }

                SettingsDivider()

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
            }
        }
        .padding(20)
        }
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
        panel.message = "Choose the folder where honeyBundle extracts archives."
        if panel.runModal() == .OK, let url = panel.url {
            if model.saveExtractFolder(url: url) {
                extractFolderName = url.path
            }
        }
    }
}

// MARK: - Quick Archive pane (defaults for "honeyBundle: Quick Create Archive")

struct QuickArchiveSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var quickFolderName: String?

    private var format: ArchiveFormat {
        QuickArchiveDefaults.formats
            .first { $0.rawValue == model.quickArchiveFormatRaw } ?? .zip
    }

    /// Tools that can actually create the chosen format, in the
    /// FormatToolSupport preference order.
    private var toolChoices: [ToolDescriptor] {
        FormatToolSupport.tools(for: format).filter {
            ArchiveCapabilities.operations(for: format, toolID: $0.id)
                .contains(.create)
        }
    }

    var body: some View {
        SettingsPaneScaffold(onReset: {
            model.quickArchiveFormatRaw = ArchiveFormat.zip.rawValue
            model.quickArchiveTool = ""
            model.quickArchiveOptions = OperationOptions()
            model.quickArchiveSymlinkPolicy = SymlinkPolicy.retainAsFile.rawValue
            model.clearQuickArchiveFolder()
            quickFolderName = nil
        }) {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow(label: "Format") {
                    Picker("", selection: formatSelection) {
                        ForEach(QuickArchiveDefaults.formats, id: \.rawValue) { format in
                            Text(format.displayName).tag(format.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                SettingsRow(label: "Tool") {
                    Picker("", selection: $model.quickArchiveTool) {
                        Text("Best installed").tag("")
                        ForEach(toolChoices, id: \.id) { tool in
                            Text(tool.displayName).tag(tool.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                SettingsDivider()

                SettingsRow(label: "Create folder") {
                    VStack(alignment: .leading, spacing: 6) {
                        if let name = quickFolderName {
                            Text(name)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            HStack(spacing: 8) {
                                Button("Change…") { pickQuickFolder() }
                                Button("Clear", role: .destructive) {
                                    model.clearQuickArchiveFolder()
                                    quickFolderName = nil
                                }
                            }
                        } else {
                            Button("Choose folder…") { pickQuickFolder() }
                        }
                    }
                }

                SettingsNote(text: "~/Documents is used when no folder is chosen.")

                SettingsDivider()

                SettingsRow(label: "Symlinks") {
                    Picker("", selection: $model.quickArchiveSymlinkPolicy) {
                        ForEach(SymlinkPolicy.allCases, id: \.rawValue) { policy in
                            Text(policy.displayName).tag(policy.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                SettingsNote(text: "Quick Create applies this choice automatically, without asking. Broken symlinks are always skipped.")

                SettingsDivider()

                HStack(alignment: .top, spacing: SettingsLayout.spacing) {
                    Text("Options:")
                        .frame(width: SettingsLayout.labelWidth, alignment: .trailing)
                    if model.quickArchiveOfferedOptions.isEmpty {
                        Text("\(format.displayName) with the resolved tool offers no configurable options.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        OptionControlsView(options: $model.quickArchiveOptions,
                                           offeredOptions: model.quickArchiveOfferedOptions)
                    }
                }

                SettingsNote(text: "Passwords are not part of Quick Archive — the service never runs with one.")
            }
        }
        .padding(20)
        }
        .onAppear { quickFolderName = model.quickArchiveFolder?.path }
    }

    /// Changing the format snaps a stale tool choice back to "Best
    /// installed" when the picked tool cannot create the new format.
    private var formatSelection: Binding<String> {
        Binding(
            get: { model.quickArchiveFormatRaw },
            set: { raw in
                model.quickArchiveFormatRaw = raw
                let newFormat = QuickArchiveDefaults.formats
                    .first { $0.rawValue == raw } ?? .zip
                let stillOffered = FormatToolSupport.tools(for: newFormat)
                    .contains { $0.id == model.quickArchiveTool }
                if !model.quickArchiveTool.isEmpty, !stillOffered {
                    model.quickArchiveTool = ""
                }
            })
    }

    private func pickQuickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where honeyBundle: Quick Create Archive saves new archives."
        if panel.runModal() == .OK, let url = panel.url {
            if model.saveQuickArchiveFolder(url: url) {
                quickFolderName = url.path
            }
        }
    }
}

struct DefaultHandlerHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make honeyBundle the default handler")
                .font(.headline)
            Text("""
            Finder routes double-clicks to whichever app is the default for an archive type. The “Make honeyBundle the default” button asks macOS to claim every supported type at once — use these manual steps only for individual types:

            1. In Finder, right-click an archive (e.g. a .zip file).
            2. Choose Open With → Other…
            3. Select honeyBundle and check “Always Open With”.

            honeyBundle declares support for zip, 7z, tar and companions, Cab/ISO, plain compression streams, disk images, and installer packages. RAR archives open read-only via The Unarchiver (brew install unar); honeyBundle never creates them.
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

// MARK: - Packages pane (package window size & build defaults)

struct PackagesSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var identities: [CodeSigningIdentity] = []
    /// Stand-in row shown when the stored certificate is no longer
    /// installed, so the picker never renders an empty selection.
    @State private var missingIdentity: CodeSigningIdentity?

    var body: some View {
        SettingsPaneScaffold(onReset: {
            model.packageWindowWidth = Double(HoneyBundleSettings.defaultPackageWindowWidth)
            model.packageWindowHeight = Double(HoneyBundleSettings.defaultPackageWindowHeight)
            model.packageSigningIdentityHash = ""
            model.packageIdentifierDomain = ""
        }) {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow(label: "Signing certificate") {
                    Picker("", selection: $model.packageSigningIdentityHash) {
                        Text("None").tag("")
                        if let missingIdentity {
                            Text(missingIdentity.name).tag(missingIdentity.hash)
                        }
                        ForEach(identities) { identity in
                            Text(identity.name).tag(identity.hash)
                        }
                    }
                    .labelsHidden()
                    // Cap the collapsed picker so a long certificate name
                    // never pushes past the pane; the open menu still
                    // renders each cert at its full width.
                    .frame(maxWidth: 300)
                    .help(SettingsHelp.signingCertificate)
                }

                SettingsNote(text: """
                Certificate offered by default when honeyBundle signs packages you build. The list refreshes from your keychains each time this pane opens.
                """)

                SettingsRow(label: "Identifier domain") {
                    TextField("com.example", text: $model.packageIdentifierDomain)
                        .frame(width: 240)
                        .onSubmit { model.packageIdentifierDomain = model.packageIdentifierDomain }
                }

                SettingsNote(text: """
                Reverse-DNS prefix suggested for new package identifiers, e.g. “com.example” yields identifiers like com.example.mypackage.
                """)
            }

            SettingsDivider()

            SettingsGroup {
                SettingsRow(label: "Window size") {
                    HStack(spacing: 8) {
                        TextField("Width", value: $model.packageWindowWidth,
                                  format: .number.grouping(.never)
                                      .precision(.fractionLength(0)))
                            .frame(width: 70)
                            .monospacedDigit()
                            .onSubmit { model.packageWindowWidth = model.packageWindowWidth }
                        Text("x")
                            .foregroundStyle(.secondary)
                        TextField("Height", value: $model.packageWindowHeight,
                                  format: .number.grouping(.never)
                                      .precision(.fractionLength(0)))
                            .frame(width: 70)
                            .monospacedDigit()
                            .onSubmit { model.packageWindowHeight = model.packageWindowHeight }
                    }
                    .fixedSize()
                }

                SettingsNote(text: """
                Default package window size, from \(Int(HoneyBundleSettings.minExploreWindowWidth))×\(Int(HoneyBundleSettings.minExploreWindowHeight)) up to \(Int(HoneyBundleSettings.maxExploreWindowWidth))×\(Int(HoneyBundleSettings.maxExploreWindowHeight)). Applies to packages opened from now on.
                """)
            }
        }
        .padding(20)
        }
        .task(refreshIdentities)
    }

    private func refreshIdentities() {
        identities = CodeSigningIdentities.valid()
        let stored = model.packageSigningIdentityHash
        if !stored.isEmpty,
           !identities.contains(where: { $0.hash == stored }) {
            missingIdentity = CodeSigningIdentity(
                hash: stored,
                name: "Saved certificate (no longer installed)")
        } else {
            missingIdentity = nil
        }
    }
}

// MARK: - Tools pane (detection table, custom paths, re-scan)

@MainActor
final class ToolsModel: ObservableObject {
    @Published var installed: [ToolDescriptor: InstalledTool] = [:]
    @Published var isScanning = false
    /// A rescan requested while one is running; honored when it finishes so
    /// rapid edits (e.g. reordering paths in the search-path sheet) are
    /// never silently dropped.
    private var pendingRescan = false

    func rescan() {
        guard !isScanning else {
            pendingRescan = true
            return
        }
        isScanning = true
        Task.detached(priority: .userInitiated) { [weak self] in
            // Built against the currently configured search path.
            let registry = ToolRegistry()
            let found = registry.locateAll()
            await MainActor.run {
                self?.installed = found
                self?.isScanning = false
                if self?.pendingRescan == true {
                    self?.pendingRescan = false
                    self?.rescan()
                }
            }
        }
    }
}

struct ToolsSettingsPane: View {
    @StateObject private var model = ToolsModel()
    @StateObject private var settingsModel = SettingsModel()
    @State private var currentPage = 0
    @State private var showSearchPathSheet = false

    /// Width of the left "Archive Format" column.
    static let formatColumnWidth: CGFloat = 110
    /// Width of the middle "Tool" picker column.
    static let toolColumnWidth: CGFloat = 134
    /// Width of the resolved-installation column.
    static let installedColumnWidth: CGFloat = 144
    /// Width of the version column (short version token; the tooltip
    /// carries the tool's full version line).
    static let versionColumnWidth: CGFloat = 120
    /// Width of the format/tool capability summary at the end.
    static let capabilityColumnWidth: CGFloat = 116
    /// Keep the Tools tab compact even as the format catalog grows.
    /// 10 rows fit the pane without scrolling, so the footer stays put.
    static let formatsPerPage = 10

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
        SettingsPaneScaffold(onReset: resetToolChoices) {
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
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            // Column headers.
            HStack(spacing: SettingsLayout.spacing) {
                Text("Archive Format")
                    .frame(width: Self.formatColumnWidth, alignment: .leading)
                Text("Tool")
                    .frame(width: Self.toolColumnWidth, alignment: .leading)
                Text("Installed")
                    .frame(width: Self.installedColumnWidth, alignment: .leading)
                Text("Version")
                    .frame(width: Self.versionColumnWidth, alignment: .leading)
                Text("Capability")
                    .frame(width: Self.capabilityColumnWidth, alignment: .leading)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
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
                        .padding(.horizontal, 16)
                }
                FormatToolRow(format: format,
                              installed: model.installed,
                              preferredTools: settingsModel.preferredTools,
                              formatColumnWidth: Self.formatColumnWidth,
                              toolColumnWidth: Self.toolColumnWidth,
                              installedColumnWidth: Self.installedColumnWidth,
                              versionColumnWidth: Self.versionColumnWidth,
                              capabilityColumnWidth: Self.capabilityColumnWidth) { toolID in
                    settingsModel.preferredTools[format.rawValue] = toolID
                }
            }

            HStack {
                Button {
                    model.rescan()
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                }
                .disabled(model.isScanning)

                Spacer()

                Button("Search paths…") { showSearchPathSheet = true }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Text("* Premier choice for this archive format")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 6)
        }
        .padding(20)
        }
        .onAppear {
            if model.installed.isEmpty {
                model.rescan()
            }
        }
        .onChange(of: showSearchPathSheet) { _, isPresented in
            // Every edit in the sheet is persisted and applied as it
            // happens; refresh the installed-tool list once it closes.
            if !isPresented { model.rescan() }
        }
        .sheet(isPresented: $showSearchPathSheet) {
            ToolSearchPathSheet(directories: settingsModel.toolSearchPath) { updated in
                settingsModel.toolSearchPath = updated
            }
        }
    }

    /// Footer "Reset to Defaults": every format goes back to the detected
    /// premier tool for what is installed on this machine.
    private func resetToolChoices() {
        var reset: [String: String] = [:]
        for format in ArchiveFormat.allCases {
            if let toolID = FormatToolSupport.detectedDefaultToolID(
                for: format, installed: model.installed) {
                reset[format.rawValue] = toolID
            }
        }
        settingsModel.preferredTools = reset
        currentPage = 0
    }
}

/// Backing state for the search-path sheet. Every mutation persists and
/// applies through `onCommit` immediately; the pane re-scans when the
/// sheet closes.
@MainActor
final class ToolSearchPathEditor: ObservableObject {
    @Published var directories: [String]
    @Published var selection: String?
    @Published var newDirectory = ""

    private let onCommit: ([String]) -> Void

    init(directories: [String], onCommit: @escaping ([String]) -> Void) {
        self.directories = directories
        self.onCommit = onCommit
    }

    var canRemove: Bool {
        selection.map { directories.contains($0) } ?? false
    }

    func canMove(_ offset: Int) -> Bool {
        guard let selection,
              let index = directories.firstIndex(of: selection) else { return false }
        return directories.indices.contains(index + offset)
    }

    /// Expand `~` and resolve to a standard absolute path. Nonexistent
    /// directories are allowed (the list shows a warning icon) — they may
    /// be created later.
    private func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return (expanded as NSString).standardizingPath
    }

    func addDirectory() {
        guard let dir = normalized(newDirectory) else { return }
        newDirectory = ""
        if directories.contains(dir) {
            // Already present: select it instead of duplicating.
            selection = dir
            return
        }
        // Shell-profile mental model: new entries go on top.
        directories.insert(dir, at: 0)
        selection = dir
        commit()
    }

    func removeSelected() {
        guard let selection,
              let index = directories.firstIndex(of: selection) else { return }
        directories.remove(at: index)
        // Keep the selection on a sensible neighbor after removal.
        self.selection = directories.indices.contains(index)
            ? directories[index]
            : directories.last
        commit()
    }

    func moveSelected(by offset: Int) {
        guard let selection,
              let index = directories.firstIndex(of: selection) else { return }
        let target = index + offset
        guard directories.indices.contains(target) else { return }
        directories.swapAt(index, target)
        commit()
    }

    /// "Reset to defaults": restore the built-in default search order.
    func resetToDefaults() {
        directories = ToolRegistry.defaultExtraDirectories
        selection = directories.first
        commit()
    }

    private func commit() {
        onCommit(directories)
    }
}

/// Editor for the unified tool search path (Tools pane → Search paths…).
/// One ordered list of directories that drives both tool discovery and
/// the `PATH` handed to spawned tools. "+" inserts at the top — the
/// mental model of a shell profile prepending to `$PATH`.
private struct ToolSearchPathSheet: View {
    @StateObject private var editor: ToolSearchPathEditor
    @State private var showAddPrompt = false
    @Environment(\.dismiss) private var dismiss

    init(directories: [String], onCommit: @escaping ([String]) -> Void) {
        _editor = StateObject(
            wrappedValue: ToolSearchPathEditor(directories: directories,
                                               onCommit: onCommit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                Text("honeyBundle searches these directories for tool binaries — first match wins — and passes them to archive tools as their PATH.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Button("Reset to defaults") { editor.resetToDefaults() }
            }

            // System-bordered table: ListStyle.bordered draws the frame as
            // part of the table itself (the SwiftUI face of AppKit's
            // NSTableView), so the selection highlight can never paint
            // over it. The classic +/− footer strip sits below the box,
            // as in pre-Tahoe system preference panes.
            List(selection: $editor.selection) {
                ForEach(editor.directories, id: \.self) { dir in
                    HStack(spacing: 6) {
                        Text(dir)
                        if !FileManager.default.fileExists(atPath: dir) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                                .help("This directory does not exist")
                        }
                        Spacer(minLength: 0)
                    }
                    .tag(dir)
                }
            }
            .listStyle(.bordered)
            .frame(minWidth: 460, minHeight: 200)

            HStack(spacing: 16) {
                footerButton("plus", help: "Add a path…") {
                    showAddPrompt = true
                }
                footerButton("minus", help: "Remove selected",
                             enabled: editor.canRemove) {
                    editor.removeSelected()
                }
                footerButton("arrow.up", help: "Move selected up",
                             enabled: editor.canMove(-1)) {
                    editor.moveSelected(by: -1)
                }
                footerButton("arrow.down", help: "Move selected down",
                             enabled: editor.canMove(1)) {
                    editor.moveSelected(by: 1)
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .alert("New Search Path", isPresented: $showAddPrompt) {
            TextField("e.g. /opt/homebrew/bin or ~/bin",
                      text: $editor.newDirectory)
            Button("Add") { editor.addDirectory() }
            Button("Cancel", role: .cancel) { editor.newDirectory = "" }
        } message: {
            Text("The path is added to the top of the list.")
        }
    }

    /// Flat footer-strip button: borderless glyph on a uniform hit area,
    /// matching the classic table footer (System Settings → Wi-Fi → DNS).
    private func footerButton(_ systemImage: String,
                              help: String,
                              enabled: Bool = true,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 20)
                // Inside the label so the hit area covers the full cell,
                // not just the glyph.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled
            ? Color(nsColor: .controlTextColor)
            : Color(nsColor: .disabledControlTextColor))
        .disabled(!enabled)
        .help(help)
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
    let versionColumnWidth: CGFloat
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
                            Text(FormatToolSupport.isPremier(descriptor,
                                                             for: format)
                                 ? descriptor.displayName + " *"
                                 : descriptor.displayName)
                                .tag(descriptor.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                } else {
                    // Single-tool format (RAR, 7-Zip, ISO): no choice to make.
                    Text(tools.first.map {
                        FormatToolSupport.isPremier($0, for: format)
                            ? $0.displayName + " *"
                            : $0.displayName
                    } ?? "—")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: toolColumnWidth, alignment: .leading)

            statusCell
                .frame(width: installedColumnWidth, alignment: .leading)

            versionCell
                .frame(width: versionColumnWidth, alignment: .leading)

            capabilityText
                .frame(width: capabilityColumnWidth, alignment: .leading)
        }
        .padding(.horizontal, 0)
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var statusCell: some View {
        if let descriptor = selectedDescriptor,
           let tool = installed[descriptor] {
            Text(tool.path)
                .lineLimit(1)
                .truncationMode(.middle)
                // The path column is narrow and paths often truncate;
                // the tooltip carries the full path on hover.
                .help(tool.path)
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

    /// First version-like token from a probe line ("7-Zip 24.08 (x64)…"
    /// → "24.08"); falls back to the first word when no version pattern
    /// is present.
    private static func shortVersion(from line: String) -> String {
        if let range = line.range(of: #"\d+(?:\.\w+)+"#, options: .regularExpression) {
            return String(line[range])
        }
        return line.split(separator: " ").first.map(String.init) ?? line
    }

    @ViewBuilder
    private var versionCell: some View {
        if let descriptor = selectedDescriptor,
           let tool = installed[descriptor],
           let line = tool.versionLine, !line.isEmpty {
            Text(Self.shortVersion(from: line))
                .lineLimit(1)
                .monospacedDigit()
                // The full probe line (e.g. "7-Zip 24.08 (x64) : Copyright…")
                // is far too long for the column; the tooltip carries it.
                .help(line)
        } else {
            Text("—")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var capabilityText: some View {
        if let descriptor = selectedDescriptor {
            let summary = ArchiveCapabilities.summary(for: format,
                                                      toolID: descriptor.id)
            Text(summary.isEmpty ? "—" : summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("—")
                .foregroundStyle(.secondary)
        }
    }

}

// MARK: - Updates pane (Sparkle, §6.1)

struct UpdatesSettingsPane: View {
    @ObservedObject private var updater = SparkleUpdaterViewModel.shared

    var body: some View {
        SettingsPaneScaffold(onReset: {
            updater.setAutomaticallyChecksForUpdates(true)
            updater.setIncludeBetaUpdates(false)
        }) {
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
}
