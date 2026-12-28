import Foundation

/// One entry checked against disk (§4.3 missing-link detector).
public struct LinkCheck: Equatable, Sendable {
    public let mode: SourceMode
    public let path: String
    public let resolvedURL: URL
    public let exists: Bool

    public var isBroken: Bool { !exists }

    public init(mode: SourceMode, path: String, resolvedURL: URL, exists: Bool) {
        self.mode = mode
        self.path = path
        self.resolvedURL = resolvedURL
        self.exists = exists
    }
}

/// Resolves the three persisted path modes of §4.3 against a project.
///
/// `projectURL` is the `.honeypkg` bundle itself (a directory):
/// - `bundled` resolves inside the bundle, relative to its root.
/// - `relative` resolves against the bundle itself, so a path
///   escapes to a sibling via `..` (e.g. `../artifacts/Example.app`
///   points next to the project).
/// - `absolute` is the path exactly as stored.
public enum PathModeResolver {
    public static func resolve(mode: SourceMode, path: String, projectURL: URL) -> URL {
        switch mode {
        case .bundled:
            return append(projectURL, path)
        case .relative:
            return append(projectURL, path)
        case .absolute:
            return URL(fileURLWithPath: path)
        }
    }

    /// Checks whether the entry points at something on disk.
    /// Bundled entries are expected to exist too; a missing one is a
    /// broken link like any other.
    public static func check(mode: SourceMode, path: String, projectURL: URL,
                             fileManager: FileManager = .default) -> LinkCheck {
        let resolved = resolve(mode: mode, path: path, projectURL: projectURL)
        return LinkCheck(mode: mode, path: path, resolvedURL: resolved,
                         exists: fileManager.fileExists(atPath: resolved.path))
    }

    /// Checks every `(mode, path)` entry, preserving input order.
    public static func checkAll(_ entries: [(mode: SourceMode, path: String)],
                                projectURL: URL,
                                fileManager: FileManager = .default) -> [LinkCheck] {
        entries.map { check(mode: $0.mode, path: $0.path, projectURL: projectURL,
                            fileManager: fileManager) }
    }

    /// Checks every payload item and script of every component.
    public static func checkSchema(_ schema: HoneySchema, projectURL: URL,
                                   fileManager: FileManager = .default) -> [LinkCheck] {
        var entries: [(mode: SourceMode, path: String)] = []
        for component in schema.components {
            entries += component.payloadItems.map { (mode: $0.sourceMode, path: $0.path) }
            entries += component.scripts.map { (mode: $0.sourceMode, path: $0.path) }
        }
        return checkAll(entries, projectURL: projectURL, fileManager: fileManager)
    }

    public static func isAbsolutePath(_ path: String) -> Bool { path.hasPrefix("/") }

    /// A `relative`-mode path for `target` as seen from `base`: the
    /// remainder when the target sits under the base, otherwise `..`
    /// steps up from the base to the first common ancestor. Both URLs
       /// are standardized first so `..` in either input collapses.
    public static func relativePath(from target: URL, relativeTo base: URL) -> String {
        let targetParts = target.standardized.pathComponents
        let baseParts = base.standardized.pathComponents
        var shared = 0
        while shared < min(targetParts.count, baseParts.count),
              targetParts[shared] == baseParts[shared] {
            shared += 1
        }
        let ups = Array(repeating: "..", count: max(0, baseParts.count - shared))
        let downs = Array(targetParts.dropFirst(shared))
        let joined = (ups + downs).joined(separator: "/")
        return joined.isEmpty ? "." : joined
    }

    private static func append(_ base: URL, _ path: String) -> URL {
        var url = base
        for component in path.split(whereSeparator: { $0 == "/" }) {
            url = url.appendingPathComponent(String(component))
        }
        return url
    }
}
