import SwiftUI

/// The status panel's level-slider colour (#359), rendered through the shared
/// `PaletteColorControl`: an automatic choice first (follows the label colour, so
/// white on the dark panel and black on a light one), then the shared preset
/// palette, the compact picker and a reset.
struct PanelLevelSliderColorRow: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var localization: Localization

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
                    action: { store.panelLevelSliderColor = .automatic },
                    isPrimarySwatch: true
                )
            ],
            onReset: { store.panelLevelSliderColor = .automatic },
            resetDisabled: currentSelection == .automatic,
            presetSelected: { currentSelection == .custom($0) }
        )
    }

    private var currentSelection: PanelLevelSliderColorSelection {
        store.panelLevelSliderColor
    }

    private var proxyBinding: Binding<IconRGBA> {
        Binding(
            get: {
                switch currentSelection {
                case .automatic: return .white
                case let .custom(color): return color
                }
            },
            set: { store.panelLevelSliderColor = .custom($0) }
        )
    }
}
