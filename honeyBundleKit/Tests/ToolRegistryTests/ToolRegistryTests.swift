import Testing
import Foundation
@testable import ToolRegistry

struct ToolRegistryTests {

    /// Builds a throwaway directory containing executable stubs with the given names.
    private func fakeBinDir(_ names: [String]) throws -> (URL, [String]) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-tool-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let path = dir.appendingPathComponent(name).path
            try "#!/bin/sh\necho fake\n".write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: path)
        }
        return (dir, names)
    }

    /// Descriptor with names guaranteed not to collide with real system tools.
    private func fakeDescriptor(_ id: String, _ names: [String]) -> ToolDescriptor {
        ToolDescriptor(id: id, displayName: id, candidateNames: names,
                       brewFormula: nil, versionProbeArgs: ["--version"],
                       isCritical: false)
    }

    @Test func findsFirstCandidateInSearchOrder() throws {
        let (dir, _) = try fakeBinDir(["fakez"])
        let registry = ToolRegistry(extraDirectories: [dir.path])
        let tool = registry.locate(fakeDescriptor("fakez", ["fakez"]))
        #expect(tool != nil)
        #expect(tool?.path == dir.appendingPathComponent("fakez").path)
    }

    @Test func prefersEarlierCandidateName() throws {
        // Both names exist; the earlier candidate wins.
        let (dir, _) = try fakeBinDir(["fakeb", "fakea"])
        let registry = ToolRegistry(extraDirectories: [dir.path])
        let tool = registry.locate(fakeDescriptor("fakeab", ["fakea", "fakeb"]))
        #expect(tool?.path.hasSuffix("/fakea") == true)
    }

    @Test func extraDirectoriesTakePrecedence() throws {
        // Package libarchive precedence is intentional: fake system entries
        // must not replace the dedicated libarchive package binary.
        let (preferred, _) = try fakeBinDir(["bsdtar"])
        let registry = ToolRegistry(extraDirectories: [preferred.path])
        let tool = registry.locate(ToolCatalog.tar)
        if tool?.path != preferred.appendingPathComponent("bsdtar").path {
            #expect(tool?.path == "/opt/homebrew/opt/libarchive/bin/bsdtar"
                    || tool?.path == "/usr/local/opt/libarchive/bin/bsdtar"
                    || tool?.path.hasPrefix("/opt/local") == true)
        }
    }

    @Test func missingToolReturnsNil() throws {
        let (dir, _) = try fakeBinDir([])
        let registry = ToolRegistry(extraDirectories: [dir.path])
        // tar etc. exist on any mac, but the fake dir proves search works:
        // use a descriptor with a name guaranteed absent everywhere.
        let ghost = ToolDescriptor(id: "ghost", displayName: "Ghost",
                                   candidateNames: ["definitely-not-a-real-binary-xyz"],
                                   brewFormula: nil, versionProbeArgs: [],
                                   isCritical: false)
        #expect(registry.locate(ghost) == nil)
        _ = dir
    }

    @Test func nonExecutableFileIsIgnored() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-tool-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stub = dir.appendingPathComponent("unzip").path
        try "not executable".write(toFile: stub, atomically: true, encoding: .utf8)
        let registry = ToolRegistry(extraDirectories: [dir.path])
        // unzip also exists at /usr/bin/unzip, so check the fake dir specifically.
        let tool = registry.locate(ToolCatalog.unzip)
        #expect(tool?.path.hasPrefix(dir.path) != true)
    }

    @Test func locateAllIncludesSystemTools() {
        let registry = ToolRegistry()
        let found = registry.locateAll()
        // tar, zip, and gzip are part of the base system on macOS.
        #expect(found[ToolCatalog.tar] != nil)
        #expect(found[ToolCatalog.gzip] != nil)
    }

    @Test func defaultSearchIncludesLibarchivePrefixes() {
        let dirs = ToolRegistry.defaultExtraDirectories
        #expect(dirs.contains("/opt/homebrew/opt/libarchive/bin"))
        #expect(dirs.contains("/usr/local/opt/libarchive/bin"))
        #expect(dirs.contains("/opt/local/libexec/libarchive/bin"))
        #expect(dirs.contains("/opt/local/bin"))
    }

    @Test func libarchiveDescriptorsPreferPackageBinaryNames() {
        #expect(ToolCatalog.libarchive.candidateNames == ["bsdtar", "tar"])
        #expect(ToolCatalog.cpio.candidateNames == ["bsdcpio", "cpio"])
        #expect(ToolCatalog.bsdcat.candidateNames == ["bsdcat"])
        #expect(ToolCatalog.libarchive.brewFormula == "libarchive")
        #expect(ToolCatalog.libarchive.macportsPort == "libarchive")
    }

    @Test func provenanceFromPathPrefixes() {
        #expect(ToolProvenance.fromPath("/opt/homebrew/opt/libarchive/bin/bsdtar") == .homebrew)
        #expect(ToolProvenance.fromPath("/usr/local/opt/libarchive/bin/bsdtar") == .homebrew)
        #expect(ToolProvenance.fromPath("/usr/local/bin/zip") == .homebrew)
        #expect(ToolProvenance.fromPath("/opt/local/libexec/libarchive/bin/bsdtar") == .macports)
        #expect(ToolProvenance.fromPath("/opt/local/bin/bsdtar") == .macports)
        #expect(ToolProvenance.fromPath("/usr/bin/bsdtar") == .apple)
        #expect(ToolProvenance.fromPath("/bin/tar") == .apple)
        #expect(ToolProvenance.fromPath("/custom/tools/bsdtar") == .custom)
    }

    @Test func installedToolBinaryNameProvenanceAndShortVersion() {
        let homebrew = InstalledTool(descriptor: ToolCatalog.libarchive,
                                    path: "/opt/homebrew/opt/libarchive/bin/bsdtar",
                                    versionLine: "bsdtar 3.8.12 - libarchive 3.8.12 (zlib 1.2.12)")
        #expect(homebrew.binaryName == "bsdtar")
        #expect(homebrew.provenance == .homebrew)
        #expect(homebrew.shortVersion == "3.8.12")

        let apple = InstalledTool(descriptor: ToolCatalog.cpio,
                                  path: "/usr/bin/cpio",
                                  versionLine: "bsdcpio 3.5.3 - libarchive 3.7.4")
        #expect(apple.binaryName == "cpio")
        #expect(apple.provenance == .apple)
        #expect(apple.shortVersion == "3.5.3")

        let unprobed = InstalledTool(descriptor: ToolCatalog.ditto,
                                     path: "/usr/bin/ditto")
        #expect(unprobed.shortVersion == nil)
        #expect(unprobed.provenance == .apple)
    }

    @Test func libarchivePackageLocationsTakePrecedenceOverSystem() {
        let registry = ToolRegistry(extraDirectories: ["/usr/bin"])
        let libarchive = registry.locate(ToolCatalog.libarchive)
        let cpio = registry.locate(ToolCatalog.cpio)
        let bsdcat = registry.locate(ToolCatalog.bsdcat)

        if libarchive != nil {
            #expect(libarchive?.path != "/usr/bin/bsdtar")
            #expect(libarchive?.path != "/usr/bin/tar")
        }
        if cpio != nil {
            #expect(cpio?.path != "/usr/bin/cpio")
        }
        if bsdcat != nil {
            #expect(bsdcat?.path.hasPrefix("/opt/homebrew/opt/libarchive/bin") == true
                    || bsdcat?.path.hasPrefix("/usr/local/opt/libarchive/bin") == true
                    || bsdcat?.path.hasPrefix("/opt/local") == true)
        }
    }

    @Test func premierToolAndDetectedFallbackDefaults() {
        #expect(FormatToolSupport.isPremier(ToolCatalog.sevenZip, for: .sevenZip))
        #expect(!FormatToolSupport.isPremier(ToolCatalog.libarchive, for: .sevenZip))
        #expect(FormatToolSupport.isPremier(ToolCatalog.xorriso, for: .iso))

        let noTools: [ToolDescriptor: InstalledTool] = [:]
        #expect(FormatToolSupport.detectedDefaultToolID(for: .sevenZip,
                                                       installed: noTools) == nil)

        let zipDir = try? fakeBinDir(["zip"])
        if let zipDir {
            let registry = ToolRegistry(extraDirectories: [zipDir.0.path])
            let zip = registry.locate(ToolCatalog.zip)!
            let installed: [ToolDescriptor: InstalledTool] = [ToolCatalog.zip: zip]
            #expect(FormatToolSupport.detectedDefaultToolID(for: .zip,
                                                           installed: installed)
                    == ToolCatalog.zip.id)
        }
    }

    @Test func versionProbeReturnsFirstLine() throws {
        let (dir, _) = try fakeBinDir(["fakev"])
        // Overwrite stub with a version-shaped output.
        let stub = dir.appendingPathComponent("fakev").path
        try "#!/bin/sh\nprintf 'FakeTool 1.2.3 — first line\\nmore text\\n'\n"
            .write(toFile: stub, atomically: true, encoding: .utf8)
        // Atomic rewrite can drop the exec bit; restore it.
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: stub)
        let registry = ToolRegistry(extraDirectories: [dir.path])
        let tool = registry.locate(fakeDescriptor("fakev", ["fakev"]))
        #expect(tool?.versionLine == "FakeTool 1.2.3 — first line")
    }
}

