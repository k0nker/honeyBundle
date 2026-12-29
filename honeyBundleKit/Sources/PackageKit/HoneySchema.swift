import Foundation

/// What kind of `.pkg` a `.honeypkg` project builds (§4.2.1).
/// Locked at creation; the two skeletons differ structurally.
public enum ProjectKind: String, Sendable {
    case flat
    case distribution
}

/// Where a payload/script entry physically lives, persisted per entry
/// (§4.3).
public enum SourceMode: String, Sendable {
    case bundled
    case relative
    case absolute
}

public enum Ownership: String, Sendable, CaseIterable {
    case recommended
    case preserve
    case preserveOther = "preserve-other"
}

public enum Compression: String, Sendable, CaseIterable {
    case legacy
    case latest
}

public enum ScriptRole: String, Sendable, CaseIterable {
    case preinstall
    case postinstall
    case helper
}

public enum HoneySchemaError: LocalizedError, Equatable {
    case unsupportedVersion(Int)
    case missingFormatVersion
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "Unsupported schema formatVersion \(version) (this build accepts 1)."
        case .missingFormatVersion:
            return "schema.json is missing its formatVersion."
        case .invalid(let message):
            return "Invalid schema.json: \(message)"
        }
    }
}

/// One payload item of a component: a destination inside the package
/// and the source entry that fills it.
public struct HoneyPayloadItem: Equatable, Sendable {
    public var destination: String
    public var sourceMode: SourceMode
    public var path: String
    public var owner: String?
    public var group: String?
    public var permissions: String?
    /// When true, build time leaves the staged copy exactly as the
    /// source is — the stored owner/group/permissions are not applied
    /// (the install destination already exists, so don't touch it).
    public var doNotModify: Bool

    public init(destination: String, sourceMode: SourceMode, path: String,
                owner: String? = nil, group: String? = nil, permissions: String? = nil,
                doNotModify: Bool = false) {
        self.destination = destination
        self.sourceMode = sourceMode
        self.path = path
        self.owner = owner
        self.group = group
        self.permissions = permissions
        self.doNotModify = doNotModify
    }

    init?(value: HoneyJSONValue) {
        guard let destination = value.string("destination"),
              let mode = value.string("sourceMode"),
              let sourceMode = SourceMode(rawValue: mode),
              let path = value.string("path") else { return nil }
        self.destination = destination
        self.sourceMode = sourceMode
        self.path = path
        self.owner = value.string("owner")
        self.group = value.string("group")
        self.permissions = value.string("permissions")
        self.doNotModify = value.bool("doNotModify") ?? false
    }

    var value: HoneyJSONValue {
        var pairs: [(String, HoneyJSONValue)] = [
            ("destination", .string(destination)),
            ("sourceMode", .string(sourceMode.rawValue)),
            ("path", .string(path)),
        ]
        if let owner { pairs.append(("owner", .string(owner))) }
        if let group { pairs.append(("group", .string(group))) }
        if let permissions { pairs.append(("permissions", .string(permissions))) }
        if doNotModify { pairs.append(("doNotModify", .bool(true))) }
        return .object(JSONObject(pairs: pairs))
    }
}

/// One empty install path the user created in the payload tree.
/// Unlike payload items, a folder has no source file: build time
/// creates the directory only, applying owner/group/permissions
/// unless `doNotModify` says the destination already exists.
public struct HoneyFolder: Equatable, Sendable {
    public var destination: String
    public var owner: String?
    public var group: String?
    public var permissions: String?
    public var doNotModify: Bool

    public init(destination: String, owner: String? = nil, group: String? = nil,
                permissions: String? = nil, doNotModify: Bool = false) {
        self.destination = destination
        self.owner = owner
        self.group = group
        self.permissions = permissions
        self.doNotModify = doNotModify
    }

