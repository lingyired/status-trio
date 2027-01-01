import AppKit
import SwiftUI

private struct PanelFloatingGlassAppearanceKey: EnvironmentKey {
    static let defaultValue: LiquidGlassAppearance? = nil
}

extension EnvironmentValues {
    var panelFloatingGlassAppearance: LiquidGlassAppearance? {
        get { self[PanelFloatingGlassAppearanceKey.self] }
        set { self[PanelFloatingGlassAppearanceKey.self] = newValue }
    }
}

@available(macOS 26.0, *)
struct FloatingGlassBackdropView: NSViewRepresentable {
    let appearance: LiquidGlassAppearance
    let cornerRadius: CGFloat
    var isInteractive: Bool = false
    var tintOverride: NSColor? = nil

    func makeNSView(context: Context) -> AdaptiveGlassEffectView {
        let glass = AdaptiveGlassEffectView(frame: .zero)
        glass.ignoresHitTesting = true
        glass.cornerRadius = cornerRadius
        glass.isInteractiveGlass = isInteractive
        glass.tintColorOverride = tintOverride
        glass.liquidGlassAppearance = appearance
        glass.applyGlassAppearance()
        return glass
    }

    func updateNSView(_ nsView: AdaptiveGlassEffectView, context: Context) {
        nsView.ignoresHitTesting = true
        if nsView.cornerRadius != cornerRadius {
            nsView.cornerRadius = cornerRadius
        }
        if nsView.isInteractiveGlass != isInteractive {
            nsView.isInteractiveGlass = isInteractive
        }
        nsView.tintColorOverride = tintOverride
        if nsView.liquidGlassAppearance != appearance {
            nsView.liquidGlassAppearance = appearance
        } else {
            nsView.applyGlassAppearance()
        }
    }
}

struct FloatingGlassSectionCard<Content: View>: View {
    let appearance: LiquidGlassAppearance
    var cornerRadius: CGFloat = 20
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 12
    var isInteractive: Bool = false
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if #available(macOS 26.0, *) {
                    FloatingGlassBackdropView(
                        appearance: appearance,
                        cornerRadius: cornerRadius,
                        isInteractive: isInteractive
                    )
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        Color.black.opacity(colorScheme == .light ? 0.10 : 0),
                        lineWidth: 0.75
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .light ? 0.10 : 0),
                radius: 10,
                x: 0,
                y: 3
            )
    }
}
