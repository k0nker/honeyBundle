import SwiftUI

/// Shared progress presentation for long-running operations — extraction,
/// archive creation, package builds. Deliberately minimal and macOS-native
/// (the Archive Utility school): one progress bar, the item currently being
/// worked on, a completion count with elapsed time, and a cancel button.
/// No per-file scrolling log.
struct OperationProgressView: View {
    /// Headline, e.g. "Extracting…" or "Compressing…".
    var title: String
    /// Overall completion 0...100 when the tool reports it; nil (or out of
    /// range) renders an indeterminate bar.
    var percent: Double?
    /// Name of the entry currently being processed, if known.
    var currentFile: String?
    /// Entries completed so far (approximate — some tools do not report).
    var filesDone: Int
    /// When the operation began; drives the elapsed-time readout.
    var startedAt: Date?
    /// Label for the cancel button.
    var cancelLabel: String = "Cancel"
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            if let percent, (0...100).contains(percent) {
                ProgressView(value: percent, total: 100)

                if let currentFile, !currentFile.isEmpty {
                    Text(currentFile)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }

                HStack {
                    counterLine
                    Spacer()
                    Button(cancelLabel, action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                // Indeterminate fallback: the tool reports nothing, so
                // center the spinner, current item, and count to keep the
                // compact window balanced without a bar.
                VStack(spacing: 8) {
                    ProgressView()

                    if let currentFile, !currentFile.isEmpty {
                        Text(currentFile)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    counterLine
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)

                HStack {
                    Spacer()
                    Button(cancelLabel, action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder
    private var counterLine: some View {
        if let startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { timeline in
                Text(counterText(elapsed: timeline.date.timeIntervalSince(startedAt)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(counterText(elapsed: nil))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func counterText(elapsed: TimeInterval?) -> String {
        var parts: [String] = []
        // Creation flows do not know the entry count up front, so the
        // count is only shown once the tool has reported progress.
        if filesDone > 0 {
            parts.append(filesDone == 1 ? "1 file done" : "\(filesDone) files done")
        }
        if let elapsed {
            parts.append(Self.formatElapsed(elapsed))
        }
        return parts.joined(separator: " · ")
    }

    static func formatElapsed(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m \(seconds % 60)s" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}