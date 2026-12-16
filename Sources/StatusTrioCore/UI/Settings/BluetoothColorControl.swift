import AppKit
import SwiftUI

/// Bluetooth glyph and AirPods arc colours, rendered through the same
/// `PaletteColorControl` as every other colour row. The only extra is the pair
/// of semantic choices this colour owns: Bluetooth blue and the adaptive
/// primary ink.
struct BluetoothColorControl: View {
    @Binding var selection: BluetoothIconColorSelection
    @EnvironmentObject private var localization: Localization
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        PaletteColorControl(
            selection: proxyBinding,
            defaultColor: blueRGBA,
            showsDefaultSwatch: false,
            semanticOptions: [
                .init(
                    fill: Color(cgColor: BluetoothIconColorResolver.resolve(
                        .systemBlue,
                        foreground: labelInk,
                        darkAppearance: colorScheme == .dark
                    )),
                    label: .settingsBluetoothIconColorBlue,
                    isSelected: selection == .systemBlue,
                    action: { selection = .systemBlue }
                ),
            ],
            showsPrimary: true,
            primarySelected: selection == .primary,
            onPrimary: { selection = .primary },
            onReset: { selection = .systemBlue },
            resetDisabled: selection == .systemBlue,
            presetSelected: { rgba in
                selection == .custom(BatteryStatusColorResolver.customComponents(
                    from: NSColor(IconAppearanceColorConversion.color(from: rgba))
                ))
            }
        )
    }

    private var labelInk: CGColor {
        CGColor(gray: colorScheme == .dark ? 1 : 0, alpha: 1)
    }

    private var blueRGBA: IconRGBA {
        IconAppearanceColorConversion.iconRGBA(
            from: Color(cgColor: BluetoothIconColorResolver.resolve(
                .systemBlue,
                foreground: labelInk,
                darkAppearance: colorScheme == .dark
            ))
        )
    }

    private var proxyBinding: Binding<IconRGBA> {
        Binding(
            get: {
                IconAppearanceColorConversion.iconRGBA(
                    from: Color(cgColor: BluetoothIconColorResolver.resolve(
                        selection,
                        foreground: labelInk,
                        darkAppearance: colorScheme == .dark
                    ))
                )
            },
            set: { rgba in
                selection = .custom(BatteryStatusColorResolver.customComponents(
                    from: NSColor(IconAppearanceColorConversion.color(from: rgba))
                ))
            }
        )
    }
}
