import Foundation
import Testing
@testable import PackageKit

/// Helpers for building synthetic 070707 cpio Bom archives.
private func hex(_ value: UInt64, fields: Int) -> String {
    (0..<fields).map { _ in String(format: "%08llx", value) }.joined(separator: " ")
}

private struct CpioEntrySpec {
    var mode: UInt32
    var uid: UInt32 = 0
    var gid: UInt32 = 0
    var size: UInt64 = 0
    var mtime: UInt64 = 0
    var path: String
    var symlinkTarget: String? = nil
    var fields13: Bool = true
}

private func buildCpio(_ specs: [CpioEntrySpec]) -> Data {
    var data = Data("070707".utf8)
    for spec in specs {
        var fields: [UInt64] = [0, UInt64(spec.mode), UInt64(spec.uid), UInt64(spec.gid),
                                1, spec.mtime, spec.size]
        if spec.fields13 {
            fields += [0, 0, 0, 0] // devmajor, devminor, rdevmajor, rdevminor
        }
        var nameBytes: [UInt8] = Array(spec.path.utf8) + [0]
        if let target = spec.symlinkTarget {
            nameBytes += Array(target.utf8) + [0]
        }
        fields.append(UInt64(nameBytes.count)) // namesize
        fields.append(0)                       // checksum
        let header = fields.map { String(format: "%08llx", $0) }.joined(separator: " ")
        data += Data(header.utf8)
        data += Data([0x20]) // space before the name
        data += Data(nameBytes)
        // Pad so the next header starts on an even offset.
        if data.count % 2 == 1 { data += Data([0x00]) }
    }
    return data
}

@Suite("BomReader — classic 070707 cpio")
struct BomReaderCpioTests {
    @Test func parsesDirectoriesFilesAndSymlinks() throws {
        let data = buildCpio([
            CpioEntrySpec(mode: 0o040755, path: "Applications"),
            CpioEntrySpec(mode: 0o040755, path: "Applications/Example.app"),
            CpioEntrySpec(mode: 0o100644, uid: 0, gid: 80, size: 1234, path: "Applications/Example.app/Contents/Info.plist"),
            CpioEntrySpec(mode: 0o120777, path: "Applications/Example.app/Current", symlinkTarget: "Versions/Current"),
        ])
        let entries = try BomReader.parseCpio(data)
        #expect(entries.count == 4)

        #expect(entries[0].isDirectory)
        #expect(entries[0].path == "Applications")
        #expect(entries[0].permissionString == "rwxr-xr-x")

        #expect(entries[1].path == "Applications/Example.app")
        #expect(entries[1].isDirectory)

        #expect(entries[2].isRegularFile)
        #expect(entries[2].size == 1234)
        #expect(entries[2].gid == 80)
        #expect(entries[2].permissionString == "rw-r--r--")

        #expect(entries[3].isSymlink)
        #expect(entries[3].path == "Applications/Example.app/Current")
        #expect(entries[3].symlinkTarget == "Versions/Current")
    }

    @Test func legacyNineFieldLayout() throws {
        let data = buildCpio([
            CpioEntrySpec(mode: 0o100644, size: 42, path: "usr/bin/tool", fields13: false),
        ])
        let entries = try BomReader.parseCpio(data)
        #expect(entries.count == 1)
        #expect(entries[0].path == "usr/bin/tool")
        #expect(entries[0].size == 42)
    }

    @Test func readsModificationTimeWhenPresent() throws {
        let data = buildCpio([
            CpioEntrySpec(mode: 0o100644, size: 7, mtime: 1_600_000_000, path: "usr/share/doc"),
        ])
        let entries = try BomReader.parseCpio(data)
        #expect(entries[0].modifiedAt == Date(timeIntervalSince1970: 1_600_000_000))
    }

    @Test func zeroModificationTimeStaysNil() throws {
        let data = buildCpio([
            CpioEntrySpec(mode: 0o100644, size: 7, path: "usr/share/doc"),
        ])
        let entries = try BomReader.parseCpio(data)
        #expect(entries[0].modifiedAt == nil)
    }

    @Test func normalizeStripsPrefixAndTrailingSlash() {
        #expect(BomEntry.normalize("./Applications/Example/") == "Applications/Example")
        #expect(BomEntry.normalize(".") == "")
    }

