import Foundation

/// Creates a new `.honeypkg` project skeleton (§4.2.1): the bundle
/// layout plus `schema.json` for the chosen kind.
///
/// Flat projects get one empty component; distribution projects get
/// a `Resources/` directory and a minimal `Distribution.xml`
/// placeholder (WP4 regenerates it with `productbuild --synthesize`
/// once a component exists).
public enum HoneyProjectCreator {
    public static func create(at url: URL, name: String, kind: ProjectKind,
                             identifierDomain: String = "",
                             buildOptions: BuildOptions = BuildOptions()) throws -> HoneySchema {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: url.appending(path: "Components", directoryHint: .isDirectory),
            withIntermediateDirectories: true)

        let identifier = placeholderIdentifier(for: name,
                                               domain: identifierDomain)
        var schema = HoneySchema.newProject(name: name, identifier: identifier,
                                            version: "1.0", kind: kind)
        // Seed signing/notarization picks from Settings → Packages so
        // a new project opens pre-filled instead of unsigned.
        schema.setStoredBuildOptions(buildOptions)
        switch kind {
        case .flat:
            schema.appendComponent(HoneyComponent(name: name, identifier: identifier,
                                                  version: "1.0"))
        case .distribution:
            try fileManager.createDirectory(
                at: url.appending(path: "Resources", directoryHint: .isDirectory),
                withIntermediateDirectories: true)
            try Data(distributionSkeleton(name: name, identifier: identifier).utf8)
                .write(to: url.appending(path: "Distribution.xml"))
        }
        try schema.data().write(to: url.appending(path: "schema.json"))
        return schema
    }

    /// A clearly-placeholder reverse-DNS identifier derived from the
    /// project name; the editor lets the user replace it.
    static func placeholderIdentifier(for name: String, domain: String = "") -> String {
        var slug = ""
        for character in name.lowercased() {
            if character.isLetter || character.isNumber {
                slug.append(character)
            } else if !slug.isEmpty && !slug.hasSuffix(".") {
                slug.append(".")
            }
        }
        while slug.hasSuffix(".") { slug.removeLast() }
        var prefix = domain.trimmingCharacters(in: .whitespaces)
        while prefix.hasSuffix(".") { prefix.removeLast() }
        if prefix.isEmpty { prefix = "com.example" }
        return "\(prefix).\(slug.isEmpty ? "project" : slug)"
    }

    private static func distributionSkeleton(name: String, identifier: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <installer version="2" standalone="true">
            <title>\(name)</title>
            <options install-required="true" enable-local-system="true" enable-anywhere="true"/>
            <pkg-ref id="\(identifier)"/>
        </installer>
        """
    }
}
