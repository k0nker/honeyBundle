import Foundation

// MARK: - Symlink policy

/// What zimZip does with a symlink it finds in a local source tree while
/// building an archive. Broken symlinks are always skipped regardless of
/// policy — there is nothing to retain, pull in, or remove.
public enum SymlinkPolicy: String, Sendable, CaseIterable, Codable {
    /// Leave the link out of the archive entirely.
    case remove
    /// Store an empty placeholder file named after the link with the
    /// `retainedFileSuffix` appended, so the archive records that the
    /// link existed without following it.
    case retainAsFile
    /// Resolve the link and store the real file or folder contents.
    case pullIn

    public var displayName: String {
        switch self {
        case .remove: return "Remove"
        case .retainAsFile: return "Retain as standard file"
        case .pullIn: return "Pull in as real file or folder"
        }
    }

    /// Appended to the link's name when the policy is `.retainAsFile`.
    public static let retainedFileSuffix = "_symlink"
}

// MARK: - Discovery

/// One symlink found in a source tree during a pre-create scan.
public struct DiscoveredSymlink: Sendable, Identifiable, Equatable {
    /// Absolute path of the link itself (as walked from the source).
    public let path: String
    /// The link's raw target, exactly as `readlink` returned it (may be
    /// relative to the link's directory).
    public let destination: String
    /// Whether the target exists and is a directory.
    public let resolvesToDirectory: Bool
    /// Whether the target no longer exists.
    public let isBroken: Bool

    public var id: String { path }

    public var displayName: String { (path as NSString).lastPathComponent }
    public var parentPath: String { (path as NSString).deletingLastPathComponent }

    public init(path: String,
                destination: String,
                resolvesToDirectory: Bool,
                isBroken: Bool) {
        self.path = path
        self.destination = destination
        self.resolvesToDirectory = resolvesToDirectory
        self.isBroken = isBroken
    }
}

/// Result of scanning source trees before an archive create.
public struct SymlinkScanResult: Sendable {
    /// Every symlink found, in walk order.
    public let symlinks: [DiscoveredSymlink]
    /// Total non-directory entries seen (files plus symlinks) — a good
    /// approximation of what the archive tool will process, used as the
    /// denominator for create progress.
    public let fileCount: Int

    /// Symlinks whose target still exists — the ones that need a decision.
    public var liveSymlinks: [DiscoveredSymlink] {
        symlinks.filter { !$0.isBroken }
    }

    public init(symlinks: [DiscoveredSymlink], fileCount: Int) {
        self.symlinks = symlinks
        self.fileCount = fileCount
    }
}

fileprivate func isDirectoryURL(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
}

// MARK: - Scanner

/// Walks local source trees to find symlinks and count files before an
/// archive is created. Directory walks use POSIX `opendir`/`readdir` so
/// AppleDouble `._*` sidecars are seen too; symlinked directories are
/// descended through (nested links get discovered as well), with a
/// recursion-stack guard so a link to an ancestor cannot loop forever.
public enum SymlinkScanner {

    public static func scan(sources: [URL],
                            shouldCancel: (@Sendable () -> Bool)? = nil) throws -> SymlinkScanResult {
        var symlinks: [DiscoveredSymlink] = []
        var fileCount = 0
        var walkStack: Set<String> = []
        for source in sources {
            try scanItem(url: source,
                         symlinks: &symlinks,
                         fileCount: &fileCount,
                         walkStack: &walkStack,
                         shouldCancel: shouldCancel)
        }
        return SymlinkScanResult(symlinks: symlinks, fileCount: fileCount)
    }

    private static func resolvedPath(_ url: URL) -> String {
        (url as NSURL).resolvingSymlinksInPath?.path ?? url.path
    }

    private static func scanItem(url: URL,
                                 symlinks: inout [DiscoveredSymlink],
                                 fileCount: inout Int,
                                 walkStack: inout Set<String>,
                                 shouldCancel: (@Sendable () -> Bool)?) throws {
        if shouldCancel?() == true { throw CancellationError() }

        let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            .isSymbolicLink) ?? false
        if isSymlink {
            let destination = (try? FileManager.default
                .destinationOfSymbolicLink(atPath: url.path)) ?? ""
            let targetURL: URL
            if (destination as NSString).isAbsolutePath {
                targetURL = URL(fileURLWithPath: destination)
            } else {
                targetURL = URL(fileURLWithPath: url.deletingLastPathComponent().path)
                    .appendingPathComponent(destination)
            }
            let targetExists = FileManager.default.fileExists(atPath: targetURL.path)
            let targetIsDirectory = isDirectoryURL(targetURL)
            let isDirectory = targetExists && targetIsDirectory
            symlinks.append(DiscoveredSymlink(path: url.path,
                                              destination: destination,
                                              resolvesToDirectory: isDirectory,
                                              isBroken: !targetExists))
            fileCount += 1
            // Descend so nested links are discovered too.
            if isDirectory {
                let real = resolvedPath(targetURL)
                guard !walkStack.contains(real) else { return }
                walkStack.insert(real)
                try scanDirectory(url: targetURL,
                                  symlinks: &symlinks,
                                  fileCount: &fileCount,
                                  walkStack: &walkStack,
                                  shouldCancel: shouldCancel)
                walkStack.remove(real)
            }
            return
        }

