import SwiftUI

/// The middle Bluetooth glyph colour control (#275): blue, adaptive primary, or
/// a custom colour — now with the shared preset palette so it matches every
/// other colour row on the colours page. It edits only the icon colour; the
/// volume footer's own colour stays separate.
struct BluetoothIconColorRow: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsRow(
            "paintpalette.fill",
            tint: .blue,
            title: localization.string(.settingsBluetoothIconColor),
            subtitle: localization.string(.settingsBluetoothIconColorDescription),
            subtitlePlacement: .bottom
        ) {
            BluetoothColorControl(
                selection: Binding(
                    get: { store.bluetoothIconColor },
                    set: { store.bluetoothIconColor = $0 }
                )
            )
        }
    }
}
