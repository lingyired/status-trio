import SwiftUI

/// The three memory-pressure colour wells (#398), shared by the hardware-ring
/// colour group and the bottom-indicator pressure section. Both places edit the
/// same stored colours on one icon, so the top marker and the footer of that
/// icon can never disagree.
struct MemoryPressureColorRows: View {
    @ObservedObject var store: SettingsStore
    /// Set when the rows sit inside an icon editor: the pressure colours are
    /// layered fields, so they follow that icon. `nil` keeps the store path.
    var context: IconEditorContextBox? = nil
    @EnvironmentObject private var localization: Localization

    /// The ring configuration this page edits.
    private var configuration: HardwareRingConfiguration {
        context?.context.hardwareRingConfiguration ?? store.hardwareRingConfiguration
    }

    private func write(_ configuration: HardwareRingConfiguration) {
        if let context {
            context.context.hardwareRingConfiguration = configuration
        } else {
            store.hardwareRingConfiguration = configuration
        }
    }

    var body: some View {
        row(level: .normal,
            title: .hardwareDetailPressureNormal,
            symbol: "circle.fill",
            tint: .green,
            keyPath: \.memoryPressureNormalColor,
            defaultColor: HardwareRingColorConfiguration.defaultMemoryPressureNormalColor)
        SettingsDivider()
        row(level: .warning,
            title: .hardwareDetailPressureWarning,
            symbol: "exclamationmark.triangle.fill",
            tint: .orange,
            keyPath: \.memoryPressureWarningColor,
            defaultColor: HardwareRingColorConfiguration.warningColor)
        SettingsDivider()
        row(level: .critical,
            title: .hardwareDetailPressureCritical,
            symbol: "exclamationmark.octagon.fill",
            tint: .red,
            keyPath: \.memoryPressureCriticalColor,
            defaultColor: HardwareRingColorConfiguration.criticalColor)
    }

    private func row(
        level: MemoryPressureLevel,
        title: LocalizationKey,
        symbol: String,
        tint: Color,
        keyPath: WritableKeyPath<HardwareRingColorConfiguration, IconRGBA>,
        defaultColor: IconRGBA
    ) -> some View {
        SettingsRow(
            title: localization.string(title),
            leading: { SettingsIcon(symbol: symbol, tint: tint) },
            trailing: {
                PaletteColorControl(
                    selection: binding(keyPath),
                    defaultColor: defaultColor,
                    showsPrimary: true,
                    primarySelected: configuration.color[keyPath: keyPath].isPrimaryAdaptive,
                    onPrimary: { var next = configuration; next.color[keyPath: keyPath] = .primaryAdaptive; write(next) }
                )
            }
        )
        .accessibilityIdentifier("memoryPressureColor.\(level.rawValue)")
    }

    private func binding(
        _ keyPath: WritableKeyPath<HardwareRingColorConfiguration, IconRGBA>
    ) -> Binding<IconRGBA> {
        Binding(
            get: { configuration.color[keyPath: keyPath] },
            set: { rgba in
                var next = configuration
                next.color[keyPath: keyPath] = rgba
                write(next)
            }
        )
    }
}
