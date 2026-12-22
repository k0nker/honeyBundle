import SwiftUI
import ArchiveKit

/// The explore window's sidebar, mirroring the package window sidebar:
/// a search pill that narrows the file pane, an archive identity card
/// (file name + archive format), and the archive options inline below —
/// no pane switching and no floating shelf.
struct ExploreSidebar: View {
    @Bindable var model: ExploreModel

    static let sidebarWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            searchPill
                .padding(.horizontal, 12)
                // Clear the floating traffic lights (ZimChrome.makeTitlebarLess).
                .padding(.top, 34)
                .padding(.bottom, 10)

            identityCard
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            if case .loaded = model.state {
                optionsSection
            }

            Spacer(minLength: 0)
        }
        .frame(width: Self.sidebarWidth)
        .background(ZimPalette.sidebar)
    }

    // MARK: Search

    private var searchPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(ZimPalette.textSecondary)
            TextField("Search files…", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.callout)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .zimWell(cornerRadius: 999)
    }

    // MARK: Identity

    private var identitySubtitle: String {
        if let listing = model.listing {
            return listing.format.displayName
        }
        return model.selectedFormat.displayName
    }

    private var identityCard: some View {
        HStack(spacing: 10) {
            // Brand icon tile, same shape as the package window's identity
            // card but with the archive glyph instead of a letter.
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ZimBrand.gradient)
                Image(systemName: "archivebox")
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.url.lastPathComponent)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(identitySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(ZimPalette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .zimCard(cornerRadius: 12)
    }

    // MARK: Options

    /// Archive options live directly in the sidebar (no pane switching).
    private var optionsSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("ARCHIVE OPTIONS")
                    .zimMicroLabelStyle()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
                ArchiveOptionsPane(model: model)
                    .padding(.horizontal, 10)
            }
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .frame(maxHeight: .infinity)
    }
}