    @Test func rejectsNonCpioData() {
        #expect(throws: PkgError.self) {
            _ = try BomReader.parseCpio(Data("BOMStore\0tree".utf8))
        }
    }
}

@Suite("BomReader — lsbom output")
struct BomReaderLsbomTests {
    @Test func parsesDefaultLsbomListing() throws {
        let text = """
        Applications\t40755\t0/80
        Applications/Example.app\t40755\t0/80
        Applications/Example.app/Contents\t40755\t0/80
        Applications/Example.app/Contents/Info.plist\t100644\t0/80\t1234\t0
        Applications/Example.app/Current\t120777\t0/80\t15\t0\tVersions/Current
        """
        let entries = try BomReader.parseLsbomOutput(text)
        #expect(entries.count == 5)
        #expect(entries[0].isDirectory)
        #expect(entries[0].gid == 80)
        #expect(entries[3].isRegularFile)
        #expect(entries[3].size == 1234)
        #expect(entries[4].isSymlink)
        #expect(entries[4].symlinkTarget == "Versions/Current")
    }
}

@Suite("PkgSignature parsing")
struct PkgSignatureTests {
    @Test func detectsUnsigned() {
        let result = PkgSignatureChecker.parse(
            text: "Package \"/tmp/x.pkg\":\n   Status: no signature\n",
            exitCode: 1)
        guard case .unsigned = result.state else {
            Issue.record("expected unsigned, got \(result.state)")
            return
        }
        #expect(!result.isSigned)
    }

    @Test func detectsSigned() {
        let result = PkgSignatureChecker.parse(
            text: "Package \"/tmp/x.pkg\":\n   Status: signed by Developer ID\n",
            exitCode: 0)
        #expect(result.isSigned)
        #expect(result.displayText.contains("Developer ID"))
        #expect(result.certificate == nil)
    }

    @Test func parsesCertificateChain() {
        let result = PkgSignatureChecker.parse(
            text: """
            Package "/tmp/x.pkg":
               Status: signed by a developer certificate issued by Apple for distribution
               Certificate Chain:
                1. Developer ID Installer: Blake  Zimmerman (TEAM1234567)
                   Expires: 2031-08-05 14:11:28 +0000
                   SHA256 Fingerprint:
                       06 76 AE F9
                   ------------------------------------------------------------------------
                2. Developer ID Certification Authority
                   Expires: 2031-09-17 00:00:00 +0000
                   ------------------------------------------------------------------------
                3. Apple Root CA
                   Expires: 2035-02-09 21:40:36 +0000
            """,
            exitCode: 0)
        guard case .signed = result.state else {
            Issue.record("expected signed")
            return
        }
        let certificate = try! #require(result.certificate)
        #expect(certificate.signerName == "Developer ID Installer: Blake  Zimmerman (TEAM1234567)")
        #expect(certificate.teamId == "TEAM1234567")
        #expect(certificate.expires == "2031-08-05")
        #expect(certificate.authorities == ["Developer ID Certification Authority",
                                            "Apple Root CA"])
    }
}

