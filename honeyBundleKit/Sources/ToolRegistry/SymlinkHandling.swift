import Foundation

// MARK: - Symlink policy

/// What honeyBundle does with a symlink it finds in a local source tree while
/// building an archive. Broken symlinks are always skipped regardless of
/// policy — there is nothing to retain, pull in, or remove.
public enum SymlinkPolicy: String, Sendable, CaseIterable, Codable {
    /// Leave the link out of the archive entirely.
    case remove
    /// Store a placeholder text file named after the link with the
    /// `retainedFileSuffix` appended, recording the destination the
    /// link pointed at, without following it.
    case retainAsFile
    /// Store the link itself, so the archive holds a symbolic link
    /// with the same destination string as the source.
    case keepAsSymlink
    /// Resolve the link and store the real file or folder contents.
    case pullIn

    public var displayName: String {
        switch self {
        case .remove: return "Remove"
        case .retainAsFile: return "Retain as standard file"
        case .keepAsSymlink: return "Keep as symlink"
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

    /// `fileCount` adjusted for what the archive will actually hold
    /// under `policies`: broken links and `.remove` links drop out,
    /// `.retainAsFile` and `.keepAsSymlink` keep one entry per link,
    /// and `.pullIn` directory links expand to the target's contents.
    /// Pass the policies handed to the writer; `nil` keeps the raw count.
    public func archivedFileCount(policies: [String: SymlinkPolicy]?,
                                  defaultPolicy: SymlinkPolicy = .retainAsFile)
        -> Int {
        SymlinkScanner.archivedFileCount(fileCount: fileCount,
                                         symlinks: symlinks,
                                         policies: policies,
                                         defaultPolicy: defaultPolicy)
    }
}

/// One entry in a source tree, relative to the scanned root.
/// `relativePath` is empty for the root itself.
public struct SourceTreeEntry: Sendable {
    public let relativePath: String
    public let isDirectory: Bool
    /// File size in bytes, or -1 for directories and symlinks.
    public let size: Int64
    public let modified: Date

    public init(relativePath: String,
                isDirectory: Bool,
                size: Int64,
                modified: Date) {
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
    }
}

/// One unified pre-create walk of a single source tree: the preview
/// entries a tree renderer needs, every symlink found, and the file
/// count used as the progress denominator — all from one `opendir` pass.
public struct SourceTreeScan: Sendable {
    public let entries: [SourceTreeEntry]
    public let symlinks: [DiscoveredSymlink]
    public let fileCount: Int

    public var liveSymlinks: [DiscoveredSymlink] {
        symlinks.filter { !$0.isBroken }
    }

    public init(entries: [SourceTreeEntry],
                symlinks: [DiscoveredSymlink],
                fileCount: Int) {
        self.entries = entries
        self.symlinks = symlinks
        self.fileCount = fileCount
    }

    /// See `SymlinkScanResult.archivedFileCount(policies:defaultPolicy:)`.
    public func archivedFileCount(policies: [String: SymlinkPolicy]?,
                                  defaultPolicy: SymlinkPolicy = .retainAsFile)
        -> Int {
        SymlinkScanner.archivedFileCount(fileCount: fileCount,
                                         symlinks: symlinks,
                                         policies: policies,
                                         defaultPolicy: defaultPolicy)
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
        // Per-run visited sets of resolved directory paths. Link
        // descents are guarded so a directory reached through several
        // links is descended once; real directories get their own set
        // so a link descent cannot pre-empt the real walk (which is
        // the one that counts the directory's files). A separate set
        // de-duplicates links discovered through more than one path.
        var visited: Set<String> = []
        var realVisited: Set<String> = []
        var seenLinks: Set<String> = []
        for source in sources {
            try scanItem(url: source,
                         symlinks: &symlinks,
                         fileCount: &fileCount,
                         visited: &visited,
                         realVisited: &realVisited,
                         seenLinks: &seenLinks,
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
                                 visited: inout Set<String>,
                                 realVisited: inout Set<String>,
                                 seenLinks: inout Set<String>,
                                 shouldCancel: (@Sendable () -> Bool)?,
                                 descendOnly: Bool = false) throws {
        if shouldCancel?() == true { throw CancellationError() }

        let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            .isSymbolicLink) ?? false
        if isSymlink {
            // The same link can be reached through a real directory
            // and through a link descent; record it once. Key on the
            // resolved parent plus the link's name, not the resolved
            // target: two links can point at the same directory.
            let key = resolvedPath(url.deletingLastPathComponent())
                + "/" + url.lastPathComponent
            guard !seenLinks.contains(key) else { return }
            seenLinks.insert(key)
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
            // Descend so nested links are discovered too. Contents
            // reached through the link count only links: real files
            // under a link are not what the archive tool will process
            // unless the link is pulled in.
            if isDirectory {
                let real = resolvedPath(targetURL)
                guard !visited.contains(real) else { return }
                visited.insert(real)
                try scanDirectory(url: targetURL,
                                  symlinks: &symlinks,
                                  fileCount: &fileCount,
                                  visited: &visited,
                                  realVisited: &realVisited,
                                  seenLinks: &seenLinks,
                                  shouldCancel: shouldCancel,
                                  descendOnly: true)
            }
            return
        }

        if isDirectoryURL(url) {
            // Real directories are walked once even when reached
            // through a link descent (which does not mark them), so
            // the real walk still counts their files.
            if !descendOnly {
                let real = resolvedPath(url)
                guard !realVisited.contains(real) else { return }
                realVisited.insert(real)
            }
            try scanDirectory(url: url,
                              symlinks: &symlinks,
                              fileCount: &fileCount,
                              visited: &visited,
                              realVisited: &realVisited,
                              seenLinks: &seenLinks,
                              shouldCancel: shouldCancel,
                              descendOnly: descendOnly)
        } else if !descendOnly {
            fileCount += 1
        }
    }

    private static func scanDirectory(url: URL,
                                      symlinks: inout [DiscoveredSymlink],
                                      fileCount: inout Int,
                                      visited: inout Set<String>,
                                      realVisited: inout Set<String>,
                                      seenLinks: inout Set<String>,
                                      shouldCancel: (@Sendable () -> Bool)?,
                                      descendOnly: Bool = false) throws {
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
                         visited: &visited,
                         realVisited: &realVisited,
                         seenLinks: &seenLinks,
                         shouldCancel: shouldCancel,
                         descendOnly: descendOnly)
        }
    }

    /// `fileCount` adjusted for what the archive will actually hold
    /// under the given policies. Broken links drop out only when a
    /// policy dictionary is present (staging drops them; the no-policy
    /// fast path leaves the raw count alone). `.remove` subtracts one,
    /// `.retainAsFile` and `.keepAsSymlink` keep the link's single
    /// entry, and `.pullIn` directory links replace their single
    /// entry with the target's non-directory entries, counted once
    /// per distinct target.
    public static func archivedFileCount(fileCount: Int,
                                         symlinks: [DiscoveredSymlink],
                                         policies: [String: SymlinkPolicy]?,
                                         defaultPolicy: SymlinkPolicy = .retainAsFile)
        -> Int {
        var count = fileCount
        var visited: Set<String> = []
        for link in symlinks {
            if link.isBroken {
                if policies != nil { count -= 1 }
                continue
            }
            let policy = policies?[link.path] ?? defaultPolicy
            switch policy {
            case .remove:
                count -= 1
            case .retainAsFile, .keepAsSymlink:
                break
            case .pullIn:
                guard link.resolvesToDirectory else { break }
                let target = targetURL(of: link,
                                       from: URL(fileURLWithPath: link.path))
                let real = resolvedPath(target)
                guard !visited.contains(real) else {
                    // Second pull-in of the same directory: staging
                    // skips it, so the link contributes nothing.
                    count -= 1
                    continue
                }
                visited.insert(real)
                count += countArchivedEntries(in: target,
                                              policies: policies,
                                              defaultPolicy: defaultPolicy,
                                              visited: &visited) - 1
            }
        }
        return max(0, count)
    }

    /// Non-directory entries in `url`'s tree, applying the same policy
    /// rules as `archivedFileCount` to nested links. `visited` holds
    /// resolved directory paths already counted, so a directory reached
    /// through several links counts once.
    private static func countArchivedEntries(in url: URL,
                                             policies: [String: SymlinkPolicy]?,
                                             defaultPolicy: SymlinkPolicy,
                                             visited: inout Set<String>) -> Int {
        guard let handle = opendir(url.path) else { return 0 }
        defer { closedir(handle) }
        var count = 0
        while let entry = readdir(handle) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            let child = url.appendingPathComponent(name)
            let isSymlink = (try? child.resourceValues(
                forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if isSymlink, let link = discoveredSymlink(at: child) {
                if link.isBroken { continue }
                let policy = policies?[child.path] ?? defaultPolicy
                switch policy {
                case .remove:
                    break
                case .retainAsFile, .keepAsSymlink:
                    count += 1
                case .pullIn:
                    if link.resolvesToDirectory {
                        let target = targetURL(of: link, from: child)
                        let real = resolvedPath(target)
                        if !visited.contains(real) {
                            visited.insert(real)
                            count += countArchivedEntries(
                                in: target, policies: policies,
                                defaultPolicy: defaultPolicy,
                                visited: &visited)
                        }
                    } else {
                        count += 1
                    }
                }
                continue
            }
            if isDirectoryURL(child) {
                let real = resolvedPath(child)
                if !visited.contains(real) {
                    visited.insert(real)
                    count += countArchivedEntries(
                        in: child, policies: policies,
                        defaultPolicy: defaultPolicy, visited: &visited)
                }
            } else {
                count += 1
            }
        }
        return count
    }

    /// Unified single-source walk: preview entries, symlink discovery, and
    /// file count in one pass. Entries are recorded only for paths reached
    /// through real directories — a symlink previews as one plain entry
    /// and its target is descended for discovery only, so nested links
    /// surface without expanding the link inline. The `visited` set guards
    /// symlink descents against ancestor loops.
    public static func scanSingle(source: URL,
                                  shouldCancel: (@Sendable () -> Bool)? = nil)
        throws -> SourceTreeScan {
        // Serialize scans so the walkCount instrumentation in
        // scanSingleCounting observes exactly one walk per call even
        // when tests run in parallel.
        scanLock.lock()
        defer { scanLock.unlock() }
        walkCountLock.lock(); walkCount += 1; walkCountLock.unlock()
        var entries: [SourceTreeEntry] = []
        var symlinks: [DiscoveredSymlink] = []
        var fileCount = 0
        var visited: Set<String> = []
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path,
                                     isDirectory: &isDirectory) else {
            return SourceTreeScan(entries: entries, symlinks: symlinks,
                                  fileCount: fileCount)
        }
        let values = try? source.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey,
                      .isSymbolicLinkKey, .isDirectoryKey])
        let modified = values?.contentModificationDate ?? Date()
        if values?.isSymbolicLink ?? false {
            entries.append(SourceTreeEntry(relativePath: "",
                                           isDirectory: false,
                                           size: -1, modified: modified))
            if let link = discoveredSymlink(at: source) {
                symlinks.append(link)
                fileCount += 1
                if link.resolvesToDirectory {
                    let target = targetURL(of: link, from: source)
                    let real = resolvedPath(target)
                    guard !visited.contains(real) else { return SourceTreeScan(
                        entries: entries, symlinks: symlinks,
                        fileCount: fileCount) }
                    visited.insert(real)
                    try walkDirectory(url: target,
                                      relativeBase: "",
                                      descendOnly: true,
                                      entries: &entries,
                                      symlinks: &symlinks,
                                      fileCount: &fileCount,
                                      visited: &visited,
                                      shouldCancel: shouldCancel)
                }
            }
            return SourceTreeScan(entries: entries, symlinks: symlinks,
                                  fileCount: fileCount)
        }
        if isDirectory.boolValue {
            entries.append(SourceTreeEntry(relativePath: "",
                                           isDirectory: true,
                                           size: -1, modified: modified))
            try walkDirectory(url: source,
                              relativeBase: "",
                              descendOnly: false,
                              entries: &entries,
                              symlinks: &symlinks,
                              fileCount: &fileCount,
                              visited: &visited,
                              shouldCancel: shouldCancel)
        } else {
            entries.append(SourceTreeEntry(
                relativePath: "", isDirectory: false,
                size: Int64(values?.fileSize ?? -1), modified: modified))
            fileCount += 1
        }
        return SourceTreeScan(entries: entries, symlinks: symlinks,
                              fileCount: fileCount)
    }

    /// Number of `scanSingle` calls since the last reset — test
    /// instrumentation for the "one walk per source" acceptance check.
    nonisolated(unsafe) public static var walkCount: Int = 0
    private static let walkCountLock = NSLock()
    private static let scanLock = NSRecursiveLock()
    public static func resetWalkCount() {
        walkCountLock.lock(); walkCount = 0; walkCountLock.unlock()
    }

    /// Runs `scanSingle` and returns the walk count observed for this
    /// call alone, holding `scanLock` across the reset, scan, and read
    /// so parallel scan tests cannot interleave.
    public static func scanSingleCounting(source: URL)
        throws -> (SourceTreeScan, Int) {
        scanLock.lock()
        defer { scanLock.unlock() }
        resetWalkCount()
        let result = try scanSingle(source: source)
        walkCountLock.lock()
        defer { walkCountLock.unlock() }
        return (result, walkCount)
    }

    private static func discoveredSymlink(at url: URL) -> DiscoveredSymlink? {
        let destination = (try? FileManager.default
            .destinationOfSymbolicLink(atPath: url.path)) ?? ""
        guard !destination.isEmpty else { return nil }
        return DiscoveredSymlink(path: url.path,
                                 destination: destination,
                                 resolvesToDirectory: isDirectoryURL(
                                     targetURL(ofDestination: destination,
                                               from: url)),
                                 isBroken: !FileManager.default.fileExists(
                                     atPath: targetURL(ofDestination: destination,
                                                       from: url).path))
    }

    private static func targetURL(ofDestination destination: String,
                                  from url: URL) -> URL {
        if (destination as NSString).isAbsolutePath {
            return URL(fileURLWithPath: destination)
        }
        return URL(fileURLWithPath: url.deletingLastPathComponent().path)
            .appendingPathComponent(destination)
    }

    private static func targetURL(of link: DiscoveredSymlink,
                                  from url: URL) -> URL {
        targetURL(ofDestination: link.destination, from: url)
    }

    private static func walkDirectory(url: URL,
                                      relativeBase: String,
                                      descendOnly: Bool,
                                      entries: inout [SourceTreeEntry],
                                      symlinks: inout [DiscoveredSymlink],
                                      fileCount: inout Int,
                                      visited: inout Set<String>,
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
            if shouldCancel?() == true { throw CancellationError() }
            let child = url.appendingPathComponent(name)
            let relative = relativeBase.isEmpty ? name
                : relativeBase + "/" + name
            let values = try? child.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey,
                .contentModificationDateKey])
            let modified = values?.contentModificationDate ?? Date()
            if values?.isSymbolicLink ?? false {
                if let link = discoveredSymlink(at: child) {
                    // A link reached through another link's descent is
                    // discovered again; record each link path once.
                    if !symlinks.contains(where: { $0.path == link.path }) {
                        symlinks.append(link)
                        fileCount += 1
                    }
                    if !descendOnly {
                        entries.append(SourceTreeEntry(
                            relativePath: relative, isDirectory: false,
                            size: -1, modified: modified))
                    }
                    if link.resolvesToDirectory {
                        let real = resolvedPath(targetURL(of: link, from: child))
                        guard !visited.contains(real) else { continue }
                        visited.insert(real)
                        try walkDirectory(url: targetURL(of: link, from: child),
                                          relativeBase: relative,
                                          descendOnly: true,
                                          entries: &entries,
                                          symlinks: &symlinks,
                                          fileCount: &fileCount,
                                          visited: &visited,
                                          shouldCancel: shouldCancel)
                    }
                }
                continue
            }
            if values?.isDirectory ?? false {
                if !descendOnly {
                    entries.append(SourceTreeEntry(
                        relativePath: relative, isDirectory: true,
                        size: -1, modified: modified))
                }
                try walkDirectory(url: child,
                                  relativeBase: relative,
                                  descendOnly: descendOnly,
                                  entries: &entries,
                                  symlinks: &symlinks,
                                  fileCount: &fileCount,
                                  visited: &visited,
                                  shouldCancel: shouldCancel)
            } else if !descendOnly {
                entries.append(SourceTreeEntry(
                    relativePath: relative, isDirectory: false,
                    size: Int64(values?.fileSize ?? -1),
                    modified: modified))
                fileCount += 1
            }
        }
    }
}

