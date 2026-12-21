import Foundation
import SharedSettings
import ToolRegistry

/// Owns the unified tool search path: the one ordered directory list that
/// drives BOTH tool discovery (`ToolSearchPath`, read by every
/// `ToolRegistry`) and the `PATH` handed to spawned tool processes
/// (Apple bsdtar shells out to `zstd` through PATH, for example).
///
/// The persisted list (`settings.toolSearchPath`) is the source of truth
/// once configured. On first launch the manager seeds it from a discovery
/// scan: the entries of the legacy `settings.extraSearchDirectories`
/// first (they used to be searched before everything else), then the
/// directories of every tool found by the built-in default search, then
/// the system baseline.
@MainActor
enum ToolPathManager {

    /// Directories currently in effect — the Settings UI's starting point.
    private(set) static var currentDirectories: [String] = ToolRegistry.defaultExtraDirectories

    /// System locations that anchor the seed even when nothing was found
    /// in them during the discovery scan.
    nonisolated private static let systemBaseline = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    /// Apply the persisted tool search path (called at launch).
    static func configureAtLaunch() {
        let settings = ZimZipSettings()
        if let configured = settings.toolSearchPath {
            apply(configured)
            return
        }
        // First run: provisionally apply the built-in defaults so tools
        // spawned before the seed scan finishes still get a sane PATH,
        // then seed from a discovery scan and re-apply.
        apply(ToolRegistry.defaultExtraDirectories)
        let legacyExtras = settings.extraSearchDirectories
        Task.detached(priority: .userInitiated) {
            let seed = Self.computeSeed(legacyExtras: legacyExtras)
            await MainActor.run {
                var persisted = ZimZipSettings()
                persisted.toolSearchPath = seed
                persisted.toolSearchPath = seed
                apply(seed)
            }
        }
    }

    /// Push `directories` to the process environment — spawned tools
    /// inherit it as their `PATH` — and to `ToolSearchPath`, so bare
    /// `ToolRegistry()` constructions discover tools in the same order.
    static func apply(_ directories: [String]) {
        currentDirectories = directories
        ToolSearchPath.setConfigured(directories)
        setenv("PATH", directories.joined(separator: ":"), 1)
    }

    /// Discovery-based seed for the first run (and "Reset to defaults"):
    /// the legacy extra directories first (they used to be searched
    /// before everything else), then the directory of every tool found
    /// by the built-in default search (catalog order), then the system
    /// baseline — deduped, first occurrence wins.
    ///
    /// Runs an exact-list scan so the result never depends on the
    /// currently configured path. Nonisolated so reset/seed scans can run
    /// off the main actor (each `locate` spawns a version probe).
    nonisolated static func computeSeed(legacyExtras: [String]) -> [String] {
        let registry = ToolRegistry(
            searchDirectories: ToolRegistry.defaultExtraDirectories)
        var seed: [String] = []
        func add(_ dir: String) {
            let normalized = (dir as NSString).standardizingPath
            if !seed.contains(normalized) { seed.append(normalized) }
        }
        for dir in legacyExtras { add(dir) }
        for descriptor in ToolCatalog.all {
            if let path = registry.locate(descriptor)?.path {
                add((path as NSString).deletingLastPathComponent)
            }
        }
        for dir in systemBaseline { add(dir) }
        return seed
    }
}