import Foundation

/// A lightweight read of a product package's `Distribution` XML: enough to
/// summarize what the product installs, plus the raw text for the viewer.
public struct PkgDistribution: Sendable {
    public struct ComponentReference: Sendable {
        public var identifier: String = ""
        public var version: String = ""
        public var location: String = ""
        public var installKBytes: Int = 0
        /// Nested `<text>` content: the install-choice title.
        public var label: String = ""
        /// True when the pkg-ref carries `auth="Root"` — a required install.
        public var isRequired: Bool = false
    }

    /// One `<background>` / `<background-darkAqua>` element of a
    /// Distribution: an image Installer.app paints behind the whole
    /// install window, scaled and aligned per its attributes.
    public struct BackgroundPage: Sendable {
        /// Image resource name from the `file` attribute.
        public var file: String = ""
        /// How the image is scaled: "tofit" (default), "none", or
        /// "proportional", per the Distribution XML Reference.
        public var scaling: String = "tofit"
        /// Where the image is anchored when it does not cover the window:
        /// "center" (default), "top", "topleft", "topright", "left",
        /// "bottom", "bottomleft", "bottomright", or "right".
        public var alignment: String = "center"

        public init() {}
    }

    /// One `<choice>` element of the choices-outline: an install option
    /// the customize panel renders.
    public struct Choice: Sendable {
        public var identifier: String = ""
        public var title: String = ""
        public var description: String = ""
        /// False when the choice is hidden from the customize panel
        /// (its components install regardless, e.g. helper scripts).
        public var isVisible: Bool = true
    }

    /// Install-location domains declared via `<domains>`.
    public struct Domains: Sendable {
        public var enableLocalSystem: Bool = false
        public var enableAnywhere: Bool = false
        public var enableCurrentUserHome: Bool = false
    }

    public var title: String = ""
    /// The `<organization>` element (e.g. "com.microsoft").
    public var organization: String = ""
    public var minSpecVersion: String = ""
    public var hostArchitectures: [String] = []
    public var components: [ComponentReference] = []
    /// `<choice>` elements of the choices-outline, in document order.
    public var choices: [Choice] = []
    /// Minimum macOS version from `<allowed-os-versions>`, if declared.
    public var minOSVersion: String = ""
    /// Install-location domains from `<domains>`, when present.
    public var domains: Domains?
    /// The `customize` attribute of `<options>` ("allow", "force",
    /// "never", or "oninstance"); empty when unspecified.
    public var customize: String = ""
    /// True when the distribution carries an `<authorization>` element
    /// (Installer requests authorization before installing).
    public var hasAuthorization: Bool = false
    /// Concatenated text of the Distribution's <comments> elements, if any.
    public var comments: String = ""
    /// The raw Distribution text, for the read-only text pane.
    public var rawText: String = ""

    /// Installer page resource file names keyed by page kind
    /// (`background`, `welcome`, `readme`, `license`, `conclusion`).
    public var installerPages: [String: String] = [:]
    /// The `<background>` element, when present.
    public var background: BackgroundPage?
    /// The `<background-darkAqua>` element, when present.
    public var backgroundDarkAqua: BackgroundPage?
    /// Files at the product root's Resources/, keyed by base name with
    /// the extension removed and lowercased ("welcome.rtf" → "welcome").
    /// Empty when the resource index is unavailable.
    public var resourceIndex: [String: URL] = [:]
    /// Locale codes declared via `<locale>` elements.
    public var locales: [String] = []
    /// True when the distribution carries an `<installation-check>` element.
    public var hasInstallationCheck: Bool = false
    /// True when the distribution carries a `<volume-check>` element.
    public var hasVolumeCheck: Bool = false

