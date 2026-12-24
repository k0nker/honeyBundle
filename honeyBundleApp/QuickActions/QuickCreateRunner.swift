import AppKit
import ArchiveKit
import SharedSettings
import SwiftUI
import ToolRegistry

// MARK: - Quick Archive defaults
//
// Resolution layer for "honeyBundle: Quick Create Archive": turns the
// Settings → Quick Archive values (format rawValue, tool id, folder
// bookmark, options blob) into a concrete run plan. Lives in the app
// layer because it needs ToolRegistry, which SharedSettings must not
// depend on. Passwords are never part of a Quick Archive run — the
// stored blob is written with `password` stripped, and loading drops it
// again as a belt-and-braces measure.

@MainActor
enum QuickArchiveDefaults {
    /// Formats offered in Settings → Quick Archive and honored at run
    /// time: exactly the create ids the ArchiveWriter supports from
    /// scratch (the welcome window's create sheet vocabulary), mapped to
    /// their ArchiveFormat.
    static let formats: [ArchiveFormat] = [
        "7z", "zip", "tar", "targz", "tarbz2", "tarxz", "tarzst",
        "iso", "aar", "wim", "squashfs", "cpio", "ar",
    ].compactMap { WelcomeModel.archiveFormat(forCreateID: $0) }

    /// The stored format, falling back to zip when unset or stale.
    static func resolvedFormat() -> ArchiveFormat {
        formats.first { $0.rawValue == HoneyBundleSettings().quickArchiveFormat } ?? .zip
    }

    /// The tool to run with: the stored id when it is still installed and
    /// still offered for the format, otherwise the first installed tool in
    /// the FormatToolSupport preference order (the "best installed"
    /// meaning of an empty stored id).
    static func resolvedToolID(for format: ArchiveFormat) -> String? {
        let settings = HoneyBundleSettings()
        // Existence-only scan: version probes spawn a subprocess per tool
        // and would stall the Settings pane's refresh loop.
        let installedIDs = ToolRegistry().installedToolIDs()
        let offered = FormatToolSupport.tools(for: format)
        let saved = settings.quickArchiveTool
        if !saved.isEmpty,
           installedIDs.contains(saved),
           offered.contains(where: { $0.id == saved }) {
            return saved
        }
        return offered.first(where: { installedIDs.contains($0.id) })?.id
    }

    /// The folder the finished archive lands in: the user's chosen folder
    /// when set, otherwise ~/Documents (HoneyBundleSettings fallback chain).
    static func resolvedFolder() -> URL {
        let settings = HoneyBundleSettings()
        return settings.quickArchiveFolder ?? settings.defaultQuickArchiveFolder
    }

    /// Decodes the stored options blob. A corrupt or missing blob yields
    /// tool defaults. The password never survives a round trip.
    static func loadOptions() -> OperationOptions {
        guard let data = HoneyBundleSettings().quickArchiveOptionsData,
              let decoded = try? JSONDecoder().decode(OperationOptions.self, from: data)
        else {
            return OperationOptions()
        }
        var options = decoded
        options.password = nil
        return options
    }

    /// Persists the options blob, writing a copy with `password` stripped
    /// so no secret can ever reach UserDefaults.
    static func saveOptions(_ options: OperationOptions) {
        var sanitized = options
        sanitized.password = nil
        if let data = try? JSONEncoder().encode(sanitized) {
            var settings = HoneyBundleSettings()
            settings.quickArchiveOptionsData = data
        }
    }

    /// Prefilled destination inside `folder`, mirroring the welcome
    /// window's create-sheet naming (S.1): a single selection keeps its
    /// file name (with the format extension appended when missing),
    /// multiple selections get "NewArchive". An existing file renumbers
    /// ("Name 2.ext", "Name 3.ext", …) instead of prompting.
    static func destinationURL(for files: [URL],
                               format: ArchiveFormat,
                               in folder: URL) -> URL {
        let ext = format.fileExtensions.first ?? format.rawValue
        var name: String
        if files.count == 1 {
            let base = files[0].lastPathComponent
            name = base.hasSuffix(".\(ext)") ? base : base + ".\(ext)"
        } else {
            name = "NewArchive.\(ext)"
        }
        var destination = folder.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension
        var counter = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(stem) \(counter).\(ext)")
            counter += 1
        }
        return destination
    }
}

// MARK: - Quick-create progress window
//
// The small sibling of the extraction window: hosts the shared progress
// panel driven by a `CreateProgressModel` (determinate once the pre-create
// scan supplies a total; indeterminate while a tool reports nothing) and
// cancels the run when the user closes it.

@MainActor
final class QuickCreateWindowManager {
    static let shared = QuickCreateWindowManager()

    private var window: NSWindow?

    private init() {}

    func open(cancel: CancelFlag,
              progress: CreateProgressModel,
              startedAt: Date) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Closing the old window cancels its run via the delegate.
        window?.close()

        // Squarer than the old fixed 460×170 strip: the panel carries a
        // filename line and a counter row between the bar and the buttons,
        // and reads better near-square when the bar is indeterminate.
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        newWindow.title = "Compressing"
        newWindow.isReleasedWhenClosed = false
        newWindow.identifier = NSUserInterfaceItemIdentifier("honeybundle.quickcreate")
        newWindow.center()

        let delegate = QuickCreateWindowCloseDelegate { [weak self] in
            if let self, self.window === newWindow {
                self.window = nil
            }
            cancel.cancel()
        }
        newWindow.delegate = delegate
        newWindow.contentView = NSHostingView(
            rootView: QuickCreateProgressContent(progressModel: progress,
                                                 startedAt: startedAt,
                                                 onCancel: { cancel.cancel() }))

        window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }
}

/// Hosts the shared progress panel. The model is `@Observable`, so the
/// bar, filename, and counter update live without any plumbing.
private struct QuickCreateProgressContent: View {
    let progressModel: CreateProgressModel
    let startedAt: Date
    let onCancel: () -> Void

    var body: some View {
        OperationProgressView(
            title: "Compressing…",
            percent: progressModel.percent,
            currentFile: progressModel.currentFile,
            filesDone: progressModel.filesDone,
            startedAt: startedAt,
            onCancel: onCancel)
            .padding(20)
    }
}

/// Cancels the in-flight run when the window closes — including the user
/// closing it mid-compression.
private final class QuickCreateWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}