import Foundation

/// What to do when the destination already contains a file with the same
/// name as one being extracted (7-Zip's overwrite modes).
public enum FileExistsMode: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    /// Ask the user per file (7-Zip default). CLI fallbacks approximate.
    case ask
    /// Overwrite existing files.
    case overwrite
    /// Skip existing files, extract everything else.
    case skip
    /// Rename incoming files so nothing is overwritten.
    case rename
}

/// A single extract operation: one archive into one resolved destination.
public struct ExtractRequest: Sendable {
    public var archiveURL: URL
    /// Fully resolved destination directory — the caller applies the
    /// location/layout settings (subfolder-named-after-archive etc.) before
    /// handing the request to the engine.
    public var destinationURL: URL
    public var existingFileMode: FileExistsMode
    public var password: String?
    /// bsdtar-only collision flags for tar-family extraction.
    public var keepOldFiles: Bool
    public var keepNewerFiles: Bool
    public var safeWrites: Bool
    /// Prefer macOS-native extraction paths (ditto for unencrypted
    /// `.zip`) so xattrs and resource forks survive. Defaults to true:
    /// extraction flags are not shown to the user, so metadata
    /// preservation is always on.
    public var preferMacMetadata: Bool

    public init(archiveURL: URL,
                destinationURL: URL,
                existingFileMode: FileExistsMode = .ask,
                password: String? = nil,
                keepOldFiles: Bool = false,
                keepNewerFiles: Bool = false,
                safeWrites: Bool = false,
                preferMacMetadata: Bool = true) {
        self.archiveURL = archiveURL
        self.destinationURL = destinationURL
        self.existingFileMode = existingFileMode
        self.password = password
        self.keepOldFiles = keepOldFiles
        self.keepNewerFiles = keepNewerFiles
        self.safeWrites = safeWrites
        self.preferMacMetadata = preferMacMetadata
    }
}

/// Progress updates streamed while an extraction runs.
public struct ExtractProgress: Sendable {
    /// Overall completion when the tool reports it (0...100), else nil.
    public var percent: Double?
    /// Name of the entry currently being extracted, if known.
    public var currentFile: String?
    /// Entries completed so far (approximate — some tools do not report).
    public var filesDone: Int
    /// The most recent raw output line, for the per-file log.
    public var logLine: String

    public init(percent: Double? = nil,
                currentFile: String? = nil,
                filesDone: Int = 0,
                logLine: String = "") {
        self.percent = percent
        self.currentFile = currentFile
        self.filesDone = filesDone
        self.logLine = logLine
    }
}

/// Outcome of a completed extraction.
public struct ExtractReport: Sendable {
    public var filesExtracted: Int
    public var destinationURL: URL
    /// Path of the binary that performed the extraction.
    public var toolPath: String

    public init(filesExtracted: Int, destinationURL: URL, toolPath: String) {
        self.filesExtracted = filesExtracted
        self.destinationURL = destinationURL
        self.toolPath = toolPath
    }
}

/// Errors raised by the extract pipeline.
public enum ExtractError: Error, LocalizedError {
    /// The user (or transient-job teardown) cancelled mid-extraction.
    case cancelled
    case unsupportedFormat(String)
    case missingTool(String)
    case toolFailed(tool: String, exitCode: Int32, message: String)
    case writeFailed(String)
    /// A multi-volume archive whose later volumes are not all present.
    case incompleteVolumeSet(archive: String, missing: [String])

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Extraction cancelled"
        case .unsupportedFormat(let name):
            return "Unsupported archive format: \(name)"
        case .missingTool(let format):
            return "No installed tool can extract \(format); the bundled "
                + "tool for the format is missing."
        case .toolFailed(let tool, let exitCode, let message):
            return "\(tool) failed (exit \(exitCode)): \(message)"
        case .writeFailed(let path):
            return "Could not write to \(path)"
        case .incompleteVolumeSet(let archive, let missing):
            return "“\(archive)” is split across multiple volumes, but "
                + "these volumes are missing: \(missing.joined(separator: ", ")). "
                + "Put all the volumes in the same folder and try again."
        }
    }

    /// True when the failure indicates the archive is encrypted and needs
    /// a password (missing password or wrong password). 7z prompts on
    /// stdout ("Enter password:") and reports wrong passwords as
    /// "Wrong password?" / "Headers Error".
    public var isPasswordRelated: Bool {
        switch self {
        case .toolFailed(_, _, let message):
            return Self.messageLooksPasswordRelated(message)
        default:
            return false
        }
    }

    /// Shared text-matching rule used by both the error type and the UI.
    public static func messageLooksPasswordRelated(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("enter password")
            || lower.contains("wrong password")
            || lower.contains("data error in encrypted file")
            || lower.contains("headers error")
    }
}