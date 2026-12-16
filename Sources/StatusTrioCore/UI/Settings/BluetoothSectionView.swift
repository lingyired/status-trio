import AppKit
import Combine
import SwiftUI

/// Settings for Bluetooth audio icon and panel behavior.
struct BluetoothSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    /// Observed so a paired-device read that lands after the pane appeared
    /// refreshes the order list. `SystemStatusStore` holds this controller as a
    /// plain `let` and forwards nothing from it, so observing the store alone
    /// would leave the pane showing whatever it read first — usually nothing.
    @ObservedObject var bluetoothDevices: BluetoothDeviceController
    @ObservedObject var appleDeviceDiscovery: AppleDeviceDiscoveryController
    @Binding var previewIsDark: Bool
    @EnvironmentObject private var localization: Localization
    @State private var settingsDemandToken: BluetoothSettingsDemandToken?
    /// The order list needs only the store's last successful discovery IDs and
    /// the mobile-battery snapshots; it does not need every status publish.
    @State private var lastSuccessfulIDsSlice: Set<AppleDeviceID>?
    @State private var mobileBatterySnapshotsSlice: [MobileBatterySnapshot]?

    var body: some View {
        // A concrete, stable container (not a transparent `Group`): the
        // settings-demand lifecycle must stay attached to one identity so the
        // paired-device listener is not torn down and rebuilt. Bluetooth is a
        // single pane now, so there is no leaf switch to rebuild in the first
        // place.
        VStack(spacing: 0) {
            SettingsPage(pinnedHeader: {
                StatusIconPreviewCard(
                    store: store,
                    statusStore: statusStore,
                    isDarkBackground: $previewIsDark
                )
            }) {
                fullBluetoothContent
            }
        }
        .onAppear {
            if let settingsDemandToken {
                statusStore.endBluetoothSettingsDemand(settingsDemandToken)
            }
            settingsDemandToken = statusStore.beginBluetoothSettingsDemand()
        }
        .onDisappear {
            guard let settingsDemandToken else { return }
            statusStore.endBluetoothSettingsDemand(settingsDemandToken)
            self.settingsDemandToken = nil
        }
        .onReceive(statusStore.$appleDeviceLastSuccessfulIDs.removeDuplicates()) {
            lastSuccessfulIDsSlice = $0
        }
        .onReceive(statusStore.mobileBattery.$snapshots.removeDuplicates()) {
            mobileBatterySnapshotsSlice = $0
        }
    }

    private var lastSuccessfulIDs: Set<AppleDeviceID>? {
        lastSuccessfulIDsSlice ?? statusStore.appleDeviceLastSuccessfulIDs
    }

    private var trustedSnapshots: [MobileBatterySnapshot] {
        mobileBatterySnapshotsSlice ?? statusStore.mobileBattery.snapshots
    }

    @ViewBuilder
    private var fullBluetoothContent: some View {
        if bluetoothDevices.authorization != .allowed {
            bluetoothPermissionBanner
        }

        // Show-in-panel leads, like every other pane.
        SettingsGroup(
            localization.string(.settingsNetworkPanelGroup),
            revealID: "bluetooth.group.panel"
        ) {
            showInStatusPanelRow
        }

        deviceListGroup
        deviceOrderGroup

        // Power, device batteries, Apple devices and listening mode live together
        // in one "More settings" card at the bottom.
        SettingsGroup(
            localization.string(.settingsBluetoothMoreSettings),
            revealID: "bluetooth.group.more"
        ) {
            powerControlRow
            batteryLevelsRow
            SettingsDivider()
            appleDevicesRows
        }
    }

    // MARK: - Row blocks shared by the full pane and the leaf subpages

    private var showInStatusPanelRow: some View {
        SettingsToggleRow(
            symbol: "list.bullet.rectangle",
            tint: .purple,
            title: localization.string(.settingsBluetoothShowInStatusPanel),
            subtitle: localization.string(.settingsBluetoothShowInStatusPanelDescription),
            isOn: showInStatusPanelBinding
        )
    }

    @ViewBuilder
    private var powerControlRow: some View {
        if BluetoothPowerControlVisibility.canConfigure(
            authorization: bluetoothDevices.authorization,
            showsInStatusPanel: store.enabledPopupSections.contains(.bluetooth)
        ) {
            SettingsToggleRow(
                symbol: "power.circle",
                tint: .blue,
                title: localization.string(.settingsBluetoothPowerControl),
                subtitle: localization.string(.settingsBluetoothPowerControlDescription),
                isOn: $store.showsBluetoothPowerControl
            )

            SettingsDivider()
        }
    }

    private var batteryLevelsRow: some View {
        SettingsToggleRow(
            symbol: SymbolFallback.name("battery.75percent", "battery.75"),
            tint: .green,
            title: localization.string(.settingsBluetoothBatteryLevels),
            subtitle: localization.string(.settingsBluetoothBatteryLevelsDescription),
            isOn: $store.showsBluetoothBatteryLevels
        )
    }

    @ViewBuilder
    private var appleDevicesRows: some View {
        SettingsToggleRow(
            symbol: "apple.logo",
            tint: .blue,
            title: localization.string(.settingsAppleDevicesAndBattery),
            subtitle: localization.string(.settingsAppleDevicesAndBatteryDescription),
            isOn: $store.showsAppleDevicesAndBattery
        )

        if store.showsAppleDevicesAndBattery {
            SettingsDivider()

            SettingsHintRow(
                text: localization.string(.settingsAppleBluetoothReadHelp)
            )

            SettingsDivider()

            SettingsHintRow(text: localization.string(.settingsAppleTrustHelp))

            SettingsDivider()

            SettingsToggleRow(
                symbol: "arrow.clockwise.circle",
                tint: .green,
                title: localization.string(.settingsAppleBackgroundRefresh),
                subtitle: localization.string(.settingsAppleBackgroundRefreshDescription),
                isOn: $store.refreshesAppleBatteriesInBackground
            )

            if store.refreshesAppleBatteriesInBackground {
                SettingsDivider()

                SettingsRow(
                    "clock",
                    tint: .teal,
                    title: localization.string(.settingsAppleBackgroundRefreshInterval)
                ) {
                    HStack(spacing: 8) {
                        Text(localization.format(
                            .settingsAppleBackgroundRefreshIntervalValue,
                            store.appleBatteryRefreshIntervalMinutes
                        ))
                        .monospacedDigit()
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.secondary)

                        Stepper(
                            "",
                            value: $store.appleBatteryRefreshIntervalMinutes,
                            in: SettingsStore.appleBatteryRefreshIntervalMinutesRange
                        )
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel(localization.string(.settingsAppleBackgroundRefreshInterval))
                        .accessibilityValue(localization.format(
                            .settingsAppleBackgroundRefreshIntervalValue,
                            store.appleBatteryRefreshIntervalMinutes
                        ))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deviceListGroup: some View {
        SettingsGroup(
            localization.string(.settingsBluetoothDeviceListGroup),
            revealID: "bluetooth.group.devices"
        ) {
            SettingsToggleRow(
                symbol: "list.bullet.rectangle",
                tint: .purple,
                title: localization.string(.settingsBluetoothShowDeviceList),
                subtitle: localization.string(.settingsBluetoothShowDeviceListDescription),
                isOn: $store.showsBluetoothDeviceList
            )

            if store.showsBluetoothDeviceList {
                SettingsDivider()

                SettingsRow(
                    title: localization.string(.settingsBluetoothMaximumVisible),
                    subtitle: localization.string(.settingsBluetoothMaximumVisibleDescription),
                    leading: { SettingsIcon(symbol: "number", tint: .teal) },
                    trailing: {
                        HStack(spacing: 10) {
                            Text("\(store.maxVisibleBluetoothDevices)")
                                .font(.system(size: 13, design: .monospaced))
                                .frame(minWidth: 22, alignment: .trailing)

                            Stepper(
                                localization.string(.settingsBluetoothMaximumVisible),
                                value: $store.maxVisibleBluetoothDevices,
                                in: SettingsStore.bluetoothDeviceLimitRange
                            )
                            .labelsHidden()
                        }
                    }
                )

            }
        }
    }

    private var deviceOrderGroup: some View {
        SettingsGroup(localization.string(.settingsBluetoothOrderTitle),
            titleHint: localization.string(.settingsReorderHint),
            footnote: localization.string(.settingsBluetoothOrderFootnote),
            revealID: "bluetooth.group.order"
        ) {
            SettingsCustomRow(
                "slider.horizontal.3",
                tint: .blue,
                title: localization.string(.settingsBluetoothOrderTitle),
                subtitle: localization.string(.settingsBluetoothOrderDescription)
            ) {
                if orderedBluetoothDevices.isEmpty {
                    Label(
                        localization.string(.settingsBluetoothOrderEmpty),
                        systemImage: "questionmark.circle"
                    )
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                } else {
                    List {
                        ForEach(orderedBluetoothDisplayRows, id: \.device.id) { displayRow in
                            let device = displayRow.device
                            let isHidden = displayRow.sourceIDs.allSatisfy {
                                store.hiddenBluetoothDeviceAddresses.contains(BluetoothDeviceIdentity.preferenceKey($0))
                            }
                            HStack(alignment: .center, spacing: 10) {
                                Toggle(device.name, isOn: Binding(
                                    get: { !isHidden },
                                    set: { isShown in
                                        for sourceID in displayRow.sourceIDs {
                                            store.setBluetoothDeviceHidden(sourceID, hidden: !isShown)
                                        }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .help(isHidden
                                      ? localization.string(.settingsBluetoothShowDevice)
                                      : localization.string(.settingsBluetoothHideDevice))

                                Image(systemName: BluetoothDeviceRowIcon.symbolName(for: device))
                                    .foregroundStyle(device.isConnected ? Color.accentColor : Color.secondary)
                                    .frame(width: 18, height: 18, alignment: .center)
                                    .opacity(isHidden ? 0.45 : 1)

                                Text(device.name)
                                    .font(.system(size: 13))
                                    .foregroundStyle(isHidden ? Color.secondary : Color.primary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                PanelActionGlyph(
                                    systemName: "line.3.horizontal",
                                    font: .caption,
                                    size: 18
                                )
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            }
                            .frame(height: 30)
                        }
                        .onMove { source, destination in
                            store.moveBluetoothDevices(
                                fromOffsets: source,
                                toOffset: destination,
                                in: orderedBluetoothDisplayRows.map(\.device)
                            )
                        }
                    }
                    .listStyle(.inset)
                    .frame(height: orderListHeight)
                }
            }
        }
    }

    /// Shown at the top of the pane whenever Bluetooth access is not granted, so
    /// the user sees why the device list is empty and can resolve it from here
    /// instead of hunting for a prompt. `.notDetermined` offers to raise the
    /// system prompt; `.denied`/`.restricted` send the user to the pane that
    /// gives a refused grant back. Hidden once `.allowed`.
    @ViewBuilder
    private var bluetoothPermissionBanner: some View {
        switch bluetoothDevices.authorization {
        case .allowed:
            EmptyView()
        case .notDetermined:
            SettingsPermissionNotice(
                title: localization.string(.settingsBluetoothPermissionRequired),
                description: .settingsBluetoothPermissionNotDeterminedDescription,
                buttonKey: .bluetoothActionRequestAuthorization,
                action: { statusStore.requestBluetoothAuthorization() }
            )
        case .denied, .restricted:
            SettingsPermissionNotice(
                title: localization.string(.settingsBluetoothPermissionRequired),
                description: .settingsBluetoothPermissionDeniedDescription,
                buttonKey: .bluetoothActionOpenPermissionSettings,
                action: { statusStore.openBluetoothPermissionSettings() }
            )
        }
    }

    /// The order list shows the same sequence the panel renders, so dragging in
    /// Settings moves the row the user is looking at. Read from the observed
    /// controller, not the store, so a read that lands later repaints it.
    private var sourceBluetoothDevices: [BluetoothDevice] {
        let trustedDevices = store.showsAppleDevicesAndBattery
            ? AppleDeviceCatalog.currentCandidates(
                history: store.trustedAppleDeviceMetadata,
                discovered: appleDeviceDiscovery.candidates,
                lastSuccessfulIDs: lastSuccessfulIDs,
                trustedSnapshots: trustedSnapshots,
                now: Date()
            )
                .map { candidate in
                    BluetoothDevice(
                        id: candidate.id.rowID,
                        name: candidate.name,
                        kind: BluetoothMobileDeviceModel.kind(forModel: candidate.model) ?? .unknown,
                        isConnected: false,
                        appleMobileModel: candidate.model,
                        isReadOverTheAir: true
                    )
                }
            : []
        let bleDevices = nearbySettingsCandidates.map { candidate in
            let selection = store.nearbyBLESelections.first { $0.id == candidate.id }
            return BluetoothDevice(
                id: BluetoothDeviceIdentity.bleRowID(candidate.id),
                name: candidate.name,
                kind: BluetoothMobileDeviceModel.kind(forModel: selection?.model) ?? .unknown,
                isConnected: false,
                appleMobileModel: selection?.model,
                isReadOverTheAir: true
            )
        }
        return bluetoothDevices.devices.filter { !$0.isUnpairedGhost } + trustedDevices + bleDevices
    }

    private var orderedBluetoothDevices: [BluetoothDevice] {
        orderedBluetoothDisplayRows.map(\.device)
    }

    private var orderedBluetoothDisplayRows: [BluetoothDisplayRow] {
        BluetoothDeviceListPresentation.settingsDisplayRows(
            sourceBluetoothDevices,
            order: store.bluetoothDeviceOrder,
            options: store.bluetoothDeviceListOptions
        )
    }

    private var nearbySettingsCandidates: [NearbyBLEDeviceCandidate] {
        guard store.showsAppleDevicesAndBattery, bluetoothDevices.authorization == .allowed else { return [] }
        return NearbyBLEDeviceCatalog.settingsCandidates(selections: store.nearbyBLESelections)
    }

    private var orderListHeight: CGFloat {
        min(max(CGFloat(orderedBluetoothDevices.count) * 32 + 12, 48), 180)
    }

    private var showInStatusPanelBinding: Binding<Bool> {
        Binding(
            get: { store.enabledPopupSections.contains(.bluetooth) },
            set: { enabled in
                let wasEnabled = store.enabledPopupSections.contains(.bluetooth)
                store.setPopupSection(.bluetooth, enabled: enabled)

                guard enabled != wasEnabled else { return }
                if enabled {
                    NSApp.activate(ignoringOtherApps: true)
                    statusStore.requestBluetoothAuthorization()
                }
            }
        )
    }
}
