import CryptoKit
import Testing
import Foundation
@testable import ToolRegistry

struct ToolRegistryTests {

    /// Builds a throwaway `Binaries` directory containing executable stubs.
    private func fakeBinariesDir(_ names: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybundle-binaries-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let path = dir.appendingPathComponent(name).path
            try "#!/bin/sh\necho fake\n".write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: path)
        }
        return dir
    }

    private func fakeDescriptor(_ id: String, _ binaryName: String,
                                isBundled: Bool = true) -> ToolDescriptor {
        ToolDescriptor(id: id, displayName: id, binaryName: binaryName,
                       isBundled: isBundled, versionProbeArgs: ["--version"],
                       isCritical: false)
    }

    @Test func bundledToolResolvesFromBinariesDirectory() throws {
        let dir = try fakeBinariesDir(["fakez"])
        let registry = ToolRegistry(binariesDirectory: dir)
        let tool = registry.locate(fakeDescriptor("fakez", "fakez"))
        #expect(tool?.path == dir.appendingPathComponent("fakez").path)
        #expect(tool?.provenance == .custom)
    }

    @Test func bundledToolMissingReturnsNil() throws {
        let dir = try fakeBinariesDir([])
        let registry = ToolRegistry(binariesDirectory: dir)
        #expect(registry.locate(fakeDescriptor("ghost", "ghost")) == nil)
    }

    @Test func locateRejectsBundledToolWithMismatchingHash() throws {
        let dir = try fakeBinariesDir(["fakez"])
        let registry = ToolRegistry(binariesDirectory: dir)
        let digest = SHA256.hash(data: Data("#!/bin/sh\necho fake\n".utf8))
        let good = digest.map { String(format: "%02x", $0) }.joined()
        let pinned = ToolDescriptor(id: "fakez", displayName: "fakez",
                                    binaryName: "fakez", sha256: good,
                                    versionProbeArgs: ["--version"],
                                    isCritical: false)
        #expect(registry.locate(pinned, probingVersion: false)?.path ==
                dir.appendingPathComponent("fakez").path)
        #expect(registry.sha256Matches(pinned) == true)

        let wrong = ToolDescriptor(id: "fakez", displayName: "fakez",
                                   binaryName: "fakez",
                                   sha256: String(repeating: "0", count: 64),
                                   versionProbeArgs: ["--version"],
                                   isCritical: false)
        #expect(registry.locate(wrong, probingVersion: false) == nil)
        #expect(registry.sha256Matches(wrong) == false)
    }

    @Test func nonExecutableFileIsIgnored() throws {
        let dir = try fakeBinariesDir([])
        let stub = dir.appendingPathComponent("fakez").path
        try "not executable".write(toFile: stub, atomically: true, encoding: .utf8)
        let registry = ToolRegistry(binariesDirectory: dir)
        #expect(registry.locate(fakeDescriptor("fakez", "fakez")) == nil)
    }

    @Test func nativeToolResolvesFromSystemDirectoriesOnly() throws {
        let registry = ToolRegistry()
        let ditto = registry.locate(ToolCatalog.ditto)
        #expect(ditto?.path.hasPrefix("/usr/bin/") == true
                || ditto?.path.hasPrefix("/bin/") == true)
        #expect(ditto?.provenance == .apple)
    }

    @Test func locateAllIncludesSystemTools() {
        let registry = ToolRegistry()
        let found = registry.locateAll()
        #expect(found[ToolCatalog.ditto] != nil)
        #expect(found[ToolCatalog.gzip] != nil)
    }

    @Test func bundledToolsDoNotResolveWithoutBundleRoot() {
        // swift test has no app bundle with Resources/Binaries.
        let registry = ToolRegistry(bundleRoot: URL(fileURLWithPath: "/nonexistent"))
        #expect(registry.locate(ToolCatalog.sevenZip) == nil)
        #expect(registry.locate(ToolCatalog.libarchive) == nil)
    }

    @Test func catalogPinsExpectedVersionsAndHashes() {
        #expect(ToolCatalog.sevenZip.expectedVersion == "26.06")
        #expect(ToolCatalog.sevenZip.sha256?.count == 64)
        #expect(ToolCatalog.libarchive.expectedVersion == "3.8.12")
        #expect(ToolCatalog.tar == ToolCatalog.libarchive)
        #expect(ToolCatalog.ditto.isBundled == false)
        #expect(ToolCatalog.ditto.expectedVersion == nil)
        #expect(ToolCatalog.ditto.sha256 == nil)
        #expect(ToolCatalog.all.count == 23)
        #expect(ToolCatalog.all.allSatisfy { !$0.binaryName.isEmpty })
    }

    @Test func sevenZipAliasRoutesToSevenZipOnly() {
        let tools = FormatToolSupport.tools(for: .sevenZipAlias)
        #expect(tools.first?.id == ToolCatalog.sevenZip.id)
        #expect(tools.map(\.id) == ["7z"])
        #expect(ArchiveCapabilities.operations(for: .sevenZipAlias,
                                               toolID: "7z")
                == [.list, .extract])
        #expect(ArchiveCapabilities.operations(for: .sevenZipAlias,
                                               toolID: "7z")
                .contains(.create) == false)
    }

    @Test func defaultToolOrderPerFormat() {
        #expect(FormatToolSupport.tools(for: .zip).first?.id == "7z")
        #expect(FormatToolSupport.tools(for: .tar).first?.id == "libarchive")
        #expect(FormatToolSupport.tools(for: .iso).first?.id == "xorriso")
        #expect(FormatToolSupport.tools(for: .gzip).map(\.id) == ["pigz"])
        #expect(FormatToolSupport.tools(for: .bzip2).map(\.id) == ["pbzip2"])
        #expect(FormatToolSupport.tools(for: .xz).map(\.id) == ["xz"])
        #expect(FormatToolSupport.tools(for: .lzma).map(\.id) == ["xz"])
        #expect(FormatToolSupport.tools(for: .zstd).map(\.id) == ["zstd"])
        #expect(FormatToolSupport.tools(for: .brotli).map(\.id) == ["brotli"])
        #expect(FormatToolSupport.tools(for: .aar).map(\.id) == ["aa"])
        #expect(FormatToolSupport.tools(for: .wim).map(\.id) == ["7z"])
        #expect(FormatToolSupport.tools(for: .rar).map(\.id) == ["7z"])
        #expect(FormatToolSupport.tools(for: .squashfs).map(\.id) == ["mksquashfs"])
        #expect(FormatToolSupport.tools(for: .cpio).map(\.id) == ["cpio"])
    }

    @Test func everyFormatMapsToExactlyOneTool() {
        for format in ArchiveFormat.allCases {
            #expect(FormatToolSupport.tools(for: format).count == 1,
                    "format \(format.rawValue) must map to exactly one tool")
        }
    }

    @Test func detectedDefaultFollowsPreferenceOrder() throws {
        let dir = try fakeBinariesDir(["fakez"])
        let fake = fakeDescriptor("fakez", "fakez")
        let registry = ToolRegistry(binariesDirectory: dir)
        let installed: [ToolDescriptor: InstalledTool] = [
            fake: registry.locate(fake)!,
            ToolCatalog.ditto: InstalledTool(descriptor: ToolCatalog.ditto,
                                             path: "/usr/bin/ditto"),
        ]
        #expect(FormatToolSupport.detectedDefaultToolID(for: .sevenZip,
                                                        installed: installed)
                == nil)
        #expect(FormatToolSupport.detectedDefaultToolID(for: .zip,
                                                        installed: installed)
                == nil)
        let noTools: [ToolDescriptor: InstalledTool] = [:]
        #expect(FormatToolSupport.detectedDefaultToolID(for: .sevenZip,
                                                        installed: noTools) == nil)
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
        #expect(ToolProvenance.fromPath("/Applications/honeyBundle.app/Contents/Resources/Binaries/7zz") == .bundled)
    }

    @Test func installedToolBinaryNameProvenanceAndShortVersion() {
        let bundled = InstalledTool(descriptor: ToolCatalog.sevenZip,
                                    path: "/Applications/honeyBundle.app/Contents/Resources/Binaries/7zz",
                                    versionLine: "7-Zip (z) 26.06 (arm64)")
        #expect(bundled.binaryName == "7zz")
        #expect(bundled.provenance == .bundled)
        #expect(bundled.shortVersion == "26.06")
        #expect(bundled.expectedVersion == "26.06")
        #expect(bundled.versionMatches == true)

        let apple = InstalledTool(descriptor: ToolCatalog.ditto,
                                  path: "/usr/bin/ditto")
        #expect(apple.binaryName == "ditto")
        #expect(apple.provenance == .apple)
        #expect(apple.shortVersion == nil)
        #expect(apple.versionMatches == nil)
    }

    @Test func versionProbeReturnsFirstLine() throws {
        let dir = try fakeBinariesDir(["fakev"])
        let stub = dir.appendingPathComponent("fakev").path
        try "#!/bin/sh\nprintf 'FakeTool 1.2.3 — first line\\nmore text\\n'\n"
            .write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: stub)
        let registry = ToolRegistry(binariesDirectory: dir)
        let tool = registry.locate(fakeDescriptor("fakev", "fakev"))
        #expect(tool?.versionLine == "FakeTool 1.2.3 — first line")
    }

    @Test func sha256MatchesDetectsBundledBinary() throws {
        let dir = try fakeBinariesDir(["fakez"])
        let stub = dir.appendingPathComponent("fakez").path
        let data = Data("#!/bin/sh\necho fake\n".utf8)
        try data.write(to: URL(fileURLWithPath: stub))
        let descriptor = ToolDescriptor(id: "fakez", displayName: "fakez",
                                        binaryName: "fakez",
                                        sha256: String(repeating: "0", count: 64),
                                        versionProbeArgs: [], isCritical: false)
        let registry = ToolRegistry(binariesDirectory: dir)
        #expect(registry.sha256Matches(descriptor) == false)
        #expect(registry.sha256Matches(ToolCatalog.ditto) == nil)
    }
}
