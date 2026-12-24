import Foundation
import SharedSettings
import ToolRegistry

/// Owns the unified tool search path: the one ordered directory list that
/// drives BOTH tool discovery (`ToolSearchPath`, read by every
/// `ToolRegistry`) and the `PATH` handed to spawned tool processes
/// (Apple bsdtar shells out to `zstd` through PATH, for example).
///
/// The persisted list (`settings.toolSearchPath`) is the source of truth
/// once configured. On first launch the manager seeds it with the built-in
/// default search order (`ToolRegistry.defaultExtraDirectories`), keeping
/// the entries of the legacy `settings.extraSearchDirectories` first (they
/// used to be searched before everything else).
@MainActor
enum ToolPathManager {

    /// Directories currently in effect — the Settings UI's starting point.
    private(set) static var currentDirectories: [String] = ToolRegistry.defaultExtraDirectories

    /// Apply the persisted tool search path (called at launch).
    static func configureAtLaunch() {
        var settings = HoneyBundleSettings()
        if let configured = settings.toolSearchPath {
            apply(configured)
            return
        }
        // First run: the built-in default search order IS the default
        // list — the full set (Homebrew, MacPorts, system locations),
        // not just the directories where tools happened to be found at
        // first launch. Legacy extra directories keep their historical
        // position at the top of the list.
        var seed = settings.extraSearchDirectories
        for dir in ToolRegistry.defaultExtraDirectories where !seed.contains(dir) {
            seed.append(dir)
        }
        settings.toolSearchPath = seed
        apply(seed)
    }

    /// Push `directories` to the process environment — spawned tools
    /// inherit it as their `PATH` — and to `ToolSearchPath`, so bare
    /// `ToolRegistry()` constructions discover tools in the same order.
    static func apply(_ directories: [String]) {
        currentDirectories = directories
        ToolSearchPath.setConfigured(directories)
        setenv("PATH", directories.joined(separator: ":"), 1)
    }

}