    init?(value: HoneyJSONValue) {
        // Plain-string entries (written before folder attributes existed)
        // are still accepted.
        if let destination = value.stringValue {
            self.init(destination: destination)
            return
        }
        guard let destination = value.string("destination") else { return nil }
        self.init(destination: destination,
                  owner: value.string("owner"),
                  group: value.string("group"),
                  permissions: value.string("permissions"),
                  doNotModify: value.bool("doNotModify") ?? false)
    }

    var value: HoneyJSONValue {
        var pairs: [(String, HoneyJSONValue)] = [
            ("destination", .string(destination)),
        ]
        if let owner { pairs.append(("owner", .string(owner))) }
        if let group { pairs.append(("group", .string(group))) }
        if let permissions { pairs.append(("permissions", .string(permissions))) }
        if doNotModify { pairs.append(("doNotModify", .bool(true))) }
        return .object(JSONObject(pairs: pairs))
    }
}

/// One script of a component: its role plus the source entry.
public struct HoneyScriptItem: Equatable, Sendable {
    public var role: ScriptRole
    public var sourceMode: SourceMode
    public var path: String

    public init(role: ScriptRole, sourceMode: SourceMode, path: String) {
        self.role = role
        self.sourceMode = sourceMode
        self.path = path
    }

    init?(value: HoneyJSONValue) {
        guard let roleRaw = value.string("role"),
              let role = ScriptRole(rawValue: roleRaw),
              let mode = value.string("sourceMode"),
              let sourceMode = SourceMode(rawValue: mode),
              let path = value.string("path") else { return nil }
        self.role = role
        self.sourceMode = sourceMode
        self.path = path
    }

    var value: HoneyJSONValue {
        .object(JSONObject(pairs: [
            ("role", .string(role.rawValue)),
            ("sourceMode", .string(sourceMode.rawValue)),
            ("path", .string(path)),
        ]))
    }
}

/// One installable component of a project (§4.2 sketch).
public struct HoneyComponent: Equatable, Sendable {
    public var name: String
    public var identifier: String
    public var version: String
    public var installLocation: String
    public var ownership: Ownership
    public var compression: Compression?
    public var minOSVersion: String?
    public var largePayload: Bool
    public var componentPlist: String?
    /// Empty folders the user created in the payload tree (install
    /// paths with nothing in them yet).
    public var folders: [HoneyFolder]
    public var payloadItems: [HoneyPayloadItem]
    public var scripts: [HoneyScriptItem]

    public init(name: String, identifier: String, version: String,
                installLocation: String = "/", ownership: Ownership = .recommended,
                compression: Compression? = nil, minOSVersion: String? = nil,
                largePayload: Bool = false, componentPlist: String? = nil,
                folders: [HoneyFolder] = [], payloadItems: [HoneyPayloadItem] = [],
                scripts: [HoneyScriptItem] = []) {
        self.name = name
        self.identifier = identifier
        self.version = version
        self.installLocation = installLocation
        self.ownership = ownership
        self.compression = compression
        self.minOSVersion = minOSVersion
        self.largePayload = largePayload
        self.componentPlist = componentPlist
        self.folders = folders
        self.payloadItems = payloadItems
        self.scripts = scripts
    }

    init?(value: HoneyJSONValue) {
        guard let name = value.string("name"),
              let identifier = value.string("identifier"),
              let version = value.string("version"),
              let ownershipRaw = value.string("ownership"),
              let ownership = Ownership(rawValue: ownershipRaw) else { return nil }
        self.name = name
        self.identifier = identifier
        self.version = version
        self.installLocation = value.string("installLocation") ?? "/"
        self.ownership = ownership
        self.compression = value.string("compression").flatMap(Compression.init(rawValue:))
        self.minOSVersion = value.string("minOSVersion")
        self.largePayload = value.bool("largePayload") ?? false
        self.componentPlist = value.string("componentPlist")
        self.folders = (value.array("folders") ?? []).compactMap(HoneyFolder.init(value:))
        self.payloadItems = (value.array("payloadItems") ?? [])
            .compactMap(HoneyPayloadItem.init(value:))
        self.scripts = (value.array("scripts") ?? [])
            .compactMap(HoneyScriptItem.init(value:))
    }

