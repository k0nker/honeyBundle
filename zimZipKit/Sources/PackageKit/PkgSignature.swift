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

    /// The leaf certificate and chain reported under "Certificate Chain:".
    public struct CertificateInfo: Sendable {
        /// Leaf certificate subject, e.g.
        /// `Developer ID Installer: Blake Zimmerman (TEAM1234567)`.
        public var signerName = ""
        /// Team identifier extracted from the leaf's trailing `(TEAMID)`.
        public var teamId = ""
        /// Leaf expiry as printed by pkgutil (`yyyy-MM-dd HH:mm:ss Z`),
        /// date portion only.
        public var expires = ""
        /// Remaining chain entries (issuing authority, root CA, …).
        public var authorities: [String] = []
    }

    public let state: State
    /// Parsed certificate chain; nil for unsigned/unknown or when the
    /// tool printed no chain.
    public let certificate: CertificateInfo?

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

    /// A one-to-two-word classification of the signing certificate, for
    /// compact badges (e.g. "Developer ID").
    public var signingType: String {
        guard isSigned else { return "Unsigned" }
        if let subject = certificate?.signerName, !subject.isEmpty {
            if subject.hasPrefix("Developer ID") { return "Developer ID" }
            if subject.contains("Apple Distribution") { return "Apple Distribution" }
            if subject.contains("Mac Developer") || subject.contains("Apple Development") {
                return "Development"
            }
        }
        if case .signed(let summary) = state {
            if summary.contains("Apple for distribution") { return "Developer ID" }
            if summary.contains("Mac App Store") { return "Mac App Store" }
        }
        return "Signed"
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
                                        timeout: .seconds(120), standardInput: nil, shouldCancel: { false })
            let text = result.outputText + result.errorText
            return parse(text: text, exitCode: result.exitCode)
        } catch {
            return PkgSignature(state: .unknown(error.localizedDescription),
                               certificate: nil)
        }
    }

    /// `pkgutil --check-signature` prints "Status: no signature" and exits
    /// non-zero for unsigned packages; signed packages print
    /// "Status: signed by …" followed by a "Certificate Chain:" block whose
    /// numbered entries carry the leaf subject (signer + team id), expiry,
    /// and the issuing chain.
    static func parse(text: String, exitCode: Int32) -> PkgSignature {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let statusLine = lines.first { $0.contains("Status:") }
        guard let statusLine else {
            return PkgSignature(state: .unknown(
                exitCode == 0 ? "unexpected pkgutil output"
                              : "pkgutil exited with code \(exitCode)"),
                               certificate: nil)
        }
        let detail = statusLine
            .replacingOccurrences(of: "Status:", with: "")
            .trimmingCharacters(in: .whitespaces)
        if detail.lowercased().contains("no signature") {
            return PkgSignature(state: .unsigned, certificate: nil)
        }
        if detail.lowercased().hasPrefix("signed") {
            return PkgSignature(state: .signed(summary: detail),
                               certificate: parseChain(lines))
        }
        return PkgSignature(state: .unknown(detail), certificate: nil)
    }

    /// Pulls the numbered certificate entries out of the "Certificate
    /// Chain:" block. Entry 1 is the leaf (signer); the rest are the
    /// issuing authorities.
    private static func parseChain(_ lines: [String]) -> PkgSignature.CertificateInfo? {
        // Entries look like "    1. Developer ID Installer: Name (TEAMID)"
        // followed by indented "Expires:" / fingerprint detail.
        var entries: [(subject: String, expires: String)] = []
        var current: (subject: String, expires: String)?
        var inChain = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("Certificate Chain:") {
                inChain = true
                continue
            }
            guard inChain else { continue }
            if let dot = trimmed.firstIndex(of: "."),
               let number = Int(trimmed[trimmed.startIndex..<dot]),
               number >= 1, number <= 9 {
                if let open = current { entries.append(open) }
                let subjectStart = trimmed.index(after: dot)
                current = (String(trimmed[subjectStart...]).trimmingCharacters(in: .whitespaces), "")
                continue
            }
            if current != nil, trimmed.hasPrefix("Expires:") {
                current?.expires = trimmed
                    .replacingOccurrences(of: "Expires:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                    .split(separator: " ").first.map(String.init) ?? ""
            }
        }
        if let open = current { entries.append(open) }
        guard let leaf = entries.first else { return nil }

        var info = PkgSignature.CertificateInfo()
        info.signerName = leaf.subject
        info.expires = leaf.expires
        // Team id is the trailing "(TEAMID)" on the leaf subject.
        if let open = leaf.subject.lastIndex(of: "("),
           leaf.subject.hasSuffix(")"),
           open < leaf.subject.index(before: leaf.subject.endIndex) {
            let start = leaf.subject.index(after: open)
            let end = leaf.subject.index(before: leaf.subject.endIndex)
            info.teamId = String(leaf.subject[start..<end])
        }
        info.authorities = entries.dropFirst().map(\.subject)
        return info
    }
}