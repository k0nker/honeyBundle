import SwiftUI
import ArchiveKit
import ToolRegistry

// MARK: - Shared option controls
//
// The format×tool option rows, shared by the explore window's options pane
// and Settings → Quick Archive. Renders only what `offeredOptions` lists;
// every control binds straight into `options`.
//
// Unset (nil) option values render as the control's natural default;
// touching a control writes a real value so the save flow sees a
// change against the baseline.

struct OptionControlsView: View {
    @Binding var options: OperationOptions
    let offeredOptions: [ToolOption]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(offeredOptions) { option in
                optionRow(option)
            }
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
        // Fill the sidebar's width so the control Spacers push each
        // control to the trailing (right) edge.
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(optionDisabled(option))
    }

    private func optionDisabled(_ option: ToolOption) -> Bool {
        switch option.key {
        case .headerEncryption:
            return options.password?.isEmpty != false
        case .bootEmulation, .bootLoadSize, .bootInfoTable:
            return options.bootImage?.isEmpty != false
        default:
            return false
        }
    }

    @ViewBuilder
    private func controlView(_ option: ToolOption) -> some View {
        switch option.control {
        case .level(let lo, let hi):
            HStack(spacing: 6) {
                Text(option.label)
                Spacer()
                Text("\(intValue(option.key, fallback: lo))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Stepper("", value: intBinding(option.key, fallback: lo),
                        in: lo...hi)
                    .labelsHidden()
            }
            .frame(maxWidth: .infinity)
        case .toggle:
            HStack {
                Text(option.label)
                Spacer()
                Toggle("", isOn: boolBinding(option.key))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
        case .secureText:
            HStack {
                Text(option.label)
                Spacer()
                SecureField("", text: passwordBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
            }
            .frame(maxWidth: .infinity)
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
                .fixedSize()
            }
            .frame(maxWidth: .infinity)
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
                .fixedSize()
            }
            .frame(maxWidth: .infinity)
        case .text:
            HStack {
                Text(option.label)
                Spacer()
                TextField("", text: stringBinding(option.key, fallback: ""))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
            }
            .frame(maxWidth: .infinity)
        case .pathList:
            pathListRow(option)
        }
    }

    private func pathListRow(_ option: ToolOption) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(option.label)
                .font(.subheadline.weight(.semibold))
            ForEach(options.excludedPaths.indices, id: \.self) { index in
                HStack {
                    TextField("e.g. *.tmp",
                              text: Binding(
                                get: { options.excludedPaths[index] },
                                set: { options.excludedPaths[index] = $0 }))
                        .textFieldStyle(.roundedBorder)
                    Button {
                        options.excludedPaths.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this exclusion")
                }
            }
            Button {
                options.excludedPaths.append("")
            } label: {
                Label("Add exclusion", systemImage: "plus")
            }
        }
    }

    // MARK: - Bindings into options
    //
    // Unset (nil) option values render as the control's natural default;
    // touching a control writes a real value so the save flow sees a
    // change against the baseline.

    private func intValue(_ key: ToolOptionKey, fallback: Int) -> Int {
        switch key {
        case .compressionLevel: return options.compressionLevel ?? fallback
        case .threads: return options.threads ?? fallback
        case .blockSize: return options.blockSize ?? fallback
        case .isoUID: return options.isoUID ?? fallback
        case .isoGID: return options.isoGID ?? fallback
        case .squashfsUID: return options.squashfsUID ?? fallback
        case .squashfsGID: return options.squashfsGID ?? fallback
        case .lgwin: return options.lgwin ?? fallback
        case .stripComponents: return options.stripComponents ?? fallback
        default: return fallback
        }
    }

    private func intBinding(_ key: ToolOptionKey, fallback: Int) -> Binding<Int> {
        Binding(
            get: { intValue(key, fallback: fallback) },
            set: { newValue in
                switch key {
                case .compressionLevel: options.compressionLevel = newValue
                case .threads: options.threads = newValue
                case .blockSize: options.blockSize = newValue
                case .isoUID: options.isoUID = newValue
                case .isoGID: options.isoGID = newValue
                case .squashfsUID: options.squashfsUID = newValue
                case .squashfsGID: options.squashfsGID = newValue
                case .lgwin: options.lgwin = newValue
                case .stripComponents: options.stripComponents = newValue
                default: break
                }
            })
    }

    private func boolBinding(_ key: ToolOptionKey) -> Binding<Bool> {
        Binding(
            get: {
                switch key {
                case .solid: return options.solid ?? false
                case .headerEncryption: return options.headerEncryption ?? false
                case .keepOriginal: return options.keepOriginal ?? false
                case .recurse: return options.recurse ?? false
                case .junkPaths: return options.junkPaths ?? false
                case .joliet: return options.joliet ?? false
                case .rockRidge: return options.rockRidge ?? false
                case .hfsPlus: return options.hfsPlus ?? false
                case .acl: return options.acl ?? false
                case .xattr: return options.xattr ?? false
                case .zisofs: return options.zisofs ?? false
                case .bootInfoTable: return options.bootInfoTable ?? false
                case .partitionTable: return options.partitionTable ?? false
                case .sfx: return options.sfx ?? false
                case .storeSymlinks: return options.storeSymlinks ?? false
                case .storeNTFSTimes: return options.storeNTFSTimes ?? false
                case .symlinks: return options.symlinks ?? false
                case .wimBoot: return options.wimBoot ?? false
                case .wimSolid: return options.wimSolid ?? false
                case .wimVerify: return options.wimVerify ?? false
                case .wimUnixData: return options.wimUnixData ?? true
                case .squashfsFragments: return options.squashfsFragments ?? false
                case .squashfsXattrs: return options.squashfsXattrs ?? false
                case .squashfsExports: return options.squashfsExports ?? false
                case .keepParent: return options.keepParent ?? false
                case .macMetadata: return options.macMetadata ?? false
                case .excludeVCS: return options.excludeVCS ?? false
                case .preservePermissions: return options.preservePermissions ?? false
                case .preserveOwner: return options.preserveOwner ?? false
                case .preserveModificationTime: return options.preserveModificationTime ?? false
                case .wimACL: return options.wimACL ?? false
                case .wimStrictACL: return options.wimStrictACL ?? false
                case .wimRPFix: return options.wimRPFix ?? false
                case .wimWIMBoot: return options.wimWIMBoot ?? false
                case .wimDereference: return options.wimDereference ?? false
                case .wimSnapshot: return options.wimSnapshot ?? false
                case .squashfsNoDuplicates: return options.squashfsNoDuplicates ?? false
                case .squashfsSparse: return options.squashfsSparse ?? false
                case .aaDedup: return options.aaDedup ?? false
                case .aaHoles: return options.aaHoles ?? false
                case .aaIgnoreEPERM: return options.aaIgnoreEPERM ?? false
                case .extreme: return options.extreme ?? false
                case .ultra: return options.ultra ?? false
                case .rsyncable: return options.rsyncable ?? false
                case .largeWindow: return options.largeWindow ?? false
                case .concatenated: return options.concatenated ?? false
                case .copyStat: return options.copyStat ?? false
                case .absolutePaths: return options.absolutePaths ?? false
                case .archiveFFlags: return options.archiveFFlags ?? false
                case .fastRead: return options.fastRead ?? false
                case .keepOldFiles: return options.keepOldFiles ?? false
                case .keepNewerFiles: return options.keepNewerFiles ?? false
                case .numericOwner: return options.numericOwner ?? false
                case .readSparse: return options.readSparse ?? false
                case .safeWrites: return options.safeWrites ?? false
                case .sameOwner: return options.sameOwner ?? false
                case .oneFileSystem: return options.oneFileSystem ?? false
                case .toStdout: return options.toStdout ?? false
                case .hfsCompression: return options.hfsCompression ?? false
                case .noHFSCompression: return options.noHFSCompression ?? false
                default: return false
                }
            },
            set: { newValue in
                switch key {
                case .solid: options.solid = newValue
                case .headerEncryption: options.headerEncryption = newValue
                case .keepOriginal: options.keepOriginal = newValue
                case .recurse: options.recurse = newValue
                case .junkPaths: options.junkPaths = newValue
                case .joliet: options.joliet = newValue
                case .rockRidge: options.rockRidge = newValue
                case .hfsPlus: options.hfsPlus = newValue
                case .acl: options.acl = newValue
                case .xattr: options.xattr = newValue
                case .zisofs: options.zisofs = newValue
                case .bootInfoTable: options.bootInfoTable = newValue
                case .partitionTable: options.partitionTable = newValue
                case .sfx: options.sfx = newValue
                case .storeSymlinks: options.storeSymlinks = newValue
                case .storeNTFSTimes: options.storeNTFSTimes = newValue
                case .symlinks: options.symlinks = newValue
                case .wimBoot: options.wimBoot = newValue
                case .wimSolid: options.wimSolid = newValue
                case .wimVerify: options.wimVerify = newValue
                case .wimUnixData: options.wimUnixData = newValue
                case .squashfsFragments: options.squashfsFragments = newValue
                case .squashfsXattrs: options.squashfsXattrs = newValue
                case .squashfsExports: options.squashfsExports = newValue
                case .keepParent: options.keepParent = newValue
                case .macMetadata: options.macMetadata = newValue
                case .excludeVCS: options.excludeVCS = newValue
                case .preservePermissions: options.preservePermissions = newValue
                case .preserveOwner: options.preserveOwner = newValue
                case .preserveModificationTime: options.preserveModificationTime = newValue
                case .wimACL: options.wimACL = newValue
                case .wimStrictACL: options.wimStrictACL = newValue
                case .wimRPFix: options.wimRPFix = newValue
                case .wimWIMBoot: options.wimWIMBoot = newValue
                case .wimDereference: options.wimDereference = newValue
                case .wimSnapshot: options.wimSnapshot = newValue
                case .squashfsNoDuplicates: options.squashfsNoDuplicates = newValue
                case .squashfsSparse: options.squashfsSparse = newValue
                case .aaDedup: options.aaDedup = newValue
                case .aaHoles: options.aaHoles = newValue
                case .aaIgnoreEPERM: options.aaIgnoreEPERM = newValue
                case .extreme: options.extreme = newValue
                case .ultra: options.ultra = newValue
                case .rsyncable: options.rsyncable = newValue
                case .largeWindow: options.largeWindow = newValue
                case .concatenated: options.concatenated = newValue
                case .copyStat: options.copyStat = newValue
                case .absolutePaths: options.absolutePaths = newValue
                case .archiveFFlags: options.archiveFFlags = newValue
                case .fastRead: options.fastRead = newValue
                case .keepOldFiles: options.keepOldFiles = newValue
                case .keepNewerFiles: options.keepNewerFiles = newValue
                case .numericOwner: options.numericOwner = newValue
                case .readSparse: options.readSparse = newValue
                case .safeWrites: options.safeWrites = newValue
                case .sameOwner: options.sameOwner = newValue
                case .oneFileSystem: options.oneFileSystem = newValue
                case .toStdout: options.toStdout = newValue
                case .hfsCompression: options.hfsCompression = newValue
                case .noHFSCompression: options.noHFSCompression = newValue
                default: break
                }
            })
    }

    private var passwordBinding: Binding<String> {
        Binding(
            get: { options.password ?? "" },
            set: { options.password = $0.isEmpty ? nil : $0 })
    }

    private func stringBinding(_ key: ToolOptionKey,
                               fallback: String) -> Binding<String> {
        Binding(
            get: {
                switch key {
                case .encryptionMethod:
                    return options.encryptionMethod ?? fallback
                case .tarFormat:
                    return options.tarFormat ?? fallback
                case .isoVolumeID:
                    return options.isoVolumeID ?? fallback
                case .isoVolumeSetID: return options.isoVolumeSetID ?? fallback
                case .isoSystemID: return options.isoSystemID ?? fallback
                case .isoPublisherID: return options.isoPublisherID ?? fallback
                case .isoApplicationID: return options.isoApplicationID ?? fallback
                case .isoPreparerID: return options.isoPreparerID ?? fallback
                case .isoCopyrightFile: return options.isoCopyrightFile ?? fallback
                case .isoAbstractFile: return options.isoAbstractFile ?? fallback
                case .isoBiblioFile: return options.isoBiblioFile ?? fallback
                case .isoLevel: return options.isoLevel ?? fallback
                case .isoCharacterSet: return options.isoCharacterSet ?? fallback
                case .bootImage: return options.bootImage ?? fallback
                case .bootEmulation: return options.bootEmulation ?? fallback
                case .bootSystemArea: return options.bootSystemArea ?? fallback
                case .tarOwner: return options.tarOwner ?? fallback
                case .tarGroup: return options.tarGroup ?? fallback
                case .compressionMethod: return options.compressionMethod ?? fallback
                case .updateMode: return options.updateMode ?? fallback
                case .aaChecksum: return options.aaChecksum ?? fallback
                case .dictionary: return options.dictionary ?? fallback
                case .newerThan: return options.newerThan ?? fallback
                case .newerMtimeThan: return options.newerMtimeThan ?? fallback
                case .zipCompressionMethod: return options.zipCompressionMethod ?? fallback
                case .zipEncryptionType: return options.zipEncryptionType ?? fallback
                case .compressionAlgorithm:
                    return options.compressionAlgorithm ?? fallback
                default:
                    return fallback
                }
            },
            set: { newValue in
                switch key {
                case .encryptionMethod: options.encryptionMethod = newValue
                case .tarFormat: options.tarFormat = newValue
                case .isoVolumeID:
                    options.isoVolumeID = newValue.isEmpty ? nil : newValue
                case .isoVolumeSetID:
                    options.isoVolumeSetID = newValue.isEmpty ? nil : newValue
                case .isoSystemID:
                    options.isoSystemID = newValue.isEmpty ? nil : newValue
                case .isoPublisherID:
                    options.isoPublisherID = newValue.isEmpty ? nil : newValue
                case .isoApplicationID:
                    options.isoApplicationID = newValue.isEmpty ? nil : newValue
                case .isoPreparerID:
                    options.isoPreparerID = newValue.isEmpty ? nil : newValue
                case .isoCopyrightFile:
                    options.isoCopyrightFile = newValue.isEmpty ? nil : newValue
                case .isoAbstractFile:
                    options.isoAbstractFile = newValue.isEmpty ? nil : newValue
                case .isoBiblioFile:
                    options.isoBiblioFile = newValue.isEmpty ? nil : newValue
                case .isoLevel:
                    options.isoLevel = newValue.isEmpty ? nil : newValue
                case .isoCharacterSet:
                    options.isoCharacterSet = newValue.isEmpty ? nil : newValue
                case .bootImage:
                    options.bootImage = newValue.isEmpty ? nil : newValue
                case .bootEmulation:
                    options.bootEmulation = newValue.isEmpty ? nil : newValue
                case .bootSystemArea:
                    options.bootSystemArea = newValue.isEmpty ? nil : newValue
                case .tarOwner:
                    options.tarOwner = newValue.isEmpty ? nil : newValue
                case .tarGroup:
                    options.tarGroup = newValue.isEmpty ? nil : newValue
                case .compressionMethod:
                    options.compressionMethod = newValue.isEmpty ? nil : newValue
                case .updateMode:
                    options.updateMode = newValue.isEmpty ? nil : newValue
                case .aaChecksum:
                    options.aaChecksum = newValue.isEmpty ? nil : newValue
                case .dictionary:
                    options.dictionary = newValue.isEmpty ? nil : newValue
                case .newerThan:
                    options.newerThan = newValue.isEmpty ? nil : newValue
                case .newerMtimeThan:
                    options.newerMtimeThan = newValue.isEmpty ? nil : newValue
                case .zipCompressionMethod:
                    options.zipCompressionMethod = newValue.isEmpty ? nil : newValue
                case .zipEncryptionType:
                    options.zipEncryptionType = newValue.isEmpty ? nil : newValue
                case .compressionAlgorithm:
                    options.compressionAlgorithm =
                        newValue.isEmpty ? nil : newValue
                default: break
                }
            })
    }

    private func byteBinding(_ key: ToolOptionKey) -> Binding<Int64?> {
        Binding(
            get: {
                switch key {
                case .dictionarySize: return options.dictionarySize
                case .volumeSize: return options.volumeSize
                case .blockSize: return options.blockSize.map(Int64.init)
                case .isoPadding: return options.isoPadding
                case .bootLoadSize: return options.bootLoadSize
                case .aaBlockSize: return options.aaBlockSize
                case .wimChunkSize: return options.wimChunkSize
                default: return nil
                }
            },
            set: { newValue in
                switch key {
                case .dictionarySize: options.dictionarySize = newValue
                case .volumeSize: options.volumeSize = newValue
                case .blockSize: options.blockSize = newValue.map(Int.init)
                case .isoPadding: options.isoPadding = newValue
                case .bootLoadSize: options.bootLoadSize = newValue
                case .aaBlockSize: options.aaBlockSize = newValue
                case .wimChunkSize: options.wimChunkSize = newValue
                default: break
                }
            })
    }

}