    public init?(text: String) {
        rawText = text
        guard let parsed = DistributionParser.summary(for: text) else { return nil }
        title = parsed.title
        organization = parsed.organization
        minSpecVersion = parsed.minSpecVersion
        hostArchitectures = parsed.hostArchitectures
        components = parsed.components
        choices = parsed.choices
        minOSVersion = parsed.minOSVersion
        domains = parsed.domains
        customize = parsed.customize
        hasAuthorization = parsed.hasAuthorization
        comments = parsed.comments
        installerPages = parsed.installerPages
        background = parsed.background
        backgroundDarkAqua = parsed.backgroundDarkAqua
        locales = parsed.locales
        hasInstallationCheck = parsed.hasInstallationCheck
        hasVolumeCheck = parsed.hasVolumeCheck
    }
}

/// SAX-style parser that pulls the summary facts out of a Distribution.
/// Deliberately permissive: it only records elements it knows and never
/// fails on unexpected structure.
private final class DistributionParser: NSObject, XMLParserDelegate {
    struct Summary {
        var title: String
        var organization: String
        var minSpecVersion: String
        var hostArchitectures: [String]
        var components: [PkgDistribution.ComponentReference]
        var choices: [PkgDistribution.Choice]
        var minOSVersion: String
        var domains: PkgDistribution.Domains?
        var customize: String
        var hasAuthorization: Bool
        var comments: String
        var installerPages: [String: String]
        var background: PkgDistribution.BackgroundPage?
        var backgroundDarkAqua: PkgDistribution.BackgroundPage?
        var locales: [String]
        var hasInstallationCheck: Bool
        var hasVolumeCheck: Bool
    }

    static func summary(for text: String) -> Summary? {
        let parser = DistributionParser()
        let xml = XMLParser(data: Data(text.utf8))
        xml.delegate = parser
        guard xml.parse() else { return nil }
        return Summary(title: parser.title,
                       organization: parser.organization,
                       minSpecVersion: parser.minSpecVersion,
                       hostArchitectures: parser.hostArchitectures,
                       components: parser.components.isEmpty
                           ? parser.nestedComponents
                           : parser.components,
                       choices: parser.choices,
                       minOSVersion: parser.minOSVersion,
                       domains: parser.domains,
                       customize: parser.customize,
                       hasAuthorization: parser.hasAuthorization,
                       comments: parser.comments,
                       installerPages: parser.installerPages,
                       background: parser.background,
                       backgroundDarkAqua: parser.backgroundDarkAqua,
                       locales: parser.locales,
                       hasInstallationCheck: parser.hasInstallationCheck,
                       hasVolumeCheck: parser.hasVolumeCheck)
    }

    var title = ""
    var organization = ""
    var minSpecVersion = ""
    var hostArchitectures: [String] = []
    var components: [PkgDistribution.ComponentReference] = []
    var choices: [PkgDistribution.Choice] = []
    var minOSVersion = ""
    var domains: PkgDistribution.Domains?
    var customize = ""
    var hasAuthorization = false
    var comments = ""
    var installerPages: [String: String] = [:]
    var background: PkgDistribution.BackgroundPage?
    var backgroundDarkAqua: PkgDistribution.BackgroundPage?
    var locales: [String] = []
    var hasInstallationCheck = false
    var hasVolumeCheck = false

    /// Element kinds whose `file` attribute names an installer resource.
    private static let pageKinds: Set<String> = ["background", "welcome",
                                                 "readme", "license", "conclusion"]

