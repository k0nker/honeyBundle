import AppKit
import UniformTypeIdentifiers

// Shared .pkg-domain entry flows (architecture §1.9), used by the welcome
// window and by quick-action/service jobs so both paths behave identically.
@MainActor
enum PackageProjectFlow {
    static let packageType: UTType =
        UTType("com.apple.installer-package-archive") ?? .package
    static let projectType: UTType =
        UTType("com.k0nker.honeybundle.package-project") ?? .package

    /// Ask the user to pick an existing .pkg to work on.
    static func pickPackage(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [packageType]
        panel.message = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// §1.9: cloning always asks where the .honeypkg project folder should be
    /// stored. Returns the intended bundle path (not yet created — project
    /// creation arrives in Milestone 5).
    static func askCloneDestination(for pkg: URL) -> URL? {
        let projectName = pkg.deletingPathExtension().lastPathComponent + ".honeypkg"
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where to create the \(projectName) project."
        guard panel.runModal() == .OK, let directory = panel.url else { return nil }
        return directory.appendingPathComponent(projectName, isDirectory: true)
    }
}