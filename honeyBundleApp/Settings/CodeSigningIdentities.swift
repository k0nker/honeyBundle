import Foundation

/// A code-signing identity installed on this machine, offered as a
/// signing choice in Settings → Packages.
struct CodeSigningIdentity: Identifiable, Hashable {
    /// SHA-1 hash of the identity's certificate.
    let hash: String
    /// Human-readable name, e.g. "Developer ID Application: …".
    let name: String

    var id: String { hash }
}

/// Reads valid code-signing identities from the keychains via the
/// `security` tool. Used only to populate settings pickers.
enum CodeSigningIdentities {
    static func valid() -> [CodeSigningIdentity] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        // No `-p codesigning`: Developer ID Installer certs carry the
        // Apple Installer EKU (1.2.840.113635.100.4.13), not the legacy
        // codesigning OID, so the policy filter hides them.
        process.arguments = ["find-identity", "-v"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return []
        }

        // Lines look like:  1) AB12…40-hex "Developer ID Application: Name (TEAM)"
        let pattern = #"^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"(.+)"\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        var identities: [CodeSigningIdentity] = []
        for line in output.split(separator: "\n") {
            guard let match = regex.firstMatch(
                    in: String(line), range: NSRange(line.startIndex..., in: line)),
                  match.numberOfRanges == 3,
                  let hashRange = Range(match.range(at: 1), in: line),
                  let nameRange = Range(match.range(at: 2), in: line) else {
                continue
            }
            identities.append(CodeSigningIdentity(hash: String(line[hashRange]),
                                                  name: String(line[nameRange])))
        }
        return identities
    }
}