    var value: HoneyJSONValue {
        var pairs: [(String, HoneyJSONValue)] = [
            ("name", .string(name)),
            ("identifier", .string(identifier)),
            ("version", .string(version)),
            ("installLocation", .string(installLocation)),
            ("ownership", .string(ownership.rawValue)),
        ]
        if let compression { pairs.append(("compression", .string(compression.rawValue))) }
        if let minOSVersion { pairs.append(("minOSVersion", .string(minOSVersion))) }
        pairs.append(("largePayload", .bool(largePayload)))
        if let componentPlist { pairs.append(("componentPlist", .string(componentPlist))) }
        pairs.append(("folders", .array(folders.map(\.value))))
        pairs.append(("payloadItems", .array(payloadItems.map(\.value))))
        pairs.append(("scripts", .array(scripts.map(\.value))))
        return .object(JSONObject(pairs: pairs))
    }
}

/// The `schema.json` brain of a `.honeypkg` (§4.2).
///
/// The ordered JSON tree is the source of truth; the typed accessors
/// below are windows into it. Mutations go through `setting` so
/// unknown keys and key order survive every save.
public struct HoneySchema: Equatable, Sendable {
    public var root: HoneyJSONValue

    public init(data: Data) throws {
        let parsed = try HoneyJSON.parse(data)
        try Self.validateFormat(parsed)
        root = parsed
    }

    public init(text: String) throws {
        try self.init(data: Data(text.utf8))
    }

    private init(root: HoneyJSONValue) {
        self.root = root
    }

    private static func validateFormat(_ value: HoneyJSONValue) throws {
        guard let version = value.int("formatVersion") else {
            throw HoneySchemaError.missingFormatVersion
        }
        if version > 1 { throw HoneySchemaError.unsupportedVersion(version) }
        guard let object = value.objectValue else {
            throw HoneySchemaError.invalid("root must be a JSON object")
        }
        _ = object
    }

    // MARK: New-project factory (§4.2.1)

    /// Skeleton for a new project of the given kind. Distribution
    /// projects get a `product` block; flat projects never do.
    public static func newProject(name: String, identifier: String, version: String,
                                  kind: ProjectKind, minOSVersion: String? = nil) -> HoneySchema {
        var projectPairs: [(String, HoneyJSONValue)] = [
            ("name", .string(name)),
            ("identifier", .string(identifier)),
            ("version", .string(version)),
            ("kind", .string(kind.rawValue)),
            ("installLocation", .string("/")),
        ]
        if let minOSVersion { projectPairs.append(("minOSVersion", .string(minOSVersion))) }
        var rootPairs: [(String, HoneyJSONValue)] = [
            ("formatVersion", .integer(1)),
            ("project", .object(JSONObject(pairs: projectPairs))),
        ]
        if kind == .distribution {
            rootPairs.append(("product", .object(JSONObject(pairs: [
                ("distribution", .string("Distribution.xml")),
                ("resources", .string("Resources")),
            ]))))
        }
        rootPairs.append(("components", .array([])))
        return HoneySchema(root: .object(JSONObject(pairs: rootPairs)))
    }

    // MARK: Project accessors

    public var projectName: String? { projectObject?.lookup("name")?.stringValue }
    public var identifier: String? { projectObject?.lookup("identifier")?.stringValue }
    public var version: String? { projectObject?.lookup("version")?.stringValue }
    public var minOSVersion: String? { projectObject?.lookup("minOSVersion")?.stringValue }

    /// Per-project default install location (§8.2); "/" when unset.
    public var installLocation: String { projectObject?.lookup("installLocation")?.stringValue ?? "/" }

