import SwiftUI

/// The package window sidebar (zimpkg-window-plan.md §3.1): search pill,
/// project identity card, colored-dot nav rows with tonal active pills,
/// a divider before the pipeline destinations, and a footer status card.
struct PkgSidebar: View {
    @Bindable var model: PkgDocumentModel
    @State private var searchText = ""

    private static let sidebarWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            searchPill
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if case .loaded = model.state {
                identityCard
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)

                navList
            }

            Spacer(minLength: 0)

            if case .loaded = model.state {
                footerStatusCard
                    .padding(12)
            }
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
            TextField("Search \(model.destination.title.lowercased())…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.callout)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .zimWell(cornerRadius: 999)
    }

    // MARK: Identity

    private var identityCard: some View {
        HStack(spacing: 10) {
            // Brand icon tile: gradient with the project's first letter.
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ZimBrand.gradient)
                Text(String(model.displayName.prefix(1)).uppercased())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.identitySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(ZimPalette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .zimCard(cornerRadius: 12)
    }

    // MARK: Nav

    private var navList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(visibleDestinations) { destination in
                    if destination == firstPipelineDestination,
                       visibleDestinations.contains(where: { !$0.isPipelineDestination }) {
                        Divider()
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                    }
                    navRow(destination)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    /// Destinations matching the search text (empty search = all).
    private var visibleDestinations: [PkgDocumentModel.Destination] {
        let all = PkgDocumentModel.Destination.allCases
        guard !searchText.isEmpty else { return all }
        let query = searchText.lowercased()
        return all.filter { destination in
            destination.title.lowercased().contains(query)
                || destination.searchTerms.contains { $0.contains(query) }
        }
    }

    private var firstPipelineDestination: PkgDocumentModel.Destination {
        PkgDocumentModel.Destination.allCases.first { $0.isPipelineDestination }!
    }

    private func navRow(_ destination: PkgDocumentModel.Destination) -> some View {
        let isActive = model.destination == destination
        let hue = destination.hue.color
        return Button {
            model.destination = destination
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(hue)
                    .frame(width: 8, height: 8)
                Text(destination.title)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if destination == .payload, model.totalPayloadFileCount > 0 {
                    Text("\(model.totalPayloadFileCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ZimPalette.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .zimWell(cornerRadius: 999)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                isActive ? hue.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if isActive {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(hue.opacity(0.5), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isActive)
    }

    // MARK: Footer

    /// Overall-state card: signature status for the opened package
    /// (plan §3.1 item 5).
    @ViewBuilder
    private var footerStatusCard: some View {
        let signature = model.signature
        let signed = signature?.isSigned ?? false
        let color: Color = signature == nil ? .secondary : (signed ? .green : .orange)
        let icon = signature == nil ? "questionmark.circle"
                   : (signed ? "checkmark.seal.fill" : "exclamationmark.seal.fill")
        let title = signature == nil ? "Signature Unknown"
                    : (signed ? "Signed" : "Unsigned Package")
        let detail = signature?.displayText ?? "Could not read signature state"

        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(ZimPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(color.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color.opacity(0.25), lineWidth: 1)
        }
    }
}