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
        case archives
        case packages
        case tools
        case updates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .archives: "Archives"
            case .packages: "Packages"
            case .tools: "Tools"
            case .updates: "Updates"
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .archives: "archivebox"
            case .packages: "shippingbox"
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
            case .archives: ArchivesSettingsPane()
            case .packages: PackagesSettingsPane()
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
    @Published var packageWindowWidth: Double {
        didSet {
            let clamped = min(max(packageWindowWidth,
                                   Double(ZimZipSettings.minExploreWindowWidth)),
                              Double(ZimZipSettings.maxExploreWindowWidth))
            settings.packageWindowWidth = CGFloat(clamped)
            if clamped != packageWindowWidth { packageWindowWidth = clamped }
        }
    }
    @Published var packageWindowHeight: Double {
        didSet {
            let clamped = min(max(packageWindowHeight,
                                   Double(ZimZipSettings.minExploreWindowHeight)),
                              Double(ZimZipSettings.maxExploreWindowHeight))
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
    @Published var packageInstallDestination: PackageInstallDestination {
        didSet { settings.packageInstallDestination = packageInstallDestination }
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

    private var settings = ZimZipSettings()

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
        packageInstallDestination = settings.packageInstallDestination
        toolSearchPath = ToolPathManager.currentDirectories
        hideWelcomeOnArchiveOpen = settings.hideWelcomeOnArchiveOpen
        showExtractionDetails = settings.showExtractionDetails
        stripMacOSFiles = settings.stripMacOSFiles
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

    static let stripMacOSFiles = """
    Remove macOS-specific junk files (.DS_Store, AppleDouble ._* sidecars, __MACOSX, .Spotlight-V100, .Trashes and similar) from archives zimZip builds or saves.
    """

    static let signingCertificate = """
    The code-signing certificate zimZip offers by default when building and signing packages. Choose None to sign ad-hoc or pick a certificate at build time.
    """

    static let installLocation = """
    Install location prefetched for package builds: let the installer decide per volume, install into the user's home directory, or install system-wide.
    """

    static let defaultHandler = """
    macOS opens an archive with whichever app is the default for its type. zimZip asks the system to claim supported archive/container types at once; the system shows its own confirmation. Apple-owned disk images and installer/package formats (DMG, PKG, XAR, AAR) are intentionally excluded. Supported types include zip, 7z, tar variants, plain compression streams, cab, iso, rar (read-only), WIM, SquashFS, CPIO, RPM, Unix AR/DEB, Classic Mac archives, virtual disks, and installer containers that zimZip can read.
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

// MARK: - Archives pane (window feedback, window size & extraction behavior, §1.5)

struct ArchivesSettingsPane: View {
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

                SettingsNote(text: """
                Default archive window size, from \(Int(ZimZipSettings.minExploreWindowWidth))×\(Int(ZimZipSettings.minExploreWindowHeight)) up to \(Int(ZimZipSettings.maxExploreWindowWidth))×\(Int(ZimZipSettings.maxExploreWindowHeight)). Applies to windows opened from now on. Archives you have already opened keep the size zimZip last remembered for them.
                """)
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

// MARK: - Packages pane (package window size & build defaults)

struct PackagesSettingsPane: View {
    @StateObject private var model = SettingsModel()
    @State private var identities: [CodeSigningIdentity] = []
    /// Stand-in row shown when the stored certificate is no longer
    /// installed, so the picker never renders an empty selection.
    @State private var missingIdentity: CodeSigningIdentity?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                Default package window size, from \(Int(ZimZipSettings.minExploreWindowWidth))×\(Int(ZimZipSettings.minExploreWindowHeight)) up to \(Int(ZimZipSettings.maxExploreWindowWidth))×\(Int(ZimZipSettings.maxExploreWindowHeight)). Applies to packages opened from now on.
                """)
            }

            SettingsDivider()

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
                    .frame(maxWidth: 460)
                    .fixedSize()
                    .help(SettingsHelp.signingCertificate)
                }

                SettingsNote(text: """
                Certificate offered by default when zimZip signs packages you build. The list refreshes from your keychains each time this pane opens.
                """)

                SettingsRow(label: "Identifier domain") {
                    TextField("com.example", text: $model.packageIdentifierDomain)
                        .frame(width: 240)
                        .onSubmit { model.packageIdentifierDomain = model.packageIdentifierDomain }
                }

                SettingsNote(text: """
                Reverse-DNS prefix suggested for new package identifiers, e.g. “com.example” yields identifiers like com.example.mypackage.
                """)

                SettingsDivider()

                SettingsRow(label: "Install location") {
                    Picker("", selection: $model.packageInstallDestination) {
                        Text("Let the installer decide")
                            .tag(PackageInstallDestination.automatic)
                        Text("User's home directory")
                            .tag(PackageInstallDestination.userHome)
                        Text("System-wide")
                            .tag(PackageInstallDestination.root)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .help(SettingsHelp.installLocation)
                }
            }
        }
        .padding(20)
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
                    model.rescan()
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                }
                .disabled(model.isScanning)

                Spacer()

                Button("Reset to defaults") {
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
                .disabled(model.isScanning)

                Button("Search paths…") { showSearchPathSheet = true }
            }
            .padding(.horizontal, 32)
            .padding(.top, 8)

            Text("* Premier choice for this archive format")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
                .padding(.top, 6)
        }
        .padding(20)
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
                Text("zimZip searches these directories for tool binaries — first match wins — and passes them to archive tools as their PATH.")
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
