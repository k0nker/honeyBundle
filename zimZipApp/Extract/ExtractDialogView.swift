import SwiftUI
import AppKit
import ArchiveKit
import SharedSettings

/// The extract dialog (§1.3): configuration form, progress with a per-file
/// log, and a result summary. One view serves both "Extract to…" (starts on
/// the Extract button) and "Extract Here" (auto-starts, lands on progress).
struct ExtractDialogView: View {
    @ObservedObject var session: ExtractSession

    var body: some View {
        Group {
            switch session.phase {
            case .configuring:
                configForm
            case .running:
                progressBody
            case .finished, .failed:
                resultBody
            }
        }
        .padding(20)
        .frame(width: 480, height: 460)
        .onChange(of: session.phase) { _, phase in
            // With "Show extraction details" off (the default), a finished
            // extraction closes its window instead of parking on the
            // summary — revealing the destination in Finder is already the
            // completion signal. Failures always stay visible.
            guard phase == .finished,
                  !ZimZipSettings().showExtractionDetails else { return }
            if let window = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "zimzip.extract"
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
                Label(url.lastPathComponent, systemImage: "doc.zipper")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .font(.callout)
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Extracting…")
                .font(.headline)
            if let percent = session.progress.percent, (0...100).contains(percent) {
                ProgressView(value: percent, total: 100)
            } else {
                ProgressView()
            }
            if let file = session.progress.currentFile, !file.isEmpty {
                Text(file)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
            logView
            HStack {
                if session.progress.filesDone > 0 {
                    Text("\(session.progress.filesDone) done")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { session.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(session.logLines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                }
                .padding(6)
            }
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .frame(maxHeight: .infinity)
            .onChange(of: session.logLines.count) {
                if let last = session.logLines.indices.last {
                    proxy.scrollTo(last)
                }
            }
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