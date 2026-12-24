import SwiftUI
import AppKit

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
    /// Animate changes of `value` using honeyBundle's motion language.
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
                        .foregroundStyle(HoneyPalette.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            // Opaque fill: a material bubble inside table
                            // rows composites transparent and reads poorly.
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(HoneyPalette.tooltipFill)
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
        modifier(ZimTooltipModifier(text: text, delay: delay))
    }
}

// MARK: - Package window tokens
//
// Design vocabulary for the package window (honeypkg-window-plan.md §2):
// adaptive canvas/surface palette, the honey-gold brand accent reserved for
// brand moments, a per-destination hue identity, and the card / well /
// pill surface modifiers. Hybrid rule (locked): the base surfaces adapt
// to the appearance; the brand hues stay fixed.

extension Color {
    /// Adaptive color built from light/dark pairs.
    init(light: Color, dark: Color) {
        self = Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(isDark ? dark : light)
        })
    }
}

/// Window canvas, card, and text colors for the package window.
enum HoneyPalette {
    static let canvasTop = Color(light: Color(nsColor: .windowBackgroundColor),
                                 dark: Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x24 / 255))
    static let canvasBottom = Color(light: Color(nsColor: .underPageBackgroundColor),
                                    dark: Color(red: 0x18 / 255, green: 0x18 / 255, blue: 0x1D / 255))
    // Tint laid over a frosted-glass material (zimSidebarBackground); the
    // opacities are low enough that the blurred backdrop reads through.
    static let sidebar = Color(light: Color.white.opacity(0.55),
                               dark: Color(red: 0x25 / 255, green: 0x25 / 255, blue: 0x2D / 255).opacity(0.60))
    static let cardFill = Color(light: Color.white,
                                dark: Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x2C / 255))
    static let cardStroke = Color(light: Color.black.opacity(0.10),
                                  dark: Color(red: 0x34 / 255, green: 0x34 / 255, blue: 0x3E / 255))
    static let wellFill = Color(light: Color.black.opacity(0.045),
                                dark: Color(red: 0x19 / 255, green: 0x19 / 255, blue: 0x1F / 255))
    static let wellStroke = Color(light: Color.black.opacity(0.10),
                                  dark: Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x46 / 255))
    static let bubbleFill = Color(light: Color.black.opacity(0.06),
                                  dark: Color(red: 0x2A / 255, green: 0x2A / 255, blue: 0x34 / 255))
    /// Opaque hover-tooltip bubble fill (adaptive light/dark pair).
    static let tooltipFill = Color(light: Color(red: 0xF6 / 255, green: 0xF6 / 255, blue: 0xF8 / 255),
                                   dark: Color(red: 0x33 / 255, green: 0x33 / 255, blue: 0x3D / 255))
    static let textPrimary = Color(light: Color(red: 0x26 / 255, green: 0x26 / 255, blue: 0x2E / 255),
                                   dark: Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xEE / 255))
    static let textSecondary = Color(light: Color(red: 0x62 / 255, green: 0x62 / 255, blue: 0x6E / 255),
                                     dark: Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x9A / 255))
    static let microLabel = Color(light: Color(red: 0x7A / 255, green: 0x7A / 255, blue: 0x86 / 255),
                                  dark: Color(red: 0xA0 / 255, green: 0xA0 / 255, blue: 0xB0 / 255))

    // MARK: Status tints

    /// Success/valid green (signature state, passing checks).
    static let success = Color(light: Color(red: 0.035, green: 0.545, blue: 0.353),
                               dark: Color(red: 0.063, green: 0.725, blue: 0.506))
    /// Warning amber (unsigned, attention-needed states).
    static let warning = Color(light: Color(red: 0.686, green: 0.443, blue: 0.0),
                               dark: Color(red: 0.961, green: 0.620, blue: 0.043))
    /// Alert pink (pre-flight check badges, destructive hints).
    static let alert = Color(light: Color(red: 0.780, green: 0.243, blue: 0.463),
                             dark: Color(red: 0.957, green: 0.443, blue: 0.651))

    /// Canvas gradient behind the whole window.
    static var canvas: LinearGradient {
        LinearGradient(colors: [canvasTop, canvasBottom],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Faint amber wash over the canvas; light mode only (the dark canvas
    /// is already tinted, so the dark pair is clear).
    static var canvasWash: LinearGradient {
        LinearGradient(
            colors: [Color(light: HoneyBrand.start.opacity(0.10), dark: .clear),
                     Color(light: HoneyBrand.end.opacity(0.05), dark: .clear)],
            startPoint: .top, endPoint: .bottom)
    }

    /// Amber radial glow anchored to the window's top-left corner.
    static var canvasGlow: RadialGradient {
        RadialGradient(colors: [Color(light: HoneyBrand.start.opacity(0.10),
                                      dark: HoneyBrand.start.opacity(0.20)),
                                .clear],
                       center: .topLeading, startRadius: 0, endRadius: 460)
    }
}

extension View {
    /// The shared window backdrop: canvas gradient + faint amber wash
    /// (light mode) + top-left brand glow. Used by the welcome window and
    /// both explore windows so they read as one family.
    func zimWindowBackground() -> some View {
        background {
            HoneyPalette.canvas
                .overlay(HoneyPalette.canvasWash)
                .overlay(HoneyPalette.canvasGlow)
        }
    }

    /// Sidebar surface: the palette tint over a frosted-glass material, so
    /// the window backdrop blurs through instead of reading flat.
    func zimSidebarBackground() -> some View {
        background {
            HoneyPalette.sidebar
                .background(.ultraThinMaterial)
        }
    }
}

/// The brand accent (honey gold). Reserved for primary actions, the identity
/// tile, the active pipeline node, and other brand moments — never for
/// general-purpose tinting.
enum HoneyBrand {
    static let start = Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)
    static let end = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)

    static var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// One hue per sidebar destination (dot + tonal active row).
enum ZimSectionHue {
    case general, distribution, payload, entitlements, scripts, requirements, signing, build

    var color: Color {
        switch self {
        case .general: return HoneyBrand.start
        case .distribution: return .blue
        case .payload: return .green
        case .entitlements: return .purple
        case .scripts: return .orange
        case .requirements: return .pink
        case .signing: return .indigo
        case .build: return .teal
        }
    }
}

extension View {
    /// Elevated card surface: fill + hairline stroke, continuous rounding.
    func zimCard(cornerRadius: CGFloat = 14) -> some View {
        self.background(HoneyPalette.cardFill,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(HoneyPalette.cardStroke, lineWidth: 1)
            }
    }

    /// Inset field well: read-only values and text inputs sit in these.
    func zimWell(cornerRadius: CGFloat = 8) -> some View {
        self.background(HoneyPalette.wellFill,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(HoneyPalette.wellStroke, lineWidth: 1)
            }
    }
}

extension View {
    /// ALL-CAPS letterspaced micro-label above a card group.
    func zimMicroLabelStyle() -> some View {
        self.font(.system(size: 11, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(HoneyPalette.microLabel)
    }
}

/// Filled brand-gradient capsule button style (primary actions).
struct ZimPrimaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(HoneyBrand.gradient, in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .zimAnimated(.snappy, value: configuration.isPressed)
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

// MARK: - Titlebar-less window chrome
//
// Every main window (welcome, explore, package) floats its traffic lights
// over the content instead of reserving a title bar (SwiftUI-AppKit-UI-
// Architecture-Guide.md §"Make titlebar hide and show traffic lights like
// the mockups"). SwiftUI scenes get there with `.windowStyle(.hiddenTitleBar)`
// plus WindowAccessor; AppKit-managed windows get the same treatment via
// `ZimChrome.makeTitlebarLess(_:)`.

/// Bridges a SwiftUI view to its hosting NSWindow so the window chrome can
/// be adjusted once the window exists. Attach with `.background(WindowAccessor())`.
struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    init(_ configure: @escaping (NSWindow) -> Void = { _ in }) {
        self.configure = configure
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            configure(window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

enum ZimChrome {
    /// Height of the floating traffic-light zone at the top of a window.
    /// Content that starts at the window's top edge (sidebars, hero panels)
    /// reserves this much clearance so it never sits under the buttons.
    static let trafficLightHeight: CGFloat = 28

    /// Configures an AppKit window for the titlebar-less look: transparent,
    /// title-less title bar with the content extending underneath it, and
    /// background dragging. SwiftUI-side companions:
    /// `.windowStyle(.hiddenTitleBar)` + `.ignoresSafeArea(.container, edges: .top)`.
    @MainActor
    static func makeTitlebarLess(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
    }
}