import Foundation
import Testing
import ArchiveKit
@testable import PackageKit

/// Records every call and answers with configurable exit codes.
final class MockProcessRunner: ProcessRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
    }
    var calls: [Call] = []
    /// Exit code keyed by executable; defaults to 0.
    var exitCodes: [String: Int32] = [:]

    func run(executable: String, arguments: [String],
             currentDirectory: String?, environment: [String: String]?,
             timeout: Duration?, standardInput: Data?,
             shouldCancel: @escaping @Sendable () -> Bool
    ) throws -> ProcessResult {
        calls.append(Call(executable: executable, arguments: arguments))
        return ProcessResult(executable: executable, arguments: arguments,
                             exitCode: exitCodes[executable] ?? 0,
                             standardOutput: Data(), standardError: Data(),
                             duration: .zero)
    }
}

@Suite("HoneyBuilder — argv (WP4)")
struct HoneyBuilderArgvTests {

    private func flatSchema() throws -> HoneySchema {
        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0"))
        schema.appendPayloadItem(toComponent: "Example", HoneyPayloadItem(
            destination: "/usr/local/bin/tool", sourceMode: .relative,
            path: "../artifacts/tool", permissions: "755"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .preinstall, sourceMode: .relative, path: "../artifacts/preinstall"))
        return schema
    }

    private func fixtureProject() throws -> (projectURL: URL, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeybuilder-\(UUID().uuidString)", isDirectory: true)
        let artifacts = root.appendingPathComponent("artifacts", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        try "tool".write(to: artifacts.appendingPathComponent("tool"),
                         atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0".write(to: artifacts.appendingPathComponent("preinstall"),
                                      atomically: true, encoding: .utf8)
        return (project, root)
    }

    @Test("flat build: analyze then pkgbuild with full argv")
    func flatBuildArgv() async throws {
        let (project, _) = try fixtureProject()
        let runner = MockProcessRunner()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("Example.pkg")
        _ = try await HoneyBuilder.build(
            schema: try flatSchema(), projectURL: project,
            outputURL: output, runner: runner)

        let pkgbuildCalls = runner.calls.filter { $0.executable == HoneyBuilder.pkgbuild }
        #expect(pkgbuildCalls.count == 2) // analyze + build
        let analyze = try #require(pkgbuildCalls.first)
        #expect(analyze.arguments.first == "--analyze")
        #expect(analyze.arguments[1] == "--root")
        #expect(analyze.arguments.last?.hasSuffix(".plist") == true)

        let buildCall = try #require(pkgbuildCalls.last)
        let args = buildCall.arguments
        #expect(args.contains("--root"))
        #expect(args.contains("--identifier"))
        #expect(args[args.firstIndex(of: "--identifier")! + 1] == "com.example.app")
        #expect(args[args.firstIndex(of: "--version")! + 1] == "1.0")
        #expect(args[args.firstIndex(of: "--install-location")! + 1] == "/")
        #expect(args.contains("--scripts"))
        #expect(args.contains("--component-plist"))
        #expect(args[args.firstIndex(of: "--ownership")! + 1] == "recommended")
        // Default filters re-added (any --filter disables pkgbuild defaults)
        for filter in [".svn", "CVS", ".DS_Store"] {
            #expect(args.contains(filter))
        }
        #expect(args.last == output.path)
    }

    @Test("payload-free component builds with --nopayload, no analyze")
    func nopayloadBuild() async throws {
        var schema = try HoneySchema.newProject(
            name: "ScriptsOnly", identifier: "com.example.scripts",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "ScriptsOnly", identifier: "com.example.scripts", version: "1.0"))
        schema.appendScript(toComponent: "ScriptsOnly", HoneyScriptItem(
            role: .postinstall, sourceMode: .bundled,
            path: "Components/ScriptsOnly/Scripts/postinstall"))
        let (project, _) = try fixtureProject()
        let scriptsDir = project.appendingPathComponent(
            "Components/ScriptsOnly/Scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir,
                                                withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0".write(
            to: scriptsDir.appendingPathComponent("postinstall"),
            atomically: true, encoding: .utf8)
        let runner = MockProcessRunner()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScriptsOnly.pkg")
        _ = try await HoneyBuilder.build(
            schema: schema, projectURL: project, outputURL: output, runner: runner)

        let calls = runner.calls.filter { $0.executable == HoneyBuilder.pkgbuild }
        #expect(calls.count == 1)
        #expect(calls.first?.arguments.contains("--nopayload") == true)
        #expect(calls.first?.arguments.contains("--root") == false)
    }

