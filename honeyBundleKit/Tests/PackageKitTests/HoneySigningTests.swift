import Testing
import Foundation
@testable import PackageKit
import ArchiveKit

/// WP5 — signing identity parsing and notary profile onboarding.
@Suite("HoneySigning — WP5")
struct HoneySigningTests {

    /// Real `security find-identity -v -p codesigning` output shape.
    let fixture = """
         1) EA9C4A27D6D886EA82563C64E56B357BF798BC6D "Apple Configurator: Southern Methodist University (E30E5BD4-E91A-4F98-BECC-A09772DF5196)"
         2) 0354295A3C0E7814197AC943722C86E86B58D18D "Apple Development: BLAKE  ZIMMERMAN (K474963U9D)"
         3) 7A1481E31ADD23895AC5B24F4A192B12EF064B17 "Developer ID Application: BLAKE  ZIMMERMAN (69SD3NQCD8)"
         4) C6C3A738B8F346D937CCFF00AA307B28292367A9 "Apple Distribution: BLAKE  ZIMMERMAN (69SD3NQCD8)"
            4 valid identities found
    """

    @Test("identity parse sorts Installer first, preserves the rest")
    func parseIdentities() {
        let identities = HoneySigning.parseIdentities(fixture)
        #expect(identities.count == 4)
        #expect(identities[0].displayName.hasPrefix("Developer ID Application"))
        #expect(identities[0].kind == .application)
        #expect(identities[1].displayName.hasPrefix("Apple Configurator"))
        #expect(identities[2].displayName.hasPrefix("Apple Development"))
        #expect(identities[3].displayName.hasPrefix("Apple Distribution"))
        #expect(identities[0].id == "7A1481E31ADD23895AC5B24F4A192B12EF064B17")
        #expect(identities[0].teamId == "69SD3NQCD8")
        // This keychain has no installer identity — the picker must
        // not offer any of these to `productsign`.
        #expect(identities.allSatisfy { !$0.isInstaller })
    }

    @Test("Installer identity sorts before Application")
    func installerFirst() {
        let output = """
             1) AAAA1111 "Developer ID Application: X (TEAM1)"
             2) BBBB2222 "Developer ID Installer: X (TEAM1)"
                2 valid identities found
        """
        let identities = HoneySigning.parseIdentities(output)
        #expect(identities.count == 2)
        #expect(identities[0].isInstaller)
        #expect(identities[1].kind == .application)
    }

    @Test("junk lines and missing team parens are tolerated")
    func parseTolerance() {
        let output = """
        warning: no identities
             1) CCCC3333 "Some Cert Without Team"
            1 valid identities found
        """
        let identities = HoneySigning.parseIdentities(output)
        #expect(identities.count == 1)
        #expect(identities[0].teamId == "")
    }

    @Test("store-credentials argv for Apple ID mode uses --password / --team-id")
    func storeCredentialsAppleId() {
        let args = HoneySigning.storeCredentialsArguments(
            profile: "Notary", appleId: "me@example.com", team: "69SD3NQCD8",
            password: "secret")
        #expect(args == ["notarytool", "store-credentials", "Notary",
                         "--apple-id", "me@example.com",
                         "--password", "secret", "--team-id", "69SD3NQCD8"])
    }

    @Test("validateProfile runs history with the named profile")
    func validateProfileArgs() {
        let box = CaptureBox()
        let runner = FakeRunner(exitCode: 0) { args in box.args = args }
        #expect(HoneySigning.validateProfile("sschatmix-notary",
                                             runner: runner))
        #expect(box.args == ["notarytool", "history",
                             "--keychain-profile", "sschatmix-notary"])
        let failing = FakeRunner(exitCode: 64)
        #expect(!HoneySigning.validateProfile("nope", runner: failing))
    }

    @Test("store-credentials argv for API key mode")
    func storeCredentialsAPIKey() {
        let args = HoneySigning.storeCredentialsAPIKeyArguments(
            profile: "Notary", keyId: "ABC123", issuer: "ISS-1",
            keyURL: URL(fileURLWithPath: "/tmp/AuthKey_ABC123.p8"))
        #expect(args == ["notarytool", "store-credentials", "Notary",
                         "--key", "/tmp/AuthKey_ABC123.p8",
                         "--key-id", "ABC123", "--issuer", "ISS-1"])
    }

    @Test("codesign argv signs a DMG in place with --timestamp when requested")
    func codesignDMG() {
        let dmg = URL(fileURLWithPath: "/tmp/Example.dmg")
        #expect(HoneyBuilder.codesignArguments(
            identity: "Developer ID Application: X (T)", dmgURL: dmg)
            == ["-s", "Developer ID Application: X (T)", "--timestamp",
                "/tmp/Example.dmg"])
        #expect(HoneyBuilder.codesignArguments(
            identity: "Developer ID Application: X (T)", dmgURL: dmg,
            useTimestamp: false)
            == ["-s", "Developer ID Application: X (T)", "/tmp/Example.dmg"])
    }

    @Test("productsign argv gains --timestamp only when requested")
    func productsignTimestamp() {
        let input = URL(fileURLWithPath: "/tmp/Example.pkg")
        let output = URL(fileURLWithPath: "/tmp/Example.pkg.signed")
        #expect(HoneyBuilder.productsignArguments(
            identity: "Developer ID Installer: X (T)", inputURL: input,
            outputURL: output)
            == ["--sign", "Developer ID Installer: X (T)", "--timestamp",
                "/tmp/Example.pkg", "/tmp/Example.pkg.signed"])
        #expect(HoneyBuilder.productsignArguments(
            identity: "Developer ID Installer: X (T)", inputURL: input,
            outputURL: output, useTimestamp: false)
            == ["--sign", "Developer ID Installer: X (T)",
                "/tmp/Example.pkg", "/tmp/Example.pkg.signed"])
    }
}

final class CaptureBox: @unchecked Sendable {
    var args: [String] = []
}

/// Captures argv and returns a fixed exit code.
struct FakeRunner: ProcessRunning {
    let exitCode: Int32
    let onRun: @Sendable ([String]) -> Void

    init(exitCode: Int32, onRun: @escaping @Sendable ([String]) -> Void = { _ in }) {
        self.exitCode = exitCode
        self.onRun = onRun
    }

    func run(executable: String, arguments: [String],
             currentDirectory: String?, environment: [String: String]?,
             timeout: Duration?, standardInput: Data?,
             shouldCancel: @escaping @Sendable () -> Bool) throws -> ProcessResult {
        onRun(arguments)
        return ProcessResult(executable: executable, arguments: arguments,
                             exitCode: exitCode, standardOutput: Data(),
                             standardError: Data(), duration: .zero)
    }
}
