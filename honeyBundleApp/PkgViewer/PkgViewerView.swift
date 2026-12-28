import SwiftUI
import AppKit
import ArchiveKit
import PackageKit

/// The read-only .pkg window shell (honeypkg-window-plan.md §3):
/// custom sidebar, floating bubble toolbar, pane router, and status
/// bar. .honeypkg projects open in `PkgEditorView` instead.
struct PkgViewerView: View {
    @State private var model: PkgViewerModel
    @State private var cloneAlertMessage: String?

    init(url: URL) {
        _model = State(initialValue: PkgViewerModel(url: url))
    }

    var body: some View {
        HStack(spacing: 0) {
            PkgViewerSidebar(model: model)

            Divider()

            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .zimWindowBackground()
        // Titlebar-less window: content runs to the true top edge so the
        // sidebar and its divider reach the top (ZimChrome.makeTitlebarLess).
        .ignoresSafeArea(.container, edges: .top)
        .task { await model.load() }
        .alert("Clone Package", isPresented: Binding(
            get: { cloneAlertMessage != nil },
            set: { if !$0 { cloneAlertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cloneAlertMessage ?? "")
        }
    }

    // MARK: Content area

    @ViewBuilder
    private var contentArea: some View {
        switch model.state {
        case .idle, .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading package…")
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            errorBody(message)
        case .loaded:
            VStack(spacing: 0) {
                headerRow
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 6)

                paneContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                statusBar
            }
        }
    }

    /// Pane title/subtitle (left) + floating bubble toolbar (right).
    private var headerRow: some View {
        HStack(alignment: .top, spacing: 16) {
            ZimPaneHeader(title: model.destination.title,
                          subtitle: model.destination.subtitle,
                          eyebrow: model.url.lastPathComponent)
            Spacer(minLength: 0)
            toolbarBubbles
        }
    }

    /// Explore-mode toolbar (plan §3.2): Extract bubble + Clone primary.
    private var toolbarBubbles: some View {
        HStack(spacing: 10) {
            ZimBubbleGroup {
                ZimBubbleButton(title: "Reload", systemImage: "arrow.clockwise") {
                    Task { await model.reload() }
                }
                ZimBubbleButton(title: "Extract",
                                systemImage: "arrow.down.to.line.compact",
                                enabled: exportableSelection != nil,
                                action: exportSelection)
            }

            Button {
                clonePackage()
            } label: {
                Label("Clone Package", systemImage: "square.and.pencil")
            }
            .buttonStyle(ZimPrimaryPillStyle())
        }
    }

    @ViewBuilder
    private var paneContent: some View {
        switch model.destination {
        case .general:
            ViewerGeneralPane(model: model)
        case .payload:
            ViewerPayloadPane(model: model)
        case .entitlements:
            ViewerEntitlementsPane(model: model)
        case .scripts:
            ViewerScriptsPane(model: model)
        case .distribution:
            ViewerDistributionPane(model: model)
        case .requirements:
            ViewerRequirementsPane(model: model)
        case .signing:
            ViewerSigningPane(model: model)
        case .build:
            ViewerBuildPane(model: model)
        }
    }

    // MARK: Status bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            Text(model.isProduct ? "Product Archive" : "Flat Package")
            Divider().frame(height: 12)
            Text("\(model.packageCount) components")
            Divider().frame(height: 12)
            Text("\(model.totalPayloadFileCount) files")
            if model.totalInstallKBytes > 0 {
                Divider().frame(height: 12)
                Text(ViewerGeneralPane.formatBytes(Int64(model.totalInstallKBytes) * 1024))
            }
            Spacer()
            // Explore footer (plan §7): signature state at a glance.
            if let signature = model.signature {
                HStack(spacing: 5) {
                    Image(systemName: signature.isSigned
                          ? "checkmark.seal" : "exclamationmark.shield")
                        .font(.system(size: 11))
                    Text(signature.isSigned ? "Signed" : "Unsigned")
                }
                .foregroundStyle(signature.isSigned ? HoneyPalette.textSecondary : .orange)
                .zimTooltip(signature.displayText)
                Divider().frame(height: 12)
            }
            Text("Read Only")
        }
        .font(.callout)
        .foregroundStyle(HoneyPalette.textSecondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(HoneyPalette.cardFill.opacity(0.5))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    // MARK: Error

    private func errorBody(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(HoneyPalette.textSecondary)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(HoneyPalette.textSecondary)
            Button("Try Again") {
                Task { await model.load() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    /// The payload file currently selected for export, if any.
    private var exportableSelection: String? {
        guard let path = model.payloadSelection else { return nil }
        return model.entry(path: path) != nil ? path : nil
    }

    /// Copies the selected payload file out of the temp expansion.
    private func exportSelection() {
        guard let path = exportableSelection,
              let source = model.payloadFileURL(path: path) else { return }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder to export \(source.lastPathComponent) to."
        guard panel.runModal() == .OK, let directory = panel.url else { return }

        let destination = directory.appendingPathComponent(source.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: source, to: destination)
    }

    /// Clone the explored .pkg into an editable .honeypkg project
    /// (WP2), then reload this window onto the project.
    private func clonePackage() {
        guard let destination = PackageProjectFlow.askCloneDestination(for: model.url) else { return }
        do {
            _ = try HoneyProjectCloner.clone(pkgURL: model.url,
                                             to: destination,
                                             runner: ProcessRunner())
            cloneAlertMessage = """
            Cloned \(model.url.lastPathComponent) into \(destination.path). \
            Opening it in the builder.
            """
            PkgEditorWindowManager.shared.open(url: destination)
        } catch {
            cloneAlertMessage = "Clone failed: \(error.localizedDescription)"
        }
    }
}