import SwiftUI
import ArchiveKit
import ToolRegistry

struct ArchiveOptionsPane: View {
    let format: ArchiveFormat?

    @State private var selectedFormatID: String = ""
    @State private var selectedToolID: String = ""
    @State private var compressionLevel: Int = 5
    @State private var password: String = ""
    @State private var encryptHeaders = false
    @State private var splitVolumes = false
    @State private var solid = true
    @State private var isoJoliet = true
    @State private var isoRockRidge = true
    @State private var isoUDF = false
    @State private var isoBootable = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Archive Options")
                    .font(.headline)

                optionPicker(label: "Format", selection: $selectedFormatID,
                             options: formatOptions)
                optionPicker(label: "Tool", selection: $selectedToolID,
                             options: toolOptions)

                Divider()

                switch formatForSelection {
                case .sevenZip, .zip, .tar, .tarGz, .tarBz2, .tarXz, .tarZst:
                    sevenZipAndTarOptions
                case .iso:
                    isoOptions
                case .dmg:
                    dmgOptions
                case .wim:
                    wimOptions
                case .squashfs:
                    squashOptions
                case .gzip, .bzip2, .xz, .lzma, .zstd, .brotli:
                    streamOptions
                case .rar:
                    Text("RAR is read-only. Password and extraction options are available in the Extract dialog.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                default:
                    Text("Options for this format are inherited from its primary tool.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }
        .frame(width: 310)
        .onAppear(perform: initializeSelection)
        .onChange(of: format) { initializeSelection() }
    }

    private var formatOptions: [(id: String, label: String)] {
        ArchiveFormat.allCases.filter(\.isCreatable).map {
            (id: $0.rawValue, label: $0.displayName)
        }
    }

    private var toolOptions: [(id: String, label: String)] {
        guard let format = formatForSelection else { return [] }
        return FormatToolSupport.tools(for: format).map {
            (id: $0.id, label: $0.displayName)
        }
    }

    private var formatForSelection: ArchiveFormat? {
        ArchiveFormat.allCases.first { $0.rawValue == selectedFormatID }
    }

    private func initializeSelection() {
        let initial = format ?? .sevenZip
        if selectedFormatID.isEmpty {
            selectedFormatID = initial.rawValue
        }
        let tools = FormatToolSupport.tools(for: initial)
        if selectedToolID.isEmpty {
            selectedToolID = tools.first?.id ?? ""
        }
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

    @ViewBuilder private var sevenZipAndTarOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("Compression level: \(compressionLevel)", value: $compressionLevel, in: 0...9)
            Toggle("Solid archive", isOn: $solid)
                .toggleStyle(.switch)
            Toggle("Encrypt file names", isOn: $encryptHeaders)
                .toggleStyle(.switch)
            Toggle("Split volumes", isOn: $splitVolumes)
                .toggleStyle(.switch)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private var isoOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ISO 9660")
                .font(.subheadline.weight(.semibold))
            Toggle("Joliet", isOn: $isoJoliet)
            Toggle("Rock Ridge", isOn: $isoRockRidge)
            Toggle("UDF", isOn: $isoUDF)
            Toggle("El Torito bootable", isOn: $isoBootable)
            Text("Volume ID")
                .font(.subheadline.weight(.semibold))
            TextField("ZIMZIP", text: .constant(""))
                .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private var dmgOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Image format", selection: .constant("UDZO")) {
                Text("UDZO — zlib compressed").tag("UDZO")
                Text("ULFO — lzfse compressed").tag("ULFO")
                Text("UDBZ — bzip2 compressed").tag("UDBZ")
                Text("UDRW — read/write").tag("UDRW")
            }
            .pickerStyle(.menu)
            TextField("Volume name", text: .constant("Untitled"))
                .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private var wimOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Compression", selection: .constant("LZX")) {
                Text("None").tag("none")
                Text("LZX").tag("LZX")
                Text("LZMS").tag("LZMS")
                Text("LZMS solid").tag("solid")
            }
            .pickerStyle(.menu)
            Toggle("Bootable image", isOn: .constant(false))
            Toggle("Verify integrity", isOn: .constant(true))
        }
    }

    @ViewBuilder private var squashOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Compression", selection: .constant("xz")) {
                Text("gzip").tag("gzip")
                Text("xz").tag("xz")
                Text("zstd").tag("zstd")
                Text("lzo").tag("lzo")
                Text("lz4").tag("lz4")
            }
            .pickerStyle(.menu)
            Stepper("Block size: 128 KiB", value: .constant(128), in: 4...1024)
        }
    }

    @ViewBuilder private var streamOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper("Compression level: \(compressionLevel)", value: $compressionLevel, in: 1...22)
            Toggle("Keep original file", isOn: .constant(false))
        }
    }
}
