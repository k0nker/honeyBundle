import Foundation

/// The parsed contents of a component's `PackageInfo` file — the identity
/// and install-behavior facts a package declares about itself.
///
/// Note: `PackageInfo` is XML but *not* a standard property list — the root
/// element is `<pkg-info>` with a custom DTD, so it is parsed with XMLParser
/// rather than PropertyListSerialization.
public struct PkgPackageInfo: Sendable {
    public var identifier: String = ""
    public var version: String = ""
    public var installLocation: String = "/"
    public var auth: String = "install-any"
    public var relocatable: Bool = false
    public var overwritePermissions: Bool = false
    public var generatorVersion: String = ""
    public var formatVersion: Int = 0
    public var postinstallAction: String = ""
    public var payloadFileCount: Int = 0
    public var payloadInstallKBytes: Int = 0

    public init?(text: String) {
        guard let parsed = PackageInfoParser.facts(for: text) else { return nil }
        identifier = parsed.identifier
        version = parsed.version
        installLocation = parsed.installLocation
        auth = parsed.auth
        relocatable = parsed.relocatable
        overwritePermissions = parsed.overwritePermissions
        generatorVersion = parsed.generatorVersion
        formatVersion = parsed.formatVersion
        postinstallAction = parsed.postinstallAction
        payloadFileCount = parsed.payloadFileCount
        payloadInstallKBytes = parsed.payloadInstallKBytes
    }
}

/// SAX reader for the `<pkg-info>` element's attributes. Permissive by
/// design: unknown elements are ignored.
private final class PackageInfoParser: NSObject, XMLParserDelegate {
    struct Facts {
        var identifier: String
        var version: String
        var installLocation: String
        var auth: String
        var relocatable: Bool
        var overwritePermissions: Bool
        var generatorVersion: String
        var formatVersion: Int
        var postinstallAction: String
        var payloadFileCount: Int
        var payloadInstallKBytes: Int
    }

    static func facts(for text: String) -> Facts? {
        let parser = PackageInfoParser()
        let xml = XMLParser(data: Data(text.utf8))
        xml.delegate = parser
        guard xml.parse(), parser.sawRoot else { return nil }
        return Facts(identifier: parser.identifier,
                     version: parser.version,
                     installLocation: parser.installLocation,
                     auth: parser.auth,
                     relocatable: parser.relocatable,
                     overwritePermissions: parser.overwritePermissions,
                     generatorVersion: parser.generatorVersion,
                     formatVersion: parser.formatVersion,
                     postinstallAction: parser.postinstallAction,
                     payloadFileCount: parser.payloadFileCount,
                     payloadInstallKBytes: parser.payloadInstallKBytes)
    }

    var sawRoot = false
    var identifier = ""
    var version = ""
    var installLocation = "/"
    var auth = "install-any"
    var relocatable = false
    var overwritePermissions = false
    var generatorVersion = ""
    var formatVersion = 0
    var postinstallAction = ""
    var payloadFileCount = 0
    var payloadInstallKBytes = 0

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "pkg-info":
            sawRoot = true
            identifier = attributeDict["identifier"] ?? ""
            version = attributeDict["version"] ?? ""
            installLocation = attributeDict["install-location"] ?? "/"
            auth = attributeDict["auth"] ?? "install-any"
            relocatable = bool(attributeDict["relocatable"])
            overwritePermissions = bool(attributeDict["overwrite-permissions"])
            generatorVersion = attributeDict["generator-version"] ?? ""
            formatVersion = Int(attributeDict["format-version"] ?? "") ?? 0
            postinstallAction = attributeDict["postinstall-action"] ?? ""
        case "payload":
            payloadFileCount = Int(attributeDict["numberOfFiles"] ?? "") ?? 0
            payloadInstallKBytes = Int(attributeDict["installKBytes"] ?? "") ?? 0
        default:
            break
        }
    }

    private func bool(_ raw: String?) -> Bool {
        guard let raw else { return false }
        return raw == "true" || raw == "1"
    }
}
