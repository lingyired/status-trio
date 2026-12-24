import AppKit

/// One ring instance's menu-bar picture: the raster the status item shows and
/// the width that item claims for it.
struct RingIconInstanceRender: Equatable {
    let image: NSImage
    let width: CGFloat
}

/// Renders a ring instance's scene for the menu bar.
///
/// The instance path deliberately has no drawing of its own: it forwards to
/// `StatusIconRenderer.menuBarImage` so an instance and the main icon stay one
/// scene source, and only adds the width the status item needs. Unsafe input
/// returns `nil` before a raster is started, so a rejected request can never
/// leave a blank or half-drawn image behind.
@MainActor
enum RingIconInstanceRenderer {
    static func render(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: SystemIconAppearanceTheme,
        phase: ChargingEffectPhase?,
        menuBarHeight: CGFloat? = nil
    ) -> RingIconInstanceRender? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        guard let image = StatusIconRenderer.menuBarImage(
            scene: scene,
            size: size,
            scale: scale,
            appearance: nsAppearance(for: appearance),
            phase: phase,
            menuBarHeight: menuBarHeight
        ) else {
            return nil
        }
        return RingIconInstanceRender(image: image, width: image.size.width)
    }

    /// The system icon theme is the light/dark signal the runtime already
    /// tracks, so the renderer takes it rather than a live `NSAppearance`.
    /// Only its light/dark half touches menu-bar ink; the style half (regular,
    /// dark, clear, tinted) belongs to the Dock icon background. `.automatic`
    /// passes `nil` down so the shared renderer resolves the appearance it is
    /// drawing for.
    private static func nsAppearance(for theme: SystemIconAppearanceTheme) -> NSAppearance? {
        switch theme.appearance {
        case .light:
            NSAppearance(named: .aqua)
        case .dark:
            NSAppearance(named: .darkAqua)
        case .automatic:
            nil
        }
    }
}
