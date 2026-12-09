import AppKit
import SwiftUI

struct MiddleIconSettingsGroup: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    /// Omitted on the dedicated "Middle Icon" page, where the page title already
    /// names the section; kept when the group sits among the other icon groups.
    var showsGroupTitle: Bool = true
    @EnvironmentObject private var localization: Localization
    @State private var showsNetworkIconOptions = false
    @State private var showsCustomIconPicker = false

    var body: some View {
        SettingsGroup(showsGroupTitle ? localization.string(.settingsMiddleIconTitle) : nil) {
            sourcePicker
            if store.connectionCenterSource == .customIcon {
                customIconEditRow
            }
            LocalIconPluginSlotPicker(slot: .center, store: store)

            // This divider follows the full-width picker (no leading icon
            // column), so align it with the picker's content edge instead of the
            // icon-row inset that would leave a gap on the left.
            SettingsDivider(inset: SettingsMetrics.rowPaddingH)
            middleIconSizeRow

            if store.connectionCenterSource == .network {
                SettingsDivider()
                connectionStyleDisclosure
            }

            if store.connectionCenterSource == .bluetoothDevice {
                SettingsDivider()
                MiddleBluetoothIconOptions(store: store, statusStore: statusStore,
                                           bluetoothDevices: statusStore.bluetoothDevices)
            }

            if store.connectionCenterSource == .inputSource {
                SettingsDivider()
                inputSourceMarkerRow
            }

            if store.connectionCenterSource == .hardwareMetric {
                SettingsDivider()
                centerMetricPicker
            }

            if store.connectionCenterSource != .network {
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "wifi.exclamationmark", tint: .orange,
                    title: localization.string(.settingsMiddleIconNetworkWarnings),
                    subtitle: localization.string(.settingsMiddleIconNetworkWarningsDescription),
                    isOn: $store.prioritizesNetworkErrors
                )
                .accessibilityIdentifier("appIcon.networkWarnings")
            }
        }
        .sheet(isPresented: $showsCustomIconPicker) {
            MenuBarLeadingIconPicker(
                spec: store.connectionCenterCustomIcon,
                localization: localization,
                onChange: { applyCustomIcon($0) },
                titleKey: .settingsMiddleIconCustomPicker
            )
        }
    }

    /// Selecting the custom tile asks for the glyph first: until one is picked
    /// the source stays where it was, so a cancelled sheet never leaves the
    /// centre on an empty option. Re-opening the sheet from the edit row edits
    /// the current glyph.
    private var sourceSelection: Binding<ConnectionCenterSource> {
        Binding(
            get: { store.connectionCenterSource },
            set: { source in
                guard source != store.connectionCenterSource else {
                    if source == .customIcon { showsCustomIconPicker = true }
                    return
                }
                if source == .customIcon {
                    showsCustomIconPicker = true
                } else {
                    store.connectionCenterSource = source
                }
            }
        )
    }

    /// Keeps the glyph and the selected source in step. Removing the glyph (the
    /// picker's trash button) returns the centre to the network source instead
    /// of drawing an empty slot.
    private func applyCustomIcon(_ icon: MenuBarIconSpec?) {
        guard let icon,
              let drawable = SettingsStore.drawableCenterCustomIcon(icon) else {
            store.connectionCenterCustomIcon = nil
            if store.connectionCenterSource == .customIcon {
                store.connectionCenterSource = .network
            }
            return
        }
        store.connectionCenterCustomIcon = drawable
        store.connectionCenterSource = .customIcon
    }

    private var customIconEditRow: some View {
        SettingsRow(
            "app.badge",
            tint: .blue,
            title: localization.string(.settingsMiddleIconCustomIcon),
            subtitle: customIconSubtitle
        ) {
            HStack(spacing: 8) {
                customIconGlyph
                    .frame(width: 22, height: 22)
                Button(localization.string(.settingsMiddleIconCustomIconChoose)) {
                    showsCustomIconPicker = true
                }
                .controlSize(.small)
            }
        }
        .accessibilityIdentifier("appIcon.middleCustomIcon")
    }

    @ViewBuilder
    private var customIconGlyph: some View {
        switch store.connectionCenterCustomIcon?.source {
        case let .sfSymbol(name):
            Image(systemName: name)
                .font(.system(size: 14))
        case let .character(value):
            Text(String(value.prefix(1)))
                .font(.system(size: 14, weight: .medium))
        case let .emoji(value):
            Text(value)
                .font(.system(size: 14))
        case .asset, .none:
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var customIconSubtitle: String {
        guard let icon = store.connectionCenterCustomIcon else {
            return localization.string(.settingsMiddleIconCustomIconEmpty)
        }
        switch icon.source {
        case let .sfSymbol(name): return name
        case let .character(value): return value
        case let .emoji(value): return value
        case let .asset(name): return name
        }
    }

    /// One shared size for every middle content: Wi-Fi, Bluetooth, input source
    /// and the numeric modes all follow this value.
    private var middleIconSizeRow: some View {
        SettingsRow(
            "circle.inset.filled",
            tint: .indigo,
            title: localization.string(.settingsMiddleIconSize),
            subtitle: localization.string(.settingsMiddleIconSizeDescription)
        ) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { store.wifiSymbolScale },
                        set: { store.setWiFiSymbolScaleFromSlider(round($0 * 20) / 20) }
                    ),
                    in: SettingsStore.wifiSymbolScaleRange
                )
                .frame(width: 130)
                .controlSize(.small)
                .accessibilityLabel(localization.string(.settingsMiddleIconSize))
                .accessibilityValue("\(Int(round(store.wifiSymbolScale * 100)))%")

                Text("\(Int(round(store.wifiSymbolScale * 100)))%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    /// The network-only glyph variants; hidden for the other sources because
    /// they cannot draw a Wi-Fi state.
    private var connectionStyleDisclosure: some View {
        VStack(spacing: 0) {
            SettingsDisclosureRow(
                "cable.connector",
                tint: .teal,
                title: localization.string(.settingsNetworkConnectionIcons),
                subtitle: localization.string(.settingsNetworkConnectionIconsDescription),
                isExpanded: $showsNetworkIconOptions
            )

            if showsNetworkIconOptions {
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "cable.connector",
                    tint: .teal,
                    title: localization.string(.settingsNetworkWiFiIconForEthernet),
                    isOn: $store.showsWiFiIconForEthernet
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "personalhotspot",
                    tint: .blue,
                    title: localization.string(.settingsNetworkWiFiIconForHotspot),
                    isOn: $store.showsWiFiIconForHotspot
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "network",
                    tint: .purple,
                    title: localization.string(.settingsNetworkWiFiIconForTemporaryConnection),
                    isOn: $store.showsWiFiIconForTemporaryConnection
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "antenna.radiowaves.left.and.right",
                    tint: .indigo,
                    title: localization.string(.settingsNetworkWiFiIconForInternetSharing),
                    isOn: $store.showsWiFiIconForInternetSharing
                )
            }
        }
    }

    /// The middle content has too many options for a pop-up menu to read well,
    /// so it is a row of picture tiles: each tile shows what the slot would
    /// draw, and the selected one carries the standard ring. The row uses the
    /// shared `SettingsVisualChoicePicker` so it stays identical to the
    /// ring-content chooser.
    private var sourcePicker: some View {
        SettingsVisualChoicePicker(
            descriptionText: localization.string(.settingsMiddleIconDescription),
            choicesAccessibilityLabel: localization.string(.settingsMiddleIconSource),
            accessibilityIdentifier: "appIcon.middleSource",
            footnoteText: store.connectionCenterSource == .chargingStatus
                ? localization.string(.settingsMiddleIconChargingStatusDescription)
                : nil,
            selection: sourceSelection,
            options: ConnectionCenterSource.allCases,
            caption: { sourceLabel($0) },
            preview: {
                MiddleIconSourcePreview(
                    source: $0,
                    customIcon: store.connectionCenterCustomIcon
                )
            }
        )
    }

    private func sourceLabel(_ source: ConnectionCenterSource) -> String {
        let key: LocalizationKey = switch source {
        case .network: .settingsMiddleIconNetwork
        case .bluetoothDevice: .settingsMiddleIconBluetooth
        case .inputSource: .settingsMiddleIconInputSource
        case .batteryPercentage: .settingsMiddleIconBatteryPercentage
        case .power: .settingsMiddleIconPower
        case .chargingStatus: .settingsMiddleIconChargingStatus
        case .hardwareMetric: .settingsMiddleIconHardwareMetric
        case .customIcon: .settingsMiddleIconCustom
        }
        return localization.string(key)
    }

    /// The reading the slot draws when the source is `.hardwareMetric`.
    ///
    /// The groups mirror the ring's top-marker menu, including the readings
    /// backed by the general status snapshot (volume, Wi-Fi signal, battery
    /// level), so every numeric reading is reachable from this page.
    private var centerMetricPicker: some View {
        SettingsGroupedMenuRow(
            symbol: store.connectionCenterMetric.systemImage,
            tint: .purple,
            title: localization.string(.settingsMiddleIconMetric),
            subtitle: localization.string(.settingsMiddleIconMetricDescription),
            selection: $store.connectionCenterMetric,
            groups: centerMetricGroups,
            label: { localization.string($0.titleKey) }
        )
        .accessibilityIdentifier("appIcon.centerMetric")
    }

    private var centerMetricGroups: [(title: String, options: [HardwareMonitorMetric])] {
        let cpu: [HardwareMonitorMetric] = store.hardwareTemperatureMonitoringEnabled
            ? [.cpuUsage, .cpuTemperature] : [.cpuUsage]
        let gpu: [HardwareMonitorMetric] = store.hardwareTemperatureMonitoringEnabled
            ? [.gpuUsage, .gpuTemperature] : [.gpuUsage]
        return [
            ("CPU", cpu),
            ("GPU", gpu),
            (localization.string(.hardwareDetailTitleMemory), [.memoryUsage, .memoryPressure]),
            (localization.string(.settingsHardwareRingGroupOther),
             [.batteryTemperature, .fan, .downloadSpeed, .uploadSpeed,
              .volume, .wifiSignal, .batteryLevel])
        ]
    }

    /// How Apple's two Pinyin input sources draw their middle marker. Defaults
    /// to the system image (pre-#297); 简/繁 and 中 are opt-in.
    private var inputSourceMarkerRow: some View {
        SettingsRow(
            "keyboard",
            tint: .blue,
            title: localization.string(.settingsInputSourceMarker),
            subtitle: localization.string(.settingsInputSourceMarkerDescription)
        ) {
            Picker(
                localization.string(.settingsInputSourceMarker),
                selection: Binding(
                    get: { store.inputSourceMarkerStyle },
                    set: { store.inputSourceMarkerStyle = $0 }
                )
            ) {
                ForEach(InputSourceMarkerStyle.allCases) { style in
                    Text(localization.string(style.titleKey)).tag(style)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .settingsMenuPickerWidth()
            .accessibilityLabel(localization.string(.settingsInputSourceMarker))
            .accessibilityIdentifier("appIcon.inputSourceMarker")
        }
    }
}

/// A demand owner exists only while the Bluetooth source's controls are visible.
private struct MiddleBluetoothIconOptions: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @ObservedObject var bluetoothDevices: BluetoothDeviceController
    @EnvironmentObject private var localization: Localization
    @State private var settingsDemandToken: BluetoothSettingsDemandToken?

    var body: some View {
        VStack(spacing: 0) {
            if bluetoothDevices.authorization != .allowed {
                permissionRow
                SettingsDivider()
            }
            networkIconSourceRow
            SettingsDivider()
            BluetoothIconColorRow(store: store)
            if selectedOption.source == .audioDevices {
                SettingsDivider()
                bluetoothAudioIconChoiceRow
            }
            if !sourceOptionsOffersDevices {
                SettingsDivider()
                SettingsHintRow(text: localization.string(.settingsBluetoothNetworkIconSourceDevicesEmpty))
            }
        }
        .onAppear {
            settingsDemandToken = statusStore.beginBluetoothSettingsDemand()
        }
        .onDisappear {
            if let token = settingsDemandToken { statusStore.endBluetoothSettingsDemand(token) }
            settingsDemandToken = nil
        }
    }

    private var permissionRow: some View {
        let undetermined = bluetoothDevices.authorization == .notDetermined
        return SettingsRow("exclamationmark.triangle.fill", tint: .orange,
            title: localization.string(.settingsBluetoothPermissionRequired),
            subtitle: localization.string(undetermined
                ? .settingsBluetoothPermissionNotDeterminedDescription
                : .settingsBluetoothPermissionDeniedDescription)) {
            Button(localization.string(undetermined
                ? .bluetoothActionRequestAuthorization
                : .bluetoothActionOpenPermissionSettings)) {
                if undetermined { statusStore.requestBluetoothAuthorization() }
                else { statusStore.openBluetoothPermissionSettings() }
            }
            .controlSize(.small)
        }
    }

    private var bluetoothAudioIconChoiceRow: some View {
        SettingsRow(
            "headphones",
            tint: .blue,
            title: localization.string(.settingsBluetoothIconChoice),
            subtitle: localization.string(.settingsBluetoothIconChoiceDescription)
        ) {
            Picker(
                localization.string(.settingsBluetoothIconChoice),
                selection: Binding(
                    get: { store.bluetoothAudioIconChoice },
                    set: { store.bluetoothAudioIconChoice = $0 }
                )
            ) {
                ForEach(IconPresentationResourceResolver.availableBluetoothAudioIconChoices) { choice in
                    Label(
                        choice.displayName(using: localization),
                        systemImage: choice.symbolName ?? "arrow.clockwise"
                    )
                    .tag(choice)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .settingsMenuPickerWidth()
            .accessibilityLabel(localization.string(.settingsBluetoothIconChoice))
            .accessibilityIdentifier("bluetooth.audioIconChoice")
        }
    }

    /// Which glyph replaces the network icon, as one flat pop-up menu: the audio
    /// device leads, and every classified paired device follows.
    ///
    /// The menu is deliberately flat. A `Section` inside the picker's content
    /// was dropped when the menu opened on macOS, which left the user with the
    /// audio entry alone and no way to pick a device; the contents are built and
    /// tested in `BluetoothNetworkIconSourceOption` instead.
    ///
    /// The row draws the choice's own glyph, so it reads like the menu bar will.
    private var networkIconSourceRow: some View {
        SettingsRow(
            title: localization.string(.settingsBluetoothNetworkIconSourceGroup),
            subtitle: localization.string(.settingsBluetoothNetworkIconSourceAudioDescription),
            leading: { SettingsIcon(symbol: selectedOption.symbolName, tint: .blue) }
        ) {
            Picker(
                localization.string(.settingsBluetoothNetworkIconSourceGroup),
                selection: networkIconSourceBinding
            ) {
                ForEach(sourceOptions) { option in
                    Label(
                        option.title
                            ?? localization.string(.settingsBluetoothNetworkIconSourceAudio),
                        systemImage: option.symbolName
                    )
                    .tag(option.source)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .settingsMenuPickerWidth()
            .accessibilityIdentifier("bluetooth.networkIconSource")
        }
    }

    private var networkIconSourceBinding: Binding<BluetoothNetworkIconSource> {
        Binding(
            get: { selectedOption.source },
            set: { source in
                switch source {
                case .audioDevices:
                    store.setBluetoothNetworkIconDevice(address: nil, symbolName: nil)
                case let .device(address):
                    guard let option = sourceOptions.first(where: { $0.source == source }) else {
                        return
                    }
                    store.setBluetoothNetworkIconDevice(
                        address: address,
                        symbolName: option.symbolName
                    )
                }
            }
        )
    }

    /// The menu's contents, and the row's own glyph with them.
    private var sourceOptions: [BluetoothNetworkIconSourceOption] {
        BluetoothNetworkIconSourceOption.options(
            devices: bluetoothDevices.devices,
            order: store.bluetoothDeviceOrder
        )
    }

    /// Whether the menu has anything to offer besides the audio entry. When it
    /// does not, the pane says why — a grant that has not been given yet and a
    /// Mac with nothing paired both leave the menu with one row, and without
    /// the hint that reads as a broken menu.
    private var sourceOptionsOffersDevices: Bool {
        BluetoothNetworkIconSourceOption.listsDevices(devices: bluetoothDevices.devices)
    }

    /// The choice the menu shows as selected. A saved address whose device is
    /// gone from the paired list falls back to the audio entry, which is the
    /// only entry the menu still offers.
    private var selectedOption: BluetoothNetworkIconSourceOption {
        let options = sourceOptions
        guard let address = store.bluetoothNetworkIconDeviceAddress,
              let picked = options.first(where: { $0.source == .device(address: address) })
        else {
            return options[0]
        }
        return picked
    }

}

/// A real miniature of the status icon with only the middle content changed,
/// so each tile shows exactly what the slot will draw.
private struct MiddleIconSourcePreview: View {
    let source: ConnectionCenterSource
    let customIcon: MenuBarIconSpec?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            MenuBarPreviewBackdrop(isDarkBackground: dark, cornerRadius: 6)
            if source == .customIcon, customIcon == nil {
                // No glyph picked yet: the tile invites a choice instead of
                // showing the fallback network glyph it would actually draw.
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if let image = MiddleIconPreviewScene.image(
                for: source,
                customIcon: customIcon,
                isDarkBackground: dark
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Builds the still preview for one middle-content option from the real mapper
/// and renderer, with a fixed sample status so the tiles never disagree with
/// the menu bar artwork.
@MainActor
private enum MiddleIconPreviewScene {
    private static let now = Date(timeIntervalSince1970: 1_789_555_974)

    private static let device = AudioOutputDevice(
        id: 0,
        name: "AirPods",
        uid: "middle-icon.preview",
        isCurrent: true,
        volume: 0.5,
        transport: .bluetooth
    )

    private static let inputSource = InputSourceDescriptor(
        id: "com.apple.keylayout.ABC",
        localizedName: "ABC",
        primaryLanguage: "en",
        iconURL: nil,
        shortLabel: "中"
    )

    private static let snapshot = StatusSnapshot(
        battery: BatteryStatus(
            rawPercentage: 68,
            isPresent: true,
            isCharging: true,
            isLowPowerMode: false,
            isConnectedToPower: true
        ),
        wifi: WiFiStatus(state: .connected, rssi: -52),
        connection: .wifi,
        volume: VolumeStatus(
            scalar: 0.5,
            isMuted: false,
            deviceName: device.name,
            currentDevice: device
        )
    )

    static func image(
        for source: ConnectionCenterSource,
        customIcon: MenuBarIconSpec?,
        isDarkBackground: Bool
    ) -> NSImage? {
        let design = designAppearance(for: source, customIcon: customIcon)
        return StatusIconPreviewCache.shared.image(
            scene: design,
            size: 28,
            scale: 2,
            appearance: MenuBarPreviewBackdrop.appearance(isDarkBackground: isDarkBackground)
        )
    }

    /// The scene one source card draws. The hardware-metric card resolves
    /// through the same plugin the live icon uses, with the deterministic
    /// preview sample, so the card shows a real number instead of an empty slot.
    private static func designAppearance(
        for source: ConnectionCenterSource,
        customIcon: MenuBarIconSpec?
    ) -> IconSceneState {
        if source == .hardwareMetric {
            var configuration = IconConfigurationV1.classic
            configuration.composition.center = SlotSelection(primary: .hardwareMetric, fallback: nil)
            var inputs = IconPreviewInputBuilder.simulated(
                samples: IconPreviewSampleValues(),
                configuration: configuration,
                target: .currentAudioOutput,
                now: now
            )
            inputs.system.centerMetric = .cpuUsage
            return IconCompositionResolver.resolve(
                inputs: inputs,
                configuration: configuration,
                now: now
            ).scene
        }
        let connection = ConnectionIconOptions(
            centerSource: source,
            centerCustomIcon: customIcon,
            prioritizesNetworkErrors: true,
            wifiScale: 1.0
        )
        let configuration = IconPresentationConfiguration(
            battery: .standard,
            connection: connection,
            volume: .standard,
            bluetooth: BluetoothAudioIconOptions(symbolScale: 1.0)
        )
        let inputs = IconPresentationInputs(
            snapshot: snapshot,
            audioIcon: nil,
            inputSource: source == .inputSource ? inputSource : nil,
            systemPower: source == .power
                ? SystemPowerSample(watts: 24, readAt: now)
                : nil
        )
        return IconPresentationMapper.scene(
            inputs: inputs,
            configuration: configuration,
            now: now
        )
    }
}
