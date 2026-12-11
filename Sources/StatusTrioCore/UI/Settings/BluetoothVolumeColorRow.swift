import SwiftUI

/// Colour control for the Bluetooth audio volume indicator, rendered through the
/// shared `PaletteColorControl`: the automatic choice (follows the primary ink)
/// first, then the shared preset palette, the compact picker and a reset.
struct BluetoothVolumeColorRow: View {
    /// The volume colour is a layered field: the bottom indicator edits the
    /// main icon's copy or one instance's copy through this context.
    @ObservedObject var context: IconEditorContextBox
    @EnvironmentObject private var localization: Localization

    var body: some View {
        PaletteColorControl(
            selection: proxyBinding,
            defaultColor: .white,
            showsDefaultSwatch: false,
            semanticOptions: [
                .init(
                    fill: .primary,
                    label: .settingsColorsPrimary,
                    isSelected: currentSelection == .automatic,
                    action: { context.context.bluetoothVolumeColor = .automatic },
                    isPrimarySwatch: true
                )
            ],
            onReset: { context.context.bluetoothVolumeColor = .automatic },
            resetDisabled: currentSelection == .automatic,
            presetSelected: { currentSelection == .custom($0) }
        )
    }

    private var currentSelection: BluetoothVolumeColorSelection {
        context.context.bluetoothVolumeColor
    }

    private var proxyBinding: Binding<IconRGBA> {
        Binding(
            get: {
                switch currentSelection {
                case .automatic: return .white
                case let .custom(color): return color
                }
            },
            set: { context.context.bluetoothVolumeColor = .custom($0) }
        )
    }
}