    @Test("distribution build: per-component pkgbuild then productbuild")
    func distributionBuildArgv() async throws {
        var schema = try HoneySchema.newProject(
            name: "Product", identifier: "com.example.product",
            version: "1.0", kind: .distribution)
        schema.appendComponent(HoneyComponent(
            name: "Product", identifier: "com.example.product", version: "1.0"))
        schema.appendPayloadItem(toComponent: "Product", HoneyPayloadItem(
            destination: "/usr/local/bin/tool", sourceMode: .relative,
            path: "../artifacts/tool"))
        let (project, _) = try fixtureProject()
        try "<installer version=\"2\" standalone=\"true\"/>".write(
            to: project.appendingPathComponent("Distribution.xml"),
            atomically: true, encoding: .utf8)
        let runner = MockProcessRunner()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("Product.pkg")
        _ = try await HoneyBuilder.build(
            schema: schema, projectURL: project, outputURL: output, runner: runner)

        let productCall = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.productbuild })
        #expect(productCall.arguments.first == "--distribution")
        #expect(productCall.arguments[1].hasSuffix("Distribution.xml"))
        #expect(productCall.arguments.contains("--package-path"))
        #expect(productCall.arguments.last == output.path)
        // Component pkgbuild went to the stage build dir, not the output.
        let componentBuild = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.pkgbuild
                && !$0.arguments.contains("--analyze") })
        #expect(componentBuild.arguments.last?.hasSuffix(".pkg") == true)
        #expect(componentBuild.arguments.last != output.path)
    }

    @Test("signing chain: productsign, notarytool, staple, spctl")
    func signingChainArgv() async throws {
        let (project, _) = try fixtureProject()
        let runner = MockProcessRunner()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("Signed.pkg")
        let summary = try await HoneyBuilder.build(
            schema: try flatSchema(), projectURL: project, outputURL: output,
            options: BuildOptions(signingIdentity: "Developer ID Installer: X",
                                  keychainProfile: "honey-profile", notarize: true),
            runner: runner)
        #expect(summary.signed)
        #expect(summary.notarized)
        #expect(summary.verified)

        let signCall = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.productsign })
        #expect(signCall.arguments[0] == "--sign")
        #expect(signCall.arguments[1] == "Developer ID Installer: X")
        #expect(signCall.arguments[2] == "--timestamp")
        #expect(signCall.arguments[3] == output.path)

        let notaryCall = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.xcrun })
        #expect(notaryCall.arguments.prefix(2) == ["notarytool", "submit"])
        #expect(notaryCall.arguments.contains("honey-profile"))

        let stapleCall = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.stapler })
        #expect(stapleCall.arguments == ["staple", output.path])

        let spctlCall = try #require(
            runner.calls.first { $0.executable == HoneyBuilder.spctl })
        #expect(spctlCall.arguments == ["-a", "-vv", "-t", "install", output.path])
    }

    @Test("failed staple never discards the pkg")
    func stapleFailureKeepsPackage() async throws {
        let (project, _) = try fixtureProject()
        let runner = MockProcessRunner()
        runner.exitCodes[HoneyBuilder.stapler] = 1
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("Kept.pkg")
        let summary = try await HoneyBuilder.build(
            schema: try flatSchema(), projectURL: project, outputURL: output,
            options: BuildOptions(signingIdentity: "Developer ID Installer: X",
                                  keychainProfile: "honey-profile", notarize: true),
            runner: runner)
        #expect(summary.signed)
        #expect(!summary.notarized)
    }

    @Test("missing links block the build before any CLI runs")
    func missingLinksBlockBuild() async throws {
        let (project, _) = try fixtureProject()
        let runner = MockProcessRunner()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("Never.pkg")
        // Break the payload link; the build must fail before any CLI runs.
        var schema = try flatSchema()
        schema.updatePayloadItem(toComponent: "Example", destination: "/usr/local/bin/tool",
                                 mode: .relative, path: "../artifacts/nope")
        await #expect(throws: HoneyBuildError.self) {
            _ = try await HoneyBuilder.build(
                schema: schema, projectURL: project,
                outputURL: output, runner: runner)
        }
        #expect(runner.calls.isEmpty)
    }

    @Test("DMG signing order: pkg signed first, then wrap, then DMG chain (§13)")
    func dmgSigningOrder() async throws {
        let (project, root) = try fixtureProject()
        defer { try? FileManager.default.removeItem(at: root) }
        var schema = try flatSchema()
        let runner = MockProcessRunner()
        let options = BuildOptions(signingIdentity: "Developer ID Installer: Example (TEAMID)",
                                   applicationIdentity: "Developer ID Application: Example (TEAMID)",
                                   keychainProfile: "Notary", notarize: true)
        let dmgURL = root.appendingPathComponent("Example.dmg")
        _ = try await HoneyBuilder.buildAndBundle(
            schema: schema, projectURL: project, dmgURL: dmgURL,
            options: options, runner: runner)
        let executables = runner.calls.map(\.executable)
        // pkgbuild first, then the pkg's own signing chain (productsign →
        // notarytool → stapler → spctl) runs before hdiutil wraps the pkg.
        let hdiutilIndex = try #require(executables.firstIndex(of: HoneyBuilder.hdiutil))
        let pkgSignIndex = try #require(executables.firstIndex(of: HoneyBuilder.productsign))
        #expect(pkgSignIndex < hdiutilIndex)
        // After the wrap: codesign on the DMG, then notarytool, stapler, spctl.
        let afterWrap = Array(executables[hdiutilIndex...])
        #expect(afterWrap == [HoneyBuilder.hdiutil, HoneyBuilder.codesign,
                              HoneyBuilder.xcrun, HoneyBuilder.stapler, HoneyBuilder.spctl])
        // The DMG is signed with codesign (-s) using the Application
        // identity — Installer identities cannot sign code.
        let codesignCalls = runner.calls.filter { $0.executable == HoneyBuilder.codesign }
        #expect(codesignCalls.count == 1)
        #expect(codesignCalls.first?.arguments.contains("-s") == true)
        #expect(codesignCalls.first?.arguments.contains(
            "Developer ID Application: Example (TEAMID)") == true)
        // The pkg itself keeps the Installer identity (productsign).
        let productsignCalls = runner.calls.filter { $0.executable == HoneyBuilder.productsign }
        #expect(productsignCalls.first?.arguments.contains(
            "Developer ID Installer: Example (TEAMID)") == true)
    }

    @Test("unsigned DMG still notarizes and staples (chain ungated)")
    func dmgNotarizeWithoutIdentity() async throws {
        let (project, root) = try fixtureProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = MockProcessRunner()
        let options = BuildOptions(keychainProfile: "Notary", notarize: true)
        let dmgURL = root.appendingPathComponent("Example.dmg")
        _ = try await HoneyBuilder.buildAndBundle(
            schema: try flatSchema(), projectURL: project, dmgURL: dmgURL,
            options: options, runner: runner)
        let executables = runner.calls.map(\.executable)
        let hdiutilIndex = try #require(executables.firstIndex(of: HoneyBuilder.hdiutil))
        #expect(Array(executables[hdiutilIndex...]) ==
                [HoneyBuilder.hdiutil, HoneyBuilder.xcrun, HoneyBuilder.stapler,
                 HoneyBuilder.spctl])
        #expect(!executables.contains(HoneyBuilder.codesign))
    }

    @Test("hdiutil and ditto argv")
    func wrapAndZipArgv() {
        let wrap = HoneyBuilder.hdiutilWrapArguments(
            volname: "Example",
            srcFolder: URL(fileURLWithPath: "/tmp/dmg-src"),
            dmgURL: URL(fileURLWithPath: "/tmp/Example.dmg"))
        #expect(wrap == ["create", "-volname", "Example", "-srcfolder", "/tmp/dmg-src",
                         "-ov", "-format", "UDZO", "/tmp/Example.dmg"])
        let zip = HoneyBuilder.dittoZipArguments(
            sourceURL: URL(fileURLWithPath: "/tmp/Example.honeypkg"),
            zipURL: URL(fileURLWithPath: "/tmp/Example.honeypkg.zip"))
        #expect(zip == ["-c", "-k", "--sequesterRsrc", "--keepParent",
                        "/tmp/Example.honeypkg", "/tmp/Example.honeypkg.zip"])
        let disk = HoneyBuilder.diskutilImageArguments(
            volname: "Example",
            srcFolder: URL(fileURLWithPath: "/tmp/dmg-src"),
            dmgURL: URL(fileURLWithPath: "/tmp/Example.dmg"))
        #expect(disk == ["image", "create", "from", "--format", "UDZO",
                         "--volumeName", "Example", "/tmp/dmg-src",
                         "/tmp/Example.dmg"])
        #expect(HoneyBuilder.spctlPurgeArguments() == ["--purge"])
    }
}

