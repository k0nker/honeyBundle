import Foundation
import Testing
@testable import PackageKit

/// WP1 fixture: unknown keys at every level, in a non-alphabetical
/// order, so round-trip checks can prove both survive.
private let fixtureJSON = #"""
{
  "futureFlag": true,
  "formatVersion": 1,
  "project": {
    "name": "Example",
    "signingHint": "Developer ID",
    "identifier": "com.example.app",
    "version": "1.0",
    "kind": "distribution",
    "minOSVersion": "13.0"
  },
  "product": {
    "distribution": "Distribution.xml",
    "customNote": "keep me",
    "resources": "Resources"
  },
  "components": [
    {
      "name": "app",
      "identifier": "com.example.app",
      "version": "1.0",
      "installLocation": "/",
      "ownership": "recommended",
      "payloadItems": [
        {
          "destination": "/Applications/Example.app",
          "sourceMode": "relative",
          "checksum": "deadbeef",
          "path": "../artifacts/Example.app",
          "owner": "root",
          "group": "wheel",
          "permissions": "0755"
        }
      ],
      "scripts": [
        { "role": "postinstall", "sourceMode": "bundled", "path": "Components/app/Scripts/postinstall" }
      ],
      "largePayload": false,
      "customNote": "nested unknown"
    }
  ]
}
"""#

@Suite("HoneyJSON — ordered codec")
struct HoneyJSONTests {
    @Test func parsesAndPreservesKeyOrder() throws {
        let value = try HoneyJSON.parse(Data(#"{"z":1,"a":2,"m":3}"#.utf8))
        let object = try #require(value.objectValue)
        #expect(object.pairs.map(\.0) == ["z", "a", "m"])
        #expect(value.int("a") == 2)
    }

    @Test func roundTripPreservesOrderAndUnknownKeys() throws {
        let parsed = try HoneyJSON.parse(fixtureJSON)
        let serialized = String(decoding: HoneyJSON.serialize(parsed), as: UTF8.self)
        let reparsed = try HoneyJSON.parse(serialized)
        #expect(reparsed == parsed)
        // Spot-check relative order survived the trip.
        let topOrder = ["futureFlag", "formatVersion", "project", "product", "components"]
            .map { serialized.range(of: "\"\($0)\"")!.lowerBound }
        #expect(topOrder == topOrder.sorted())
        let projectOrder = ["name", "signingHint", "identifier", "kind"]
            .map { serialized.range(of: "\"\($0)\"")!.lowerBound }
        #expect(projectOrder == projectOrder.sorted())
        #expect(serialized.contains("\"customNote\": \"keep me\""))
        #expect(serialized.contains("\"checksum\": \"deadbeef\""))
    }

    @Test func parsesEscapesAndSurrogatePairs() throws {
        let value = try HoneyJSON.parse(#"{"s":"a\nb\uD83D\uDE00\u0041"}"#)
        #expect(value.string("s") == "a\nb\u{1F600}A")
    }

    @Test func rejectsTrailingContent() {
        #expect(throws: HoneyJSONError.self) { _ = try HoneyJSON.parse(#"{} {}"#) }
    }
}

@Suite("HoneySchema — WP1 model")
struct HoneySchemaTests {
    @Test func typedAccessorsReadKnownFields() throws {
        let schema = try HoneySchema(text: fixtureJSON)
        #expect(schema.projectName == "Example")
        #expect(schema.identifier == "com.example.app")
        #expect(schema.kind == .distribution)
        #expect(schema.minOSVersion == "13.0")
        #expect(schema.installLocation == "/")
        #expect(schema.productDistribution == "Distribution.xml")
        let component = try #require(schema.component(named: "app"))
        #expect(component.ownership == .recommended)
        #expect(component.payloadItems.first?.destination == "/Applications/Example.app")
        #expect(component.scripts.first?.role == .postinstall)
        #expect(schema.validate().isEmpty)
    }

    @Test func rejectsHigherFormatVersion() {
        #expect(throws: HoneySchemaError.unsupportedVersion(2)) {
            _ = try HoneySchema(text: #"{"formatVersion":2,"project":{}}"#)
        }
    }

    @Test func missingFormatVersionThrows() {
        #expect(throws: HoneySchemaError.missingFormatVersion) {
            _ = try HoneySchema(text: #"{"project":{}}"#)
        }
    }

    @Test func mutationPreservesUnknownKeysAndOrder() throws {
        var schema = try HoneySchema(text: fixtureJSON)
        schema.setVersion("2.0")
        schema.setInstallLocation("/Applications")
        let text = schema.text()
        #expect(text.contains("\"version\": \"2.0\""))
        #expect(text.contains("\"signingHint\": \"Developer ID\""))
        #expect(text.contains("\"customNote\": \"nested unknown\""))
        // name still precedes signingHint, as written in the fixture.
        #expect(text.range(of: "\"name\"")!.lowerBound < text.range(of: "\"signingHint\"")!.lowerBound)
        #expect(try HoneySchema(text: text).version == "2.0")
    }

    @Test func appendComponentAndItemsPreserveTree() throws {
        var schema = try HoneySchema(text: fixtureJSON)
        schema.appendPayloadItem(toComponent: "app",
                                 HoneyPayloadItem(destination: "/Library/Example",
                                                  sourceMode: .absolute,
                                                  path: "/tmp/Example"))
        let component = try #require(schema.component(named: "app"))
        #expect(component.payloadItems.count == 2)
        #expect(component.payloadItems.last?.path == "/tmp/Example")
        #expect(schema.text().contains("\"checksum\": \"deadbeef\""))
    }

    @Test func newProjectFactoryKinds() {
        let flat = HoneySchema.newProject(name: "Flat", identifier: "com.example.flat",
                                          version: "1.0", kind: .flat)
        #expect(flat.kind == .flat)
        #expect(flat.installLocation == "/")
        #expect(flat.productDistribution == nil)
        #expect(flat.components.isEmpty)
        #expect(flat.validate().isEmpty)

        let distribution = HoneySchema.newProject(name: "Dist", identifier: "com.example.dist",
                                                  version: "1.0", kind: .distribution,
                                                  minOSVersion: "14.0")
        #expect(distribution.kind == .distribution)
        #expect(distribution.productDistribution == "Distribution.xml")
        #expect(distribution.productResources == "Resources")
        #expect(distribution.minOSVersion == "14.0")
        #expect(distribution.validate().isEmpty)

        // Both serialize and re-parse losslessly.
        for schema in [flat, distribution] {
            let reparsed = try! HoneySchema(text: schema.text())
            #expect(reparsed == schema)
        }
    }
}

@Suite("HoneySchema — editor mutations")
struct HoneySchemaMutationTests {

    @Test("distribution state and product fields round-trip")
    func distributionState() throws {
        var schema = try HoneySchema(text: Self.fixture)
        #expect(schema.distributionState == nil)
        schema.setDistributionState("generated")
        schema.setProductTitle("Widget Installer")
        schema.setProductOrganization("Example Inc.")
        schema.setHostArchitectures(["arm64", "x86_64"])
        #expect(schema.distributionState == "generated")
        #expect(schema.productTitle == "Widget Installer")
        #expect(schema.productOrganization == "Example Inc.")
        #expect(schema.hostArchitectures == ["arm64", "x86_64"])
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.distributionState == "generated")
        #expect(reparsed.hostArchitectures == ["arm64", "x86_64"])
        #expect(schema.text().contains("futureFlag"))
    }

    @Test("component identity, relocate, and removals edit in place")
    func componentMutations() throws {
        var schema = try HoneySchema(text: Self.fixture)
        schema.setComponentIdentity("widget", identifier: "com.example.widget2",
                                   version: "3.0")
        #expect(schema.component(named: "widget")?.identifier == "com.example.widget2")
        #expect(schema.component(named: "widget")?.version == "3.0")

        schema.updatePayloadItem(toComponent: "widget", destination: "/usr/local/bin/widget",
                                mode: .absolute, path: "/tmp/widget")
        let item = schema.component(named: "widget")?.payloadItems
            .first { $0.destination == "/usr/local/bin/widget" }
        #expect(item?.sourceMode == .absolute)
        #expect(item?.path == "/tmp/widget")
        #expect(schema.text().contains("checksum"))

        schema.removePayloadItem(toComponent: "widget",
                                destination: "/usr/local/bin/widget")
        #expect(schema.component(named: "widget")?.payloadItems.isEmpty == true)

        schema.removeScript(toComponent: "widget", role: .preinstall)
        #expect(schema.component(named: "widget")?.scripts.isEmpty == true)
    }

    @Test("user folders round-trip through the component")
    func componentFolders() throws {
        var schema = try HoneySchema(text: Self.fixture)
        #expect(schema.component(named: "widget")?.folders.isEmpty == true)
        schema.addFolder(toComponent: "widget", destination: "/Library/Widgets")
        schema.addFolder(toComponent: "widget", destination: "/usr/local/share/docs")
        #expect(schema.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/Library/Widgets"),
                 HoneyFolder(destination: "/usr/local/share/docs")])
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/Library/Widgets"),
                 HoneyFolder(destination: "/usr/local/share/docs")])
        schema.removeFolder(toComponent: "widget", destination: "/Library/Widgets")
        #expect(schema.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/usr/local/share/docs")])
    }

    @Test("folders carry attributes; do not modify round-trips")
    func folderAttributes() throws {
        var schema = try HoneySchema(text: Self.fixture)
        schema.addFolder(toComponent: "widget", destination: "/Library/Widgets")
        schema.updateFolder(toComponent: "widget", destination: "/Library/Widgets",
                            owner: "root", group: "wheel",
                            permissions: "755", doNotModify: true)
        let expected = HoneyFolder(destination: "/Library/Widgets",
                                   owner: "root", group: "wheel",
                                   permissions: "755", doNotModify: true)
        #expect(schema.component(named: "widget")?.folders == [expected])
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.component(named: "widget")?.folders == [expected])
        // Clearing owner/group/permissions drops the stored keys.
        schema.updateFolder(toComponent: "widget", destination: "/Library/Widgets",
                            owner: nil, group: nil, permissions: nil,
                            doNotModify: false)
        #expect(schema.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/Library/Widgets")])
    }

    @Test("build options round-trip through the schema")
    func buildOptionsRoundTrip() throws {
        var schema = try HoneySchema(text: Self.fixture)
        #expect(schema.storedBuildOptions == BuildOptions())
        schema.setStoredBuildOptions(BuildOptions(
            signingIdentity: "Developer ID Installer: BLAKE ZIMMERMAN (69SD3NQCD8)",
            applicationIdentity: "Developer ID Application: BLAKE ZIMMERMAN (69SD3NQCD8)",
            keychainProfile: "sschatmix-notary", notarize: true,
            useTimestamp: false))
        let stored = schema.storedBuildOptions
        #expect(stored.signingIdentity == "Developer ID Installer: BLAKE ZIMMERMAN (69SD3NQCD8)")
        #expect(stored.applicationIdentity == "Developer ID Application: BLAKE ZIMMERMAN (69SD3NQCD8)")
        #expect(stored.keychainProfile == "sschatmix-notary")
        #expect(stored.notarize)
        #expect(!stored.useTimestamp)
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.storedBuildOptions == stored)
        // Clearing nils drops the keys but keeps the booleans.
        schema.setStoredBuildOptions(BuildOptions())
        #expect(schema.storedBuildOptions == BuildOptions())
        #expect(schema.data().contains(Data("signingIdentity".utf8)) == false)
    }

    @Test("component build settings set and clear in place")
    func componentSettings() throws {
        var schema = try HoneySchema(text: Self.fixture)
        schema.updateComponentSettings("widget", installLocation: "/Applications",
                                      ownership: .preserve, compression: .latest,
                                      minOSVersion: "14.0", largePayload: true,
                                      componentPlist: "Components/widget/Component.plist")
        let updated = schema.component(named: "widget")
        #expect(updated?.installLocation == "/Applications")
        #expect(updated?.ownership == .preserve)
        #expect(updated?.compression == .latest)
        #expect(updated?.minOSVersion == "14.0")
        #expect(updated?.largePayload == true)
        #expect(updated?.componentPlist == "Components/widget/Component.plist")
        // Clearing optionals drops the keys; identity survives.
        schema.updateComponentSettings("widget", installLocation: "/",
                                      ownership: .recommended, compression: nil,
                                      minOSVersion: nil, largePayload: false,
                                      componentPlist: nil)
        let cleared = schema.component(named: "widget")
        #expect(cleared?.installLocation == "/")
        #expect(cleared?.compression == nil)
        #expect(cleared?.minOSVersion == nil)
        #expect(cleared?.largePayload == false)
        #expect(cleared?.componentPlist == nil)
        #expect(cleared?.identifier == "com.example.widget")
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.component(named: "widget")?.ownership == .recommended)
    }

    @Test("moves re-plan destinations and re-prefix children")
    func moveDestinations() throws {
        var schema = try HoneySchema(text: Self.fixture)
        schema.movePayloadItem(toComponent: "widget",
                               from: "/usr/local/bin/widget",
                               to: "/Library/Widgets/widget")
        let item = schema.component(named: "widget")?.payloadItems.first
        #expect(item?.destination == "/Library/Widgets/widget")
        #expect(item?.path == "Components/widget/Payload/usr/local/bin/widget")
        #expect(item?.sourceMode == .bundled)
        #expect(schema.text().contains("abc123"))

        schema.addFolder(toComponent: "widget", destination: "/Library/Widgets")
        schema.addFolder(toComponent: "widget", destination: "/Library/Widgets/sub")
        schema.moveFolder(toComponent: "widget", from: "/Library/Widgets",
                          to: "/usr/local/share/widgets")
        #expect(schema.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/usr/local/share/widgets"),
                 HoneyFolder(destination: "/usr/local/share/widgets/sub")])
        #expect(schema.component(named: "widget")?.payloadItems.first?.destination ==
                "/usr/local/share/widgets/widget")
        let reparsed = try HoneySchema(data: schema.data())
        #expect(reparsed.component(named: "widget")?.folders ==
                [HoneyFolder(destination: "/usr/local/share/widgets"),
                 HoneyFolder(destination: "/usr/local/share/widgets/sub")])
    }

    @Test("minOSVersion sets and clears")
    func minOSVersion() throws {
        var schema = try HoneySchema(text: Self.fixture)
        schema.setMinOSVersion("13.0")
        #expect(schema.minOSVersion == "13.0")
        schema.setMinOSVersion(nil)
        #expect(schema.minOSVersion == nil)
        #expect(!schema.text().contains("minOSVersion"))
    }

    static let fixture = """
        {
          "formatVersion": 1,
          "futureFlag": true,
          "project": {
            "name": "Widget",
            "identifier": "com.example.widget",
            "version": "1.0",
            "kind": "distribution",
            "installLocation": "/"
          },
          "product": {
            "distribution": "Distribution.xml",
            "resources": "Resources",
            "customNote": "keep me"
          },
          "components": [
            {
              "name": "widget",
              "identifier": "com.example.widget",
              "version": "1.0",
              "installLocation": "/",
              "ownership": "recommended",
              "largePayload": false,
              "payloadItems": [
                {
                  "destination": "/usr/local/bin/widget",
                  "sourceMode": "bundled",
                  "path": "Components/widget/Payload/usr/local/bin/widget",
                  "checksum": "abc123"
                }
              ],
              "scripts": [
                { "role": "preinstall", "sourceMode": "bundled", "path": "Components/widget/Scripts/preinstall" }
              ]
            }
          ]
        }
        """
}

@Suite("PathModeResolver — WP1 path modes")
struct PathModeResolverTests {
    /// A temp project: <root>/artifacts/Example.app and <root>/Proj.honeypkg/
    private func makeFixture() throws -> (root: URL, projectURL: URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "honeywp1-\(UUID().uuidString)", directoryHint: .isDirectory)
        let artifacts = root.appending(path: "artifacts/Example.app")
        try FileManager.default.createDirectory(at: artifacts,
                                                withIntermediateDirectories: true)
        let project = root.appending(path: "Proj.honeypkg")
        try FileManager.default.createDirectory(at: project.appending(path: "Components/app/Payload"),
                                                withIntermediateDirectories: true)
        return (root, project)
    }

    @Test func resolvesAllThreeModes() throws {
        let (root, project) = try makeFixture()
        let relative = PathModeResolver.resolve(mode: .relative, path: "../artifacts/Example.app",
                                                projectURL: project)
        #expect(relative.standardized.path == root.appending(path: "artifacts/Example.app").path)
        let bundled = PathModeResolver.resolve(mode: .bundled,
                                                path: "Components/app/Payload/Example.app",
                                                projectURL: project)
        #expect(bundled.path == project.appending(path: "Components/app/Payload/Example.app").path)
        let absolute = PathModeResolver.resolve(mode: .absolute, path: "/tmp/Example.app",
                                                projectURL: project)
        #expect(absolute.path == "/tmp/Example.app")
        #expect(PathModeResolver.isAbsolutePath("/tmp/x"))
        #expect(!PathModeResolver.isAbsolutePath("../x"))
    }

    @Test func missingLinkDetectorFlagsBrokenEntries() throws {
        let (_, project) = try makeFixture()
        let checks = PathModeResolver.checkAll([
            (.relative, "../artifacts/Example.app"),
            (.relative, "../artifacts/Missing.app"),
            (.absolute, "/nonexistent/Example.app"),
            (.bundled, "Components/app/Payload"),
        ], projectURL: project)
        #expect(checks.map(\.isBroken) == [false, true, true, false])
        #expect(checks[1].resolvedURL.path.hasSuffix("Missing.app"))
    }

    @Test func checkSchemaWalksComponents() throws {
        let (_, project) = try makeFixture()
        var schema = try HoneySchema(text: fixtureJSON)
        schema.appendComponent(HoneyComponent(name: "missing",
                                              identifier: "com.example.missing", version: "1.0"))
        schema.appendPayloadItem(toComponent: "missing",
                                 HoneyPayloadItem(destination: "/Applications/Missing.app",
                                                  sourceMode: .absolute, path: "/nope/Missing.app"))
        let checks = PathModeResolver.checkSchema(schema, projectURL: project)
        #expect(checks.contains { $0.isBroken && $0.path == "/nope/Missing.app" })
        // Fixture's relative payload item resolves against the parent.
        #expect(checks.contains { $0.path == "../artifacts/Example.app" && !$0.isBroken })
    }

    @Test func relativePathComputesUpAndDown() {
        let project = URL(fileURLWithPath: "/tmp/work/Proj.honeypkg")
        // Sibling of the project: one `..` then down.
        #expect(PathModeResolver.relativePath(
            from: URL(fileURLWithPath: "/tmp/work/artifacts/Example.app"),
            relativeTo: project) == "../artifacts/Example.app")
        // Inside the project: plain remainder.
        #expect(PathModeResolver.relativePath(
            from: project.appendingPathComponent("Components/app/Payload/tool"),
            relativeTo: project) == "Components/app/Payload/tool")
        // Deeper target outside: two `..` steps.
        #expect(PathModeResolver.relativePath(
            from: URL(fileURLWithPath: "/opt/tools/run.sh"),
            relativeTo: project) == "../../../opt/tools/run.sh")
    }
}
