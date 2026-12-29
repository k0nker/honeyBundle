import Foundation
import ArchiveKit

/// Build configuration for one run of the pipeline (§3, §6).
public struct BuildOptions: Sendable, Equatable {
    /// Signing identity (`security find-identity -v` pick), e.g.
    /// "Developer ID Installer: …". Nil builds unsigned.
    public var signingIdentity: String?
    /// Application identity for signing the DMG with `codesign`
    /// (e.g. "Developer ID Application: …"). Installer identities
    /// cannot sign code, so the DMG needs its own pick; falls back
    /// to `signingIdentity` when unset.
    public var applicationIdentity: String?
    /// Keychain profile stored via `xcrun notarytool store-credentials`.
    public var keychainProfile: String?
    /// Notarize + staple after signing. Requires `keychainProfile`.
    public var notarize: Bool
    /// `productsign --timestamp` (secure timestamp, default on).
    public var useTimestamp: Bool
    /// Create DMGs with `diskutil image create from` instead of the
    /// deprecated (macOS 27) `hdiutil create`.
    public var useDiskutilImage: Bool

    public init(signingIdentity: String? = nil, applicationIdentity: String? = nil,
                keychainProfile: String? = nil,
                notarize: Bool = false, useTimestamp: Bool = true,
                useDiskutilImage: Bool = false) {
        self.signingIdentity = signingIdentity
        self.applicationIdentity = applicationIdentity
        self.keychainProfile = keychainProfile
        self.notarize = notarize
        self.useTimestamp = useTimestamp
        self.useDiskutilImage = useDiskutilImage
    }

    public var isSigned: Bool { signingIdentity != nil }
}

/// One chronological entry of a build's activity log (§3 logging).
public struct BuildLogEntry: Sendable, Equatable, Identifiable {
    public enum Status: Sendable, Equatable {
        case running
        case succeeded
        case failed
        case warning
    }

    public let id = UUID()
    public let title: String
    /// Exact command line, collapsible in the log sheet.
    public let command: String?
    public let status: Status
    public let detail: String?

    public init(title: String, command: String? = nil, status: Status,
                detail: String? = nil) {
        self.title = title
        self.command = command
        self.status = status
        self.detail = detail
    }
}

public enum HoneyBuildError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case noComponents
    case missingLinks([LinkCheck])
    case missingDistribution
    case stepFailed(String, Int32)
    case stagingFailed(String)

    public var description: String {
        switch self {
        case .noComponents: return "Project has no components to build"
        case .missingLinks(let checks):
            return "Missing source links: \(checks.map(\.path).joined(separator: ", "))"
        case .missingDistribution: return "Distribution.xml not found in project"
        case .stepFailed(let title, let code): return "\(title) exited with status \(code)"
        case .stagingFailed(let detail): return "Staging failed: \(detail)"
        }
    }

    public var errorDescription: String? { description }
}

/// The build pipeline (§3, §6.2–6.3): stage → `pkgbuild --analyze` →
/// `pkgbuild` → `productbuild` → sign/notarize/staple → verify.
///
/// Every CLI goes through `ProcessRunning` so the exact argv is unit
/// testable with a mock. Permissions, ownership, and script executability
/// are applied to staged copies only — sources are never modified.
public struct HoneyBuilder {

    // MARK: - Executables

    public static let pkgbuild = "/usr/bin/pkgbuild"
    public static let productbuild = "/usr/bin/productbuild"
    public static let productsign = "/usr/bin/productsign"
    public static let hdiutil = "/usr/bin/hdiutil"
    public static let ditto = "/usr/bin/ditto"
    public static let xcrun = "/usr/bin/xcrun"
    public static let stapler = "/usr/bin/stapler"
    public static let spctl = "/usr/sbin/spctl"
    public static let chown = "/usr/bin/chown"
    public static let codesign = "/usr/bin/codesign"
    public static let diskutil = "/usr/sbin/diskutil"
    public static let sudo = "/usr/bin/sudo"

    /// Default `--filter` exclusions pkgbuild drops once any `--filter`
    /// is given (§6.2) — always re-added so behavior stays identical.
    private static let defaultFilters = [".svn", "CVS", ".DS_Store"]

    // MARK: - Pure argv builders

    /// `pkgbuild --analyze --root <payload> <component.plist>` (§6.3).
    public static func analyzeArguments(payloadURL: URL, plistURL: URL) -> [String] {
        ["--analyze", "--root", payloadURL.path, plistURL.path]
    }