@Suite("HoneyStager — staged copies only (WP4)")
struct HoneyStagerTests {

    @Test("scripts chmod +x on staged copy, source untouched; permissions applied")
    func stagedPermissions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeystage-\(UUID().uuidString)", isDirectory: true)
        let artifacts = root.appendingPathComponent("artifacts", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        let tool = artifacts.appendingPathComponent("tool")
        let script = artifacts.appendingPathComponent("preinstall")
        try "tool".write(to: tool, atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: tool.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: script.path)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0"))
        schema.appendPayloadItem(toComponent: "Example", HoneyPayloadItem(
            destination: "/usr/local/bin/tool", sourceMode: .relative,
            path: "../artifacts/tool", permissions: "755"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .preinstall, sourceMode: .relative, path: "../artifacts/preinstall"))

        let stageRoot = root.appendingPathComponent("stage", isDirectory: true)
        let staged = try HoneyStager.stage(
            schema: schema, projectURL: project, into: stageRoot,
            runner: MockProcessRunner())

        let component = try #require(staged["Example"])
        let stagedScript = try #require(component.scriptsURL)
            .appendingPathComponent("preinstall")
        let stagedMode = try FileManager.default.attributesOfItem(
            atPath: stagedScript.path)[.posixPermissions] as? NSNumber
        #expect(stagedMode?.intValue == 0o755)
        let sourceMode = try FileManager.default.attributesOfItem(
            atPath: script.path)[.posixPermissions] as? NSNumber
        #expect(sourceMode?.intValue == 0o644) // source untouched

        let stagedTool = try #require(component.payloadURL)
            .appendingPathComponent("usr/local/bin/tool")
        let toolMode = try FileManager.default.attributesOfItem(
            atPath: stagedTool.path)[.posixPermissions] as? NSNumber
        #expect(toolMode?.intValue == 0o755)
    }

