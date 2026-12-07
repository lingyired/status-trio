import AppKit
import SwiftUI

struct KeyDisplaySectionView: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var localization: Localization
    @State private var hasInputMonitoring: Bool?

    var body: some View {
        SettingsPage {
            SettingsGroup(localization.string(.keyDisplayTitle)) {
                SettingsHintRow(text: localization.string(.keyDisplayHelp))
                if hasInputMonitoring == false {
                    SettingsRow(
                        "lock.shield", tint: .orange,
                        title: localization.string(.keyDisplayInputMonitoring)
                    ) {
                        Button(localization.string(.guideMenuBarHelpOpenSystemSettings)) {
                            StatusBarController.openInputMonitoringSettings()
                        }
                    }
                }
                SettingsCustomRow {
                    KeyDisplayBadge(text: "⌘⇧ S", configuration: store.keyDisplayConfiguration)
                        .frame(maxWidth: .infinity, minHeight: 92)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                }

                SettingsRow("command", tint: .purple, title: localization.string(.keyDisplayMode)) {
                    Picker(localization.string(.keyDisplayMode), selection: $store.keyDisplayConfiguration.mode) {
                        ForEach(KeyDisplayConfiguration.Mode.allCases, id: \.self) { mode in
                            Text(localization.string(mode.titleKey)).tag(mode)
                        }
                    }
                    .labelsHidden()
                }
                SettingsDivider()
                SettingsRow("rectangle.bottomthird.inset.filled", tint: .blue, title: localization.string(.keyDisplayPosition)) {
                    Picker(localization.string(.keyDisplayPosition), selection: $store.keyDisplayConfiguration.corner) {
                        ForEach(KeyDisplayConfiguration.Corner.allCases, id: \.self) { corner in
                            Text(localization.string(corner.titleKey)).tag(corner)
                        }
                    }
                    .labelsHidden()
                }
                SettingsDivider()
                SettingsToggleRow(symbol: "computermouse", tint: .teal,
                                  title: localization.string(.keyDisplayMouse), isOn: $store.keyDisplayConfiguration.showsMouse)
            }

            SettingsGroup(localization.string(.keyDisplayAppearance)) {
                sliderRow(.keyDisplayFontSize, symbol: "textformat.size", value: $store.keyDisplayConfiguration.fontSize,
                          range: KeyDisplayConfiguration.fontSizeRange, step: 1, unit: "pt")
                SettingsDivider()
                sliderRow(.keyDisplayDuration, symbol: "timer", value: $store.keyDisplayConfiguration.duration,
                          range: KeyDisplayConfiguration.durationRange, step: 0.5, unit: "s")
                SettingsDivider()
                colorRow(.keyDisplayTextColor, symbol: "textformat", color: $store.keyDisplayConfiguration.textColor,
                         supportsOpacity: false)
                SettingsDivider()
                colorRow(.keyDisplayBackground, symbol: "paintpalette", color: $store.keyDisplayConfiguration.backgroundColor,
                         supportsOpacity: true)
            }
        }
        .onAppear { hasInputMonitoring = CGPreflightListenEventAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasInputMonitoring = CGPreflightListenEventAccess()
        }
    }

    private func sliderRow(_ key: LocalizationKey, symbol: String, value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        let title = localization.string(key)
        return SettingsRow(symbol, tint: .indigo, title: title) {
            HStack(spacing: 8) {
                Slider(value: value, in: range, step: step) { Text(title) }
                    .labelsHidden()
                    .frame(width: 124)
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 42, alignment: .trailing)
            }
        }
    }

    private func colorRow(_ key: LocalizationKey, symbol: String, color: Binding<IconRGBA>, supportsOpacity: Bool) -> some View {
        let title = localization.string(key)
        return SettingsRow(symbol, tint: .purple, title: title) {
            ColorPicker(title, selection: Binding(
                get: { IconAppearanceColorConversion.color(from: color.wrappedValue) },
                set: { color.wrappedValue = IconAppearanceColorConversion.iconRGBA(from: $0) }
            ), supportsOpacity: supportsOpacity)
            .labelsHidden()
            .fixedSize()
        }
    }
}
