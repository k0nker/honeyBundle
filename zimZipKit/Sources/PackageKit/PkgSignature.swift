import Foundation
import ArchiveKit

/// The signature state of a .pkg, as reported by Apple's
/// `pkgutil --check-signature`.
public struct PkgSignature: Sendable {
    public enum State: Sendable {
        /// No embedded signature — the package installs without a notarized
        /// provenance check.
        case unsigned
        /// Signed; `summary` is the "signed by …" line's detail.
        case signed(summary: String)
        /// The check could not be completed (malformed output, tool error).
        case unknown(String)
    }

    public let state: State

    /// A short display line for badges and the status bar.
    public var displayText: String {
        switch state {
        case .unsigned: return "Unsigned"
        case .signed(let summary): return "Signed — \(summary)"
        case .unknown(let message): return "Signature unknown — \(message)"
        }
    }

    public var isSigned: Bool {
        if case .signed = state { return true }
        return false
    }
}

/// Checks a .pkg's signature with the Apple `pkgutil` binary.
public enum PkgSignatureChecker {
    public static func check(pkgURL: URL,
                             runner: any ProcessRunning = ProcessRunner()) -> PkgSignature {
        do {
            let result = try runner.run(executable: "/usr/sbin/pkgutil",
                                        arguments: ["--check-signature", pkgURL.path],
                                        currentDirectory: nil,
                                        environment: nil,
                                        timeout: .seconds(120), standardInput: nil)
            let text = result.outputText + result.errorText
            return parse(text: text, exitCode: result.exitCode)
        } catch {
            return PkgSignature(state: .unknown(error.localizedDescription))
        }
    }

    /// `pkgutil --check-signature` prints "Status: no signature" and exits
    /// non-zero for unsigned packages; signed packages print
    /// "Status: signed by …" plus authority lines.
    static func parse(text: String, exitCode: Int32) -> PkgSignature {
        let statusLine = text.split(whereSeparator: \.isNewline)
            .map(String.init)
            .first { $0.contains("Status:") }
        guard let statusLine else {
            return PkgSignature(state: .unknown(
                exitCode == 0 ? "unexpected pkgutil output"
                              : "pkgutil exited with code \(exitCode)"))
        }
        let detail = statusLine
            .replacingOccurrences(of: "Status:", with: "")
            .trimmingCharacters(in: .whitespaces)
        if detail.lowercased().contains("no signature") {
            return PkgSignature(state: .unsigned)
        }
        if detail.lowercased().hasPrefix("signed") {
            return PkgSignature(state: .signed(summary: detail))
        }
        return PkgSignature(state: .unknown(detail))
    }
}