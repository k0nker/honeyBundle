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
                default: return nil
                }
            },
            set: { newValue in
                switch key {
                case .dictionarySize: model.options.dictionarySize = newValue
                case .volumeSize: model.options.volumeSize = newValue
                case .blockSize: model.options.blockSize = newValue.map(Int.init)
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