    @Test("user folders stage as empty 0o755 directories")
    func stagedFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeystage-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0",
            folders: [HoneyFolder(destination: "/Library/Widgets"),
                      HoneyFolder(destination: "/usr/local/share/docs")]))

        let stageRoot = root.appendingPathComponent("stage", isDirectory: true)
        let staged = try HoneyStager.stage(
            schema: schema, projectURL: project, into: stageRoot,
            runner: MockProcessRunner())

        let component = try #require(staged["Example"])
        let payloadURL = try #require(component.payloadURL)
        for folder in ["Library/Widgets", "usr/local/share/docs"] {
            let folderURL = payloadURL.appendingPathComponent(folder, isDirectory: true)
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(
                atPath: folderURL.path, isDirectory: &isDirectory))
            #expect(isDirectory.boolValue)
            let mode = try FileManager.default.attributesOfItem(
                atPath: folderURL.path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o755)
        }
    }

    @Test("do not modify item keeps the source's mode on the staged copy")
    func stagedDoNotModifyItem() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeystage-\(UUID().uuidString)", isDirectory: true)
        let artifacts = root.appendingPathComponent("artifacts", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        let tool = artifacts.appendingPathComponent("tool")
        try "tool".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: tool.path)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0"))
        schema.appendPayloadItem(toComponent: "Example", HoneyPayloadItem(
            destination: "/usr/local/bin/tool", sourceMode: .relative,
            path: "../artifacts/tool", permissions: "755", doNotModify: true))

        let stageRoot = root.appendingPathComponent("stage", isDirectory: true)
        let staged = try HoneyStager.stage(
            schema: schema, projectURL: project, into: stageRoot,
            runner: MockProcessRunner())

        let component = try #require(staged["Example"])
        let stagedTool = try #require(component.payloadURL)
            .appendingPathComponent("usr/local/bin/tool")
        let mode = try FileManager.default.attributesOfItem(
            atPath: stagedTool.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o644) // source mode kept, "755" not applied
    }

    @Test("folder permissions apply unless do not modify")
    func stagedDoNotModifyFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeystage-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0",
            folders: [HoneyFolder(destination: "/Library/Widgets",
                                   permissions: "700"),
                      HoneyFolder(destination: "/usr/local/share/docs",
                                   permissions: "700", doNotModify: true)]))

        let stageRoot = root.appendingPathComponent("stage", isDirectory: true)
        let staged = try HoneyStager.stage(
            schema: schema, projectURL: project, into: stageRoot,
            runner: MockProcessRunner())

        let component = try #require(staged["Example"])
        let payloadURL = try #require(component.payloadURL)
        let applied = try FileManager.default.attributesOfItem(
            atPath: payloadURL
                .appendingPathComponent("Library/Widgets", isDirectory: true).path
        )[.posixPermissions] as? NSNumber
        #expect(applied?.intValue == 0o700)
        let untouched = try FileManager.default.attributesOfItem(
            atPath: payloadURL
                .appendingPathComponent("usr/local/share/docs", isDirectory: true).path
        )[.posixPermissions] as? NSNumber
        #expect(untouched?.intValue == 0o755) // creation default, "700" not applied
    }

    @Test("helpers stage under their own file names, chmod +x on staged copies")
    func stagedHelpersDistinctAndExecutable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeystage-\(UUID().uuidString)", isDirectory: true)
        let artifacts = root.appendingPathComponent("artifacts", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        let helperA = artifacts.appendingPathComponent("helper-a")
        let helperB = artifacts.appendingPathComponent("helper-b")
        try "echo a".write(to: helperA, atomically: true, encoding: .utf8)
        try "echo b".write(to: helperB, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: helperA.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: helperB.path)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .helper, sourceMode: .relative, path: "../artifacts/helper-a"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .helper, sourceMode: .relative, path: "../artifacts/helper-b"))

        let stageRoot = root.appendingPathComponent("stage", isDirectory: true)
        let staged = try HoneyStager.stage(
            schema: schema, projectURL: project, into: stageRoot,
            runner: MockProcessRunner())

        let component = try #require(staged["Example"])
        let scriptsURL = try #require(component.scriptsURL)
        for name in ["helper-a", "helper-b"] {
            let stagedHelper = scriptsURL.appendingPathComponent(name)
            #expect(FileManager.default.fileExists(atPath: stagedHelper.path))
            let mode = try FileManager.default.attributesOfItem(
                atPath: stagedHelper.path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o755)
        }
        // Sources untouched, staged copies got the executable bits.
        for source in [helperA, helperB] {
            let mode = try FileManager.default.attributesOfItem(
                atPath: source.path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o644)
        }
    }
}

