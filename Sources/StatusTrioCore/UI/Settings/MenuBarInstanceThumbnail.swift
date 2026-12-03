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

    static let height: CGFloat = 16
    static let maximumWidth: CGFloat = 140

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(
            maxWidth: Self.maximumWidth,
            maxHeight: Self.height,
            alignment: .leading
        )
        .onAppear { render() }
        .onChange(of: instance) { _ in render() }
        .onChange(of: colorScheme) { _ in render() }
        .onChange(of: store.hardwareSpeedUnitStyle) { _ in render() }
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
                    style: store.hardwareSpeedUnitStyle
                ),
                colorOverrides: store.hardwareMonitorMetricColors
            ),
            appearance: appearance,
            scale: 2
        )
    }
}