// MARK: - Policy-aware staging copy

/// Copies a source tree into staging while honoring per-symlink policies:
/// broken links are skipped, `.remove` links are left out, `.retainAsFile`
/// links become `<name>_symlink` text placeholder files recording the
/// link's destination, `.keepAsSymlink` links are recreated as real
/// symlinks with the same destination string, and `.pullIn` links are
/// replaced by the real file or folder contents. A pulled-in directory
/// is descended once per copy run; a link whose target was already
/// pulled in (a cycle, or a second link into the same folder) is
/// skipped.
enum StagingCopy {

    static func copy(source: URL,
                     destination: URL,
                     policies: [String: SymlinkPolicy],
                     visited: inout Set<String>) throws {
        let fileManager = FileManager.default
        let isSymlink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey])
            .isSymbolicLink) ?? false
        if isSymlink {
            try copySymlink(source: source,
                            destination: destination,
                            policies: policies,
                            visited: &visited)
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
                     visited: &visited)
        }
    }

    private static func copySymlink(source: URL,
                                    destination: URL,
                                    policies: [String: SymlinkPolicy],
                                    visited: inout Set<String>) throws {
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
            let note = "This was a symbolic link to: \(destinationString)\n"
            guard fileManager.createFile(atPath: placeholder.path,
                                         contents: Data(note.utf8)) else {
                throw ArchiveWriteError.failed(
                    "could not create the placeholder for the symlink "
                    + "'\(source.lastPathComponent)'.")
            }
        case .keepAsSymlink:
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            guard symlink(destinationString, destination.path) == 0 else {
                throw ArchiveWriteError.failed(
                    "could not keep the symlink '\(source.lastPathComponent)'.")
            }
        case .pullIn:
            let isDirectory = isDirectoryURL(targetURL)
            if isDirectory {
                let real = (targetURL as NSURL).resolvingSymlinksInPath?.path ?? targetURL.path
                guard !visited.contains(real) else { return }
                visited.insert(real)
                try copy(source: targetURL,
                         destination: destination,
                         policies: policies,
                         visited: &visited)
            } else {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: targetURL, to: destination)
            }
        }
    }
}