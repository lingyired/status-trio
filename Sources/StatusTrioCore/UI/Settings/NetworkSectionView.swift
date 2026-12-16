import Combine
import SwiftUI

/// Settings for how the network indicator is drawn in the status icon.
struct NetworkSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    var inputSourceController: InputSourceController? = nil
    @Binding var previewIsDark: Bool
    @EnvironmentObject private var localization: Localization
    /// Only the two Wi-Fi values this page renders are observed. Snapshot
    /// publishes for volume, Bluetooth or battery no longer redraw the page.
    @State private var wifiNameAccessSlice: WiFiNameAccess?
    @State private var wifiStateSlice: WiFiState?

    var body: some View {
        SettingsPage(pinnedHeader: {
            StatusIconPreviewCard(
                store: store,
                statusStore: statusStore,
                inputSourceController: inputSourceController,
                isDarkBackground: $previewIsDark
            )
        }) {
            // Permission notices come first, then the panel show/hide group.
            if wifiNameAccess != .authorized {
                wifiPermissionNotice
            }
            panelGroup
        }
        .onReceive(statusStore.$snapshot.map { $0.wifi.nameAccess }.removeDuplicates()) {
            wifiNameAccessSlice = $0
        }
        .onReceive(statusStore.$snapshot.map { $0.wifi.state }.removeDuplicates()) {
            wifiStateSlice = $0
        }
    }

    private var wifiNameAccess: WiFiNameAccess {
        wifiNameAccessSlice ?? statusStore.snapshot.wifi.nameAccess
    }

    private var wifiState: WiFiState {
        wifiStateSlice ?? statusStore.snapshot.wifi.state
    }

    /// Shown at the top of the pane whenever Wi-Fi name access is not granted.
    /// macOS reads a Wi-Fi name through location services, so the notice mirrors
    /// the Bluetooth permission banner's look; `.notDetermined` offers to raise
    /// the system prompt, `.denied`/`.restricted` send the user to Settings.
    @ViewBuilder
    private var wifiPermissionNotice: some View {
        switch wifiNameAccess {
        case .authorized:
            EmptyView()
        case .notDetermined:
            SettingsPermissionNotice(
                title: localization.string(.settingsNetworkPermissionNotDeterminedTitle),
                description: .settingsNetworkPermissionNotDeterminedDescription,
                buttonKey: .wifiActionRequestNameAccess,
                action: { requestLocationPermission() }
            )
        case .denied, .restricted:
            SettingsPermissionNotice(
                title: localization.string(.settingsNetworkPermissionDeniedTitle),
                description: .settingsNetworkPermissionDeniedDescription,
                buttonKey: .wifiActionOpenLocationSettings,
                action: { statusStore.openLocationSettings() }
            )
        }
    }

    private func requestLocationPermission() {
        if statusStore.requestWiFiNameAccess() == .openLocationSettings {
            statusStore.openLocationSettings()
        }
    }

    /// What the network row itself reports, as opposed to how the status icon
    /// draws it. Kept in its own group because the icon options above describe
    /// the menu bar artwork and this decides the panel's second line.
    private var panelGroup: some View {
        SettingsGroup(
            localization.string(.settingsNetworkPanelGroup),
            revealID: "network.group.panel"
        ) {
            // The "show in status panel" toggle leads the pane.
            SettingsToggleRow(
                symbol: PopupSection.network.systemImage,
                tint: .blue,
                title: localization.string(.settingsPanelShowNetwork),
                subtitle: localization.string(.settingsPanelShowItemDescription),
                isOn: Binding(
                    get: { store.enabledPopupSections.contains(.network) },
                    set: { store.setPopupSection(.network, enabled: $0) }
                )
            )

            if WiFiPowerControlVisibility.showsSettingsControl(state: wifiState) {
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "power.circle",
                    tint: .blue,
                    title: localization.string(.settingsNetworkPowerControl),
                    subtitle: localization.string(.settingsNetworkPowerControlDescription),
                    isOn: $store.showsWiFiPowerControl
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "exclamationmark.circle",
                    tint: .blue,
                    title: localization.string(.settingsNetworkConfirmBeforePowerOff),
                    subtitle: localization.string(.settingsNetworkConfirmBeforePowerOffDescription),
                    isOn: $store.confirmsWiFiPowerOff
                )
            }

            SettingsDivider()

            SettingsToggleRow(
                symbol: "network",
                tint: .cyan,
                title: localization.string(.settingsNetworkShowLocalIP),
                subtitle: localization.string(.settingsNetworkShowLocalIPDescription),
                isOn: $store.showsLocalIPAddress
            )
        }
    }

}
