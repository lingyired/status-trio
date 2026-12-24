import CoreGraphics

struct StatusIconRenderEnvironment {
    let size: CGFloat
    let scale: CGFloat
    let foreground: CGColor
    let criticalColor: CGColor
    var statusPalette: BatteryStatusColorPalette? = nil
    /// >1 renders onto a larger grid then resamples once to the target pixel
    /// size. Used by the menu-bar path so the SF Symbol does not snap its ink to
    /// the final small pixel grid differently per icon size (#30 residual).
    var supersample: Int = 1
    /// Vertical lift for the top-gap icons in canvas units. `nil` keeps the
    /// unadjusted position for plain canvases (Dock, App Icon, previews).
    var topIndicatorLift: CGFloat? = nil
    /// Transparent raster rows above the 120-unit canvas, in points. Only the
    /// menu-bar path reserves headroom so the raised top icons keep a margin
    /// above the canvas top instead of being clipped by the raster edge.
    var topHeadroom: CGFloat = 0
}
