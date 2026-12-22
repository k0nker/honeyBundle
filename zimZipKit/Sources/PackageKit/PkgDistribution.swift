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

    public var title: String = ""
    public var minSpecVersion: String = ""
    public var hostArchitectures: [String] = []
    public var components: [ComponentReference] = []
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
        minSpecVersion = parsed.minSpecVersion
        hostArchitectures = parsed.hostArchitectures
        components = parsed.components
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
        var minSpecVersion: String
        var hostArchitectures: [String]
        var components: [PkgDistribution.ComponentReference]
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
                       minSpecVersion: parser.minSpecVersion,
                       hostArchitectures: parser.hostArchitectures,
                       components: parser.components,
                       comments: parser.comments,
                       installerPages: parser.installerPages,
                       background: parser.background,
                       backgroundDarkAqua: parser.backgroundDarkAqua,
                       locales: parser.locales,
                       hasInstallationCheck: parser.hasInstallationCheck,
                       hasVolumeCheck: parser.hasVolumeCheck)
    }

    var title = ""
    var minSpecVersion = ""
    var hostArchitectures: [String] = []
    var components: [PkgDistribution.ComponentReference] = []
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

    private enum Mode { case none, title, comments, pkgRef, pkgRefText }
    private var mode: Mode = .none
    private var textBuffer = ""
    private var currentComponent: PkgDistribution.ComponentReference?
    /// Depth counter for nested `<text>` elements inside a pkg-ref.
    private var pkgRefDepth = 0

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
        case "comments":
            mode = .comments
        case "options":
            if let archs = attributeDict["hostArchitectures"] {
                hostArchitectures = archs
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
        case "pkg-ref":
            var component = PkgDistribution.ComponentReference()
            component.identifier = attributeDict["id"] ?? ""
            component.version = attributeDict["version"] ?? ""
            component.installKBytes = Int(attributeDict["installKBytes"] ?? "") ?? 0
            component.isRequired = (attributeDict["auth"] ?? "") == "Root"
            currentComponent = component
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
        case "title":
            if title.isEmpty {
                title = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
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
                components.append(component)
                currentComponent = nil
            }
        default:
            break
        }
        mode = .none
        textBuffer = ""
    }
}
