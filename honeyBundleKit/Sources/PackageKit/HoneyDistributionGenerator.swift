import Foundation

/// Generates a `Distribution.xml` (`installer-gui-script`) from the
/// schema's product and component facts — the form-driven path that
/// replaces the old hand-written skeleton.
///
/// What the form controls today: title, organization, the component
/// list (one `<pkg-ref>` per component, in component order, with the
/// component's `installLocation` carried via a `<choice>` for anything
/// other than `/`), host architectures, and the project minimum OS
/// version. Presentation pages (background/welcome/license/…), domains,
/// and requirement predicates stay hand-editable via the raw XML editor.
public enum HoneyDistributionGenerator {

    /// XML for a distribution project. Returns nil when the schema
    /// is not a distribution project or has no components.
    public static func generate(schema: HoneySchema) -> String? {
        guard schema.kind == .distribution, !schema.components.isEmpty else {
            return nil
        }
        var lines: [String] = []
        lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        lines.append("<installer version=\"2\" standalone=\"true\">")
        if let title = schema.productTitle, !title.isEmpty {
            lines.append("  <title>\(escape(title))</title>")
        }
        if let organization = schema.productOrganization, !organization.isEmpty {
            lines.append("  <organization>\(escape(organization))</organization>")
        }
        let archs = schema.hostArchitectures
        if archs.isEmpty {
            lines.append("  <options customize=\"allow\" install-required=\"true\" enable-local-system=\"true\" enable-anywhere=\"true\"/>")
        } else {
            lines.append("  <options customize=\"allow\" install-required=\"true\" enable-local-system=\"true\" enable-anywhere=\"true\">")
            lines.append("    <hostArchitectures>")
            for arch in archs {
                lines.append("      <arch>\(escape(arch))</arch>")
            }
            lines.append("    </hostArchitectures>")
            lines.append("  </options>")
        }
        if let minOS = schema.minOSVersion, !minOS.isEmpty {
            lines.append("  <allowed-os-versions>")
            lines.append("    <os-version min=\"\(escape(minOS))\"/>")
            lines.append("  </allowed-os-versions>")
        }
        // One choice per non-root install location so Installer shows
        // it in the customize panel; root components ride along as
        // plain pkg-refs under the default choice.
        var choiceCounter = 0
        for component in schema.components {
            if component.installLocation == "/" {
                lines.append("  <pkg-ref id=\"\(escape(component.identifier))\"/>")
            } else {
                choiceCounter += 1
                let choiceId = "choice-\(choiceCounter)"
                lines.append("  <choice id=\"\(choiceId)\" title=\"\(escape(component.name))\">")
                lines.append("    <pkg-ref id=\"\(escape(component.identifier))\"/>")
                lines.append("  </choice>")
            }
        }
        lines.append("</installer>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
