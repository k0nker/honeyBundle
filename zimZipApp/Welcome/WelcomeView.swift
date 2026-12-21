import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArchiveKit
import ToolRegistry

// MARK: - Welcome window (§1.1 entry point 2, §1.8 design notes)

struct WelcomeView: View {
    // Shared with the menu-bar commands so both entry points drive one model.
    @ObservedObject private var model = WelcomeModel.shared

    /// True while a file drag hovers over the window (drop-target highlight).
    @State private var isDropTargeted = false

    /// Light purple accent from the zimZip logo palette (#D8B4FE).
    private static let dropAccent = Color(red: 0.847, green: 0.706, blue: 0.996)

    /// The zimZip logo artwork (rendered from icon_app.svg), shown on the
    /// left side of the welcome window without any macOS icon chrome.
    static let appLogoImage: NSImage = {
        if let url = Bundle.main.url(forResource: "ZimZipAppLogo", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(size: NSSize(width: 1, height: 1))
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if model.showSevenZipBanner {
                SevenZipMissingBanner {
                    model.dismissSevenZipBanner()
                }
            }

            HStack(alignment: .top, spacing: 36) {
                // MARK: Left column — the app logo with the name below it,
                // centered vertically on the side of the window.
                VStack(spacing: 16) {
                    Spacer()
                    Image(nsImage: Self.appLogoImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 200, height: 200)
                        .accessibilityHidden(true)
                    Text("zimZip")
                        .font(.largeTitle.bold())
                    Spacer()
                }
                .frame(width: 220)
                .frame(maxHeight: .infinity)

                // MARK: Right column — the two option sections
                VStack(alignment: .leading, spacing: 18) {
                    // Archives section
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Archives", systemImage: "archivebox")
                            .font(.headline)
                        // ⌘O / ⌘N live on the menu-bar commands (File menu),
                        // not here, so the shortcuts keep working while this
                        // window is closed.
                        HStack(spacing: 20) {
                            Spacer()
                            WelcomeTileButton(
                                title: "Open Archive",
                                baseSymbol: "archivebox",
                                cornerBadge: "magnifyingglass",
                                action: model.openArchive)
                            WelcomeTileButton(
                                title: "New Archive",
                                baseSymbol: "archivebox",
                                cornerBadge: "plus") {
                                model.prepareCreate()
                                model.showCreateSheet = true
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // The only divider on the window: a faint line between the
                    // two sections.
                    Divider()

                    // Packages section (§1.9)
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Packages", systemImage: "shippingbox")
                            .font(.headline)
                        HStack(spacing: 20) {
                            Spacer()
                            WelcomeTileButton(
                                title: "Open\nzimPkg Project",
                                baseSymbol: "shippingbox",
                                showsZ: true,
                                cornerBadge: "magnifyingglass",
                                action: model.openPackageProject)
                            WelcomeTileButton(
                                title: "New\nzimPkg Project",
                                baseSymbol: "shippingbox",
                                showsZ: true,
                                cornerBadge: "plus",
                                action: model.newPackageProject)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)

                        // Gap between the project actions and the package actions.
                        Color.clear.frame(height: 16)

                        HStack(spacing: 20) {
                            Spacer()
                            WelcomeTileButton(
                                title: "Explore .PKG",
                                baseSymbol: "shippingbox",
                                cornerBadge: "magnifyingglass",
                                action: model.explorePackage)
                            WelcomeTileButton(
                                title: "Clone .PKG",
                                baseSymbol: "shippingbox",
                                cornerBadge: "doc.on.doc",
                                action: model.clonePackage)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)

            Spacer(minLength: 0)

            if let status = model.statusMessage {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(32)
        .frame(minWidth: 450, minHeight: 600)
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
            // the window bounds so it never clips the title bar.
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
}

// MARK: - Tile button (big square click target with a light purple hover)

struct WelcomeTileButton: View {
    let title: String
    let baseSymbol: String
    var showsZ = false
    var cornerBadge: String?
    let action: () -> Void

    @State private var isHovered = false

    /// Fixed square footprint so every tile on the window matches.
    private static let side: CGFloat = 128

    /// Light purple accent from the zimZip logo palette (#D8B4FE).
    private static let accent = Color(red: 0.847, green: 0.706, blue: 0.996)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                WelcomeTileGlyph(
                    baseSymbol: baseSymbol,
                    showsZ: showsZ,
                    cornerBadge: cornerBadge)
                Text(title)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: Self.side, height: Self.side)
            .contentShape(.rect)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isHovered ? Self.accent.opacity(0.25) : Color.secondary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(
                        isHovered ? Self.accent : Color.secondary.opacity(0.25),
                        lineWidth: isHovered ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        // No keyboard focus ring: the tiles are mouse targets, and the focus
        // outline looks like a hard selection box when the window is clicked.
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Tile glyph (base symbol with optional Z and corner badge)

struct WelcomeTileGlyph: View {
    let baseSymbol: String
    var showsZ = false
    var cornerBadge: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: baseSymbol)
                .font(.system(size: 34, weight: .regular))
            if let cornerBadge {
                // Overlaps the bottom-right corner of the symbol.
                Image(systemName: cornerBadge)
                    .font(.system(size: 13, weight: .bold))
                    .offset(x: 6, y: 4)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if showsZ {
                // Overlaps the bottom-left corner of the symbol.
                Text("Z")
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(
                        Circle().fill(Color(red: 0.427, green: 0.188, blue: 0.796))
                    )
                    .offset(x: -5, y: 4)
            }
        }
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
                Text("zimZip uses 7z for .7z and many other formats. Install it with:")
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

    /// Items pre-staged for the create sheet by the "zimZip: Create Archive"
    /// quick action; empty when the sheet is opened from the welcome window.
    @Published var stagedFiles: [URL] = []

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

        createFormats = CreateFormatOption.allAvailable(in: found)
        selectedFormatID = createFormats.first?.id

        if !found.values.contains(where: { $0.descriptor.id == "7z" }) && !bannerDismissed {
            showSevenZipBanner = true
        }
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
        panel.message = "Choose an archive to open in zimZip."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ExploreWindowManager.shared.open(url: url)
    }

    /// Explores the archives among files dropped onto the welcome window.
    /// Each supported archive opens in its own explore window (an already
    /// open archive just focuses its window); unsupported drops leave the
    /// window untouched and explain why in the status line.
    func exploreDroppedFiles(_ urls: [URL]) {
        let archives = urls.filter { url in
            FileManager.default.fileExists(atPath: url.path)
                && ArchiveFormat.format(forFileName: url.lastPathComponent) != nil
        }
        guard !archives.isEmpty else {
            reportStatus(urls.isEmpty
                         ? "No files were found in the drop."
                         : "Drop a supported archive file to explore it.")
            return
        }
        for url in archives {
            ExploreWindowManager.shared.open(url: url)
        }
    }

    func prepareCreate() {
        let registry = ToolRegistry()
        let found = registry.locateAll()
        createFormats = CreateFormatOption.allAvailable(in: found)
        if selectedFormatID == nil || !createFormats.contains(where: { $0.id == selectedFormatID }) {
            selectedFormatID = createFormats.first?.id
        }
    }

    /// Stages the given items and presents the create sheet — used by the
    /// "zimZip: Create Archive" quick action so the Finder service reuses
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
        panel.message = "Choose a .zimpkg project to open."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reportStatus("Opening \(url.lastPathComponent) — the project editor arrives in Milestone 3.")
    }

    func newPackageProject() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NewProject.zimpkg"
        panel.message = "Choose where to create the new package project."
        panel.prompt = "Create"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reportStatus("Creating \(url.lastPathComponent) — package project creation arrives in Milestone 3.")
    }

    func explorePackage() {
        guard let url = PackageProjectFlow.pickPackage(
                prompt: "Choose a package to inspect.") else { return }
        reportStatus("Inspecting \(url.lastPathComponent) — the package browser arrives in Milestone 3.")
    }

    func clonePackage() {
        guard let pkg = PackageProjectFlow.pickPackage(
                prompt: "Choose a package to clone into a project.") else { return }
        // §1.9: cloning always asks where the .zimpkg project folder is stored.
        guard let destination = PackageProjectFlow.askCloneDestination(for: pkg) else { return }
        reportStatus("Cloning \(pkg.lastPathComponent) into \(destination.path) — package cloning arrives in Milestone 3.")
    }

    func createArchive() {
        guard let format = createFormats.first(where: { $0.id == selectedFormatID }) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NewArchive.\(format.fileExtension)"
        panel.allowedContentTypes = [format.contentType]
        panel.message = stagedFiles.isEmpty
            ? "Choose where to create the \(format.displayName) archive."
            : "Choose where to create the \(format.displayName) archive containing \(stagedFiles.count) items."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Container formats are not writer-creatable yet — say so honestly
        // instead of opening a builder whose Save could never finish.
        guard Self.writerSupportedCreateIDs.contains(format.id),
              let archiveFormat = Self.archiveFormat(forCreateID: format.id) else {
            showCreateSheet = false
            reportStatus("Creating \(format.displayName) archives arrives with the "
                + "container writers — pick 7z, zip, or a tar format for now.")
            return
        }

        // Default the builder's tool to the first installed tool that can
        // handle the format (FormatToolSupport order: 7zz first for zip).
        let installedIDs = Set(ToolRegistry().locateAll().values.map { $0.descriptor.id })
        let toolID = FormatToolSupport.tools(for: archiveFormat)
            .first(where: { installedIDs.contains($0.id) })?.id ?? ""

        showCreateSheet = false
        // Quick-action flows stage items to include; the welcome window's
        // own New Archive has none staged.
        let initialFiles = stagedFiles
        stagedFiles = []
        ExploreWindowManager.shared.openNewArchive(url: url,
                                                   format: archiveFormat,
                                                   toolID: toolID,
                                                   initialFiles: initialFiles)
    }

    /// Create-sheet ids the ArchiveWriter can create from scratch today.
    /// Container formats (iso, aar, wim, squashfs, cpio, ar) arrive with
    /// the container writers.
    static let writerSupportedCreateIDs: Set<String> =
        ["7z", "zip", "tar", "targz", "tarbz2", "tarxz", "tarzst"]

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
        alert.messageText = "zimZip"
        alert.informativeText = message
        alert.runModal()
    }

    /// True when the welcome window is on screen. The window scene is titled
    /// "zimZip"; explore windows are titled with the archive's file name.
    static var isWelcomeWindowVisible: Bool {
        NSApp.windows.contains { window in
            window.isVisible
                && (window.identifier?.rawValue == "welcome" || window.title == "zimZip")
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
        where has("tar") && providerComponentsAvailable(provider, tools: tools) {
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
            "public.disk-image", "com.apple.installer-package-archive",
        ] {
            if let type = UTType(identifier) {
                types.append(type)
            }
        }
        for ext in ["7z", "gz", "bz2", "xz", "zst", "tgz", "tbz2", "txz", "tzst",
                    "rar", "cab", "iso", "img", "raw", "pkg", "aar", "wim",
                    "swm", "esd", "squashfs", "sqfs", "snap", "appimage",
                    "cpio", "rpm", "ar", "a", "deb", "lib", "sit", "sitx",
                    "hqx", "bin", "vhd", "vhdx", "qcow", "qcow2", "vmdk",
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
        let mapping = ["bsdtar": "tar", "tar": "tar", "gzip": "gzip",
                       "bzip2": "bzip2", "xz": "xz", "zstd": "zstd"]
        let installedIDs = Set(tools.values.map { $0.descriptor.id })
        return provider.split(separator: "+").map { component in
            mapping[String(component).trimmingCharacters(in: .whitespaces)] ?? ""
        }.allSatisfy { installedIDs.contains($0) }
    }
}

// MARK: - Create sheet

struct CreateArchiveSheet: View {
    @ObservedObject var model: WelcomeModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.stagedFiles.isEmpty
                 ? "Create a new archive"
                 : "Create a new archive with:")
                .font(.headline)

            // Shown when the "zimZip: Create Archive" quick action staged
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
                Picker("Format", selection: $model.selectedFormatID) {
                    ForEach(model.createFormats) { format in
                        Text("\(format.displayName) (.\(format.fileExtension)) — \(format.provider)")
                            .tag(Optional(format.id))
                    }
                }
                .labelsHidden()

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Create…") { model.createArchive() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.selectedFormatID == nil)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}