@Suite("HoneyProjectExporter — Share as .zip (WP4)")
struct HoneyProjectExporterTests {

    @Test("bundle rewrite copies sources into the temp copy and rewrites modes")
    func shareBundleRewrite() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeyshare-\(UUID().uuidString)", isDirectory: true)
        let artifacts = root.appendingPathComponent("artifacts", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        try "tool".write(to: artifacts.appendingPathComponent("tool"),
                         atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0".write(to: artifacts.appendingPathComponent("preinstall"),
                                      atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0".write(to: artifacts.appendingPathComponent("helper-a.sh"),
                                      atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0".write(to: artifacts.appendingPathComponent("helper-b.sh"),
                                      atomically: true, encoding: .utf8)

        var schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        schema.appendComponent(HoneyComponent(
            name: "Example", identifier: "com.example.app", version: "1.0"))
        schema.appendPayloadItem(toComponent: "Example", HoneyPayloadItem(
            destination: "/usr/local/bin/tool", sourceMode: .relative,
            path: "../artifacts/tool"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .preinstall, sourceMode: .relative, path: "../artifacts/preinstall"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .helper, sourceMode: .relative, path: "../artifacts/helper-a.sh"))
        schema.appendScript(toComponent: "Example", HoneyScriptItem(
            role: .helper, sourceMode: .relative, path: "../artifacts/helper-b.sh"))

        let copy = try HoneyProjectExporter.shareCopy(
            from: project, schema: schema, bundleLinks: true)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }

