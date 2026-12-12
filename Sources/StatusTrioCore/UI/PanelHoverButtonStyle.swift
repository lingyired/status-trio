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

    /// The wash opacity for one control state: only an enabled control under
    /// the pointer is highlighted. A disabled button must not look clickable.
    static func washOpacity(isHovering: Bool, isEnabled: Bool) -> Double {
        isHovering && isEnabled ? hoveredOpacity : 0
    }
}

/// Paints the shared hover wash behind any view. Used directly by controls that
/// are not a `Button` (a `Menu`, for example); buttons go through
/// `PanelHoverButtonStyle` so they also get the pressed dim.
private struct PanelHoverHighlightModifier: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        Color.primary.opacity(
                            PanelHoverHighlight.washOpacity(
                                isHovering: isHovering,
                                isEnabled: isEnabled
                            )
                        )
                    )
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
}

extension View {
    /// Adds the panel's shared hover wash to a clickable view that is not a
    /// `Button`. Buttons should use `.buttonStyle(.panelHover)` instead.
    func panelHoverHighlight(cornerRadius: CGFloat = 7) -> some View {
        modifier(PanelHoverHighlightModifier(cornerRadius: cornerRadius))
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

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .panelHoverHighlight(cornerRadius: cornerRadius)
            .opacity(
                configuration.isPressed ? PanelHoverHighlight.pressedOpacity : 1
            )
    }
}

extension ButtonStyle where Self == PanelHoverButtonStyle {
    /// The panel's shared hover button style.
    static var panelHover: PanelHoverButtonStyle { PanelHoverButtonStyle() }
}