@Suite(.serialized)
struct ToolSearchPathTests {

    /// Builds a throwaway directory containing executable stubs with the given names.
    private func fakeBinDir(_ names: [String]) throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-search-path-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let path = dir.appendingPathComponent(name).path
            try "#!/bin/sh\necho fake\n".write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: path)
        }
        return dir.path
    }

    /// Descriptor with a name guaranteed not to collide with real system tools.
    private func fakeDescriptor(_ id: String) -> ToolDescriptor {
        ToolDescriptor(id: id, displayName: id, candidateNames: [id],
                       brewFormula: nil, versionProbeArgs: ["--version"],
                       isCritical: false)
    }

    /// Other suites construct bare `ToolRegistry()` while this suite runs,
    /// so every configured value here is a superset of the built-in
    /// defaults to keep their view of the system intact.
    private func superset(_ dir: String) -> [String] {
        [dir] + ToolRegistry.defaultExtraDirectories
    }

    @Test func setConfiguredRoundTrip() {
        let configured = superset("/tmp/honeybundle-search-path-\(UUID().uuidString)")
        ToolSearchPath.setConfigured(configured)
        #expect(ToolSearchPath.configured == configured)
        ToolSearchPath.setConfigured(nil)
        #expect(ToolSearchPath.configured == nil)
    }

    @Test func nilConfiguredFallsBackToDefaults() {
        ToolSearchPath.setConfigured(nil)
        #expect(ToolSearchPath.configured == nil)
        // A bare registry still sees the built-in default directories.
        #expect(ToolRegistry().locate(ToolCatalog.tar) != nil)
    }

    @Test func bareInitUsesConfiguredPathFirst() throws {
        let dir = try fakeBinDir(["fakez"])
        ToolSearchPath.setConfigured(superset(dir))
        defer { ToolSearchPath.setConfigured(nil) }
        let tool = ToolRegistry().locate(fakeDescriptor("fakez"))
        #expect(tool?.path == (dir as NSString).appendingPathComponent("fakez"))
    }

    @Test func extraDirectoriesTakePrecedenceOverConfiguredPath() throws {
        let preferred = try fakeBinDir(["bsdtar"])
        let dir = try fakeBinDir(["fakez"])
        ToolSearchPath.setConfigured(superset(dir))
        defer { ToolSearchPath.setConfigured(nil) }
        let registry = ToolRegistry(extraDirectories: [preferred])
        let tool = registry.locate(ToolCatalog.tar)
        if tool?.path != (preferred as NSString).appendingPathComponent("bsdtar") {
            #expect(tool?.path == "/opt/homebrew/opt/libarchive/bin/bsdtar"
                    || tool?.path == "/usr/local/opt/libarchive/bin/bsdtar"
                    || tool?.path.hasPrefix("/opt/local") == true)
        }
    }

    @Test func exactSearchDirectoriesIgnoreConfiguredPath() throws {
        let ignored = try fakeBinDir(["fakeignored"])
        let exact = try fakeBinDir(["fakez"])
        ToolSearchPath.setConfigured(superset(ignored))
        defer { ToolSearchPath.setConfigured(nil) }
        let registry = ToolRegistry(searchDirectories: [exact])
        #expect(registry.locate(fakeDescriptor("fakez"))?.path.hasPrefix(exact) == true)
        #expect(registry.locate(fakeDescriptor("fakeignored")) == nil)
    }
}