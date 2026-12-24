import Foundation
import Testing
import ArchiveKit
@testable import PackageKit

/// End-to-end tests against a fixture built with Apple's pkgbuild.
/// Skipped automatically when the toolchain lacks pkgbuild.
private func makeFixturePackage() throws -> (pkgURL: URL, cleanup: () -> Void) {
    let workDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appending(path: "honeypkg-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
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

@Suite("PkgDocument — end to end", .enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/pkgbuild")))
struct PkgDocumentE2ETests {
    @Test func loadsFlatPackage() throws {
        let fixture = try makeFixturePackage()
        defer { fixture.cleanup() }

        var document = try PkgDocument.load(pkgURL: fixture.pkgURL)
        defer { document.cleanup() }

        #expect(!document.isProduct)
        #expect(document.distribution == nil)
        #expect(document.components.count == 1)

        let component = document.components[0]
        #expect(component.name == "")
        #expect(component.scriptNames == ["preinstall"])
        #expect(component.packageInfo?.identifier == "com.example.fixture")
        #expect(component.packageInfo?.version == "2.0")
        #expect(component.packageInfo?.installLocation == "/")

        let paths = component.bomEntries.map(\.path)
        #expect(paths.contains("usr/local/bin/tool"))
        let tool = component.bomEntries.first { $0.path == "usr/local/bin/tool" }
        #expect(tool?.isRegularFile == true)
        #expect(tool?.size == 6)
        // The payload on disk is browsable at the payload path.
        let toolURL = component.payloadURL(for: tool!)
        #expect(FileManager.default.fileExists(atPath: toolURL.path))

        // Expansion cleanup removes the temp tree.
        let expansion = try #require(document.expansionURL)
        document.cleanup()
        #expect(!FileManager.default.fileExists(atPath: expansion.path))
    }

    @Test func reportsUnsignedFixture() throws {
        let fixture = try makeFixturePackage()
        defer { fixture.cleanup() }
        var document = try PkgDocument.load(pkgURL: fixture.pkgURL)
        defer { document.cleanup() }
        // An unsigned fixture pkg reports "no signature".
        guard case .unsigned = document.signature.state else {
            Issue.record("expected unsigned fixture, got \(document.signature.displayText)")
            return
        }
        #expect(document.signature.displayText == "Unsigned")
    }

    @Test func rejectsNonPkgExtension() {
        #expect(throws: PkgError.self) {
            _ = try PkgDocument.load(pkgURL: URL(fileURLWithPath: "/tmp/notapackage.txt"))
        }
    }
}