    public var kind: ProjectKind? {
        projectObject?.lookup("kind")?.stringValue.flatMap(ProjectKind.init(rawValue:))
    }

    private var projectObject: JSONObject? { root.object("project") }

    public mutating func setProjectName(_ name: String) { setInProject("name", .string(name)) }
    public mutating func setIdentifier(_ identifier: String) { setInProject("identifier", .string(identifier)) }
    public mutating func setVersion(_ version: String) { setInProject("version", .string(version)) }
    public mutating func setInstallLocation(_ location: String) { setInProject("installLocation", .string(location)) }

    private mutating func setInProject(_ key: String, _ value: HoneyJSONValue) {
        guard var project = projectObject else { return }
        project.set(key, value: value)
        root = root.setting("project", to: .object(project))
    }

    // MARK: Product accessors (distribution projects only)

    public var productDistribution: String? { root.object("product")?.lookup("distribution")?.stringValue }
    public var productResources: String? { root.object("product")?.lookup("resources")?.stringValue }
    public var productRequirements: String? { root.object("product")?.lookup("requirements")?.stringValue }

    /// Distribution editing state (§5): "verbatim" right after a clone
    /// (the file is read, never rewritten), "generated" once a form
    /// edit lands (forms rewrite the file), "hand-edited" once the
    /// raw-XML disclosure is used (forms become read-only summaries).
    public var distributionState: String? {
        root.object("product")?.lookup("state")?.stringValue
    }

    public var productTitle: String? { root.object("product")?.lookup("title")?.stringValue }
    public var productOrganization: String? { root.object("product")?.lookup("organization")?.stringValue }

    /// `hostArchitectures` declared for the product (§8.1).
    public var hostArchitectures: [String] {
        (root.object("product")?.lookup("hostArchitectures")?.arrayValue ?? [])
            .compactMap(\.stringValue)
    }

    public mutating func setDistributionState(_ state: String) {
        setInProduct("state", .string(state))
    }

    public mutating func setProductTitle(_ title: String) { setInProduct("title", .string(title)) }
    public mutating func setProductOrganization(_ organization: String) {
        setInProduct("organization", .string(organization))
    }

    public mutating func setHostArchitectures(_ archs: [String]) {
        setInProduct("hostArchitectures", .array(archs.map { .string($0) }))
    }

    public mutating func setMinOSVersion(_ version: String?) {
        if let version, !version.isEmpty {
            setInProject("minOSVersion", .string(version))
        } else if var project = projectObject {
            project.remove("minOSVersion")
            root = root.setting("project", to: .object(project))
        }
    }

    private mutating func setInProduct(_ key: String, _ value: HoneyJSONValue) {
        guard var product = root.object("product") else { return }
        product.set(key, value: value)
        root = root.setting("product", to: .object(product))
    }

    // MARK: Build options (§6)

    /// Signing/notarization settings persisted in the project, so
    /// a reopened window restores the last picks. Defaults match
    /// `BuildOptions.init`: unsigned, no profile, notarize off,
    /// timestamp on.
    public var storedBuildOptions: BuildOptions {
        guard let object = root.object("buildOptions") else {
            return BuildOptions()
        }
        return BuildOptions(
            signingIdentity: object.lookup("signingIdentity")?.stringValue,
            applicationIdentity: object.lookup("applicationIdentity")?.stringValue,
            keychainProfile: object.lookup("keychainProfile")?.stringValue,
            notarize: object.lookup("notarize")?.boolValue ?? false,
            useTimestamp: object.lookup("useTimestamp")?.boolValue ?? true,
            useDiskutilImage: object.lookup("useDiskutilImage")?.boolValue ?? false)
    }

