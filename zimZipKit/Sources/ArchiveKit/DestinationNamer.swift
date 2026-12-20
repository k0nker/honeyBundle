import Foundation

/// Chooses non-colliding destination folder names.
///
/// When an extraction target already exists and the user prefers to keep
/// both, the incoming folder gets a `_2`, `_3`, … suffix — the first number
/// that is free at the chosen location wins.
public enum DestinationNamer {
    /// Returns `url` when nothing occupies it, otherwise the first free
    /// `name_2`, `name_3`, … candidate in the same directory.
    ///
    /// `exists` is injectable so callers can treat names already claimed by
    /// an earlier pick in the same batch as occupied (the renamed folders do
    /// not exist on disk until extraction runs).
    public static func uniqueURL(for url: URL,
                                 exists: (URL) -> Bool = {
                                     FileManager.default.fileExists(atPath: $0.path)
                                 }) -> URL {
        guard exists(url) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.lastPathComponent
        var counter = 2
        while true {
            let candidate = directory.appendingPathComponent("\(base)_\(counter)")
            if !exists(candidate) { return candidate }
            counter += 1
        }
    }
}