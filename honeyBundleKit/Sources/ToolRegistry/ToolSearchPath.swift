import Foundation
import Synchronization

/// Process-wide directory list honeyBundle searches for tool binaries — and
/// that the app hands to spawned tools as their `PATH`.
///
/// The app sets this once at launch (from the persisted
/// `settings.toolSearchPath`) and updates it whenever the user edits the
/// list in Settings → Tools. When it has never been configured,
/// `ToolRegistry` falls back to `ToolRegistry.defaultExtraDirectories`.
///
/// Lives in the ToolRegistry target so `ToolRegistry` itself can read it
/// without depending on SharedSettings; the app layer is responsible for
/// keeping this value in sync with the persisted setting.
public enum ToolSearchPath {
    private static let storage = Mutex<[String]?>(nil)

    /// The configured list, or `nil` when it was never set.
    public static var configured: [String]? {
        storage.withLock { $0 }
    }

    /// Records the configured list. Passing `nil` restores the "never
    /// configured" state, which makes `ToolRegistry` use its built-in
    /// default search order.
    public static func setConfigured(_ directories: [String]?) {
        storage.withLock { $0 = directories }
    }
}