import SwiftUI
import AppKit
import ArchiveKit
import SharedSettings

/// The extract dialog (§1.3): configuration form, progress with a per-file
/// log, and a result summary. One view serves both "Extract to…" (starts on
/// the Extract button) and "Extract Here" (auto-starts, lands on progress).
struct ExtractDialogView: View {
    @ObservedObject var session: ExtractSession
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Group {
            switch session.phase {
            case .configuring:
                configForm
            case .preparing, .running:
                progressBody
            case .finished, .failed:
                resultBody
            }
        }
        .padding(20)
        .frame(width: 480, height: Self.windowHeight(for: session.phase))
        .onChange(of: session.phase) { _, phase in
            resizeWindow(toHeight: Self.windowHeight(for: phase))
        }
        .onChange(of: session.phase) { _, phase in
            // With "Show extraction details" off (the default), a finished
            // extraction closes its window instead of parking on the
            // summary — revealing the destination in Finder is already the
            // completion signal. Failures always stay visible.
            guard phase == .finished,
                  !HoneyBundleSettings().showExtractionDetails else { return }
            if let window = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "honeybundle.extract"
            }) {
                window.close()
            }
        }
    }

    // MARK: - Configuration

    private var configForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            archiveSummary
            Divider()
            destinationSection
            Toggle("Put files in a folder named after each archive",
                   isOn: $session.useNamedFolder)
            Picker("When a file already exists:", selection: $session.existingFileMode) {
                Text("Ask").tag(FileExistsMode.ask)
                Text("Overwrite").tag(FileExistsMode.overwrite)
                Text("Skip").tag(FileExistsMode.skip)
                Text("Rename").tag(FileExistsMode.rename)
            }
            .pickerStyle(.radioGroup)
            if session.needsPassword {
                if let hint = session.passwordHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.tail)
                }
                SecureField("Password", text: $session.password)
                    .textFieldStyle(.roundedBorder)
                    .focused($passwordFocused)
                    .onAppear { passwordFocused = true }
            }
            Spacer()
            HStack {
                Spacer()
                Button("Cancel") { NSApp.keyWindow?.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Extract") { session.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.needsPassword && session.password.isEmpty)
            }
        }
    }

    private var archiveSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(session.archives, id: \.self) { url in
                VStack(alignment: .leading, spacing: 2) {
                    Label(url.lastPathComponent, systemImage: "doc.zipper")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let fact = session.archiveFacts[url.path] {
                        Text(Self.factSummary(fact))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                    }
                }
            }
        }
        .font(.callout)
    }

    private static func factSummary(_ fact: ExtractSession.ArchiveFact) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let noun = fact.fileCount == 1 ? "file" : "files"
        let suffix = fact.uncompressedBytes.map {
            ", \(formatter.string(fromByteCount: $0)) uncompressed"
        } ?? ""
        return "\(fact.fileCount) \(noun)\(suffix)"
    }

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Extract to:", selection: $session.destinationMode) {
                Text("The archive's folder").tag(ExtractLocationMode.sameAsArchive)
                Text("A specific folder…").tag(ExtractLocationMode.customFolder)
            }
            .pickerStyle(.radioGroup)
            if session.destinationMode == .customFolder {
                HStack {
                    Text(session.customFolderURL?.path ?? "No folder chosen")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(session.customFolderURL == nil
                                         ? AnyShapeStyle(.secondary)
                                         : AnyShapeStyle(.primary))
                    Spacer()
                    Button("Choose…") { chooseFolder() }
                }
                .padding(.leading, 28)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder to extract into"
        if panel.runModal() == .OK, let url = panel.url {
            session.customFolderURL = url
        }
    }

    // MARK: - Progress

    private var progressBody: some View {
        OperationProgressView(
            title: Self.progressTitle(for: session.progress.phase),
            percent: session.progress.percent,
            currentFile: session.progress.currentFile,
            filesDone: session.progress.filesDone,
            filesTotal: session.progress.filesTotal,
            startedAt: session.startDate) {
            session.cancel()
        }
    }

    private static func progressTitle(for phase: ExtractProgress.Phase) -> String {
        switch phase {
        case .preparing: return "Preparing…"
        case .extracting: return "Extracting…"
        case .moving: return "Moving into place…"
        }
    }

    /// Window height per phase: the config form needs room; the running
    /// and result phases share one steadier height so the window stops
    /// sliding between 460, 190, and 300.
    private static func windowHeight(for phase: ExtractSession.Phase) -> CGFloat {
        switch phase {
        case .configuring: return 460
        case .preparing, .running, .finished, .failed: return 230
        }
    }

    private func resizeWindow(toHeight height: CGFloat) {
        guard let window = NSApp.windows.first(where: {
            $0.identifier?.rawValue == "honeybundle.extract"
        }) else { return }
        var frame = window.frame
        let delta = height - frame.size.height
        guard abs(delta) > 1 else { return }
        // Resize about the window's center so it grows or shrinks
        // symmetrically instead of sliding one way.
        frame.origin.y -= delta / 2
        frame.size.height = height
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            window.animator().setFrame(frame, display: true)
        }
    }

    // MARK: - Result

    private var resultBody: some View {
        VStack(spacing: 14) {
            if case .failed = session.phase {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.green)
            }
            Text(resultText)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            HStack {
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var resultText: String {
        switch session.phase {
        case .failed(let message):
            return message
        case .finished:
            return session.resultSummary ?? "Extraction finished."
        default:
            return ""
        }
    }
}