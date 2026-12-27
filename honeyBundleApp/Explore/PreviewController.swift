import AppKit
import QuickLookUI

/// Owns the shared `QLPreviewPanel` for the Explore window. One entry
/// is staged at a time — the caller extracts it into a fresh temp
/// folder with `EntryExporter` — and the panel previews it. The
/// staging folder is removed once the panel closes, or when the next
/// preview replaces it. All state is touched on the main thread only
/// (caller, AppKit delegate callbacks, and the main-RunLoop timer).
final class PreviewController: NSObject, QLPreviewPanelDataSource,
                              QLPreviewPanelDelegate {
    private var stagingDirectory: URL?
    private var cleanupTimer: Timer?

    /// Points the shared panel at `stagedItemURL` inside
    /// `stagingDirectory` and brings it forward.
    @MainActor
    func present(stagedItemURL: URL, stagingDirectory: URL) {
        cleanupPreviousStaging()
        self.stagingDirectory = stagingDirectory
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.makeKeyAndOrderFront(nil)
        scheduleCleanupWatch()
    }

    private func cleanupPreviousStaging() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        if let directory = stagingDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        stagingDirectory = nil
    }

    /// The delegate protocol has no "panel closed" callback, so poll
    /// visibility and clean up as soon as the panel disappears.
    private func scheduleCleanupWatch() {
        cleanupTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            // Timer fires on the main RunLoop; hop onto the main
            // actor explicitly so the panel access is isolated.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if QLPreviewPanel.shared()?.isVisible != true {
                    self.cleanupPreviousStaging()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
        cleanupTimer = timer
    }

    // MARK: QLPreviewPanelDataSource

    func numberOfPreviewItems(in previewPanel: QLPreviewPanel) -> Int {
        stagingDirectory == nil ? 0 : 1
    }

    func previewPanel(_ previewPanel: QLPreviewPanel,
                      previewItemAt index: Int) -> QLPreviewItem? {
        guard index == 0, let directory = stagingDirectory else { return nil }
        // The staged item is the single file inside the staging folder.
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        guard let item = children.first else { return nil }
        return item as NSURL
    }

    // MARK: QLPreviewPanelDelegate

    func previewPanel(_ previewPanel: QLPreviewPanel,
                      handle event: NSEvent) -> Bool {
        false
    }
}

// All state is touched on the main thread only (caller, AppKit
// delegate callbacks, main-RunLoop timer), so the mutable stored
// properties are safe to share across the actor boundary.
extension PreviewController: @unchecked Sendable {}