    public mutating func setStoredBuildOptions(_ options: BuildOptions) {
        var object = root.object("buildOptions") ?? JSONObject(pairs: [])
        Self.setOptional(&object, "signingIdentity",
                         options.signingIdentity.map { .string($0) })
        Self.setOptional(&object, "applicationIdentity",
                         options.applicationIdentity.map { .string($0) })
        Self.setOptional(&object, "keychainProfile",
                         options.keychainProfile.map { .string($0) })
        object.set("notarize", value: .bool(options.notarize))
        object.set("useTimestamp", value: .bool(options.useTimestamp))
        object.set("useDiskutilImage", value: .bool(options.useDiskutilImage))
        root = root.setting("buildOptions", to: .object(object))
    }

    // MARK: Components

    public var components: [HoneyComponent] {
        (root.array("components") ?? []).compactMap(HoneyComponent.init(value:))
    }

    public func component(named name: String) -> HoneyComponent? {
        components.first { $0.name == name }
    }

    public mutating func appendComponent(_ component: HoneyComponent) {
        var array = root.array("components") ?? []
        array.append(component.value)
        root = root.setting("components", to: .array(array))
    }

    public mutating func appendPayloadItem(toComponent name: String, _ item: HoneyPayloadItem) {
        appendToComponentArray(named: name, key: "payloadItems", value: item.value)
    }

    public mutating func appendScript(toComponent name: String, _ item: HoneyScriptItem) {
        appendToComponentArray(named: name, key: "scripts", value: item.value)
    }

    /// Sets a component's build settings in place, preserving every
    /// other key. Nil compression/minOSVersion/componentPlist clears
    /// the stored key (falling back to the project minOS at build).
    public mutating func updateComponentSettings(_ name: String,
                                                 installLocation: String,
                                                 ownership: Ownership,
                                                 compression: Compression?,
                                                 minOSVersion: String?,
                                                 largePayload: Bool,
                                                 componentPlist: String?) {
        mutateComponent(named: name) { object in
            object.set("installLocation", value: .string(installLocation))
            object.set("ownership", value: .string(ownership.rawValue))
            Self.setOptional(&object, "compression",
                             compression.map { .string($0.rawValue) })
            Self.setOptional(&object, "minOSVersion",
                             minOSVersion.flatMap { $0.isEmpty ? nil : $0 }
                                         .map { .string($0) })
            object.set("largePayload", value: .bool(largePayload))
            Self.setOptional(&object, "componentPlist",
                             componentPlist.flatMap { $0.isEmpty ? nil : $0 }
                                           .map { .string($0) })
        }
    }

    /// Sets a component's identifier/version in place, preserving
    /// every other key of the component object.
    public mutating func setComponentIdentity(_ name: String, identifier: String, version: String) {
        mutateComponent(named: name) { object in
            object.set("identifier", value: .string(identifier))
            object.set("version", value: .string(version))
        }
    }

    /// Rewrites one payload item's source mode and path (Relocate…),
    /// keeping destination and any unknown keys.
    public mutating func updatePayloadItem(toComponent name: String, destination: String,
                                           mode: SourceMode, path: String) {
        mutateComponentArray(named: name, key: "payloadItems") { values in
            guard let index = values.firstIndex(where: {
                $0.string("destination") == destination
            }), var object = values[index].objectValue else { return }
            object.set("sourceMode", value: .string(mode.rawValue))
            object.set("path", value: .string(path))
            values[index] = .object(object)
        }
    }

    /// Rewrites one script's source mode and path, keeping its role
    /// and any unknown keys.
    public mutating func updateScript(toComponent name: String, role: ScriptRole,
                                      mode: SourceMode, path: String) {
        mutateComponentArray(named: name, key: "scripts") { values in
            guard let index = values.firstIndex(where: {
                $0.string("role") == role.rawValue
            }), var object = values[index].objectValue else { return }
            object.set("sourceMode", value: .string(mode.rawValue))
            object.set("path", value: .string(path))
            values[index] = .object(object)
        }
    }

