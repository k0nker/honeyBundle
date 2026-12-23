import Foundation
import ArchiveKit

/// Expands a .pkg with Apple's `pkgutil --expand-full`, which lays out the
/// package on disk (payload contents decompressed) so it can be browsed
/// read-only. The caller owns the destination directory and is responsible
/// for removing it when done.
public struct PkgExpander {
    private let runner: any ProcessRunning

    public init(runner: any ProcessRunning = ProcessRunner()) {
        self.runner = runner
    }

    public func expand(pkgURL: URL, into destinationDirectory: URL) throws {
        let result = try runner.run(executable: "/usr/sbin/pkgutil",
                                    arguments: ["--expand-full",
                                                pkgURL.path,
                                                destinationDirectory.path],
                                    currentDirectory: nil,
                                    environment: nil,
                                    timeout: .seconds(600), standardInput: nil, shouldCancel: { false })
        guard result.succeeded else {
            throw PkgError.expandFailed(
                result.errorText.isEmpty
                    ? "pkgutil exited with code \(result.exitCode)"
                    : result.errorText)
        }
    }
}