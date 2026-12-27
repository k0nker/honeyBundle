import Foundation
import ArchiveKit

/// Clones an existing `.pkg` into a `.honeypkg` project (§3, §4):
/// `pkgutil --expand-full` into a temp expansion, then reorganize
/// into the bundle layout and generate `schema.json` from the
/// PackageInfo, Bom, and Distribution. Payload entries are marked
/// `bundled`; a clone is always unsigned (xar signatures do not
/// survive extraction).
public enum HoneyProjectCloner {
    public static func clone(pkgURL: URL, to destination: URL,
                             runner: any ProcessRunning = ProcessRunner()) throws -> HoneySchema {
        var document = try PkgDocument.load(pkgURL: pkgURL, runner: runner)
        defer { document.cleanup() }

        let projectName = pkgURL.deletingPathExtension().lastPathComponent
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        var schema = HoneySchema.newProject(
            name: projectName,
            identifier: firstIdentifier(document) ?? "com.example.\(projectName.lowercased())",
            version: firstVersion(document) ?? "1.0",
            kind: document.isProduct ? .distribution : .flat)

        for component in document.components {
            let directoryName = component.name.isEmpty ? projectName : component.name
            let componentDir = destination
                .appending(path: "Components", directoryHint: .isDirectory)
                .appending(path: directoryName, directoryHint: .isDirectory)
            try fileManager.createDirectory(at: componentDir, withIntermediateDirectories: true)

            copyIfExists(from: component.rootURL.appending(path: "PackageInfo"),
                          to: componentDir.appending(path: "PackageInfo"))
            copyIfExists(from: component.rootURL.appending(path: "Bom"),
                          to: componentDir.appending(path: "Bom"))
            copyIfExists(from: component.rootURL.appending(path: "Payload"),
                          to: componentDir.appending(path: "Payload"))
            copyIfExists(from: component.rootURL.appending(path: "Scripts"),
                          to: componentDir.appending(path: "Scripts"))

            schema.appendComponent(HoneyComponent(
                name: directoryName,
                identifier: component.packageInfo?.identifier ?? "",
                version: component.packageInfo?.version ?? "1.0",
                installLocation: component.packageInfo?.installLocation ?? "/",
                payloadItems: component.bomEntries.map { entry in
                    HoneyPayloadItem(
                        destination: "/" + entry.path,
                        sourceMode: .bundled,
                        path: "Components/\(directoryName)/Payload/\(entry.path)")
                },
                scripts: component.scriptNames.map { scriptName in
                    HoneyScriptItem(
                        role: ScriptRole(rawValue: scriptName) ?? .helper,
                        sourceMode: .bundled,
                        path: "Components/\(directoryName)/Scripts/\(scriptName)")
                }))
        }

        if document.isProduct {
            // Distribution.xml is kept verbatim (§5); Resources/ copies over.
            if let expansion = document.expansionURL {
                copyIfExists(from: expansion.appending(path: "Distribution"),
                              to: destination.appending(path: "Distribution.xml"))
                copyIfExists(from: expansion.appending(path: "Resources"),
                              to: destination.appending(path: "Resources"))
            }
        }

        try schema.data().write(to: destination.appending(path: "schema.json"))
        return schema
    }

    private static func firstIdentifier(_ document: PkgDocument) -> String? {
        document.components.lazy.compactMap { $0.packageInfo?.identifier }
            .first { !$0.isEmpty }
    }

    private static func firstVersion(_ document: PkgDocument) -> String? {
        document.components.lazy.compactMap { $0.packageInfo?.version }
            .first { !$0.isEmpty }
    }

    private static func copyIfExists(from source: URL, to destination: URL) {
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        try? FileManager.default.copyItem(at: source, to: destination)
    }
}