    /// Rewrites one script's source mode and path, matched by its
    /// stored path — helpers all share the `.helper` role, so the
    /// path identifies one.
    public mutating func updateScript(toComponent name: String, path: String,
                                      mode: SourceMode, newPath: String) {
        mutateComponentArray(named: name, key: "scripts") { values in
            guard let index = values.firstIndex(where: {
                $0.string("path") == path
            }), var object = values[index].objectValue else { return }
            object.set("sourceMode", value: .string(mode.rawValue))
            object.set("path", value: .string(newPath))
            values[index] = .object(object)
        }
    }

    /// Re-plans one payload item's destination, keeping its
    /// source mode, path, and any unknown keys.
    public mutating func movePayloadItem(toComponent name: String,
                                         from: String, to: String) {
        mutateComponentArray(named: name, key: "payloadItems") { values in
            guard let index = values.firstIndex(where: {
                $0.string("destination") == from
            }), var object = values[index].objectValue else { return }
            object.set("destination", value: .string(to))
            values[index] = .object(object)
        }
    }

    /// Re-plans one user folder and everything beneath it:
    /// rewrites the `from` prefix of every folder and payload
    /// item destination under it to `to`.
    public mutating func moveFolder(toComponent name: String,
                                    from: String, to: String) {
        mutateComponentArray(named: name, key: "folders") { values in
            for index in values.indices {
                let destination = values[index].stringValue
                    ?? values[index].string("destination")
                guard let destination, destination == from
                        || destination.hasPrefix(from + "/") else { continue }
                let moved = to + destination.dropFirst(from.count)
                if var object = values[index].objectValue {
                    object.set("destination", value: .string(moved))
                    values[index] = .object(object)
                } else {
                    values[index] = .string(moved)
                }
            }
        }
        mutateComponentArray(named: name, key: "payloadItems") { values in
            for index in values.indices {
                guard let destination = values[index].string("destination"),
                      destination.hasPrefix(from + "/"),
                      var object = values[index].objectValue else { continue }
                object.set("destination",
                           value: .string(to + destination.dropFirst(from.count)))
                values[index] = .object(object)
            }
        }
    }

    /// Drops one payload item from a component.
    public mutating func removePayloadItem(toComponent name: String, destination: String) {
        mutateComponentArray(named: name, key: "payloadItems") { values in
            values.removeAll { $0.string("destination") == destination }
        }
    }

    /// Records an empty folder destination in a component.
    public mutating func addFolder(toComponent name: String, destination: String) {
        appendToComponentArray(named: name, key: "folders",
                               value: HoneyFolder(destination: destination).value)
    }

    /// Drops one empty folder destination from a component.
    public mutating func removeFolder(toComponent name: String, destination: String) {
        mutateComponentArray(named: name, key: "folders") { values in
            values.removeAll {
                $0.stringValue == destination || $0.string("destination") == destination
            }
        }
    }

    /// Rewrites one empty folder's owner/group/permissions and
    /// `doNotModify` flag, keeping its destination. A nil owner,
    /// group, or permissions clears the stored key.
    public mutating func updateFolder(toComponent name: String, destination: String,
                                      owner: String?, group: String?,
                                      permissions: String?, doNotModify: Bool) {
        mutateComponentArray(named: name, key: "folders") { values in
            guard let index = values.firstIndex(where: {
                $0.string("destination") == destination
            }), var object = values[index].objectValue else { return }
            Self.setOptional(&object, "owner", owner.map { .string($0) })
            Self.setOptional(&object, "group", group.map { .string($0) })
            Self.setOptional(&object, "permissions", permissions.map { .string($0) })
            if doNotModify {
                object.set("doNotModify", value: .bool(true))
            } else {
                object.remove("doNotModify")
            }
            values[index] = .object(object)
        }
    }

