import AppKit
import SharedSettings

// Hosts jobs handed over from the Quick Action extension via the
// zimzip-quickaction URL scheme (§1.6), with the transient auto-quit
// lifecycle (§1.7).
@MainActor
final class QuickActionJobRouter {
    static let shared = QuickActionJobRouter()

    private let launchedAt = Date()
    private var pendingTransientQuit = false

    private init() {}

    /// A cold launch is one that happened within a few seconds of process
    /// start; a job arriving in that window was the reason the app launched.
    private var wasColdLaunched: Bool {
        Date().timeIntervalSince(launchedAt) < 5
    }

    func handle(url: URL) {
        guard let job = QuickActionJob.parse(url) else {
            present(title: "zimZip",
                    message: "Received an unrecognized quick-action request.")
            return
        }

        let names = job.files.map(\.lastPathComponent).joined(separator: ", ")
        switch job.kind {
        case .extractHere:
            present(title: "Quick action received",
                    message: "Extract Here for: \(names). The extract pipeline arrives in Milestone 2.")
        case .extractTo:
            present(title: "Quick action received",
                    message: "Extract to… for: \(names). The extract dialog arrives in Milestone 2.")
        case .addToArchive:
            present(title: "Quick action received",
                    message: "Add to Archive for: \(names). The add-to-archive pipeline arrives in Milestone 2.")
        case .openArchive:
            present(title: "Explore Archive",
                    message: "Open \(names). The explorer window arrives in Milestone 2.")
        case .inspectPackage:
            present(title: "Inspect Package",
                    message: "Inspect \(names). The package browser arrives in Milestone 3.")
        case .clonePackage:
            clonePackage(files: job.files)
            return
        }

        // §1.7: auto-quit only when zimZip was cold-launched to perform a
        // transient job; a warm launch keeps running.
        if job.transient && wasColdLaunched {
            pendingTransientQuit = true
        }
    }

    // §1.9: cloning always asks where the .zimpkg project folder is stored,
    // whether the job came from a Finder service or the welcome window.
    private func clonePackage(files: [URL]) {
        guard let pkg = files.first else {
            present(title: "Clone Package", message: "No package was selected to clone.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        guard let destination = PackageProjectFlow.askCloneDestination(for: pkg) else { return }
        present(title: "Clone Package",
                message: "Clone \(pkg.lastPathComponent) into \(destination.path). Package cloning arrives in Milestone 3.")
    }

    // NSAlert (rather than a SwiftUI .alert) so the confirmation shows
    // regardless of window state — a service invocation may arrive with
    // no key window, or with state-restored windows off-screen.
    private func present(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
        if pendingTransientQuit {
            pendingTransientQuit = false
            NSApp.terminate(nil)
        }
    }
}