        let bundledTool = copy.appendingPathComponent(
            "Components/Example/Payload/usr/local/bin/tool")
        #expect(FileManager.default.fileExists(atPath: bundledTool.path))
        let bundledScript = copy.appendingPathComponent(
            "Components/Example/Scripts/preinstall")
        #expect(FileManager.default.fileExists(atPath: bundledScript.path))

        let rewritten = try HoneySchema(
            data: Data(contentsOf: copy.appendingPathComponent("schema.json")))
        let component = try #require(rewritten.components.first)
        #expect(component.payloadItems.first?.sourceMode == .bundled)
        #expect(component.payloadItems.first?.path ==
                "Components/Example/Payload/usr/local/bin/tool")
        #expect(component.scripts.first?.sourceMode == .bundled)
        #expect(component.scripts.first?.path == "Components/Example/Scripts/preinstall")
        // Helpers keep their source file names (no collision on the shared role).
        let helperA = copy.appendingPathComponent(
            "Components/Example/Scripts/helper-a.sh")
        let helperB = copy.appendingPathComponent(
            "Components/Example/Scripts/helper-b.sh")
        #expect(FileManager.default.fileExists(atPath: helperA.path))
        #expect(FileManager.default.fileExists(atPath: helperB.path))
        #expect(component.scripts.count == 3)
        #expect(component.scripts[1].sourceMode == .bundled)
        #expect(component.scripts[1].path == "Components/Example/Scripts/helper-a.sh")
        #expect(component.scripts[2].path == "Components/Example/Scripts/helper-b.sh")
    }

    @Test("keep-as-is copies the project unchanged")
    func shareKeepAsIs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("honeyshare2-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("Example.honeypkg", isDirectory: true)
        try FileManager.default.createDirectory(at: project,
                                                withIntermediateDirectories: true)
        let schema = try HoneySchema.newProject(
            name: "Example", identifier: "com.example.app",
            version: "1.0", kind: .flat)
        try schema.data().write(to: project.appendingPathComponent("schema.json"))

        let copy = try HoneyProjectExporter.shareCopy(
            from: project, schema: schema, bundleLinks: false)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        let copied = try HoneySchema(
            data: Data(contentsOf: copy.appendingPathComponent("schema.json")))
        #expect(copied == schema)
    }
}
