import Combine
import SwiftUI

/// Settings → 颜色: one page that gathers every colour the main status icon and
/// the status panel use — battery status colours, the Bluetooth glyph and volume
/// colours, the AirPods arc colours, the hardware-monitor metric colours and the
/// memory-pressure palette, and the panel level-slider colour.
///
/// This page is a **mirror**, not a second source of truth: every row is the
/// exact control the original page renders, reading and writing the same
/// `SettingsStore` / `IconEditorContextBox`. Editing here and editing there are
/// the same edit. The original pages keep their colour controls.
///
/// It edits the main icon only. Per-instance colours stay in the menu-bar
/// instance editors.
struct ColorsSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    /// Shared light/dark toggle for the page's live icon preview.
    @Binding var previewIsDark: Bool
    @EnvironmentObject private var localization: Localization

    /// The main icon's layered fields. Built from the observed store, like the
    /// battery page, so this page always edits the main icon.
    @StateObject private var iconEditor: IconEditorContextBox
    /// Battery presence only; unrelated status publishes must not redraw the
    /// whole page.
    @State private var batterySlice: BatteryStatus?

    init(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        previewIsDark: Binding<Bool>
    ) {
        self.store = store
        self.statusStore = statusStore
        self._previewIsDark = previewIsDark
        _iconEditor = StateObject(
            wrappedValue: IconEditorContextBox(SettingsIconEditorContext(store: store))
        )
    }

    private var battery: BatteryStatus {
        batterySlice ?? statusStore.snapshot.battery
    }

    var body: some View {
        SettingsPage(pinnedHeader: {
            StatusIconPreviewCard(
                store: store,
                statusStore: statusStore,
                isDarkBackground: $previewIsDark
            )
        }) {
            BatteryStatusColorsGroup(
                context: iconEditor,
                hasBattery: battery.isPresent && !store.isNoBatterySimulationActive,
                showsReferenceDetails: false
            )
            bluetoothGroup
            airPodsGroup
            systemMonitorGroup
            panelGroup
            SettingsHintRow(text: localization.string(.settingsColorsHint))
        }
        .onReceive(statusStore.$snapshot.map { $0.battery }.removeDuplicates()) {
            batterySlice = $0
        }
    }

    /// The Bluetooth glyph colour (the middle icon) and the volume-indicator
    /// colour (the bottom indicator), the same two rows the App Icon page shows.
    private var bluetoothGroup: some View {
        SettingsGroup(
            localization.string(.settingsTabBluetooth),
            revealID: "colors.group.bluetooth"
        ) {
            BluetoothIconColorRow(store: store)
            SettingsDivider()
            SettingsRow(
                "speaker.wave.2.fill",
                tint: .blue,
                title: localization.string(.settingsBluetoothVolumeColor),
                subtitle: localization.string(.settingsBluetoothVolumeColorDescription)
            ) {
                BluetoothVolumeColorRow(context: iconEditor)
            }
        }
    }

    /// The AirPods ring arc colours: left and right for the dual-arc layout, and
    /// the single-arc colour. All three are editable regardless of the current
    /// ring source, so the whole palette is visible in one place.
    private var airPodsGroup: some View {
        SettingsGroup(
            localization.string(.settingsColorsGroupAirPods),
            revealID: "colors.group.airPods"
        ) {
            AirPodsArcColorRow(
                titleKey: .settingsRingAirPodsLeftArcColor,
                subtitleKey: .settingsRingAirPodsLeftArcColorDescription,
                selection: iconEditor.binding(get: { $0.airPodsLeftArcColor },
                                              write: { $0.airPodsLeftArcColor = $1 })
            )
            SettingsDivider()
            AirPodsArcColorRow(
                titleKey: .settingsRingAirPodsRightArcColor,
                subtitleKey: .settingsRingAirPodsRightArcColorDescription,
                selection: iconEditor.binding(get: { $0.airPodsRightArcColor },
                                              write: { $0.airPodsRightArcColor = $1 })
            )
            SettingsDivider()
            AirPodsArcColorRow(
                titleKey: .settingsRingAirPodsSingleArcColor,
                subtitleKey: .settingsRingAirPodsSingleArcColorDescription,
                selection: iconEditor.binding(get: { $0.airPodsSingleArcColor },
                                              write: { $0.airPodsSingleArcColor = $1 })
            )
        }
    }

    /// The hardware-monitor metric colours plus the shared memory-pressure
    /// palette. Both are the same controls the monitor page and the ring editor
    /// render.
    @ViewBuilder
    private var systemMonitorGroup: some View {
        HardwareMonitorColorGroup(store: store, revealID: "colors.group.monitor")
        // #398: the shared memory-pressure palette, beside the metric colours.
        SettingsGroup(localization.string(.hardwareDetailPressure)) {
            MemoryPressureColorRows(store: store, context: iconEditor)
        }
    }

    /// The status panel's level-slider colour.
    private var panelGroup: some View {
        SettingsGroup(
            localization.string(.settingsTabPanel),
            revealID: "colors.group.panel"
        ) {
            SettingsRow(
                "slider.horizontal.3",
                tint: .teal,
                title: localization.string(.settingsPanelLevelSliderColor),
                subtitle: localization.string(.settingsPanelLevelSliderColorDescription)
            ) {
                PanelLevelSliderColorRow(store: store, localization: localization)
            }
        }
    }
}