        if isDirectoryURL(url) {
            let real = resolvedPath(url)
            guard !walkStack.contains(real) else { return }
            walkStack.insert(real)
            try scanDirectory(url: url,
                              symlinks: &symlinks,
                              fileCount: &fileCount,
                              walkStack: &walkStack,
                              shouldCancel: shouldCancel)
            walkStack.remove(real)
        } else {
            fileCount += 1
        }
    }

    private static func scanDirectory(url: URL,
                                      symlinks: inout [DiscoveredSymlink],
                                      fileCount: inout Int,
                                      walkStack: inout Set<String>,
                                      shouldCancel: (@Sendable () -> Bool)?) throws {
        guard let handle = opendir(url.path) else { return }
        defer { closedir(handle) }
        while let entry = readdir(handle) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            let child = url.appendingPathComponent(name)
            try scanItem(url: child,
                         symlinks: &symlinks,
                         fileCount: &fileCount,
                         walkStack: &walkStack,
                         shouldCancel: shouldCancel)
        }
    }
}

// MARK: - Policy-aware staging copy

/// Copies a source tree into staging while honoring per-symlink policies:
/// broken links are skipped, `.remove` links are left out, `.retainAsFile`
/// links become empty `<name>_symlink` placeholder files, and `.pullIn`
/// links are replaced by the real file or folder contents. A link whose
/// target is an ancestor of the link itself (a cycle) is skipped.
enum StagingCopy {

    static func copy(source: URL,
                     destination: URL,
                     policies: [String: SymlinkPolicy],
                     cycleGuard: inout Set<String>) throws {
        let fileManager = FileManager.default
        let isSymlink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey])
            .isSymbolicLink) ?? false
        if isSymlink {
            try copySymlink(source: source,
                            destination: destination,
                            policies: policies,
                            cycleGuard: &cycleGuard)
            return
        }

        guard isDirectoryURL(source) else {
            try fileManager.copyItem(at: source, to: destination)
            return
        }

        try fileManager.createDirectory(at: destination,
                                        withIntermediateDirectories: true)
        guard let handle = opendir(source.path) else { return }
        defer { closedir(handle) }
        while let entry = readdir(handle) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            try copy(source: source.appendingPathComponent(name),
                     destination: destination.appendingPathComponent(name),
                     policies: policies,
                     cycleGuard: &cycleGuard)
        }
    }

    private static func copySymlink(source: URL,
                                    destination: URL,
                                    policies: [String: SymlinkPolicy],
                                    cycleGuard: inout Set<String>) throws {
        let fileManager = FileManager.default
        let destinationString = (try? fileManager
            .destinationOfSymbolicLink(atPath: source.path)) ?? ""
        guard !destinationString.isEmpty else { return }

        let targetURL: URL
        if (destinationString as NSString).isAbsolutePath {
            targetURL = URL(fileURLWithPath: destinationString)
        } else {
            targetURL = URL(fileURLWithPath: source.deletingLastPathComponent().path)
                .appendingPathComponent(destinationString)
        }
        // Broken link: nothing to archive.
        guard fileManager.fileExists(atPath: targetURL.path) else { return }

        let policy = policies[source.path] ?? .retainAsFile
        switch policy {
        case .remove:
            return
        case .retainAsFile:
            let placeholder = destination.deletingLastPathComponent()
                .appendingPathComponent(
                    source.lastPathComponent + SymlinkPolicy.retainedFileSuffix)
            try fileManager.createDirectory(at: placeholder.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            guard fileManager.createFile(atPath: placeholder.path, contents: nil) else {
                throw ArchiveWriteError.failed(
                    "could not create the placeholder for the symlink "
                    + "'\(source.lastPathComponent)'.")
            }
        case .pullIn:
            let isDirectory = isDirectoryURL(targetURL)
            if isDirectory {
                let real = (targetURL as NSURL).resolvingSymlinksInPath?.path ?? targetURL.path
                guard !cycleGuard.contains(real) else { return }
                cycleGuard.insert(real)
                try copy(source: targetURL,
                         destination: destination,
                         policies: policies,
                         cycleGuard: &cycleGuard)
                cycleGuard.remove(real)
            } else {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: targetURL, to: destination)
            }
        }
    }
}