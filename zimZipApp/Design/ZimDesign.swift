import SwiftUI

// Design language: architecture.md §1.8.
//
// macOS-native structure and chrome, informed by Material 3 Expressive
// principles: spring motion (gated by Reduce Motion), tonal accent-derived
// surfaces, depth reserved for chrome. Glass is used only for the chrome
// layer (toolbar / banners) and never stacked.

/// Motion presets. Every animated surface picks one; none hard-codes a curve.
enum ZimMotion {
    /// Quick state changes: hover, toggles, selection.
    case snappy
    /// Standard transitions: sheets, list updates.
    case smooth
    /// Hero / celebratory motion: window open, completion feedback.
    case expressive

    var animation: Animation {
        switch self {
        case .snappy:
            .spring(response: 0.28, dampingFraction: 0.86)
        case .smooth:
            .spring(response: 0.42, dampingFraction: 0.82)
        case .expressive:
            .spring(response: 0.55, dampingFraction: 0.78)
        }
    }
}

/// Applies a `ZimMotion` animation to `value` changes, honoring the
/// system Reduce Motion setting.
private struct ZimMotionModifier<V: Equatable>: ViewModifier {
    let motion: ZimMotion
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : motion.animation, value: value)
    }
}

extension View {
    /// Animate changes of `value` using zimZip's motion language.
    func zimAnimated<V: Equatable>(_ motion: ZimMotion, value: V) -> some View {
        modifier(ZimMotionModifier(motion: motion, value: value))
    }
}

/// Tonal surfaces derived from the system accent color.
enum ZimTone {
    /// Subtle tint for selected rows.
    static var selection: Color { .accentColor.opacity(0.14) }
    /// Stronger tint for drop targets.
    static var dropTarget: Color { .accentColor.opacity(0.22) }
    /// Banner tint (7z-missing, status messages).
    static var banner: Color { .accentColor.opacity(0.08) }
}

extension View {
    /// Rounded tonal banner surface (banners, notices) — tint, not border.
    func zimTonalBanner(cornerRadius: CGFloat = 12) -> some View {
        self.background(ZimTone.banner, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Tooltip bubble that appears after the pointer rests on a control.
///
/// AppKit's native tooltips (`.help()`) appear almost instantly and their
/// delay isn't adjustable, so icon-only controls use this instead: the brief
/// hover dwell keeps the UI self-explaining without nagging users who are
/// just moving the mouse across the toolbar.
private struct ZimTooltipModifier: ViewModifier {
    let text: String
    var delay: TimeInterval

    @State private var isVisible = false
    @State private var showTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                showTask?.cancel()
                showTask = nil
                if hovering {
                    showTask = Task {
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        isVisible = true
                    }
                } else {
                    isVisible = false
                }
            }
            .overlay(alignment: .top) {
                if isVisible {
                    Text(text)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(.regularMaterial)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(.quaternary, lineWidth: 0.5)
                                }
                        )
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .fixedSize()
                        // Push the bubble clear of the pointer: at ~30 pt the
                        // cursor arrow overlapped the bubble's top border.
                        .offset(y: 46)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.12), value: isVisible)
    }
}

extension View {
    /// Show `text` in a tooltip-style bubble after hovering for `delay` seconds.
    func zimTooltip(_ text: String, delay: TimeInterval = 1.5) -> some View {
        // DIAGNOSTIC: native .help() to test ToolbarSpacer bubble splitting.
        self.help(text)
    }
}

extension View {
    /// Glass treatment for the chrome layer only (toolbars, floating panels).
    @ViewBuilder
    func zimGlassChrome(cornerRadius: CGFloat = 0) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(in: .rect(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(.bar, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}