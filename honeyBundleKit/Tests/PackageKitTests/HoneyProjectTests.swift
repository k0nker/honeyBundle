import Foundation
import Testing
import ArchiveKit
@testable import PackageKit

/// Builds a real flat `.pkg` (payload file + preinstall script)
/// with Apple's pkgbuild, mirroring PkgDocumentE2ETests.
private func makeFixturePackage() throws -> (pkgURL: URL, cleanup: () -> Void) {
    let workDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appending(path: "honeywp2-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    let root = workDir.appending(path: "root")
    let binDir = root.appending(path: "usr/local/bin")
    try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
    try Data("hello\n".utf8).write(to: binDir.appending(path: "tool"))

    let scripts = workDir.appending(path: "scripts")
    try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: scripts.appending(path: "preinstall"))

    let pkgURL = workDir.appending(path: "fixture.pkg")
    let result = try ProcessRunner().run(
        executable: "/usr/bin/pkgbuild",
        arguments: ["--root", root.path,
                    "--scripts", scripts.path,
                    "--identifier", "com.example.fixture",
                    "--version", "2.0",
                    pkgURL.path],
        timeout: .seconds(120),
        standardInput: nil)
    guard result.succeeded else {
        throw PkgError.expandFailed("pkgbuild failed: \(result.errorText)")
    }
    return (pkgURL, { try? FileManager.default.removeItem(at: workDir) })
}

@Suite("HoneyProjectCreator — WP2 skeletons")
struct HoneyProjectCreatorTests {
    private func tempProjectURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "honeywp2-\(UUID().uuidString)/MyProj.honeypkg",
                       directoryHint: .isDirectory)
    }

    @Test func flatSkeleton() throws {
        let url = tempProjectURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let schema = try HoneyProjectCreator.create(at: url, name: "MyProj", kind: .flat)
        #expect(schema.kind == .flat)
        #expect(schema.installLocation == "/")
        #expect(schema.components.count == 1)
        #expect(schema.components.first?.name == "MyProj")
        #expect(FileManager.default.fileExists(
            atPath: url.appending(path: "Components").path))
        #expect(FileManager.default.fileExists(
            atPath: url.appending(path: "schema.json").path))
        #expect(!FileManager.default.fileExists(
            atPath: url.appending(path: "Distribution.xml").path))
        #expect(!FileManager.default.fileExists(
            atPath: url.appending(path: "Resources").path))
        // schema.json on disk re-parses to the same model.
        let reparsed = try HoneySchema(data: Data(contentsOf: url.appending(path: "schema.json")))
        #expect(reparsed == schema)
    }

    @Test func seededDefaults() throws {
        let url = tempProjectURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let seeded = BuildOptions(
            signingIdentity: "Developer ID Installer: BLAKE (69SD3NQCD8)",
            applicationIdentity: "Developer ID Application: BLAKE (69SD3NQCD8)",
            keychainProfile: "sschatmix-notary", notarize: true)
        let schema = try HoneyProjectCreator.create(
            at: url, name: "MyProj", kind: .flat,
            identifierDomain: "com.example.",
            buildOptions: seeded)
        #expect(schema.identifier == "com.example.myproj")
        #expect(schema.storedBuildOptions == seeded)
        let reparsed = try HoneySchema(data: Data(contentsOf: url.appending(path: "schema.json")))
        #expect(reparsed.storedBuildOptions == seeded)
    }

    @Test func distributionSkeleton() throws {
        let url = tempProjectURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let schema = try HoneyProjectCreator.create(at: url, name: "DistProj", kind: .distribution)
        #expect(schema.kind == .distribution)
        #expect(schema.productDistribution == "Distribution.xml")
        #expect(schema.productResources == "Resources")
        #expect(schema.components.isEmpty)
        #expect(FileManager.default.fileExists(
            atPath: url.appending(path: "Resources").path))
        let distribution = try String(contentsOf: url.appending(path: "Distribution.xml"))
        #expect(distribution.contains("<installer"))
        #expect(distribution.contains("DistProj"))
    }
}

@Suite("HoneyProjectCloner — WP2 clone", .enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/pkgbuild")))
struct HoneyProjectClonerTests {
    @Test func clonesFlatPackage() throws {
        let fixture = try makeFixturePackage()
        defer { fixture.cleanup() }
        let destination = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "honeywp2-clone-\(UUID().uuidString)/fixture.honeypkg",
                       directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }

        let schema = try HoneyProjectCloner.clone(pkgURL: fixture.pkgURL, to: destination)
        #expect(schema.kind == .flat)
        #expect(schema.projectName == "fixture")
        #expect(schema.components.count == 1)

        let component = try #require(schema.components.first)
        #expect(component.name == "fixture")
        #expect(component.identifier == "com.example.fixture")
        #expect(component.version == "2.0")
        let tool = try #require(component.payloadItems.first { $0.path.hasSuffix("usr/local/bin/tool") })
        #expect(tool.sourceMode == .bundled)
        #expect(tool.destination == "/usr/local/bin/tool")
        #expect(component.scripts.map(\.role) == [.preinstall])
        #expect(component.scripts.first?.sourceMode == .bundled)

        // Copied layout exists and is resolvable through PathModeResolver.
        #expect(FileManager.default.fileExists(
            atPath: destination.appending(path: "Components/fixture/PackageInfo").path))
        #expect(FileManager.default.fileExists(
            atPath: destination.appending(path: "Components/fixture/Payload/usr/local/bin/tool").path))
        let checks = PathModeResolver.checkSchema(schema, projectURL: destination)
        #expect(checks.allSatisfy { !$0.isBroken })
    }
}
