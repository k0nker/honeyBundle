import AppKit
import PackageKit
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

    /// §4.2.1: the first question of a new project is its kind — flat
    /// (single component, `pkgbuild` alone) or distribution (product
    /// via `productbuild`). Returns nil when the user cancels.
    static func askKind() -> ProjectKind? {
        let alert = NSAlert()
        alert.messageText = "What type of package is this?"
        alert.informativeText = """
            Flat: a single component built by pkgbuild alone.
            Distribution: a product built by productbuild over one or
            more components, with a Distribution.xml.
            """
        alert.addButton(withTitle: "Flat")
        alert.addButton(withTitle: "Distribution")
        alert.addButton(withTitle: "Cancel")
        // NSModalResponse raw values: 1000 = first button, 1001 = second.
        switch alert.runModal().rawValue {
        case 1000: return .flat
        case 1001: return .distribution
        default: return nil
        }
    }

    /// §1.9: cloning always asks where the .honeypkg project folder should be
    /// stored. Returns the intended bundle path.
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