    /// Rewrites one payload item's owner/group/permissions and
    /// `doNotModify` flag, keeping destination, mode, path, and
    /// any unknown keys. A nil owner, group, or permissions
    /// clears the stored key.
    public mutating func updatePayloadItemMetadata(toComponent name: String,
                                                   destination: String,
                                                   owner: String?, group: String?,
                                                   permissions: String?,
                                                   doNotModify: Bool) {
        mutateComponentArray(named: name, key: "payloadItems") { values in
            guard let index = values.firstIndex(where: {
                $0.string("destination") == destination
            }), var object = values[index].objectValue else { return }
            Self.setOptional(&object, "owner", owner.map { .string($0) })
            Self.setOptional(&object, "group", group.map { .string($0) })
            Self.setOptional(&object, "permissions", permissions.map { .string($0) })
            if doNotModify {
                object.set("doNotModify", value: .bool(true))
            } else {
                object.remove("doNotModify")
            }
            values[index] = .object(object)
        }
    }

    private static func setOptional(_ object: inout JSONObject, _ key: String,
                             _ value: HoneyJSONValue?) {
        if let value {
            object.set(key, value: value)
        } else {
            object.remove(key)
        }
    }

    /// Drops one script from a component.
    public mutating func removeScript(toComponent name: String, role: ScriptRole) {
        mutateComponentArray(named: name, key: "scripts") { values in
            values.removeAll { $0.string("role") == role.rawValue }
        }
    }

    /// Drops one script matched by its stored path — helpers all
    /// share the `.helper` role, so the path identifies one.
    public mutating func removeScript(toComponent name: String, path: String) {
        mutateComponentArray(named: name, key: "scripts") { values in
            values.removeAll { $0.string("path") == path }
        }
    }

    private mutating func mutateComponent(named name: String,
                                          _ mutate: (inout JSONObject) -> Void) {
        var values = root.array("components") ?? []
        guard let index = values.firstIndex(where: { $0.string("name") == name }),
              var object = values[index].objectValue else { return }
        mutate(&object)
        values[index] = .object(object)
        root = root.setting("components", to: .array(values))
    }

    private mutating func mutateComponentArray(named name: String, key: String,
                                               _ mutate: (inout [HoneyJSONValue]) -> Void) {
        var values = root.array("components") ?? []
        guard let index = values.firstIndex(where: { $0.string("name") == name }),
              var object = values[index].objectValue else { return }
        var array = object.lookup(key)?.arrayValue ?? []
        mutate(&array)
        object.set(key, value: .array(array))
        values[index] = .object(object)
        root = root.setting("components", to: .array(values))
    }

    /// Appends one entry to a component's raw JSON array, preserving
    /// the component object and existing entries verbatim — unknown
    /// keys survive, unlike a typed-model round-trip.
    private mutating func appendToComponentArray(named name: String, key: String,
                                                 value: HoneyJSONValue) {
        var values = root.array("components") ?? []
        guard let index = values.firstIndex(where: { $0.string("name") == name }),
              var object = values[index].objectValue else { return }
        var array = object.lookup(key)?.arrayValue ?? []
        array.append(value)
        object.set(key, value: .array(array))
        values[index] = .object(object)
        root = root.setting("components", to: .array(values))
    }

    // MARK: Validation / serialization

    /// Human-readable problems with the schema (empty when sound).
    /// Covers shape only; path existence is `PathModeResolver`'s job.
    public func validate() -> [String] {
        var issues: [String] = []
        if (projectName ?? "").isEmpty { issues.append("project.name is missing or empty") }
        if (identifier ?? "").isEmpty { issues.append("project.identifier is missing or empty") }
        if kind == nil { issues.append("project.kind must be \"flat\" or \"distribution\"") }
        for component in components {
            if component.name.isEmpty { issues.append("a component is missing its name") }
            for item in component.payloadItems where item.destination.isEmpty || item.path.isEmpty {
                issues.append("component \(component.name) has a payload item missing destination or path")
            }
        }
        return issues
    }

    public func data() -> Data { HoneyJSON.serialize(root) }
    public func text() -> String { String(decoding: data(), as: UTF8.self) }
}
