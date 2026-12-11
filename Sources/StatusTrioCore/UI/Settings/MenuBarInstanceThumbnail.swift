import AppKit
import SwiftUI

/// A compact rendering of one custom menu-bar instance, used by the instance
/// list so each row shows the strip it will draw instead of only its name.
///
/// Rendering uses the shared menu-bar renderer and the deterministic preview
/// readings, so the row looks the same whether or not the instance (or the
/// hardware monitor feeding it) is currently enabled.
struct MenuBarInstanceThumbnail: View {
    let instance: MenuBarInstance
    @ObservedObject var store: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    static let width: CGFloat = 64
    static let height: CGFloat = 22

    var body: some View {
        ZStack {
            // A quiet plate keeps the strip legible on the row's normal
            // background and on the selected row's system-blue fill, without
            // turning the thumbnail into a card of its own.
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)

            if let image, image.size.width > 1 {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    // Scale by the longer edge so wide items stay readable and
                    // tall two-line items are never clipped.
                    .scaledToFit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            } else {
                // An instance with no elements still owns the same footprint,
                // so rows never jump when it gains its first element.
                Text(verbatim: "—")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: Self.width, height: Self.height)
        .onAppear { render() }
        .onChange(of: instance) { _ in render() }
        .onChange(of: colorScheme) { _ in render() }
        .onChange(of: store.hardwareSpeedUnitStyle) { _ in render() }
        .onChange(of: store.hardwareRingConfiguration.temperatureUnitStyle) { _ in render() }
        .accessibilityHidden(true)
    }

    private func render() {
        let appearance = NSAppearance(
            named: colorScheme == .dark ? .darkAqua : .aqua
        ) ?? NSAppearance(named: .aqua)!
        image = MenuBarInstanceRenderer.render(
            MenuBarRenderInput(
                instance: instance,
                readings: MenuBarPreviewReadings.readings(
                    for: instance.allMetrics,
                    style: store.hardwareSpeedUnitStyle,
                    temperatureStyle: store.hardwareRingConfiguration.temperatureUnitStyle
                ),
                colorOverrides: store.hardwareMonitorMetricColors,
                batteryContext: .preview(options: store.batteryIconOptions)
            ),
            appearance: appearance,
            scale: 2
        )
    }
}
