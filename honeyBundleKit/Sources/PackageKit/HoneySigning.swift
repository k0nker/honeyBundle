import Foundation
import ArchiveKit

/// One valid signing identity from `security find-identity -v`
/// (WP5, plan §6.4). Installer identities sort first — product-level
/// signing prefers "Developer ID Installer".
public struct SigningIdentity: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case installer
        case application
        case other
    }

    public let id: String
    public let displayName: String
    public let kind: Kind

    public init(id: String, displayName: String, kind: Kind) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
    }

    public var isInstaller: Bool { kind == .installer }
    public var isApplication: Bool { kind == .application }

    /// Team id parsed from a trailing "(XXXX)" in the display name,
    /// e.g. "Developer ID Installer: BLAKE ZIMMERMAN (69SD3NQCD8)".
    public var teamId: String {
        guard let open = displayName.lastIndex(of: "("),
              displayName.last == ")" else { return "" }
        let start = displayName.index(after: open)
        return String(displayName[start..<displayName.index(before: displayName.endIndex)])
    }
}

/// Signing identity discovery and notary profile onboarding (§6.4).
public enum HoneySigning {
    public static let security = "/usr/bin/security"
    public static let xcrun = "/usr/bin/xcrun"

    /// Parse `security find-identity -v` output.
    /// Lines look like: `  1) <SHA1> "Display Name (TEAMID)"`.
    /// The trailing summary line is ignored. Installer identities
    /// come first, then Application, then the rest, order preserved
    /// within each group.
    public static func parseIdentities(_ output: String) -> [SigningIdentity] {
        var parsed: [SigningIdentity] = []
        for line in output.split(whereSeparator: { $0.isNewline }) {
            guard let openParen = line.firstIndex(of: ")") else { continue }
            let indexDigits = line[..<openParen]
                .trimmingCharacters(in: .whitespaces)
            guard !indexDigits.isEmpty,
                  indexDigits.allSatisfy(\.isNumber) else { continue }
            let rest = line[line.index(after: openParen)...]
                .trimmingCharacters(in: .whitespaces)
            guard let quoteStart = rest.firstIndex(of: "\""),
                  let quoteEnd = rest.lastIndex(of: "\""),
                  quoteStart != quoteEnd else { continue }
            let hash = String(rest[..<quoteStart]).trimmingCharacters(
                in: .whitespaces)
            guard !hash.isEmpty,
                  hash.allSatisfy({ $0.isHexDigit }) else { continue }
            let display = String(rest[rest.index(after: quoteStart)..<quoteEnd])
            parsed.append(SigningIdentity(id: hash, displayName: display,
                                          kind: classify(display)))
        }
        return parsed.sorted { lhs, rhs in
            rank(lhs.kind) < rank(rhs.kind)
        }
    }

    private static func classify(_ display: String) -> SigningIdentity.Kind {
        if display.contains("Installer") { return .installer }
        if display.contains("Application") { return .application }
        return .other
    }

    private static func rank(_ kind: SigningIdentity.Kind) -> Int {
        switch kind {
        case .installer: return 0
        case .application: return 1
        case .other: return 2
        }
    }

    /// `security find-identity -v`. No `-p codesigning`: Developer ID
    /// Installer certs carry the Apple Installer EKU
    /// (1.2.840.113635.100.4.13), not the legacy codesigning OID, so the
    /// policy filter hides them. Name classification sorts kinds instead.
    public static func listIdentities(runner: ProcessRunning) throws
        -> [SigningIdentity] {
        let result = try runner.run(executable: security,
                                    arguments: ["find-identity", "-v"],
                                    currentDirectory: nil, environment: nil,
                                    timeout: nil, standardInput: nil,
                                    shouldCancel: { false })
        return parseIdentities(result.outputText)
    }

    /// `notarytool store-credentials <profile> --apple-id <id>
    /// --password <password> --team-id <team>`. Xcode 27.3 dropped
    /// `--password-stdin` / `--team` in favor of `--password` /
    /// `--team-id` (see `build_and_notarize.sh`).
    public static func storeCredentialsArguments(profile: String,
                                                 appleId: String,
                                                 team: String,
                                                 password: String) -> [String] {
        ["notarytool", "store-credentials", profile,
         "--apple-id", appleId, "--password", password,
         "--team-id", team]
    }

    /// `notarytool store-credentials <profile> --key <path>
    /// --key-id <id> --issuer <issuer>` (App Store Connect API key).
    public static func storeCredentialsAPIKeyArguments(profile: String,
                                                       keyId: String,
                                                       issuer: String,
                                                       keyURL: URL) -> [String] {
        ["notarytool", "store-credentials", profile,
         "--key", keyURL.path, "--key-id", keyId, "--issuer", issuer]
    }

    /// Store an Apple ID profile, returning the process result.
    public static func storeAppleIDProfile(profile: String, appleId: String,
                                           team: String, password: String,
                                           runner: ProcessRunning) throws
        -> ProcessResult {
        try runner.run(executable: xcrun,
                       arguments: storeCredentialsArguments(
                           profile: profile, appleId: appleId, team: team,
                           password: password),
                       currentDirectory: nil, environment: nil, timeout: nil,
                       standardInput: nil, shouldCancel: { false })
    }

    /// Store an API-key profile.
    public static func storeAPIKeyProfile(profile: String, keyId: String,
                                          issuer: String, keyURL: URL,
                                          runner: ProcessRunning) throws
        -> ProcessResult {
        try runner.run(executable: xcrun,
                       arguments: storeCredentialsAPIKeyArguments(
                           profile: profile, keyId: keyId, issuer: issuer,
                           keyURL: keyURL),
                       currentDirectory: nil, environment: nil, timeout: nil,
                       standardInput: nil, shouldCancel: { false })
    }

    /// `xcrun notarytool history --keychain-profile <name>` — true when
    /// the named profile exists and is usable. Profiles live in the
    /// new-format per-user keychain where `list-keychain-profiles`
    /// (removed in Xcode 27.3) never surfaced them, so the pane asks
    /// the user to type the name instead of enumerating.
    public static func validateProfile(_ name: String,
                                       runner: ProcessRunning) -> Bool {
        guard let result = try? runner.run(executable: xcrun,
                                           arguments: ["notarytool", "history",
                                                       "--keychain-profile",
                                                       name],
                                           currentDirectory: nil,
                                           environment: nil, timeout: nil,
                                           standardInput: nil,
                                           shouldCancel: { false }) else {
            return false
        }
        return result.succeeded
    }
}