    private enum Mode { case none, title, organization, comments, pkgRef, pkgRefText }
    private var mode: Mode = .none
    private var textBuffer = ""
    private var currentComponent: PkgDistribution.ComponentReference?
    /// Depth counter for nested `<text>` elements inside a pkg-ref.
    private var pkgRefDepth = 0
    /// Depth counter for `<choice>` elements. Modern distributions declare
    /// components at the top level and re-reference them inside choices;
    /// legacy ones declare them only inside choices. Both are collected —
    /// top-level definitions win.
    private var choiceDepth = 0
    /// Whether the in-flight pkg-ref was declared inside a `<choice>`.
    private var currentComponentIsNested = false
    private var nestedComponents: [PkgDistribution.ComponentReference] = []

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        switch elementName {
        case "installer-gui-script":
            minSpecVersion = attributeDict["minSpecVersion"] ?? ""
        case "title":
            mode = .title
        case "organization":
            mode = .organization
        case "comments":
            mode = .comments
        case "options":
            if let archs = attributeDict["hostArchitectures"] {
                hostArchitectures = archs
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            customize = attributeDict["customize"] ?? ""
        case "domains":
            var declared = PkgDistribution.Domains()
            declared.enableLocalSystem =
                attributeDict["enable_localSystem"] == "true"
            declared.enableAnywhere =
                attributeDict["enable_anywhere"] == "true"
            declared.enableCurrentUserHome =
                attributeDict["enable_currentUserHome"] == "true"
            domains = declared
        case "os-version":
            if let min = attributeDict["min"], !min.isEmpty {
                // Keep the highest declared minimum.
                if minOSVersion.isEmpty
                    || min.compare(minOSVersion, options: .numeric) == .orderedDescending {
                    minOSVersion = min
                }
            }
        case "authorization":
            hasAuthorization = true
        case "choice":
            // Pkg-refs nested inside a choice re-reference an already
            // declared component — ignore them so the component list
            // keeps exactly one entry per pkg.
            choiceDepth += 1
            var choice = PkgDistribution.Choice()
            choice.identifier = attributeDict["id"] ?? ""
            choice.title = attributeDict["title"] ?? ""
            choice.description = attributeDict["description"] ?? ""
            choice.isVisible = (attributeDict["visible"] ?? "true") == "true"
            choices.append(choice)
        case "pkg-ref":
            var component = PkgDistribution.ComponentReference()
            component.identifier = attributeDict["id"] ?? ""
            component.version = attributeDict["version"] ?? ""
            component.installKBytes = Int(attributeDict["installKBytes"] ?? "") ?? 0
            component.isRequired = (attributeDict["auth"] ?? "") == "Root"
            currentComponent = component
            currentComponentIsNested = choiceDepth > 0
            pkgRefDepth = 1
            mode = .pkgRef
        case "text" where mode == .pkgRef:
            pkgRefDepth += 1
            mode = .pkgRefText
        case "locale":
            if let code = attributeDict["language"] ?? attributeDict["code"] {
                locales.append(code)
            }
        case "installation-check":
            hasInstallationCheck = true
        case "volume-check":
            hasVolumeCheck = true
        case "background", "background-darkAqua":
            if let file = attributeDict["file"], !file.isEmpty {
                installerPages[elementName] = file
                var page = PkgDistribution.BackgroundPage()
                page.file = file
                page.scaling = attributeDict["scaling"] ?? page.scaling
                page.alignment = attributeDict["alignment"] ?? page.alignment
                if elementName == "background" {
                    background = page
                } else {
                    backgroundDarkAqua = page
                }
            }
        default:
            if Self.pageKinds.contains(elementName),
               let file = attributeDict["file"], !file.isEmpty {
                installerPages[elementName] = file
            }
            mode = .none
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "choice":
            choiceDepth = max(0, choiceDepth - 1)
        case "title":
            if title.isEmpty {
                title = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case "organization":
            if organization.isEmpty {
                organization = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case "comments":
            let chunk = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty {
                comments = comments.isEmpty ? chunk : comments + "\n" + chunk
            }
        case "text":
            // Nested choice label inside a pkg-ref: record it, keep
            // accumulating element body text for the pkg-ref itself.
            if case .pkgRefText = mode {
                currentComponent?.label = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                mode = .pkgRef
            }
        case "pkg-ref":
            pkgRefDepth -= 1
            if pkgRefDepth == 0, var component = currentComponent {
                let body = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                component.location = body
                if component.label.isEmpty { component.label = body }
                if currentComponentIsNested {
                    nestedComponents.append(component)
                } else {
                    components.append(component)
                }
                currentComponent = nil
            }
        default:
            break
        }
        mode = .none
        textBuffer = ""
    }
}
