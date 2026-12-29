import Testing
import Foundation
@testable import PackageKit

@Suite("HoneyDistributionGenerator")
struct HoneyDistributionGeneratorTests {

    func makeSchema(kind: ProjectKind = .distribution,
                    installLocations: [String] = ["/"]) -> HoneySchema {
        var schema = HoneySchema.newProject(
            name: "Widget", identifier: "com.example.widget", version: "1.0",
            kind: kind, minOSVersion: "13.0")
        schema.setProductTitle("Widget Installer")
        schema.setProductOrganization("com.example")
        schema.setHostArchitectures(["arm64", "x86_64"])
        for (index, location) in installLocations.enumerated() {
            schema.appendComponent(HoneyComponent(
                name: "Comp\(index)", identifier: "com.example.comp\(index)",
                version: "1.0", installLocation: location))
        }
        return schema
    }

    @Test("generates installer-gui-script with title, org, archs, min OS, pkg-refs")
    func generatesFull() {
        let xml = HoneyDistributionGenerator.generate(schema: makeSchema())
        #expect(xml != nil)
        #expect(xml?.contains("<title>Widget Installer</title>") == true)
        #expect(xml?.contains("<organization>com.example</organization>") == true)
        #expect(xml?.contains("<arch>arm64</arch>") == true)
        #expect(xml?.contains("<os-version min=\"13.0\"/>") == true)
        #expect(xml?.contains("<pkg-ref id=\"com.example.comp0\"/>") == true)
        #expect(xml?.contains("<installer version=\"2\" standalone=\"true\">") == true)
    }

    @Test("non-root install locations get a choice; root components stay plain pkg-refs")
    func choicesForNonRoot() {
        let xml = HoneyDistributionGenerator.generate(
            schema: makeSchema(installLocations: ["/", "/Applications"]))
        #expect(xml?.contains("<choice id=\"choice-1\" title=\"Comp1\">") == true)
        #expect(xml?.contains("<pkg-ref id=\"com.example.comp1\"/>") == true)
        #expect(xml?.contains("<pkg-ref id=\"com.example.comp0\"/>") == true)
    }

    @Test("flat projects and component-less distributions generate nothing")
    func guards() {
        #expect(HoneyDistributionGenerator.generate(schema: makeSchema(kind: .flat)) == nil)
        #expect(HoneyDistributionGenerator.generate(
            schema: makeSchema(installLocations: [])) == nil)
    }
}
