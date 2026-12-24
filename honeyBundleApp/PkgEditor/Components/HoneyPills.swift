import SwiftUI

// Pill-family vocabulary for the package window (honeypkg-window-plan.md
// §2.4): floating bubble groups for toolbar actions, filter chips, and
// status pills.

/// A floating capsule that groups related toolbar actions.
struct ZimBubbleGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) {
            content
        }
        .padding(3)
        .background(HoneyPalette.bubbleFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
        }
    }
}

/// A button inside a bubble group: quiet until hovered.
struct ZimBubbleButton: View {
    let title: String
    let systemImage: String
    var enabled: Bool = true
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(enabled ? Color.primary : HoneyPalette.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                isHovering && enabled
                    ? AnyShapeStyle(Color.primary.opacity(0.08))
                    : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { isHovering = $0 }
        .zimAnimated(.snappy, value: isHovering)
    }
}

/// A filter/option chip: tonal when selected, quiet otherwise.
struct ZimChip: View {
    let title: String
    var selected: Bool = false
    var systemImage: String? = nil
    let action: () -> Void

    private var hue: Color { .accentColor }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10))
                }
                Text(title)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(selected ? hue : HoneyPalette.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(selected ? hue.opacity(0.14) : Color.clear, in: Capsule())
            .overlay {
                if selected {
                    Capsule().strokeBorder(hue.opacity(0.5), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .zimAnimated(.snappy, value: selected)
    }
}

/// A small tinted status pill (signature state, validation results, …).
struct ZimStatusPill: View {
    let text: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .medium))
            Text(text)
                .lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
        .overlay {
            Capsule().strokeBorder(color.opacity(0.35), lineWidth: 1)
        }
    }
}