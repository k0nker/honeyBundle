import SwiftUI
import PackageKit

/// Entitlements pane: what the package's executable items actually
/// request, read per executable by the deep scan (`codesign -d
/// --entitlements`). The sidebar only offers this destination once the
/// scan has found entitled executables.
///
/// Product packages break it down per component at the product-level
/// row; a component's own row lists only its executables; flat
/// packages list theirs directly.
struct ViewerEntitlementsPane: View {
    @Bindable var model: PkgViewerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let indices = scopeIndices
                if indices.isEmpty {
                    emptyState
                } else {
                    ForEach(indices, id: \.self) { index in
                        componentSection(index)
                    }
                }
                footnote
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Product-level rows cover every entitled component; component and
    /// flat rows cover just the visible one.
    private var scopeIndices: [Int] {
        if model.isProduct && model.componentScope == nil {
            return model.entitledComponentIndices
        }
        return [model.componentScope ?? 0]
    }

    private var emptyState: some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 22))
                    .foregroundStyle(HoneyPalette.textSecondary)
                Text("No executable items request entitlements.")
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
            }
            .padding(.vertical, 18)
        }
    }

    private func componentSection(_ index: Int) -> some View {
        let files = model.entitledFiles(componentIndex: index)
        let names = model.componentNames
        let title = index < names.count ? names[index] : "Component \(index + 1)"
        let components = model.document?.components ?? []
        let identifier = components.indices.contains(index)
            ? components[index].packageInfo?.identifier
            : nil
        return ZimSection(files.isEmpty ? title : "\(title) — \(files.count) entitled item\(files.count == 1 ? "" : "s")") {
            if files.isEmpty {
                Text("No executable items in this component request entitlements.")
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(files.enumerated()), id: \.offset) { position, file in
                        fileRow(file,
                                identifier: identifier,
                                isLast: position == files.count - 1)
                    }
                }
            }
        }
    }

    private func fileRow(_ file: PkgEntitledFile,
                         identifier: String?,
                         isLast: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(HoneyPalette.warning)
                    Text(file.path)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(file.keys, id: \.self) { key in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Color.clear.frame(width: 18, height: 1)
                        Text(key)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.vertical, 8)
            if !isLast {
                Divider().opacity(0.5)
            }
        }
    }

    private var footnote: some View {
        Text("Entitlements are read from each executable with codesign. "
            + "Unsigned executables do not report entitlements.")
            .font(.system(size: 11))
            .foregroundStyle(HoneyPalette.textSecondary)
    }
}