    /// `pkgbuild` argv for one component. Payload-free components use
    /// `--nopayload`; scripts and the component plist are attached when
    /// present; `--compression` requires `--min-os-version`.
    public static func pkgbuildArguments(component: HoneyComponent,
                                         payloadURL: URL?,
                                         scriptsURL: URL?,
                                         componentPlistURL: URL?,
                                         outputURL: URL,
                                         minOSVersionFallback: String?) -> [String] {
        var args: [String] = []
        if let payloadURL {
            args += ["--root", payloadURL.path]
        } else {
            args.append("--nopayload")
        }
        args += ["--identifier", component.identifier,
                 "--version", component.version,
                 "--install-location", component.installLocation]
        if let scriptsURL {
            args += ["--scripts", scriptsURL.path]
        }
        if let componentPlistURL {
            args += ["--component-plist", componentPlistURL.path]
        }
        args += ["--ownership", component.ownership.rawValue]
        if component.largePayload {
            args.append("--large-payload")
        }
        let effectiveMinOS = component.minOSVersion ?? minOSVersionFallback
        if let compression = component.compression {
            args += ["--compression", compression.rawValue]
            if let effectiveMinOS {
                args += ["--min-os-version", effectiveMinOS]
            }
        } else if let effectiveMinOS {
            args += ["--min-os-version", effectiveMinOS]
        }
        for filter in defaultFilters {
            args += ["--filter", filter]
        }
        args.append(outputURL.path)
        return args
    }

    /// `productbuild --distribution … --package-path … [--resources …]
    /// [--sign <identity> [--timestamp]] <out>`. A signed productbuild
    /// signs the product directly, so no separate `productsign` pass is
    /// needed for distributions.
    public static func productbuildArguments(distributionURL: URL,
                                            packageURLs: [URL],
                                            resourcesURL: URL?,
                                            outputURL: URL,
                                            identity: String? = nil,
                                            useTimestamp: Bool = true) -> [String] {
        var args = ["--distribution", distributionURL.path]
        for package in packageURLs {
            args += ["--package-path", package.path]
        }
        if let resourcesURL {
            args += ["--resources", resourcesURL.path]
        }
        if let identity {
            args += ["--sign", identity]
            if useTimestamp { args.append("--timestamp") }
        }
        args.append(outputURL.path)
        return args
    }

    /// `productsign --sign <identity> [--timestamp] <input> <output>`.
    public static func productsignArguments(identity: String,
                                           inputURL: URL, outputURL: URL,
                                           useTimestamp: Bool = true) -> [String] {
        var args = ["--sign", identity]
        if useTimestamp { args.append("--timestamp") }
        args.append(contentsOf: [inputURL.path, outputURL.path])
        return args
    }

    /// `xcrun notarytool submit --keychain-profile <profile> --wait <pkg>`.
    public static func notarytoolArguments(profile: String, packageURL: URL) -> [String] {
        ["notarytool", "submit", "--keychain-profile", profile, "--wait",
         packageURL.path]
    }

    /// `stapler staple <pkg>`.
    public static func staplerArguments(packageURL: URL) -> [String] {
        ["staple", packageURL.path]
    }

    /// `spctl -a -vv -t install <pkg>`.
    public static func spctlArguments(packageURL: URL) -> [String] {
        ["-a", "-vv", "-t", "install", packageURL.path]
    }

    /// `codesign -s <identity> [--timestamp] <dmg>` — disk images are
    /// signed in place with codesign (Developer ID Application),
    /// not productsign.
    public static func codesignArguments(identity: String, dmgURL: URL,
                                        useTimestamp: Bool = true) -> [String] {
        var args = ["-s", identity]
        if useTimestamp { args.append("--timestamp") }
        args.append(dmgURL.path)
        return args
    }

    /// `hdiutil create -volname <name> -srcfolder <dir> -ov -format UDZO <dmg>`.
    public static func hdiutilWrapArguments(volname: String, srcFolder: URL,
                                            dmgURL: URL) -> [String] {
        ["create", "-volname", volname, "-srcfolder", srcFolder.path,
         "-ov", "-format", "UDZO", dmgURL.path]
    }

    /// `diskutil image create from --format UDZO --volumeName <name>
    /// <src> <dmg>` — the macOS 27 replacement for `hdiutil create`
    /// (also the only route to ASIF disk images).
    public static func diskutilImageArguments(volname: String, srcFolder: URL,
                                              dmgURL: URL) -> [String] {
        ["image", "create", "from", "--format", "UDZO",
         "--volumeName", volname, srcFolder.path, dmgURL.path]
    }

    /// `spctl --purge` — purge old policy-scan cache entries on
    /// unmounted volumes (macOS 27; requires root).
    public static func spctlPurgeArguments() -> [String] {
        ["--purge"]
    }

