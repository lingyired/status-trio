import SwiftUI

/// The hover feedback every clickable region in the status panel shares
/// (issue #432: a plain `Button` gave no sign that a row or glyph could be
/// clicked until the pointer was already pressed).
///
/// The wash is one semantic overlay for every surface: `primary` at a low
/// opacity, which is white on a dark panel and black on a light one, matching a
/// native hover highlight in each appearance. The numbers live here as plain
/// values so a test can state the intent without rendering a view.
enum PanelHoverHighlight {
    /// How strong the hover wash is. Low enough to read as a highlight under
    /// text and glyphs instead of turning the row into a filled button.
    static let hoveredOpacity: Double = 0.08
    /// A pressed control dims instead of drawing a second, darker wash, so the
    /// hover state stays visible while the click is in flight.
    static let pressedOpacity: Double = 0.65
    /// How long the wash takes to fade in or out.
    static let fadeDuration: Double = 0.12
    /// How far the wash extends past the control's own bounds. It gives the
    /// icon and text breathing room inside the highlight without moving
    /// either: layout and hit testing still use the original frame, only the
    /// painted shape grows.
    static let washInset: CGFloat = 3

    /// The wash opacity for one control state: only an enabled control under
    /// the pointer is highlighted. A disabled button must not look clickable.
    static func washOpacity(isHovering: Bool, isEnabled: Bool) -> Double {
        isHovering && isEnabled ? hoveredOpacity : 0
    }

    /// Whether the highlight should be native Liquid Glass rather than the
    /// flat wash. Only a panel already drawing glass qualifies: over the
    /// material or opaque backgrounds a glass highlight would double the
    /// surface. The macOS 26 availability check stays at the call site.
    static func usesLiquidGlass(cardStyle: PanelCardSurfaceStyle) -> Bool {
        cardStyle == .glass
    }
}

/// Paints the shared hover wash behind any view. Used directly by controls that
/// are not a `Button` (a `Menu`, for example); buttons go through
/// `PanelHoverButtonStyle` so they also get the pressed dim.
private struct PanelHoverHighlightModifier: ViewModifier {
    let cornerRadius: CGFloat
    var washInset: CGFloat = PanelHoverHighlight.washInset

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelCardSurfaceStyle) private var cardStyle
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background {
                wash
                    // Negative padding grows only the painted shape; the
                    // control keeps its frame, so nothing shifts or reflows.
                    .padding(-washInset)
                    .allowsHitTesting(false)
            }
            .onHover { inside in
                isHovering = inside
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: PanelHoverHighlight.fadeDuration),
                value: isHovering
            )
    }

    /// On a Liquid Glass panel the highlight is native interactive glass, the
    /// same texture the quick-action tiles and the charge button use on that
    /// surface. It is only materialized while hovered so idle rows cost nothing.
    /// Everywhere else (material, opaque, macOS before 26) it stays the flat
    /// semantic wash.
    @ViewBuilder
    private var wash: some View {
        if #available(macOS 26.0, *),
           PanelHoverHighlight.usesLiquidGlass(cardStyle: cardStyle) {
            if isHovering && isEnabled {
                shape
                    .fill(.clear)
                    .glassEffect(.regular.interactive(), in: shape)
            }
        } else {
            shape.fill(
                Color.primary.opacity(
                    PanelHoverHighlight.washOpacity(
                        isHovering: isHovering,
                        isEnabled: isEnabled
                    )
                )
            )
        }
    }
}

extension View {
    /// Adds the panel's shared hover wash to a clickable view that is not a
    /// `Button`. Buttons should use `.buttonStyle(.panelHover)` instead.
    func panelHoverHighlight(
        cornerRadius: CGFloat = 7,
        washInset: CGFloat = PanelHoverHighlight.washInset
    ) -> some View {
        modifier(
            PanelHoverHighlightModifier(cornerRadius: cornerRadius, washInset: washInset)
        )
    }
}

/// Drop-in replacement for `.plain` on the status panel's buttons: keeps the
/// label's own layout and hit shape and adds the shared hover wash plus a
/// pressed dim.
///
/// `.plain` stays right where the control already paints its own hover
/// (quick-action tiles, hardware ring cards, the info bar), so those keep their
/// existing styles.
struct PanelHoverButtonStyle: ButtonStyle {
    /// Corner radius of the wash. Rows use the panel's row radius; square glyph
    /// slots look best slightly rounder than their frame.
    var cornerRadius: CGFloat = 7
    /// How far the wash extends past the label, so content never touches its
    /// edge. The label's layout and hit shape are unchanged.
    var washInset: CGFloat = PanelHoverHighlight.washInset

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .panelHoverHighlight(cornerRadius: cornerRadius, washInset: washInset)
            .opacity(
                configuration.isPressed ? PanelHoverHighlight.pressedOpacity : 1
            )
    }
}

extension ButtonStyle where Self == PanelHoverButtonStyle {
    /// The panel's shared hover button style.
    static var panelHover: PanelHoverButtonStyle { PanelHoverButtonStyle() }
}
