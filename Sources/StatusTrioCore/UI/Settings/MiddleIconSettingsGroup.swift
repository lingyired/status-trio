import AppKit
import SwiftUI

struct MiddleIconSettingsGroup: View {
    @ObservedObject var store: SettingsStore
    /// Resolves the icon being edited: the main icon's store context, or one
    /// instance's context. Only the three layers come from here.
    @ObservedObject var context: IconEditorContextBox
    let statusStore: SystemStatusStore
    /// Omitted on the dedicated "Middle Icon" page, where the page title already
    /// names the section; kept when the group sits among the other icon groups.
    var showsGroupTitle: Bool = true
    @EnvironmentObject private var localization: Localization
    @State private var showsNetworkIconOptions = false
    @State private var showsCustomIconPicker = false

    /// The layered fields of the icon this group edits.
    private var editor: any IconEditorContext { context.context }

    var body: some View {
        SettingsGroup(showsGroupTitle ? localization.string(.settingsMiddleIconTitle) : nil) {
            sourcePicker
            // The size scales every middle content (Wi-Fi, Bluetooth, input
            // source, numeric readings), so it lives with the source choice
            // rather than on the generic appearance tab.
            SettingsDivider(inset: SettingsMetrics.rowPaddingH)
            middleIconSizeRow
                .settingsRowAnchor("appIcon.middleIconSize")
            LocalIconPluginSlotPicker(
                slot: .center,
                store: store,
                showsSharedAppearanceControls: editor.showsSharedAppearanceControls
            )

            if editor.connectionCenterSource == .customIcon {
                SettingsDivider()
                customIconEditRow
            }

            if editor.connectionCenterSource == .network {
                SettingsDivider()
                connectionStyleDisclosure
            }

            if editor.connectionCenterSource == .bluetoothDevice {
                SettingsDivider()
                MiddleBluetoothIconOptions(store: store, context: context, statusStore: statusStore,
                                           bluetoothDevices: statusStore.bluetoothDevices)
            }

            if editor.connectionCenterSource == .inputSource {
                SettingsDivider()
                inputSourceMarkerRow
                inputSourceCaseRow
            }

            if editor.connectionCenterSource == .hardwareMetric {
                SettingsDivider()
                centerMetricPicker
            }

            if editor.connectionCenterSource != .network {
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "wifi.exclamationmark", tint: .orange,
                    title: localization.string(.settingsMiddleIconNetworkWarnings),
                    subtitle: localization.string(.settingsMiddleIconNetworkWarningsDescription),
                    isOn: context.binding(get: { $0.prioritizesNetworkErrors },
                                          write: { $0.prioritizesNetworkErrors = $1 })
                )
                .accessibilityIdentifier("appIcon.networkWarnings")
            }
        }
        .sheet(isPresented: $showsCustomIconPicker) {
            MenuBarLeadingIconPicker(
                spec: editor.centerCustomIcon,
                localization: localization,
                onChange: { applyCustomIcon($0) },
                titleKey: .settingsMiddleIconCustomPicker
            )
        }
    }

    /// Stores the picked glyph. The tile selects the source like every other
    /// option; the picker is only opened from the edit row, so choosing Custom
    /// does not force a modal. Removing the glyph keeps Custom selected and the
    /// centre falls back to the network glyph until another icon is picked.
    private func applyCustomIcon(_ icon: MenuBarIconSpec?) {
        editor.centerCustomIcon = icon.flatMap { SettingsStore.drawableCenterCustomIcon($0) }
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
        switch editor.centerCustomIcon?.source {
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
        guard let icon = editor.centerCustomIcon else {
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
    /// and the numeric modes all follow this value. Per icon: the main icon
    /// reads the store, a ring instance its own layered field.
    private var middleIconSizeRow: some View {
        SettingsRow(
            "circle.circle",
            tint: .teal,
            title: localization.string(.settingsMiddleIconSize),
            subtitle: localization.string(.settingsMiddleIconSizeDescription)
        ) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { editor.wifiSymbolScale },
                        set: { editor.wifiSymbolScale = ($0 * 20).rounded() / 20 }
                    ),
                    in: SettingsStore.wifiSymbolScaleRange
                )
                .frame(width: 130)
                .controlSize(.small)
                .accessibilityLabel(localization.string(.settingsMiddleIconSize))
                .accessibilityValue("\(Int(editor.wifiSymbolScale * 100))%")

                Text("\(Int(editor.wifiSymbolScale * 100))%")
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
                    isOn: context.binding(get: { $0.showsWiFiIconForEthernet },
                                          write: { $0.showsWiFiIconForEthernet = $1 })
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "personalhotspot",
                    tint: .blue,
                    title: localization.string(.settingsNetworkWiFiIconForHotspot),
                    isOn: context.binding(get: { $0.showsWiFiIconForHotspot },
                                          write: { $0.showsWiFiIconForHotspot = $1 })
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "network",
                    tint: .purple,
                    title: localization.string(.settingsNetworkWiFiIconForTemporaryConnection),
                    isOn: context.binding(get: { $0.showsWiFiIconForTemporaryConnection },
                                          write: { $0.showsWiFiIconForTemporaryConnection = $1 })
                )
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "antenna.radiowaves.left.and.right",
                    tint: .indigo,
                    title: localization.string(.settingsNetworkWiFiIconForInternetSharing),
                    isOn: context.binding(get: { $0.showsWiFiIconForInternetSharing },
                                          write: { $0.showsWiFiIconForInternetSharing = $1 })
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
            footnoteText: editor.connectionCenterSource == .chargingStatus
                ? localization.string(.settingsMiddleIconChargingStatusDescription)
                : nil,
            selection: context.binding(get: { $0.connectionCenterSource },
                                       write: { $0.connectionCenterSource = $1 }),
            options: ConnectionCenterSource.allCases,
            caption: { sourceLabel($0) },
            preview: {
                MiddleIconSourcePreview(
                    source: $0,
                    customIcon: editor.centerCustomIcon
                )
            }
        )
        .settingsRowAnchor("appIcon.middleSource")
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
            symbol: editor.centerMetric.systemImage,
            tint: .purple,
            title: localization.string(.settingsMiddleIconMetric),
            subtitle: localization.string(.settingsMiddleIconMetricDescription),
            selection: context.binding(get: { $0.centerMetric }, write: { $0.centerMetric = $1 }),
            groups: centerMetricGroups,
            label: { localization.string($0.titleKey) }
        )
        .accessibilityIdentifier("appIcon.centerMetric")
    }

    private var centerMetricGroups: [(title: String, options: [HardwareMonitorMetric])] {
        let cpu: [HardwareMonitorMetric] = store.hardwareTemperatureMonitoringEnabled
            ? [.cpuUsage, .cpuTemperature, .cpuFrequency] : [.cpuUsage, .cpuFrequency]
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
                selection: context.binding(get: { $0.inputSourceMarkerStyle },
                                           write: { $0.inputSourceMarkerStyle = $1 })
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

    /// How the middle icon draws the letter case for English keyboard layouts.
    /// The fixed-letter and off modes stop the Caps Lock / Shift observer.
    private var inputSourceCaseRow: some View {
        SettingsRow(
            // Pictographic on purpose: `textformat.abc` picks the CJK
            // localized glyph (甲乙丙) in the Chinese UI, which reads as an
            // unrelated label for this letter-case option.
            "keyboard",
            tint: .blue,
            title: localization.string(.settingsInputSourceCase),
            subtitle: localization.string(.settingsInputSourceCaseDescription)
        ) {
            Picker(
                localization.string(.settingsInputSourceCase),
                selection: context.binding(get: { $0.inputSourceCaseDisplay },
                                           write: { $0.inputSourceCaseDisplay = $1 })
            ) {
                ForEach(InputSourceCaseDisplay.allCases) { display in
                    Text(localization.string(display.titleKey)).tag(display)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .settingsMenuPickerWidth()
            .accessibilityLabel(localization.string(.settingsInputSourceCase))
            .accessibilityIdentifier("appIcon.inputSourceCaseDisplay")
        }
    }
}

/// A demand owner exists only while the Bluetooth source's controls are visible.
private struct MiddleBluetoothIconOptions: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var context: IconEditorContextBox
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
            subtitle: localization.string(.settingsBluetoothIconChoiceDescription),
            subtitlePlacement: .bottom
        ) {
            Picker(
                localization.string(.settingsBluetoothIconChoice),
                selection: context.binding(get: { $0.bluetoothAudioIconChoice },
                                           write: { $0.bluetoothAudioIconChoice = $1 })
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
            subtitlePlacement: .bottom,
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
            if let image = MiddleIconPreviewScene.image(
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

    /// The hardware card resolves through the V1 plugin, which owns its own
    /// sample values. Match the shared snapshot's charging battery so its ring
    /// uses the same green as every other tile instead of the discharging
    /// colour, while keeping the tile's 76/45 sample numbers.
    private static var hardwarePreviewSamples: IconPreviewSampleValues {
        var samples = IconPreviewSampleValues()
        samples.macBattery = MacBatteryPreviewSample(
            isPresent: true,
            percentage: 76,
            isCharging: true
        )
        return samples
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
                samples: hardwarePreviewSamples,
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