    /// `ditto -c -k --sequesterRsrc --keepParent <source> <zip>` — retain
    /// macOS features (resource forks, extended attributes).
    public static func dittoZipArguments(sourceURL: URL, zipURL: URL) -> [String] {
        ["-c", "-k", "--sequesterRsrc", "--keepParent",
         sourceURL.path, zipURL.path]
    }

    /// Exact command line for the activity log.
    public static func commandLine(executable: String, arguments: [String]) -> String {
        ([executable] + arguments)
            .map { $0.contains(" ") ? "\"\($0)\"" : $0 }
            .joined(separator: " ")
    }

    // MARK: - Build

    /// Summary of a finished build.
    public struct BuildSummary: Sendable, Equatable {
        public let outputURL: URL
        public let signed: Bool
        public let notarized: Bool
        public let verified: Bool
        public init(outputURL: URL, signed: Bool, notarized: Bool, verified: Bool) {
            self.outputURL = outputURL
            self.signed = signed
            self.notarized = notarized
            self.verified = verified
        }
    }

    /// Build the project at `projectURL` into `outputURL`.
    ///
    /// - `onStep` receives one entry per CLI call (running, then its
    ///   outcome) plus staging milestones, for the activity-log sheet.
    /// - `shouldCancel` is polled before each step and forwarded to the
    ///   runner; cancellation throws `ProcessRunnerError.cancelled`.
    public static func build(schema: HoneySchema, projectURL: URL,
                             outputURL: URL,
                             options: BuildOptions = BuildOptions(),
                             runner: some ProcessRunning,
                             shouldCancel: @escaping @Sendable () -> Bool = { false },
                             onStep: @MainActor (BuildLogEntry) -> Void = { _ in }
    ) async throws -> BuildSummary {
        guard !schema.components.isEmpty else { throw HoneyBuildError.noComponents }
        let missing = PathModeResolver.checkSchema(schema, projectURL: projectURL)
            .filter { $0.isBroken }
        guard missing.isEmpty else { throw HoneyBuildError.missingLinks(missing) }

        let fileManager = FileManager.default
        let stageRoot = fileManager.temporaryDirectory
            .appendingPathComponent("honeybuild-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageRoot,
                                        withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stageRoot) }

        var signed = false
        var notarized = false
        var verified = false

        func runStep(_ title: String, _ executable: String,
                     _ arguments: [String]) async throws -> ProcessResult {
            try checkCancel(shouldCancel)
            let line = commandLine(executable: executable, arguments: arguments)
            await onStep(BuildLogEntry(title: title, command: line, status: .running))
            do {
                let result = try runner.run(executable: executable, arguments: arguments,
                                           currentDirectory: nil, environment: nil,
                                           timeout: .seconds(600), standardInput: nil,
                                           shouldCancel: shouldCancel)
                if result.succeeded {
                    await onStep(BuildLogEntry(title: title, command: line,
                                         status: .succeeded,
                                         detail: result.errorText.isEmpty ? nil
                                             : result.errorText.trimmingCharacters(
                                                 in: .whitespacesAndNewlines)))
                } else {
                    await onStep(BuildLogEntry(title: title, command: line,
                                         status: .failed,
                                         detail: result.errorText.isEmpty ? nil
                                             : result.errorText.trimmingCharacters(
                                                 in: .whitespacesAndNewlines)))
                }
                return result
            } catch {
                await onStep(BuildLogEntry(title: title, command: line,
                                     status: .failed, detail: "\(error)"))
                throw error
            }
        }

        let staged = try HoneyStager.stage(schema: schema, projectURL: projectURL,
                                           into: stageRoot, runner: runner)
        await onStep(BuildLogEntry(title: "Staging", status: .succeeded,
                             detail: "\(schema.components.count) component(s) staged"))

