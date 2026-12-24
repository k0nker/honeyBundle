import SwiftUI

// Card-family vocabulary for the package window (honeypkg-window-plan.md
// §2.4): micro-label section groups, labeled field rows with value wells,
// and stat tiles.

/// A labeled card group: ALL-CAPS micro-label above an elevated card.
struct ZimSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .zimMicroLabelStyle()
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .zimCard()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Label-left / value-right row inside a card, with an optional hairline
/// divider beneath. Values render in a field well; machine-true values
/// (identifiers, paths, modes) use monospace.
struct ZimFieldRow: View {
    let label: String
    let value: String
    var mono: Bool = false
    var showsDivider: Bool = true
    /// Read-only styling: the value renders as plain grey fixed-width text
    /// instead of a well (for details that are never edited in place).
    var plain: Bool = false
    /// Optional trailing control rendered after the well (buttons, pills).
    var trailing: AnyView? = nil

    init(_ label: String, value: String, mono: Bool = false,
         showsDivider: Bool = true, plain: Bool = false,
         @ViewBuilder trailing: () -> some View = { EmptyView() }) {
        self.label = label
        self.value = value
        self.mono = mono
        self.showsDivider = showsDivider
        self.plain = plain
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label)
                    .foregroundStyle(HoneyPalette.textSecondary)
                Spacer(minLength: 12)
                if plain {
                    Text(value)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(value)
                } else {
                    Text(value)
                        .font(mono ? .system(.callout, design: .monospaced) : .callout)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .zimWell()
                }
                if let trailing {
                    trailing
                }
            }
            .padding(.vertical, 7)

            if showsDivider {
                Divider().opacity(0.5)
            }
        }
    }
}

/// One metric tile in the overview stat row.
struct ZimStatCard: View {
    let icon: String
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(label)
            }
            .font(.callout)
            .foregroundStyle(HoneyPalette.textSecondary)
            Text(value)
                .font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .zimCard()
    }
}

/// Pane header: title + one-line descriptive subtitle (plan §2.3).
/// An optional eyebrow line (small grey text) renders above the title.
struct ZimPaneHeader: View {
    let title: String
    let subtitle: String
    var eyebrow: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow {
                    Text(eyebrow)
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(title)
                    .font(.title2.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
            }

            // Faint accent rule: flush with the title text, fading out
            // about a third of the way across the pane.
            GeometryReader { geo in
                LinearGradient(colors: [Color.primary.opacity(0.28), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.3, height: 1)
            }
            .frame(height: 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}