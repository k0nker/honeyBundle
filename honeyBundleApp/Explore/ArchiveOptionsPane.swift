import SwiftUI
import ArchiveKit
import ToolRegistry

/// The explore window's archive options, embedded inline in the sidebar.
/// Fully dynamic (D5/D6): renders only what the resolved format×tool pair
/// actually offers, from the shared `OptionSchema` table in ToolRegistry.
/// Read-only pairs reflect whatever honeyBundle could read back about the
/// archive (D13) with explanatory text.
struct ArchiveOptionsPane: View {
    let model: ExploreModel
    /// Detection snapshot for Tool-picker labels; refreshed on appear.
    @State private var installed: [ToolDescriptor: InstalledTool] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                    OptionControlsView(options: optionsBinding,
                                       offeredOptions: model.offeredOptions)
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
        .onAppear {
            installed = ToolRegistry().locateAll()
        }
    }

    // MARK: - Format / tool pickers

    private var formatOptions: [(id: String, label: String)] {
        ArchiveFormat.allCases.filter(\.isCreatable).map {
            (id: $0.rawValue, label: $0.displayName)
        }
    }

    private var toolOptions: [(id: String, label: String)] {
        FormatToolSupport.tools(for: model.selectedFormat).map { descriptor in
            let detected = installed.first { $0.key.id == descriptor.id }?.value
            if let detected {
                return (id: descriptor.id,
                        label: "\(detected.binaryName) \(detected.shortVersion ?? "") (\(detected.provenance.displayName)) — \(detected.path)")
            }
            return (id: descriptor.id, label: "\(descriptor.displayName) (not installed)")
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

    private var optionsBinding: Binding<OperationOptions> {
        Binding(get: { model.options }, set: { model.options = $0 })
    }


    // MARK: - Empty-pair explanation

    private var emptyPairMessage: String {
        let format = model.selectedFormat
        let toolName = FormatToolSupport.tools(for: format)
            .first { $0.id == model.selectedToolID }?.displayName
            ?? model.selectedToolID
        if model.isReadOnly {
            return "'\(format.displayName)' archives are read-only in this version of honeyBundle. Extraction options are available in the Extract dialog."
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
            if let level = facts.compressionLevel {
                Text("Compression level: \(level)").font(.caption)
            }
            if let solid = facts.solid {
                Text("Solid: \(solid ? "on" : "off")").font(.caption)
            }
            if let volumeID = facts.isoVolumeID {
                Text("Volume ID: \(volumeID)").font(.caption)
            }
            if let isoLevel = facts.isoLevel {
                Text("ISO level: \(isoLevel)").font(.caption)
            }
            if let compression = facts.wimCompression {
                Text("WIM compression: \(compression)").font(.caption)
            }
            if let chunk = facts.wimChunkSize {
                Text("WIM chunk size: \(ArchiveOptionCommand.formatBytes(chunk))").font(.caption)
            }
            if let compression = facts.squashfsCompression {
                Text("SquashFS compression: \(compression)").font(.caption)
            }
            if let block = facts.squashfsBlockSize {
                Text("SquashFS block size: \(block)").font(.caption)
            }
            Text("Settings the archive does not expose are shown as defaults.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}