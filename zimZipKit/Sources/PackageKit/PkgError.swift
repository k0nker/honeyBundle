import Foundation

/// Errors surfaced by the package inspection stack (§1.9).
public enum PkgError: LocalizedError {
    /// `pkgutil` failed to expand the package.
    case expandFailed(String)
    /// The expanded directory does not look like a package.
    case invalidLayout(String)
    /// A Bom file could not be read or parsed.
    case bomFailed(String)
    /// Distribution XML could not be parsed.
    case distributionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .expandFailed(let message):
            return "Could not expand the package: \(message)"
        case .invalidLayout(let message):
            return message
        case .bomFailed(let message):
            return "Could not read the package file list: \(message)"
        case .distributionFailed(let message):
            return "Could not read the distribution document: \(message)"
        }
    }
}