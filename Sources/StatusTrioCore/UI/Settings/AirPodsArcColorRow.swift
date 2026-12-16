import SwiftUI

/// One AirPods ring arc colour control: blue, adaptive primary, the shared
/// presets, or a custom colour. Mirrors `BluetoothIconColorRow` but edits a
/// caller-owned selection so the left-ear, right-ear and single-arc colours stay
/// separate.
struct AirPodsArcColorRow: View {
    @EnvironmentObject private var localization: Localization

    let titleKey: LocalizationKey
    let subtitleKey: LocalizationKey
    @Binding var selection: BluetoothIconColorSelection

    var body: some View {
        SettingsRow(
            "paintpalette.fill",
            tint: .blue,
            title: localization.string(titleKey),
            subtitle: localization.string(subtitleKey)
        ) {
            BluetoothColorControl(selection: $selection)
        }
    }
}
