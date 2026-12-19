import SwiftUI
import AppKit
import SharedSettings
import ToolRegistry

// MARK: - Settings window

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsPane()
                .tabItem { Label("General", systemImage: "gearshape") }

            ToolsSettingsPane()
                .tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }

            UpdatesSettingsPane()
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: 560, height: 460)
    }
}

// MARK: - General pane (double-click behavior & extract defaults, §1.5)

struct GeneralSettingsPane: View {
    @State private var settings = ZimZipSettings()
    @State private var extractFolderName: String?
    @State private var showDefaultHandlerHelp = false

    var body: some View {
        Form {
            Section("When I double-click an archive") {
                Picker("", selection: $settings.doubleClickBehavior) {
                    Text("Open in zimZip").tag(DoubleClickBehavior.openInZimZip)
                    Text("Extract to preferred location").tag(DoubleClickBehavior.extract)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                if settings.doubleClickBehavior == .openInZimZip {
                    Button("Make zimZip the default handler…") {
                        showDefaultHandlerHelp = true
                    }
                    .sheet(isPresented: $showDefaultHandlerHelp) {
                        DefaultHandlerHelpSheet()
                    }
                }
            }

            Section("Preferred extract location") {
                Picker("", selection: $settings.extractLocationMode) {
                    Text("Where the archive is").tag(ExtractLocationMode.sameAsArchive)
                    Text("Specific folder").tag(ExtractLocationMode.customFolder)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                if settings.extractLocationMode == .customFolder {
                    HStack {
                        if let name = extractFolderName {
                            Text(name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Change…") { pickExtractFolder() }
                            Button("Clear", role: .destructive) {
                                settings.clearExtractFolder()
                                extractFolderName = nil
                            }
                        } else {
                            Button("Choose folder…") { pickExtractFolder() }
                        }
                    }
                    .onAppear(perform: refreshExtractFolderName)
                }
            }

            Section("Extract layout") {
                Picker("", selection: $settings.extractLayout) {
                    Text("Create a folder named after the archive").tag(ExtractLayout.namedFolder)
                    Text("Extract as-is into the selected folder").tag(ExtractLayout.asIs)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
        }
        .formStyle(.grouped)
    }

    private func refreshExtractFolderName() {
        extractFolderName = settings.extractFolder?.path
    }

    private func pickExtractFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder where zimZip extracts archives."
        if panel.runModal() == .OK, let url = panel.url {
            if settings.saveExtractFolder(url: url) {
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
            Finder routes double-clicks to whichever app is the default for an archive type. To make zimZip the default:

            1. In Finder, right-click an archive (e.g. a .zip file).
            2. Choose Open With → Other…
            3. Select zimZip and check “Always Open With”.

            zimZip declares support for zip, 7z, tar and companions, disk images, and installer packages.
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
    @State private var settings = ZimZipSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Table(of: ToolDescriptor.self) {
                TableColumn("Tool") { descriptor in
                    HStack(spacing: 6) {
                        Text(descriptor.displayName)
                        if descriptor.isCritical {
                            Text("core")
                                .font(.caption2)
                                .padding(.horizontal, 4)
                                .background(.quaternary, in: .capsule)
                        }
                    }
                }
                TableColumn("Status") { descriptor in
                    if let tool = model.installed[descriptor] {
                        VStack(alignment: .leading) {
                            Text(tool.path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let version = tool.versionLine {
                                Text(version)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        VStack(alignment: .leading) {
                            Text("Not found")
                                .foregroundStyle(.secondary)
                            if let formula = descriptor.brewFormula {
                                Text("brew install \(formula)")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            } rows: {
                ForEach(ToolCatalog.all) { descriptor in
                    TableRow(descriptor)
                }
            }

            HStack {
                Button {
                    model.rescan(extraDirectories: settings.extraSearchDirectories)
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                }
                .disabled(model.isScanning)

                Spacer()

                if !settings.extraSearchDirectories.isEmpty {
                    Menu {
                        ForEach(settings.extraSearchDirectories, id: \.self) { dir in
                            Button {
                                removeSearchDirectory(dir)
                            } label: {
                                Label(dir, systemImage: "trash")
                            }
                        }
                    } label: {
                        Label("Custom paths (\(settings.extraSearchDirectories.count))",
                              systemImage: "folder.badge.gearshape")
                    }
                }

                Button("Add path…") { addSearchDirectory() }
            }
            .padding(8)
        }
        .onAppear {
            if model.installed.isEmpty {
                model.rescan(extraDirectories: settings.extraSearchDirectories)
            }
        }
    }

    private func addSearchDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders zimZip should search first for tool binaries."
        if panel.runModal() == .OK {
            var updated = settings.extraSearchDirectories
            for url in panel.urls where !updated.contains(url.path) {
                updated.append(url.path)
            }
            settings.extraSearchDirectories = updated
            model.rescan(extraDirectories: updated)
        }
    }

    private func removeSearchDirectory(_ dir: String) {
        var updated = settings.extraSearchDirectories
        updated.removeAll { $0 == dir }
        settings.extraSearchDirectories = updated
        model.rescan(extraDirectories: updated)
    }
}

// MARK: - Updates pane (Sparkle, §6.1)

struct UpdatesSettingsPane: View {
    @ObservedObject private var updater = SparkleUpdaterViewModel.shared

    var body: some View {
        Form {
            Section {
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.setAutomaticallyChecksForUpdates($0) }
                ))
                HStack {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)
                    Spacer()
                }
            } footer: {
                Text("zimZip checks GitHub Releases for updates, signed with Ed25519 (Sparkle).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}