@Suite("PkgPackageInfo parsing")
struct PkgPackageInfoTests {
    @Test func extractsFactsFromSyntheticPackageInfo() throws {
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <pkg-info overwrite-permissions="true" relocatable="false" \
        identifier="com.example.tool" postinstall-action="none" version="1.2.3" \
        format-version="2" generator-version="InstallCmds-883" auth="root">
            <payload numberOfFiles="17" installKBytes="204"/>
        </pkg-info>
        """
        let info = try #require(PkgPackageInfo(text: text))
        #expect(info.identifier == "com.example.tool")
        #expect(info.version == "1.2.3")
        #expect(info.installLocation == "/")
        #expect(info.auth == "root")
        #expect(info.overwritePermissions)
        #expect(!info.relocatable)
        #expect(info.formatVersion == 2)
        #expect(info.payloadFileCount == 17)
        #expect(info.payloadInstallKBytes == 204)
    }
}

@Suite("PkgDistribution parsing")
struct PkgDistributionTests {
    @Test func extractsSummary() throws {
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <installer-gui-script minSpecVersion="1">
            <title>Example Product</title>
            <comments>First line of comments.</comments>
            <comments>Second line.</comments>
            <options customize="never" require-scripts="false" hostArchitectures="x86_64,arm64"/>
            <choices-outline>
                <line choice="default">
                    <line choice="com.example.a"/>
                </line>
            </choices-outline>
            <choice id="default"/>
            <choice id="com.example.a" visible="false">
                <pkg-ref id="com.example.a" version="1.0" onConclusion="none" installKBytes="12">compA.pkg</pkg-ref>
            </choice>
        </installer-gui-script>
        """
        let dist = try #require(PkgDistribution(text: text))
        #expect(dist.title == "Example Product")
        #expect(dist.minSpecVersion == "1")
        #expect(dist.hostArchitectures == ["x86_64", "arm64"])
        #expect(dist.components.count == 1)
        #expect(dist.components[0].identifier == "com.example.a")
        #expect(dist.components[0].location == "compA.pkg")
        #expect(dist.components[0].installKBytes == 12)
        #expect(dist.comments == "First line of comments.\nSecond line.")
        #expect(dist.rawText == text)
    }

    @Test func extractsOrganizationOSDomainsAndCustomize() throws {
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <installer-gui-script minSpecVersion="2">
            <title>Example Product</title>
            <organization>com.example</organization>
            <options customize="allow" require-scripts="false"/>
            <domains enable_localSystem="true" enable_anywhere="false"
                     enable_currentUserHome="true"/>
            <choice id="default"/>
            <pkg-ref id="com.example.a" version="1.0"/>
            <os-version min="12.0"/>
            <os-version min="13.0"/>
            <authorization>true</authorization>
        </installer-gui-script>
        """
        let dist = try #require(PkgDistribution(text: text))
        #expect(dist.organization == "com.example")
        #expect(dist.customize == "allow")
        #expect(dist.domains?.enableLocalSystem == true)
        #expect(dist.domains?.enableCurrentUserHome == true)
        #expect(dist.domains?.enableAnywhere == false)
        #expect(dist.minOSVersion == "13.0")
        #expect(dist.hasAuthorization)
    }

    @Test func nestedChoicePkgRefsDoNotDuplicateComponents() throws {
        // Modern layout: components are declared at the top level and
        // re-referenced (without installKBytes) inside a choice.
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <installer-gui-script minSpecVersion="2">
            <pkg-ref id="com.example.a" version="1.0" installKBytes="12">#a.pkg</pkg-ref>
            <choices-outline>
                <line choice="default">
                    <line choice="com.example.a"/>
                </line>
            </choices-outline>
            <choice id="default"/>
            <choice id="com.example.a" visible="false">
                <pkg-ref id="com.example.a">
                    <text>Component A</text>
                </pkg-ref>
            </choice>
        </installer-gui-script>
        """
        let dist = try #require(PkgDistribution(text: text))
        #expect(dist.components.count == 1)
        #expect(dist.components[0].identifier == "com.example.a")
        #expect(dist.components[0].location == "#a.pkg")
        #expect(dist.components[0].installKBytes == 12)
        let choice = try #require(dist.choices.first { $0.identifier == "com.example.a" })
        #expect(choice.isVisible == false)
    }