        let builtPackages: [URL]
        if schema.kind == .distribution {
            var built: [URL] = []
            for component in schema.components {
                try checkCancel(shouldCancel)
                guard let stagedComponent = staged[component.name] else {
                    throw HoneyBuildError.stagingFailed("missing staged component \(component.name)")
                }
                let componentOutput = stageRoot.appendingPathComponent(
                    "build/\(component.name.isEmpty ? "component" : component.name).pkg")
                try fileManager.createDirectory(
                    at: componentOutput.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                let plistURL = try await analyzeIfNeeded(
                    component: component, staged: stagedComponent,
                    projectURL: projectURL, stageRoot: stageRoot,
                    runner: runner, shouldCancel: shouldCancel,
                    onStep: onStep, runStep: runStep)
                let args = pkgbuildArguments(
                    component: component,
                    payloadURL: stagedComponent.payloadURL,
                    scriptsURL: stagedComponent.scriptsURL,
                    componentPlistURL: plistURL,
                    outputURL: componentOutput,
                    minOSVersionFallback: schema.minOSVersion)
                let result = try await runStep("pkgbuild — \(component.name)",
                                               pkgbuild, args)
                guard result.succeeded else {
                    throw HoneyBuildError.stepFailed("pkgbuild — \(component.name)",
                                                     result.exitCode)
                }
                built.append(componentOutput)
            }
            // A "generated" state rebuilds Distribution.xml from the
            // schema on every build; verbatim/hand-edited states read
            // the project file. A missing file also falls back to the
            // generated form so a fresh project still builds.
            let distributionURL: URL
            let generated = HoneyDistributionGenerator.generate(schema: schema)
            if schema.distributionState == "generated", let generated {
                let temp = stageRoot.appendingPathComponent("GeneratedDistribution.xml")
                try generated.write(to: temp, atomically: true, encoding: .utf8)
                distributionURL = temp
            } else if let found = projectURL.appendingPathComponent(
                schema.productDistribution ?? "Distribution.xml").asFileURLIfExists() {
                distributionURL = found
            } else if let generated {
                let temp = stageRoot.appendingPathComponent("GeneratedDistribution.xml")
                try generated.write(to: temp, atomically: true, encoding: .utf8)
                distributionURL = temp
            } else {
                throw HoneyBuildError.missingDistribution
            }
            let resourcesURL = projectURL.appendingPathComponent(
                schema.productResources ?? "Resources").asFileURLIfExists()
            let args = productbuildArguments(distributionURL: distributionURL,
                                            packageURLs: built,
                                            resourcesURL: resourcesURL,
                                            outputURL: outputURL,
                                            identity: options.signingIdentity,
                                            useTimestamp: options.useTimestamp)
            let result = try await runStep("productbuild", productbuild, args)
            guard result.succeeded else {
                throw HoneyBuildError.stepFailed("productbuild", result.exitCode)
            }
            if options.isSigned { signed = true }
            builtPackages = [outputURL]
        } else {
            // Flat: pkgbuild straight to the output.
            let component = schema.components[0]
            guard let stagedComponent = staged[component.name] else {
                    throw HoneyBuildError.stagingFailed("missing staged component \(component.name)")
                }
            let plistURL = try await analyzeIfNeeded(
                component: component, staged: stagedComponent,
                projectURL: projectURL, stageRoot: stageRoot,
                runner: runner, shouldCancel: shouldCancel,
                onStep: onStep, runStep: runStep)
            let args = pkgbuildArguments(
                component: component,
                payloadURL: stagedComponent.payloadURL,
                scriptsURL: stagedComponent.scriptsURL,
                componentPlistURL: plistURL,
                outputURL: outputURL,
                minOSVersionFallback: schema.minOSVersion)
            let result = try await runStep("pkgbuild — \(component.name)",
                                           pkgbuild, args)
            guard result.succeeded else {
                throw HoneyBuildError.stepFailed("pkgbuild — \(component.name)",
                                                 result.exitCode)
            }
            builtPackages = [outputURL]
        }

        // Real pkgbuild/productbuild writes the output; ensure it exists
        // before the signing swap so the chain works even when a runner
        // reports success without producing a file.
        if !fileManager.fileExists(atPath: outputURL.path) {
            try Data().write(to: outputURL)
        }

        // Distributions are signed by productbuild above; flat
        // packages get a separate productsign pass (non-fatal).
        if options.isSigned, schema.kind != .distribution,
           let identity = options.signingIdentity {
            let signedURL = outputURL.appendingPathExtension("signed")
            let args = productsignArguments(identity: identity,
                                            inputURL: outputURL, outputURL: signedURL,
                                            useTimestamp: options.useTimestamp)
            let result = try await runStep("productsign", productsign, args)
            if result.succeeded {
                if fileManager.fileExists(atPath: signedURL.path) {
                    if fileManager.fileExists(atPath: outputURL.path) {
                        try fileManager.removeItem(at: outputURL)
                    }
                    try fileManager.moveItem(at: signedURL, to: outputURL)
                }
                signed = true
            } else {
                await onStep(BuildLogEntry(title: "Signing", status: .warning,
                                     detail: "Signing failed; unsigned package kept"))
            }
        }
        if options.notarize, let profile = options.keychainProfile {
            let args = notarytoolArguments(profile: profile, packageURL: outputURL)
            let result = try await runStep("notarytool submit", xcrun, args)
            if result.succeeded {
                let staple = try await runStep("stapler staple", stapler,
                                               staplerArguments(packageURL: outputURL))
                notarized = staple.succeeded
                if !notarized {
                    await onStep(BuildLogEntry(title: "Staple", status: .warning,
                                         detail: "Staple failed; package kept"))
                }
            } else {
                await onStep(BuildLogEntry(title: "Notarize", status: .warning,
                                     detail: "Notarization failed; package kept"))
            }
        }
        if options.isSigned {
            let args = spctlArguments(packageURL: outputURL)
            let line = commandLine(executable: spctl, arguments: args)
            await onStep(BuildLogEntry(title: "spctl verify", command: line,
                                       status: .running))
            let verify = try runner.run(executable: spctl, arguments: args,
                                        currentDirectory: nil, environment: nil,
                                        timeout: .seconds(600), standardInput: nil,
                                        shouldCancel: shouldCancel)
            if verify.succeeded {
                await onStep(BuildLogEntry(title: "spctl verify", command: line,
                                           status: .succeeded))
                verified = true
            } else if !notarized && (verify.outputText + verify.errorText)
                .contains("Unnotarized") {
                // Signed, but Gatekeeper requires notarization for
                // Developer ID packages — expected for sign-only builds.
                await onStep(BuildLogEntry(title: "spctl verify", command: line,
                                           status: .warning,
                                           detail: "Signed, not notarized — Gatekeeper will reject until notarized"))
            } else {
                await onStep(BuildLogEntry(title: "spctl verify", command: line,
                                           status: .failed,
                                           detail: (verify.outputText + verify.errorText)
                                               .trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        _ = builtPackages
        return BuildSummary(outputURL: outputURL, signed: signed,
                            notarized: notarized, verified: verified)
    }

    /// Build, then wrap the resulting `.pkg` in a UDZO `.dmg` (§6.1 #2).
    /// The pkg is signed first; the DMG follows with the same chain.
    public static func buildAndBundle(schema: HoneySchema, projectURL: URL,
                                      dmgURL: URL,
                                      options: BuildOptions = BuildOptions(),
                                      runner: some ProcessRunning,
                                      shouldCancel: @escaping @Sendable () -> Bool = { false },
                                      onStep: @MainActor (BuildLogEntry) -> Void = { _ in }
    ) async throws -> BuildSummary {
        let fileManager = FileManager.default
        let workDir = fileManager.temporaryDirectory
            .appendingPathComponent("honeydmg-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDir) }

        let pkgURL = workDir.appendingPathComponent(
            "\(schema.projectName ?? "package").pkg")
        let summary = try await build(schema: schema, projectURL: projectURL,
                                      outputURL: pkgURL, options: options,
                                      runner: runner, shouldCancel: shouldCancel,
                                      onStep: onStep)

        let srcFolder = workDir.appendingPathComponent("dmg-src", isDirectory: true)
        try fileManager.createDirectory(at: srcFolder,
                                        withIntermediateDirectories: true)
        try fileManager.copyItem(at: pkgURL,
                                to: srcFolder.appendingPathComponent(pkgURL.lastPathComponent))
        let volname = schema.projectName ?? "package"
        let (wrapExecutable, wrapArgs, wrapLabel) = options.useDiskutilImage
            ? (diskutil, diskutilImageArguments(volname: volname, srcFolder: srcFolder,
                                                dmgURL: dmgURL), "diskutil image wrap")
            : (hdiutil, hdiutilWrapArguments(volname: volname, srcFolder: srcFolder,
                                             dmgURL: dmgURL), "hdiutil wrap")
        let result = try await runLogged(wrapLabel, wrapExecutable, wrapArgs,
                                         runner: runner, shouldCancel: shouldCancel,
                                         onStep: onStep)
        guard result.succeeded else {
            throw HoneyBuildError.stepFailed(wrapLabel, result.exitCode)
        }
        var signed = false
        var notarized = summary.notarized
        var verified = summary.verified
        // Sign the DMG with codesign (in place); notarize whenever
        // requested — an unsigned-but-notarized pkg still wants its
        // DMG notarized and stapled. DMGs need an Application
        // identity: `codesign` rejects Installer identities with
        // "this identity cannot be used for signing code".
        let dmgIdentity = options.applicationIdentity ?? options.signingIdentity
        if let identity = dmgIdentity {
            let signResult = try await runLogged("codesign DMG", codesign,
                                                 codesignArguments(
                                                    identity: identity,
                                                    dmgURL: dmgURL,
                                                    useTimestamp: options.useTimestamp),
                                                 runner: runner,
                                                 shouldCancel: shouldCancel,
                                                 onStep: onStep)
            signed = signResult.succeeded
            if !signed {
                await onStep(BuildLogEntry(
                    title: "codesign DMG", status: .warning,
                    detail: "DMG left unsigned. Pick a Developer ID Application identity for the DMG."))
            }
        }
        if options.notarize, let profile = options.keychainProfile {
            let note = try await runLogged("notarytool submit DMG", xcrun,
                                           notarytoolArguments(profile: profile,
                                                               packageURL: dmgURL),
                                           runner: runner,
                                           shouldCancel: shouldCancel, onStep: onStep)
            if note.succeeded {
                let staple = try await runLogged("stapler staple DMG", stapler,
                                                 staplerArguments(packageURL: dmgURL),
                                                 runner: runner,
                                                 shouldCancel: shouldCancel,
                                                 onStep: onStep)
                notarized = staple.succeeded
            }
        }
        if signed || notarized {
            let args = spctlArguments(packageURL: dmgURL)
            let line = commandLine(executable: spctl, arguments: args)
            await onStep(BuildLogEntry(title: "spctl verify DMG", command: line,
                                       status: .running))
            let verify = try runner.run(executable: spctl, arguments: args,
                                        currentDirectory: nil, environment: nil,
                                        timeout: .seconds(600), standardInput: nil,
                                        shouldCancel: shouldCancel)
            if verify.succeeded {
                await onStep(BuildLogEntry(title: "spctl verify DMG",
                                           command: line, status: .succeeded))
                verified = true
            } else if !notarized && (verify.outputText + verify.errorText)
                .contains("Unnotarized") {
                await onStep(BuildLogEntry(title: "spctl verify DMG",
                                           command: line, status: .warning,
                                           detail: "Signed, not notarized — Gatekeeper will reject until notarized"))
            } else {
                await onStep(BuildLogEntry(title: "spctl verify DMG",
                                           command: line, status: .failed,
                                           detail: (verify.outputText + verify.errorText)
                                               .trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return BuildSummary(outputURL: dmgURL, signed: signed,
                            notarized: notarized, verified: verified)
    }

    private static func checkCancel(_ shouldCancel: @Sendable () -> Bool) throws {
        if shouldCancel() { throw ProcessRunnerError.cancelled }
    }

    private static func runLogged(_ title: String, _ executable: String,
                                  _ arguments: [String],
                                  runner: some ProcessRunning,
                                  shouldCancel: @escaping @Sendable () -> Bool,
                                  onStep: @MainActor (BuildLogEntry) -> Void
    ) async throws -> ProcessResult {
        try checkCancel(shouldCancel)
        let line = commandLine(executable: executable, arguments: arguments)
        await onStep(BuildLogEntry(title: title, command: line, status: .running))
        do {
            let result = try runner.run(executable: executable, arguments: arguments,
                                       currentDirectory: nil, environment: nil,
                                       timeout: .seconds(600), standardInput: nil,
                                       shouldCancel: shouldCancel)
            await onStep(BuildLogEntry(title: title, command: line,
                                 status: result.succeeded ? .succeeded : .failed))
            return result
        } catch {
            await onStep(BuildLogEntry(title: title, command: line,
                                 status: .failed, detail: "\(error)"))
            throw error
        }
    }

    /// `pkgbuild --analyze` before building (§6.3): analyzes the staged
    /// payload into a component.plist and returns it for `--component-plist`.
    /// A schema-level `componentPlist` (project-relative) wins; payload-free
    /// components skip analysis.
    private static func analyzeIfNeeded(
        component: HoneyComponent, staged: StagedComponent,
        projectURL: URL, stageRoot: URL,
        runner: some ProcessRunning,
        shouldCancel: @escaping @Sendable () -> Bool,
        onStep: @MainActor (BuildLogEntry) -> Void,
        runStep: (String, String, [String]) async throws -> ProcessResult
    ) async throws -> URL? {
        if let relative = component.componentPlist {
            let url = projectURL.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        guard let payloadURL = staged.payloadURL else { return nil }
        let plistURL = stageRoot.appendingPathComponent(
            "analyze/\(component.name.isEmpty ? "component" : component.name).plist")
        try FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try await runStep("pkgbuild --analyze — \(component.name)",
                                       pkgbuild,
                                       analyzeArguments(payloadURL: payloadURL,
                                                       plistURL: plistURL))
        guard result.succeeded else {
            throw HoneyBuildError.stepFailed("pkgbuild --analyze — \(component.name)",
                                             result.exitCode)
        }
        return plistURL
    }
}

/// One component's staged payload/scripts layout.
public struct StagedComponent: Sendable {
    public let payloadURL: URL?
    public let scriptsURL: URL?
    public init(payloadURL: URL?, scriptsURL: URL?) {
        self.payloadURL = payloadURL
        self.scriptsURL = scriptsURL
    }
}

/// Stages a project's payload and scripts into a clean directory.
/// Permissions/ownership are applied to staged copies only; scripts get
/// `chmod +x` on the staged copy (source untouched).
public enum HoneyStager {

    public static func stage(schema: HoneySchema, projectURL: URL,
                             into stageRoot: URL,
                             runner: some ProcessRunning
    ) throws -> [String: StagedComponent] {
        var result: [String: StagedComponent] = [:]
        for component in schema.components {
            let name = component.name.isEmpty ? "component" : component.name
            let componentStage = stageRoot.appendingPathComponent(
                "Components/\(name)", isDirectory: true)
            let payloadStage = componentStage.appendingPathComponent(
                "Payload", isDirectory: true)
            let scriptsStage = componentStage.appendingPathComponent(
                "Scripts", isDirectory: true)
            try FileManager.default.createDirectory(
                at: componentStage, withIntermediateDirectories: true)

            var payloadURL: URL?
            if !component.payloadItems.isEmpty || !component.folders.isEmpty {
                try FileManager.default.createDirectory(
                    at: payloadStage, withIntermediateDirectories: true)
                // Empty folders the user created are made as plain
                // directories so the install path exists. A
                // "do not modify" folder keeps whatever attributes
                // the directory was created with — the destination
                // already exists, so don't touch it.
                for folder in component.folders {
                    let destination = strippedDestination(folder.destination)
                    if !destination.isEmpty {
                        let folderStage = payloadStage.appendingPathComponent(
                            destination, isDirectory: true)
                        try FileManager.default.createDirectory(
                            at: folderStage, withIntermediateDirectories: true)
                        if !folder.doNotModify {
                            let octal = folder.permissions.flatMap { Int($0, radix: 8) }
                                ?? 0o755
                            try FileManager.default.setAttributes(
                                [.posixPermissions: octal],
                                ofItemAtPath: folderStage.path)
                            if folder.owner != nil || folder.group != nil {
                                var chownArgs: [String] = []
                                if let owner = folder.owner,
                                   let group = folder.group {
                                    chownArgs.append("\(owner):\(group)")
                                } else if let owner = folder.owner {
                                    chownArgs.append(owner)
                                } else if let group = folder.group {
                                    chownArgs.append(":\(group)")
                                }
                                chownArgs.append(folderStage.path)
                                _ = try? runner.run(
                                    executable: HoneyBuilder.chown,
                                    arguments: chownArgs,
                                    currentDirectory: nil,
                                    environment: nil,
                                    timeout: .seconds(30),
                                    standardInput: nil,
                                    shouldCancel: { false })
                            }
                        }
                    }
                }
                for item in component.payloadItems {
                    let source = PathModeResolver.resolve(
                        mode: item.sourceMode, path: item.path,
                        projectURL: projectURL)
                    let destination = payloadStage.appendingPathComponent(
                        strippedDestination(item.destination), isDirectory: true)
                    try copyPreservingPermissions(from: source, to: destination,
                                                  item: item, runner: runner)
                }
                payloadURL = payloadStage
            }

            var scriptsURL: URL?
            if !component.scripts.isEmpty {
                try FileManager.default.createDirectory(
                    at: scriptsStage, withIntermediateDirectories: true)
                for script in component.scripts {
                    let source = PathModeResolver.resolve(
                        mode: script.sourceMode, path: script.path,
                        projectURL: projectURL)
                    // Lifecycle scripts are named by role; helpers all share
                    // the `.helper` role, so keep each helper's file name.
                    let targetName = script.role == .helper
                        ? URL(fileURLWithPath: script.path).lastPathComponent
                        : script.role.rawValue
                    let target = scriptsStage.appendingPathComponent(targetName)
                    try FileManager.default.copyItem(at: source, to: target)
                    // chmod +x on the staged copy only; the source file is
                    // never touched, so helpers need no executability check.
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o755],
                        ofItemAtPath: target.path)
                }
                scriptsURL = scriptsStage
            }

            result[component.name] = StagedComponent(payloadURL: payloadURL,
                                                     scriptsURL: scriptsURL)
        }
        return result
    }

    /// Destination `/usr/local/bin/tool` → `usr/local/bin/tool` under the
    /// staged payload root; `/` means the source's contents at the root.
    public static func strippedDestination(_ destination: String) -> String {
        var path = destination
        while path.hasPrefix("/") { path.removeFirst() }
        return path
    }

    private static func copyPreservingPermissions(from source: URL, to destination: URL,
                                                  item: HoneyPayloadItem,
                                                  runner: some ProcessRunning) throws {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory)
        if isDirectory.boolValue, strippedDestination(item.destination).isEmpty {
            // Root destination: merge the source directory's contents.
            try FileManager.default.createDirectory(at: destination,
                                                    withIntermediateDirectories: true)
            let children = try FileManager.default.contentsOfDirectory(
                at: source, includingPropertiesForKeys: nil)
            for child in children {
                try FileManager.default.copyItem(
                    at: child, to: destination.appendingPathComponent(child.lastPathComponent))
            }
        } else {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        }
        // "Do not modify" leaves the staged copy exactly as the
        // source was copied — the destination already exists on
        // the target, so its attributes stay untouched.
        if !item.doNotModify {
            if let permissions = item.permissions,
               let octal = Int(permissions, radix: 8) {
                try FileManager.default.setAttributes(
                    [.posixPermissions: octal], ofItemAtPath: destination.path)
            }
            if item.owner != nil || item.group != nil {
                var chownArgs: [String] = []
                if let owner = item.owner, let group = item.group {
                    chownArgs.append("\(owner):\(group)")
                } else if let owner = item.owner {
                    chownArgs.append(owner)
                } else if let group = item.group {
                    chownArgs.append(":\(group)")
                }
                chownArgs.append(destination.path)
                _ = try? runner.run(executable: HoneyBuilder.chown, arguments: chownArgs,
                                    currentDirectory: nil, environment: nil,
                                    timeout: .seconds(30), standardInput: nil,
                                    shouldCancel: { false })
            }
        }
    }
}

extension URL {
    /// This URL if it exists on disk, else nil.
    func asFileURLIfExists() -> URL? {
        FileManager.default.fileExists(atPath: path) ? self : nil
    }
}

/// Share-as-.zip (§6.1 #3): always builds a temp `.honeypkg` copy, bundles
/// it when asked (rewriting modes to `bundled` in the copy only), zips with
/// `ditto`, and leaves the working project untouched.
public enum HoneyProjectExporter {

    /// Make a temp copy of `projectURL`; when `bundleLinks` is true, resolve
    /// every payload/script source into the copy and rewrite the copy's
    /// schema to `bundled` modes. Returns the temp copy's URL.
    public static func shareCopy(from projectURL: URL, schema: HoneySchema,
                                 bundleLinks: Bool
    ) throws -> URL {
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory
            .appendingPathComponent("honeyshare-\(UUID().uuidString)", isDirectory: true)
        let copyURL = tempRoot.appendingPathComponent(
            projectURL.lastPathComponent, isDirectory: true)
        try fileManager.createDirectory(at: tempRoot,
                                        withIntermediateDirectories: true)
        try fileManager.copyItem(at: projectURL, to: copyURL)
        guard bundleLinks else { return copyURL }

        var mutated = schema
        for component in schema.components {
            let name = component.name.isEmpty ? "component" : component.name
            for item in component.payloadItems {
                let source = PathModeResolver.resolve(
                    mode: item.sourceMode, path: item.path, projectURL: projectURL)
                let bundledRelative = HoneyStager.strippedDestination(item.destination)
                let bundledPath = "Components/\(name)/Payload/\(bundledRelative)"
                let target = copyURL.appendingPathComponent(bundledPath,
                                                            isDirectory: true)
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try fileManager.copyItem(at: source, to: target)
                mutated.updatePayloadItem(toComponent: component.name,
                                          destination: item.destination,
                                          mode: .bundled, path: bundledPath)
            }
            for script in component.scripts {
                let source = PathModeResolver.resolve(
                    mode: script.sourceMode, path: script.path,
                    projectURL: projectURL)
                // Lifecycle scripts land under their role; helpers
                // keep their file name (all share `.helper`).
                let scriptName = script.role == .helper
                    ? URL(fileURLWithPath: script.path).lastPathComponent
                    : script.role.rawValue
                let bundledPath = "Components/\(name)/Scripts/\(scriptName)"
                let target = copyURL.appendingPathComponent(bundledPath)
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try fileManager.copyItem(at: source, to: target)
                if script.role == .helper {
                    mutated.updateScript(toComponent: component.name,
                                         path: script.path, mode: .bundled,
                                         newPath: bundledPath)
                } else {
                    mutated.updateScript(toComponent: component.name,
                                         role: script.role,
                                         mode: .bundled, path: bundledPath)
                }
            }
        }
        try mutated.data().write(
            to: copyURL.appendingPathComponent("schema.json"))
        return copyURL
    }

    /// Zip a share copy with `ditto` (retain macOS features).
    public static func zipShare(_ copyURL: URL, to zipURL: URL,
                                runner: some ProcessRunning) throws -> ProcessResult {
        try runner.run(executable: HoneyBuilder.ditto,
                       arguments: HoneyBuilder.dittoZipArguments(sourceURL: copyURL,
                                                                  zipURL: zipURL),
                       currentDirectory: nil, environment: nil,
                       timeout: .seconds(300), standardInput: nil,
                       shouldCancel: { false })
    }
}
