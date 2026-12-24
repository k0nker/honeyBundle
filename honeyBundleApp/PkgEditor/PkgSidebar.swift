import SwiftUI

/// The package window sidebar (honeypkg-window-plan.md §3.1): search pill,
/// project identity card, symbol nav rows with tonal active pills,
/// a divider before the pipeline destinations, and a footer status card.
struct PkgSidebar: View {
    @Bindable var model: PkgDocumentModel
    @State private var searchText = ""

    private static let sidebarWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            searchPill
                .padding(.horizontal, 12)
                // Clear the floating traffic lights (ZimChrome.makeTitlebarLess).
                .padding(.top, 34)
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
        .zimSidebarBackground()
    }

    // MARK: Search

    private var searchPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(HoneyPalette.textSecondary)
            TextField("Search…", text: $searchText)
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
                    .fill(HoneyBrand.gradient)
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
                    // Names are often truncated in the narrow card; the
                    // tooltip carries the full name on hover.
                    .help(model.displayName)
                Text(model.identitySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .zimCard(cornerRadius: 12)
    }

    // MARK: Nav

    /// Components the user collapsed in the sidebar (product packages).
    @State private var collapsedComponents: Set<Int> = []

    @ViewBuilder
    private var navList: some View {
        ScrollView {
            VStack(spacing: 2) {
                if model.isProduct {
                    productNavList
                } else {
                    flatNavList
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    // MARK: Flat package nav

    private var flatNavList: some View {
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

    // MARK: Product nav (collapsible per-component groups)

    /// Product packages group the component-scoped destinations under a
    /// collapsible header per included package; distribution,
    /// requirements, and the pipeline destinations stay product-level.
    private var productNavList: some View {
        // General & Metadata gets a product-level row for distributions
        // (whole-product overview) in addition to the per-component rows
        // inside each group below.
        let productLevel = PkgDocumentModel.Destination.allCases
            .filter { (!$0.isComponentScoped || $0 == .general || $0 == .entitlements)
                && !$0.isPipelineDestination }
            // Entitlements only exist as a destination once the deep
            // scan has found executables that request them.
            .filter { $0 != .entitlements || model.documentHasEntitlements }
            .filter(matchesSearch)
        let pipeline = PkgDocumentModel.Destination.allCases
            .filter { $0.isPipelineDestination }
            .filter(matchesSearch)
        let visibleComponents = visibleComponentIndices

        return VStack(spacing: 2) {
            ForEach(productLevel) { destination in
                navRow(destination)
            }

            if !visibleComponents.isEmpty {
                Divider()
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)

                Text("COMPONENTS")
                    .zimMicroLabelStyle()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)

                ForEach(visibleComponents, id: \.self) { index in
                    componentGroup(index)
                }
            }

            if !pipeline.isEmpty {
                Divider()
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                ForEach(pipeline) { destination in
                    navRow(destination)
                }
            }
        }
    }

    /// Component rows shown for the current search (a group matches when
    /// its name or any of its destinations match; empty search = all).
    private var visibleComponentIndices: [Int] {
        let count = model.packageCount
        guard !searchText.isEmpty else { return Array(0..<count) }
        let query = searchText.lowercased()
        return (0..<count).filter { index in
            let names = model.componentNames
            let nameMatches = index < names.count
                && names[index].lowercased().contains(query)
            return nameMatches || componentDestinations.contains { destination in
                destination.title.lowercased().contains(query)
                    || destination.searchTerms.contains { $0.contains(query) }
            }
        }
    }


    private var componentDestinations: [PkgDocumentModel.Destination] {
        PkgDocumentModel.Destination.allCases.filter(\.isComponentScoped)
    }

    /// One collapsible component group: header + its scoped destinations.
    private func componentGroup(_ index: Int) -> some View {
        let names = model.componentNames
        let name = index < names.count ? names[index] : "Component \(index + 1)"
        let isCollapsed = collapsedComponents.contains(index)
        return VStack(spacing: 2) {
            Button {
                if collapsedComponents.contains(index) {
                    collapsedComponents.remove(index)
                } else {
                    collapsedComponents.insert(index)
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    Image(systemName: "shippingbox")
                        .font(.system(size: 11))
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Text(name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.primary.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    let count = model.payloadFileCount(componentIndex: index)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HoneyPalette.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .zimWell(cornerRadius: 999)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isCollapsed {
                ForEach(componentDestinations.filter { destination in
                    matchesSearch(destination)
                        && (destination != .entitlements
                            || model.componentHasEntitlements(index))
                }) { destination in
                    componentNavRow(destination, componentIndex: index)
                }
            }
        }
        .zimAnimated(.snappy, value: isCollapsed)
    }

    /// A destination row nested under a component group header.
    private func componentNavRow(_ destination: PkgDocumentModel.Destination,
                                 componentIndex: Int) -> some View {
        let isActive = model.destination == destination
            && model.componentScope == componentIndex
        let hue = destination.hue.color
        return Button {
            model.destination = destination
            model.componentScope = componentIndex
            model.payloadSelection = nil
            model.scriptSelection = nil
        } label: {
            HStack(spacing: 8) {
                // Pane glyph (same symbol the pane's empty state uses),
                // tinted with the destination hue.
                Image(systemName: destination.systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(hue)
                    .frame(width: 15, alignment: .center)
                Text(destination.title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 4)
                // No payload count here: the component group header above
                // already carries it.
            }
            .padding(.leading, 24)
            .padding(.trailing, 10)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                isActive ? hue.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                if isActive {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(hue.opacity(0.5), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: isActive)
    }

    // MARK: Search

    /// Whether a product-level destination passes the search filter.
    private func matchesSearch(_ destination: PkgDocumentModel.Destination) -> Bool {
        guard !searchText.isEmpty else { return true }
        let query = searchText.lowercased()
        return destination.title.lowercased().contains(query)
            || destination.searchTerms.contains { $0.contains(query) }
    }

    /// Destinations matching the search text (empty search = all).
    /// Entitlements appears only once the scan found entitled items.
    /// Distribution & UI is hidden for flat packages — they have no
    /// distribution to describe. Projects keep the row until the
    /// flat-vs-distribution project type decision lands.
    private var visibleDestinations: [PkgDocumentModel.Destination] {
        PkgDocumentModel.Destination.allCases.filter { destination in
            matchesSearch(destination)
                && (destination != .entitlements || model.documentHasEntitlements)
                && (destination != .distribution || model.isEditable)
        }
    }

    private var firstPipelineDestination: PkgDocumentModel.Destination {
        PkgDocumentModel.Destination.allCases.first { $0.isPipelineDestination }!
    }

    private func navRow(_ destination: PkgDocumentModel.Destination) -> some View {
        // The product-level General and Entitlements rows are only
        // active while the scope is product-level (nil); a component's
        // own rows (in its group) own the non-nil scopes.
        let isProductLevelRow = model.isProduct
            && (destination == .general || destination == .entitlements)
        let isActive = model.destination == destination
            && !(isProductLevelRow && model.componentScope != nil)
        let hue = destination.hue.color
        return Button {
            model.destination = destination
            if isProductLevelRow {
                model.componentScope = nil
            }
            if destination.isComponentScoped {
                model.payloadSelection = nil
                model.scriptSelection = nil
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: destination.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(hue)
                    .frame(width: 17, alignment: .center)
                Text(destination.title)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if destination == .payload, model.totalPayloadFileCount > 0 {
                    Text("\(model.totalPayloadFileCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HoneyPalette.textSecondary)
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
                    : (signed ? "Signed" : "Unsigned")
        // Compact one-or-two-word signing type, not pkgutil's full sentence.
        let detail = signature?.signingType ?? "Could not read"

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
                    .foregroundStyle(HoneyPalette.textSecondary)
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