    @Test func parsesBackgroundScalingAndAlignment() throws {
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <installer-gui-script minSpecVersion="1">
            <background file="bulb.pdf" scaling="tofit" alignment="bottomright"/>
            <background-darkAqua file="bulb-dark.pdf" scaling="none" alignment="center"/>
            <welcome file="welcome.html"/>
        </installer-gui-script>
        """
        let dist = try #require(PkgDistribution(text: text))
        let light = try #require(dist.background)
        #expect(light.file == "bulb.pdf")
        #expect(light.scaling == "tofit")
        #expect(light.alignment == "bottomright")
        let dark = try #require(dist.backgroundDarkAqua)
        #expect(dark.file == "bulb-dark.pdf")
        #expect(dark.scaling == "none")
        #expect(dark.alignment == "center")
        // installerPages keeps its background entries for existing consumers.
        #expect(dist.installerPages["background"] == "bulb.pdf")
        #expect(dist.installerPages["welcome"] == "welcome.html")
    }

    @Test func backgroundDefaultsMatchAppleDocs() throws {
        // The Distribution XML Reference documents tofit/center as the
        // attribute defaults.
        let text = """
        <?xml version="1.0" encoding="utf-8"?>
        <installer-gui-script minSpecVersion="1">
            <background file="bulb.pdf"/>
        </installer-gui-script>
        """
        let dist = try #require(PkgDistribution(text: text))
        let page = try #require(dist.background)
        #expect(page.scaling == "tofit")
        #expect(page.alignment == "center")
        #expect(dist.backgroundDarkAqua == nil)
    }
}
@Suite("PkgDocument — localized resource index")
struct ResourceIndexTests {
    private func makeExpansion() throws -> (URL, FileManager) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appending(path: "honeybundle-rt-\(UUID().uuidString)")
        let resources = root.appending(path: "Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        return (root, fm)
    }

    /// FileManager listings return /private/var/… while constructed URLs keep
    /// /var/…; normalize before comparing.
    private func sameFile(_ lhs: URL?, _ rhs: URL) -> Bool {
        func norm(_ u: URL) -> String {
            u.path.hasPrefix("/private") ? String(u.path.dropFirst("/private".count)) : u.path
        }
        return lhs.map(norm) == norm(rhs)
    }

    @Test func topLevelResourceWins() throws {
        let (root, fm) = try makeExpansion()
        defer { try? fm.removeItem(at: root) }
        let top = root.appending(path: "Resources/welcome.txt")
        try "top".write(to: top, atomically: true, encoding: .utf8)
        let index = PkgDocument.resourceIndex(in: root)
        #expect(sameFile(index["welcome"], top))
    }

    @Test func localizedOnlyResourceIsIndexed() throws {
        let (root, fm) = try makeExpansion()
        defer { try? fm.removeItem(at: root) }
        let lproj = root.appending(path: "Resources/en.lproj")
        try fm.createDirectory(at: lproj, withIntermediateDirectories: true)
        let file = lproj.appending(path: "welcome.txt")
        try "localized".write(to: file, atomically: true, encoding: .utf8)

        let index = PkgDocument.resourceIndex(in: root)
        #expect(sameFile(index["welcome"], file))
    }

    @Test func preferredLocalizationBeatsOtherLocales() throws {
        let (root, fm) = try makeExpansion()
        defer { try? fm.removeItem(at: root) }
        for locale in ["de", "fr", "ja"] {
            let lproj = root.appending(path: "Resources/\(locale).lproj")
            try fm.createDirectory(at: lproj, withIntermediateDirectories: true)
            try "x".write(to: lproj.appending(path: "license.html"),
                          atomically: true, encoding: .utf8)
        }
        // Preferred code drives the pick; force a preference list that
        // contains "fr" to prove matching, then "en" fallback.
        let frPick = PkgDocument.bestLocalizationMatch(
            candidatesForTest(root), preferred: ["fr"])
        #expect(frPick?.path.contains("/fr.lproj/") == true)
        let fallback = PkgDocument.bestLocalizationMatch(
            candidatesForTest(root), preferred: ["en"])
        #expect(fallback != nil) // any locale is better than nothing
    }

    @Test func regionVariantSatisfiesBasePreference() throws {
        let (root, fm) = try makeExpansion()
        defer { try? fm.removeItem(at: root) }
        let lproj = root.appending(path: "Resources/en-GB.lproj")
        try fm.createDirectory(at: lproj, withIntermediateDirectories: true)
        let file = lproj.appending(path: "welcome.rtf")
        try "x".write(to: file, atomically: true, encoding: .utf8)

        let match = PkgDocument.bestLocalizationMatch(
            candidatesForTest(root), preferred: ["en"])
        #expect(sameFile(match, file))
    }

    private func candidatesForTest(_ root: URL) -> [String: URL] {
        var out: [String: URL] = [:]
        for locale in ["de", "fr", "ja", "en-GB"] {
            let lproj = root.appending(path: "Resources/\(locale).lproj")
            guard let files = try? FileManager.default.contentsOfDirectory(
                    at: lproj, includingPropertiesForKeys: nil) else { continue }
            for file in files {
                out[locale.lowercased()] = file
            }
        }
        return out
    }
}
