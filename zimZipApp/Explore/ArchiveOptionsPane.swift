import SwiftUI
import ArchiveKit
import ToolRegistry

/// The explore window's Options pane. Fully dynamic (D5/D6): renders only
/// what the resolved format×tool pair actually offers, from the shared
/// `OptionSchema` table in ToolRegistry. Read-only pairs reflect whatever
/// zimZip could read back about the archive (D13) with explanatory text.
struct ArchiveOptionsPane: View {
    let model: ExploreModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Archive Options")
                    .font(.headline)

                optionPicker(label: "Format",
                             selection: formatSelection,
                             options: formatOptions)
                optionPicker(label: "Tool",
                             selection: toolSelection,
                             options: toolOptions)

                Divider()

                if model.offeredOptions.isEmpty {
                    Text(emptyPairMessage)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model.offeredOptions) { option in
                            optionRow(option)
                        }
                    }
                }

                if let facts = model.appliedFacts {
                    readBackSection(facts)
                }

                Divider()

                HStack {
                    Button("Reset") { model.resetOptions() }
                        .disabled(!model.optionsDirty)
                    Spacer()
                }

                if model.offeredOptions.contains(where: { $0.key == .password }) {
                    Text("Passwords are kept in memory only — they are never saved to settings or preferences.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }
        .frame(width: 310)
    }

    // MARK: - Format / tool pickers

    private var formatOptions: [(id: String, label: String)] {
        ArchiveFormat.allCases.filter(\.isCreatable).map {
            (id: $0.rawValue, label: $0.displayName)
        }
    }

    private var toolOptions: [(id: String, label: String)] {
        FormatToolSupport.tools(for: model.selectedFormat).map {
            (id: $0.id, label: $0.displayName)
        }
    }

    private var formatSelection: Binding<String> {
        Binding(
            get: { model.selectedFormat.rawValue },
            set: { raw in
                if let format = ArchiveFormat(rawValue: raw) {
                    model.selectFormat(format)
                }
            })
    }

    private var toolSelection: Binding<String> {
        Binding(get: { model.selectedToolID },
                set: { model.selectTool($0) })
    }

    private func optionPicker(label: String,
                              selection: Binding<String>,
                              options: [(id: String, label: String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.subheadline.weight(.semibold))
            Picker("", selection: selection) {
                ForEach(options, id: \.id) { option in
                    Text(option.label).tag(option.id)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    // MARK: - Option rows

    @ViewBuilder
    private func optionRow(_ option: ToolOption) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            controlView(option)
            if let hint = option.hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(optionDisabled(option))
    }

    private func optionDisabled(_ option: ToolOption) -> Bool {
        switch option.key {
        case .headerEncryption:
            return model.options.password?.isEmpty != false
        case .bootEmulation, .bootLoadSize, .bootInfoTable:
            return model.options.bootImage?.isEmpty != false
        default:
            return false
        }
    }

    @ViewBuilder
    private func controlView(_ option: ToolOption) -> some View {
        switch option.control {
        case .level(let lo, let hi):
            Stepper(value: intBinding(option.key, fallback: lo), in: lo...hi) {
                Text("\(option.label): \(intValue(option.key, fallback: lo))")
            }
        case .toggle:
            Toggle(option.label, isOn: boolBinding(option.key))
                .toggleStyle(.switch)
        case .secureText:
            HStack {
                Text(option.label)
                Spacer()
                SecureField("", text: passwordBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 140)
            }
        case .menu(let items):
            HStack {
                Text(option.label)
                Spacer()
                Picker("", selection: stringBinding(option.key,
                                                    fallback: items.first ?? "")) {
                    ForEach(items, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 140)
            }
        case .byteSizes(let sizes):
            HStack {
                Text(option.label)
                Spacer()
                Picker("", selection: byteBinding(option.key)) {
                    Text(option.key == .volumeSize ? "None" : "Tool default")
                        .tag(Int64?.none)
                    ForEach(sizes, id: \.self) { size in
                        Text(ArchiveOptionCommand.formatBytes(size))
                            .tag(Int64?(size))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 140)
            }
        case .text:
            HStack {
                Text(option.label)
                Spacer()
                TextField("", text: stringBinding(option.key, fallback: ""))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 140)
            }
        case .pathList:
            pathListRow(option)
        }
    }

    private func pathListRow(_ option: ToolOption) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(option.label)
                .font(.subheadline.weight(.semibold))
            ForEach(model.options.excludedPaths.indices, id: \.self) { index in
                HStack {
                    TextField("e.g. *.tmp",
                              text: Binding(
                                get: { model.options.excludedPaths[index] },
                                set: { model.options.excludedPaths[index] = $0 }))
                        .textFieldStyle(.roundedBorder)
                    Button {
                        model.options.excludedPaths.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this exclusion")
                }
            }
            Button {
                model.options.excludedPaths.append("")
            } label: {
                Label("Add exclusion", systemImage: "plus")
            }
        }
    }

    // MARK: - Bindings into model.options
    //
    // Unset (nil) option values render as the control's natural default;
    // touching a control writes a real value so the save flow sees a
    // change against the baseline.

    private func intValue(_ key: ToolOptionKey, fallback: Int) -> Int {
        switch key {
        case .compressionLevel: return model.options.compressionLevel ?? fallback
        case .threads: return model.options.threads ?? fallback
        case .blockSize: return model.options.blockSize ?? fallback
        case .isoUID: return model.options.isoUID ?? fallback
        case .isoGID: return model.options.isoGID ?? fallback
        default: return fallback
        }
    }

    private func intBinding(_ key: ToolOptionKey, fallback: Int) -> Binding<Int> {
        Binding(
            get: { intValue(key, fallback: fallback) },
            set: { newValue in
                switch key {
                case .compressionLevel: model.options.compressionLevel = newValue
                case .threads: model.options.threads = newValue
                case .blockSize: model.options.blockSize = newValue
                case .isoUID: model.options.isoUID = newValue
                case .isoGID: model.options.isoGID = newValue
                default: break
                }
            })
    }

    private func boolBinding(_ key: ToolOptionKey) -> Binding<Bool> {
        Binding(
            get: {
                switch key {
                case .solid: return model.options.solid ?? false
                case .headerEncryption: return model.options.headerEncryption ?? false
                case .keepOriginal: return model.options.keepOriginal ?? false
                case .recurse: return model.options.recurse ?? false
                case .junkPaths: return model.options.junkPaths ?? false
                case .joliet: return model.options.joliet ?? false
                case .rockRidge: return model.options.rockRidge ?? false
                case .hfsPlus: return model.options.hfsPlus ?? false
                case .acl: return model.options.acl ?? false
                case .xattr: return model.options.xattr ?? false
                case .zisofs: return model.options.zisofs ?? false
                case .bootInfoTable: return model.options.bootInfoTable ?? false
                case .partitionTable: return model.options.partitionTable ?? false
                case .sfx: return model.options.sfx ?? false
                case .storeSymlinks: return model.options.storeSymlinks ?? false
                case .storeNTFSTimes: return model.options.storeNTFSTimes ?? false
                case .symlinks: return model.options.symlinks ?? false
                case .wimBoot: return model.options.wimBoot ?? false
                case .wimSolid: return model.options.wimSolid ?? false
                case .wimVerify: return model.options.wimVerify ?? false
                case .wimUnixData: return model.options.wimUnixData ?? true
                case .squashfsFragments: return model.options.squashfsFragments ?? false
                case .squashfsXattrs: return model.options.squashfsXattrs ?? false
                case .squashfsExports: return model.options.squashfsExports ?? false
                default: return false
                }
            },
            set: { newValue in
                switch key {
                case .solid: model.options.solid = newValue
                case .headerEncryption: model.options.headerEncryption = newValue
                case .keepOriginal: model.options.keepOriginal = newValue
                case .recurse: model.options.recurse = newValue
                case .junkPaths: model.options.junkPaths = newValue
                case .joliet: model.options.joliet = newValue
                case .rockRidge: model.options.rockRidge = newValue
                case .hfsPlus: model.options.hfsPlus = newValue
                case .acl: model.options.acl = newValue
                case .xattr: model.options.xattr = newValue
                case .zisofs: model.options.zisofs = newValue
                case .bootInfoTable: model.options.bootInfoTable = newValue
                case .partitionTable: model.options.partitionTable = newValue
                case .sfx: model.options.sfx = newValue
                case .storeSymlinks: model.options.storeSymlinks = newValue
                case .storeNTFSTimes: model.options.storeNTFSTimes = newValue
                case .symlinks: model.options.symlinks = newValue
                case .wimBoot: model.options.wimBoot = newValue
                case .wimSolid: model.options.wimSolid = newValue
                case .wimVerify: model.options.wimVerify = newValue
                case .wimUnixData: model.options.wimUnixData = newValue
                case .squashfsFragments: model.options.squashfsFragments = newValue
                case .squashfsXattrs: model.options.squashfsXattrs = newValue
                case .squashfsExports: model.options.squashfsExports = newValue
                default: break
                }
            })
    }

    private var passwordBinding: Binding<String> {
        Binding(
            get: { model.options.password ?? "" },
            set: { model.options.password = $0.isEmpty ? nil : $0 })
    }

    private func stringBinding(_ key: ToolOptionKey,
                               fallback: String) -> Binding<String> {
        Binding(
            get: {
                switch key {
                case .encryptionMethod:
                    return model.options.encryptionMethod ?? fallback
                case .tarFormat:
                    return model.options.tarFormat ?? fallback
                case .isoVolumeID:
                    return model.options.isoVolumeID ?? fallback
                case .isoVolumeSetID: return model.options.isoVolumeSetID ?? fallback
                case .isoSystemID: return model.options.isoSystemID ?? fallback
                case .isoPublisherID: return model.options.isoPublisherID ?? fallback
                case .isoApplicationID: return model.options.isoApplicationID ?? fallback
                case .isoPreparerID: return model.options.isoPreparerID ?? fallback
                case .isoCopyrightFile: return model.options.isoCopyrightFile ?? fallback
                case .isoAbstractFile: return model.options.isoAbstractFile ?? fallback
                case .isoBiblioFile: return model.options.isoBiblioFile ?? fallback
                case .isoLevel: return model.options.isoLevel ?? fallback
                case .isoCharacterSet: return model.options.isoCharacterSet ?? fallback
                case .bootImage: return model.options.bootImage ?? fallback
                case .bootEmulation: return model.options.bootEmulation ?? fallback
                case .bootSystemArea: return model.options.bootSystemArea ?? fallback
                case .tarOwner: return model.options.tarOwner ?? fallback
                case .tarGroup: return model.options.tarGroup ?? fallback
                case .compressionMethod: return model.options.compressionMethod ?? fallback
                case .updateMode: return model.options.updateMode ?? fallback
                case .compressionAlgorithm:
                    return model.options.compressionAlgorithm ?? fallback
                default:
                    return fallback
                }
            },
            set: { newValue in
                switch key {
                case .encryptionMethod: model.options.encryptionMethod = newValue
                case .tarFormat: model.options.tarFormat = newValue
                case .isoVolumeID:
                    model.options.isoVolumeID = newValue.isEmpty ? nil : newValue
                case .isoVolumeSetID:
                    model.options.isoVolumeSetID = newValue.isEmpty ? nil : newValue
                case .isoSystemID:
                    model.options.isoSystemID = newValue.isEmpty ? nil : newValue
                case .isoPublisherID:
                    model.options.isoPublisherID = newValue.isEmpty ? nil : newValue
                case .isoApplicationID:
                    model.options.isoApplicationID = newValue.isEmpty ? nil : newValue
                case .isoPreparerID:
                    model.options.isoPreparerID = newValue.isEmpty ? nil : newValue
                case .isoCopyrightFile:
                    model.options.isoCopyrightFile = newValue.isEmpty ? nil : newValue
                case .isoAbstractFile:
                    model.options.isoAbstractFile = newValue.isEmpty ? nil : newValue
                case .isoBiblioFile:
                    model.options.isoBiblioFile = newValue.isEmpty ? nil : newValue
                case .isoLevel:
                    model.options.isoLevel = newValue.isEmpty ? nil : newValue
                case .isoCharacterSet:
                    model.options.isoCharacterSet = newValue.isEmpty ? nil : newValue
                case .bootImage:
                    model.options.bootImage = newValue.isEmpty ? nil : newValue
                case .bootEmulation:
                    model.options.bootEmulation = newValue.isEmpty ? nil : newValue
                case .bootSystemArea:
                    model.options.bootSystemArea = newValue.isEmpty ? nil : newValue
                case .tarOwner:
                    model.options.tarOwner = newValue.isEmpty ? nil : newValue
                case .tarGroup:
                    model.options.tarGroup = newValue.isEmpty ? nil : newValue
                case .compressionMethod:
                    model.options.compressionMethod = newValue.isEmpty ? nil : newValue
                case .updateMode:
                    model.options.updateMode = newValue.isEmpty ? nil : newValue
                case .compressionAlgorithm:
                    model.options.compressionAlgorithm =
                        newValue.isEmpty ? nil : newValue
                default: break
                }
            })
    }

    private func byteBinding(_ key: ToolOptionKey) -> Binding<Int64?> {
        Binding(
            get: {
                switch key {
                case .dictionarySize: return model.options.dictionarySize
                case .volumeSize: return model.options.volumeSize
                case .blockSize: return model.options.blockSize.map(Int64.init)
                case .isoPadding: return model.options.isoPadding
                case .bootLoadSize: return model.options.bootLoadSize
                default: return nil
                }
            },
            set: { newValue in
                switch key {
                case .dictionarySize: model.options.dictionarySize = newValue
                case .volumeSize: model.options.volumeSize = newValue
                case .blockSize: model.options.blockSize = newValue.map(Int.init)
                case .isoPadding: model.options.isoPadding = newValue
                case .bootLoadSize: model.options.bootLoadSize = newValue
                default: break
                }
            })
    }

    // MARK: - Empty-pair explanation

    private var emptyPairMessage: String {
        let format = model.selectedFormat
        let toolName = FormatToolSupport.tools(for: format)
            .first { $0.id == model.selectedToolID }?.displayName
            ?? model.selectedToolID
        if model.isReadOnly {
            return "'\(format.displayName)' archives are read-only in this version of zimZip. Extraction options are available in the Extract dialog."
        }
        if ArchiveCapabilities.operations(for: format,
                                          toolID: model.selectedToolID)
            .contains(.create) {
            return "\(toolName) offers no configurable options for \(format.displayName) archives."
        }
        return "\(toolName) cannot create \(format.displayName) archives, so its options are read-only."
    }

    // MARK: - Read-back (D13)

    private func readBackSection(_ facts: AppliedArchiveFacts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Read back from this archive")
                .font(.subheadline.weight(.semibold))
            Label(facts.encrypted ? "Encryption: on" : "Encryption: off",
                  systemImage: facts.encrypted
                    ? "lock.fill" : "lock.open")
            if !facts.methods.isEmpty {
                Text("Methods: \(facts.methods.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Settings the archive does not expose are shown as defaults.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}