import Foundation

/// The portable part of SettingsStore, deliberately independent of its defaults
/// domain. Adding a persisted property does not silently make it transferable.
///
/// Helper opt-in, consent, telemetry, onboarding, shortcuts, development/test
/// state, migration inputs and device identities are not portable. Language
/// belongs to Localization and is handled by the transfer document/session.
/// `enablesChargeToFullCancel` is deliberately device-local too: enabling it
/// writes a system charge limit on cancel, so it keeps the confirmation the
/// Settings switch exists for instead of arriving through an import.
@MainActor
enum SettingsPreferenceCatalog {
    private typealias Value = SettingsTransferValue

    private struct Preference {
        let key: String
        let defaultValue: Value
        let read: @MainActor (SettingsStore) -> Value
        let isValid: @MainActor (Value) -> Bool
        let write: @MainActor (Value, SettingsStore) -> Void
    }

    static func snapshot(_ store: SettingsStore) -> [String: SettingsTransferValue] {
        Dictionary(uniqueKeysWithValues: preferences.map { ($0.key, $0.read(store)) })
    }

    /// Validates everything before callers mutate live state. Missing keys stay
    /// missing; invalid known keys use the shipped fallback, never a clamp or a
    /// coercion. Warning text includes keys only, not private imported values.
    static func prepare(_ values: [String: SettingsTransferValue]) -> (
        values: [String: SettingsTransferValue], warnings: [String]
    ) {
        let catalog = Dictionary(uniqueKeysWithValues: preferences.map { ($0.key, $0) })
        var result: [String: Value] = [:]
        var warnings: [String] = []
        for key in values.keys.sorted() {
            if key == Self.legacyPanelRefreshKey {
                warnings.append(contentsOf: Self.migrateLegacyPanelRefresh(values[key], into: &result, existing: values))
                continue
            }
            if key == Self.legacyAppIconPlacementKey {
                warnings.append(contentsOf: Self.migrateLegacyAppIconPlacement(
                    values[key], into: &result, existing: values
                ))
                continue
            }
            guard let preference = catalog[key] else {
                warnings.append("Unknown preference: \(key)")
                continue
            }
            guard let value = values[key] else { continue }
            if key == "batteryStatusColors", case let .object(roles) = value {
                let prepared = prepareBatteryColors(roles)
                result[key] = .object(prepared.values)
                warnings.append(contentsOf: prepared.warnings)
            } else if key == "menuBarGroups" {
                if let config = decodeMenuBarGroups(value) {
                    result[key] = encodeMenuBarGroups(config)
                } else {
                    result[key] = encodeMenuBarGroups(.initial)
                    warnings.append("Invalid preference; using default: \(key)")
                }
            } else if preference.isValid(value) {
                result[key] = value
            } else {
                result[key] = preference.defaultValue
                warnings.append("Invalid preference; using default: \(key)")
            }
        }
        return (result, warnings)
    }

    static func apply(_ values: [String: SettingsTransferValue], to store: SettingsStore) {
        let prepared = prepare(values).values
        for preference in preferences {
            guard let value = prepared[preference.key] else { continue }
            preference.write(value, store)
        }
    }

    // These defaults mirror a fresh SettingsStore initializer without creating
    // a store, running migration, reading system settings or touching defaults.
    private static var preferences: [Preference] {
        generalPreferences + iconPreferences + batteryPreferences + networkAndAudioPreferences
            + bluetoothPreferences + brightnessPreferences + panelPreferences
    }

    /// The single pre-#392 hardware refresh interval, retired in favour of the
    /// six per-group settings. An export made before the split still carries it;
    /// fold it into the group settings instead of reporting it as unknown.
    private static let legacyPanelRefreshKey = "hardwarePanelRefreshSeconds"
    /// The retired four-way icon placement. Old exports still carry it; seed
    /// whichever of the three visibility switches the document does not set.
    private static let legacyAppIconPlacementKey = "appIconPlacement"

    private static let refreshGroupStorageKeys: [(collector: CollectionCollector, key: String)] = [
        (.cpuUsage, "hardwareCPUUsageRefreshSeconds"),
        (.gpuUsage, "hardwareGPUUsageRefreshSeconds"),
        (.memory, "hardwareMemoryRefreshSeconds"),
        (.network, "hardwareNetworkRefreshSeconds"),
        (.temperature, "hardwareTemperatureRefreshSeconds"),
        (.diskThroughput, "hardwareDiskRefreshSeconds"),
    ]

    /// Seeds each group the document does not set explicitly, clamped to the
    /// collector's slider range — the same rule the store applies when it seeds
    /// a legacy value on first launch. Explicit new keys win.
    private static func migrateLegacyPanelRefresh(
        _ value: Value?, into result: inout [String: Value], existing: [String: Value]
    ) -> [String] {
        guard let value, case let .number(seconds) = value, seconds.isFinite else {
            return ["Invalid preference; using default: \(legacyPanelRefreshKey)"]
        }
        let rounded = Int(seconds.rounded())
        guard (1...8).contains(rounded) else {
            return ["Invalid preference; using default: \(legacyPanelRefreshKey)"]
        }
        for entry in refreshGroupStorageKeys where existing[entry.key] == nil {
            let seeded = SettingsStore.clamped(
                max(rounded, entry.collector.defaultSeconds),
                to: entry.collector.cadenceRange)
            result[entry.key] = .number(Double(seeded))
        }
        return []
    }

    private static func migrateLegacyAppIconPlacement(
        _ value: Value?, into result: inout [String: Value], existing: [String: Value]
    ) -> [String] {
        guard let value else { return [] }
        let visibility: AppIconVisibility
        var warnings: [String] = []
        if case let .string(raw) = value, let placement = AppIconPlacement(rawValue: raw) {
            visibility = AppIconVisibility(legacy: placement)
            result[legacyAppIconPlacementKey] = .string(raw)
        } else {
            visibility = .default
            result[legacyAppIconPlacementKey] = .string(AppIconPlacement.menuBar.rawValue)
            warnings.append("Invalid preference; using default: \(legacyAppIconPlacementKey)")
        }
        let migrated: [String: Value] = [
            "showsDockIcon": .bool(visibility.showsDockIcon),
            "showsMenuBarIcons": .bool(visibility.showsMenuBarIcons),
            "showsMenuBarTextInstances": .bool(visibility.showsMenuBarTextInstances),
        ]
        for (key, value) in migrated where existing[key] == nil {
            result[key] = value
        }
        return warnings
    }

    private static var brightnessPreferences: [Preference] {
        [
            boolean(
                "useBetterDisplayCombinedBrightness",
                \.useBetterDisplayCombinedBrightness,
                default: false
            )
        ]
    }

    private static var generalPreferences: [Preference] {
        [
            enumeration("appIconPlacement", \.appIconPlacement, default: .menuBar),
            boolean("showsDockIcon", \.showsDockIcon, default: false),
            boolean("showsMenuBarIcons", \.showsMenuBarIcons, default: true),
            boolean("showsMenuBarTextInstances", \.showsMenuBarTextInstances, default: true),
            enumeration("dockIconBackgroundPreference", \.dockIconBackgroundPreference, default: .system),
            enumeration("panelBackgroundStyle", \.panelBackgroundStyle, default: PanelBackgroundStyle.systemDefault),
            number(
                "panelLiquidGlassTranslucency",
                \.panelLiquidGlassTranslucency,
                default: LiquidGlassAppearance.defaultTranslucency,
                range: LiquidGlassAppearance.translucencyRange,
                step: 1
            ),
            boolean(
                "panelLiquidGlassUsesSystemTranslucency",
                \.panelLiquidGlassUsesSystemTranslucency,
                default: false
            ),
            boolean(
                "panelLiquidGlassUsesAccentTint",
                \.panelLiquidGlassUsesAccentTint,
                default: false
            ),
            enumeration(
                "panelLiquidGlassLayout",
                \.panelLiquidGlassLayout,
                default: .unified
            ),
            boolean(
                "statusPanelBoldAllTextEnabled",
                \.statusPanelBoldAllTextEnabled,
                default: false
            ),
            enumeration(
                "statusPanelAllTextWeight",
                \.statusPanelAllTextWeight,
                default: .defaultWeight
            ),
            enumeration("statusTrioAppearance", \.statusTrioAppearance, default: .system),
            panelLevelSliderColorPreference,
            boolean(
                "panelLevelSliderMatchesBrightnessThickness",
                \.panelLevelSliderMatchesBrightnessThickness,
                default: false
            ),
            enumeration("menuBarRightClickAction", \.menuBarRightClickAction, default: .contextMenu),
            number("refreshIntervalOnBatterySeconds", \.refreshIntervalOnBatterySeconds,
                   default: SettingsStore.defaultRefreshIntervalSeconds, range: SettingsStore.refreshIntervalRange, step: 1),
            number("refreshIntervalOnPowerSeconds", \.refreshIntervalOnPowerSeconds,
                   default: SettingsStore.defaultRefreshIntervalSeconds, range: SettingsStore.refreshIntervalRange, step: 1)
        ]
    }

    private static var iconPreferences: [Preference] {
        [
            number("iconSize", \.iconSize, default: SettingsStore.defaultIconSize, range: SettingsStore.iconSizeRange),
            number("batterySymbolScale", \.batterySymbolScale,
                   default: SettingsStore.defaultBatterySymbolScale, range: SettingsStore.batterySymbolScaleRange),
            number("wifiSymbolScale", \.wifiSymbolScale,
                   default: SettingsStore.defaultWifiSymbolScale, range: SettingsStore.wifiSymbolScaleRange),
            enumeration("batteryOnBatteryMarker", \.batteryOnBatteryMarker,
                        default: .percentage, allowed: BatteryTopMarker.onBatteryOptions),
            enumeration("batteryChargingMarker", \.batteryChargingMarker, default: .bolt),
            enumeration("batteryConnectedMarker", \.batteryConnectedMarker, default: .plug),
            enumeration("batteryNoBatteryMarker", \.batteryNoBatteryMarker,
                        default: .plug, allowed: BatteryTopMarker.noBatteryOptions),
            boolean("showsMenuBarChargingEffect", \.showsMenuBarChargingEffect, default: true),
            boolean("showsDockChargingEffect", \.showsDockChargingEffect, default: true),
            boolean("showsChargingBoltHeartbeat", \.showsChargingBoltHeartbeat, default: true),
            boolean("batterySplitGapProgress", \.batterySplitGapProgress, default: false),
            boolean("usesBatteryStatusColors", \.usesBatteryStatusColors, default: true),
            optionalBoolean("monochromeChargingRing", \.monochromeChargingRing),
            batteryColorsPreference,
            enumeration("connectionCenterSource", \.connectionCenterSource, default: .network),
            customCenterIconPreference,
            enumeration("connectionCenterMetric", \.connectionCenterMetric,
                        default: SettingsStore.defaultConnectionCenterMetric,
                        allowed: HardwareMonitorMetric.allCases),
            enumeration("inputSourceMarkerStyle", \.inputSourceMarkerStyle, default: .systemIcon),
            enumeration("inputSourceCaseDisplay", \.inputSourceCaseDisplay, default: .follow),
            boolean("prioritizesNetworkErrors", \.prioritizesNetworkErrors, default: true),
            bluetoothColorPreference,
            // Deliberately excluded: the AirPods ring arc colours (left / right /
            // single) are part of the icon appearance rebuilt from the settings
            // surface, like the ring source, dual layout and fallback, so they
            // stay out of the transfer document.
            mapped("bluetoothAudioIconChoiceRawValue", \.bluetoothAudioIconChoiceRawValue,
                   default: BluetoothAudioIconChoice.automatic.rawValue,
                   decode: { value in
                       guard case let .string(raw) = value, BluetoothAudioIconChoice(rawValue: raw) != nil else { return nil }
                       return raw
                   }, encode: { .string($0) }),
            boolean("usesBluetoothAudioVolumeColor", \.usesBluetoothAudioVolumeColor, default: false),
            mapped("bluetoothVolumeColor", \.bluetoothVolumeColor, default: BluetoothVolumeColorSelection.default, decode: { value in guard case let .string(raw) = value else { return nil }; let parsed = BluetoothVolumeColorSelection(storageValue: raw); return parsed.storageValue == raw ? parsed : nil }, encode: { .string($0.storageValue) }),
            enumeration("volumeDisplayStyle", \.volumeDisplayStyle, default: SettingsStore.defaultVolumeDisplayStyle),
            enumeration("wifiBottomIndicatorStyle", \.wifiBottomIndicatorStyle,
                        default: SettingsStore.defaultWifiBottomIndicatorStyle),
            enumeration("batteryBottomIndicatorStyle", \.batteryBottomIndicatorStyle,
                        default: SettingsStore.defaultBatteryBottomIndicatorStyle),
            enumeration("metricBottomIndicatorStyle", \.metricBottomIndicatorStyle,
                        default: SettingsStore.defaultMetricBottomIndicatorStyle),
            enumeration("ringStrokeStyle", \.ringStrokeStyle, default: SettingsStore.defaultRingStrokeStyle),
            enumeration("ringShape", \.ringShape, default: SettingsStore.defaultRingShape),
            slotBindingsPreference
        ]
    }

    private static var batteryPreferences: [Preference] {
        [
            boolean("showsBatteryPowerFlow", \.showsBatteryPowerFlow, default: true),
            boolean("showsBatteryPowerInfoBar", \.showsBatteryPowerInfoBar, default: false),
            boolean("showsHighEnergyApps", \.showsHighEnergyApps, default: false),
            number("highEnergyAppsRefreshIntervalSeconds", \.highEnergyAppsRefreshIntervalSeconds,
                   default: SettingsStore.defaultHighEnergyAppsRefreshIntervalSeconds,
                   range: SettingsStore.highEnergyAppsRefreshIntervalRange, step: 5),
            boolean("showsChargeToFullNowButton", \.showsChargeToFullNowButton, default: true),
            boolean("showsLegacyChargeToFullButton", \.showsLegacyChargeToFullButton, default: false),
            enumeration("legacySleepPolicy", \.legacySleepPolicy, default: .pauseCharging),
            boolean("showsBatteryPowerModeButtons", \.showsBatteryPowerModeButtons, default: true),
            number("batteryCriticalThreshold", \.batteryCriticalThreshold,
                   default: SettingsStore.defaultBatteryCriticalThreshold, range: SettingsStore.batteryCriticalThresholdRange, step: 1),
            number("autoLowPowerThreshold", \.autoLowPowerThreshold,
                   default: SettingsStore.defaultAutoLowPowerThreshold, range: SettingsStore.autoLowPowerThresholdRange, step: 1),
            number("batteryFullThreshold", \.batteryFullThreshold,
                   default: SettingsStore.defaultBatteryFullThreshold, range: SettingsStore.batteryFullThresholdRange, step: 1),
            number("lowPowerAutoDisableThreshold", \.lowPowerAutoDisableThreshold,
                   default: SettingsStore.defaultLowPowerAutoDisableThreshold, range: SettingsStore.lowPowerAutoDisableThresholdRange, step: 1),
            boolean("autoEnablesLowPowerMode", \.autoEnablesLowPowerMode, default: false),
            boolean("autoDisablesLowPowerModeAtThreshold", \.autoDisablesLowPowerModeAtThreshold, default: false)
        ]
    }

    private static var networkAndAudioPreferences: [Preference] {
        [
            boolean("showsWiFiIconForEthernet", \.showsWiFiIconForEthernet, default: false),
            boolean("showsWiFiIconForHotspot", \.showsWiFiIconForHotspot, default: false),
            boolean("showsWiFiIconForTemporaryConnection", \.showsWiFiIconForTemporaryConnection, default: false),
            boolean("showsWiFiIconForInternetSharing", \.showsWiFiIconForInternetSharing, default: false),
            boolean("showsLocalIPAddress", \.showsLocalIPAddress, default: false),
            boolean("showsWiFiPowerControl", \.showsWiFiPowerControl, default: true),
            boolean("confirmsWiFiPowerOff", \.confirmsWiFiPowerOff, default: true),
            boolean("showsSpatialAudioControls", \.showsSpatialAudioControls, default: true),
            boolean("showsConversationAwarenessControls", \.showsConversationAwarenessControls, default: true),
            integer("maxVisibleOutputDevices", \.maxVisibleOutputDevices,
                    default: SettingsStore.defaultMaxVisibleOutputDevices, range: SettingsStore.outputDeviceLimitRange),
            boolean("alwaysShowsAllOutputDevices", \.alwaysShowsAllOutputDevices, default: false),
            integer("maxVisibleInputDevices", \.maxVisibleInputDevices,
                    default: SettingsStore.defaultMaxVisibleInputDevices, range: SettingsStore.inputDeviceLimitRange),
            boolean("alwaysShowsAllInputDevices", \.alwaysShowsAllInputDevices, default: false)
        ]
    }

    private static var bluetoothPreferences: [Preference] {
        [
            boolean("showsBluetoothBatteryLevels", \.showsBluetoothBatteryLevels, default: true),
            boolean("showsBluetoothPowerControl", \.showsBluetoothPowerControl, default: true),
            boolean("showsAppleDevicesAndBattery", \.showsAppleDevicesAndBattery, default: false),
            boolean("refreshesAppleBatteriesInBackground", \.refreshesAppleBatteriesInBackground, default: false),
            integer("appleBatteryRefreshIntervalMinutes", \.appleBatteryRefreshIntervalMinutes,
                    default: SettingsStore.defaultAppleBatteryRefreshIntervalMinutes,
                    range: SettingsStore.appleBatteryRefreshIntervalMinutesRange),
            boolean("showsBluetoothListeningMode", \.showsBluetoothListeningMode, default: true),
            boolean("showsBluetoothDeviceList", \.showsBluetoothDeviceList, default: true),
            boolean("hidesGhostBluetoothDevices", \.hidesGhostBluetoothDevices, default: true),
            integer("maxVisibleBluetoothDevices", \.maxVisibleBluetoothDevices,
                    default: SettingsStore.defaultMaxVisibleBluetoothDevices, range: SettingsStore.bluetoothDeviceLimitRange)
        ]
    }

    private static var panelPreferences: [Preference] {
        [
            popupOrderPreference,
            enabledSectionsPreference,
            menuBarInstancesPreference,
            menuBarGroupsPreference,
            boolean("popupPanelScrollAdjustsVolume", \.popupPanelScrollAdjustsVolume,
                    default: SettingsStore.defaultPopupPanelScrollAdjustsVolume),
            boolean("popupPanelScrollWheelAdjustsSliders", \.popupPanelScrollWheelAdjustsSliders,
                    default: SettingsStore.defaultPopupPanelScrollWheelAdjustsSliders),
            enumeration("popupPanelSliderScrollTrigger", \.popupPanelSliderScrollTrigger,
                        default: SettingsStore.defaultPopupPanelSliderScrollTrigger),
            boolean("returnsToSummaryOnOpen", \.returnsToSummaryOnOpen, default: false),
            enumeration("quickActionColumns", \.quickActionColumns, default: .four),
            enumeration("quickActionTileHeight", \.quickActionTileHeight, default: .standard),
            boolean("appearanceToggleKeepsAutomatic", \.appearanceToggleKeepsAutomatic, default: false),
            boolean("cleanKeyboardBlocksPointer", \.cleanKeyboardBlocksPointer, default: false),
            boolean("showsPanelDetailsAlongside", \.showsPanelDetailsAlongside, default: false),
            boolean("showsPanelOnHover", \.showsPanelOnHover, default: false),
            enumeration("panelOpenAnimation", \.panelOpenAnimation, default: .fade,
                        allowed: PanelOpenAnimation.allCases),
            number("popupScrollWheelStepPercent", \.popupScrollWheelStepPercent,
                   default: SettingsStore.defaultPopupScrollWheelStepPercent,
                   range: SettingsStore.popupScrollWheelStepPercentRange, step: 0.5),
            boolean("popupVolumeNaturalScrolling", \.popupVolumeNaturalScrolling,
                    default: SettingsStore.defaultPopupVolumeNaturalScrolling),
            optionalBoolean("popupVolumeScrollFeedbackOverride", \.popupVolumeScrollFeedbackOverride),
            boolean("hardwareBackgroundHistoryEnabled", \.hardwareBackgroundHistoryEnabled,
                    default: SettingsStore.defaultHardwareBackgroundHistoryEnabled),
            integer("hardwareCPUUsageRefreshSeconds", \.hardwareCPUUsageRefreshSeconds,
                    default: CollectionCollector.cpuUsage.defaultSeconds, range: 1...20),
            integer("hardwareGPUUsageRefreshSeconds", \.hardwareGPUUsageRefreshSeconds,
                    default: CollectionCollector.gpuUsage.defaultSeconds, range: 2...20),
            integer("hardwareMemoryRefreshSeconds", \.hardwareMemoryRefreshSeconds,
                    default: CollectionCollector.memory.defaultSeconds, range: 2...20),
            integer("hardwareNetworkRefreshSeconds", \.hardwareNetworkRefreshSeconds,
                    default: CollectionCollector.network.defaultSeconds, range: 1...20),
            integer("hardwareTemperatureRefreshSeconds", \.hardwareTemperatureRefreshSeconds,
                    default: CollectionCollector.temperature.defaultSeconds, range: 4...20),
            integer("hardwareFanForegroundRefreshSeconds", \.hardwareFanForegroundRefreshSeconds,
                    default: CollectionCollector.fan.foregroundDefaultSeconds,
                    range: CollectionCollector.fan.foregroundRange),
            integer("hardwareFanBackgroundRefreshSeconds", \.hardwareFanBackgroundRefreshSeconds,
                    default: CollectionCollector.fan.backgroundDefaultSeconds,
                    range: CollectionCollector.fan.backgroundRange),
            integer("hardwareDiskRefreshSeconds", \.hardwareDiskRefreshSeconds,
                    default: CollectionCollector.diskThroughput.defaultSeconds, range: 1...20),
            integer("hardwareCPUFrequencyRefreshSeconds", \.hardwareCPUFrequencyRefreshSeconds,
                    default: CollectionCollector.cpuFrequency.defaultSeconds, range: 2...20),
            integer("hardwareDiskCapacityRefreshSeconds", \.hardwareDiskCapacityRefreshSeconds,
                    default: CollectionCollector.diskCapacity.defaultSeconds, range: 10...300),
            integer("hardwareCPUUsageForegroundRefreshSeconds", \.hardwareCPUUsageForegroundRefreshSeconds,
                    default: CollectionCollector.cpuUsage.foregroundDefaultSeconds,
                    range: CollectionCollector.cpuUsage.foregroundRange),
            integer("hardwareCPUUsageBackgroundRefreshSeconds", \.hardwareCPUUsageBackgroundRefreshSeconds,
                    default: CollectionCollector.cpuUsage.backgroundDefaultSeconds,
                    range: CollectionCollector.cpuUsage.backgroundRange),
            integer("hardwareCPUFrequencyForegroundRefreshSeconds", \.hardwareCPUFrequencyForegroundRefreshSeconds,
                    default: CollectionCollector.cpuFrequency.foregroundDefaultSeconds,
                    range: CollectionCollector.cpuFrequency.foregroundRange),
            integer("hardwareCPUFrequencyBackgroundRefreshSeconds", \.hardwareCPUFrequencyBackgroundRefreshSeconds,
                    default: CollectionCollector.cpuFrequency.backgroundDefaultSeconds,
                    range: CollectionCollector.cpuFrequency.backgroundRange),
            integer("hardwareGPUUsageForegroundRefreshSeconds", \.hardwareGPUUsageForegroundRefreshSeconds,
                    default: CollectionCollector.gpuUsage.foregroundDefaultSeconds,
                    range: CollectionCollector.gpuUsage.foregroundRange),
            integer("hardwareGPUUsageBackgroundRefreshSeconds", \.hardwareGPUUsageBackgroundRefreshSeconds,
                    default: CollectionCollector.gpuUsage.backgroundDefaultSeconds,
                    range: CollectionCollector.gpuUsage.backgroundRange),
            integer("hardwareMemoryForegroundRefreshSeconds", \.hardwareMemoryForegroundRefreshSeconds,
                    default: CollectionCollector.memory.foregroundDefaultSeconds,
                    range: CollectionCollector.memory.foregroundRange),
            integer("hardwareMemoryBackgroundRefreshSeconds", \.hardwareMemoryBackgroundRefreshSeconds,
                    default: CollectionCollector.memory.backgroundDefaultSeconds,
                    range: CollectionCollector.memory.backgroundRange),
            integer("hardwareNetworkForegroundRefreshSeconds", \.hardwareNetworkForegroundRefreshSeconds,
                    default: CollectionCollector.network.foregroundDefaultSeconds,
                    range: CollectionCollector.network.foregroundRange),
            integer("hardwareNetworkBackgroundRefreshSeconds", \.hardwareNetworkBackgroundRefreshSeconds,
                    default: CollectionCollector.network.backgroundDefaultSeconds,
                    range: CollectionCollector.network.backgroundRange),
            integer("hardwareDiskForegroundRefreshSeconds", \.hardwareDiskForegroundRefreshSeconds,
                    default: CollectionCollector.diskThroughput.foregroundDefaultSeconds,
                    range: CollectionCollector.diskThroughput.foregroundRange),
            integer("hardwareDiskBackgroundRefreshSeconds", \.hardwareDiskBackgroundRefreshSeconds,
                    default: CollectionCollector.diskThroughput.backgroundDefaultSeconds,
                    range: CollectionCollector.diskThroughput.backgroundRange),
            integer("hardwareDiskCapacityForegroundRefreshSeconds", \.hardwareDiskCapacityForegroundRefreshSeconds,
                    default: CollectionCollector.diskCapacity.foregroundDefaultSeconds,
                    range: CollectionCollector.diskCapacity.foregroundRange),
            integer("hardwareDiskCapacityBackgroundRefreshSeconds", \.hardwareDiskCapacityBackgroundRefreshSeconds,
                    default: CollectionCollector.diskCapacity.backgroundDefaultSeconds,
                    range: CollectionCollector.diskCapacity.backgroundRange),
            integer("hardwareTemperatureForegroundRefreshSeconds", \.hardwareTemperatureForegroundRefreshSeconds,
                    default: CollectionCollector.temperature.foregroundDefaultSeconds,
                    range: CollectionCollector.temperature.foregroundRange),
            integer("hardwareTemperatureBackgroundRefreshSeconds", \.hardwareTemperatureBackgroundRefreshSeconds,
                    default: CollectionCollector.temperature.backgroundDefaultSeconds,
                    range: CollectionCollector.temperature.backgroundRange),
            integer("hardwareTopAppsRefreshSeconds", \.hardwareTopAppsRefreshSeconds,
                    default: SettingsStore.defaultHardwareTopAppsRefreshSeconds, range: 1...20),
            integer("hardwareUIRefreshIntervalSeconds", \.hardwareUIRefreshIntervalSeconds,
                    default: SettingsStore.defaultHardwareUIRefreshIntervalSeconds,
                    range: SettingsStore.hardwareUIRefreshIntervalRange),
            integer("hardwareHistoryWindowMinutes", \.hardwareHistoryWindowMinutes,
                    default: SettingsStore.defaultHardwareHistoryWindowMinutes,
                    range: 1...5),
            boolean("hardwareNetworkChartFixedScale", \.hardwareNetworkChartFixedScale, default: false),
            number("hardwareDownloadCapMbps", \.hardwareDownloadCapMbps,
                   default: SettingsStore.defaultHardwareDownloadCapMbps,
                   range: SettingsStore.hardwareSpeedCapRange, step: 1),
            number("hardwareUploadCapMbps", \.hardwareUploadCapMbps,
                   default: SettingsStore.defaultHardwareUploadCapMbps,
                   range: SettingsStore.hardwareSpeedCapRange, step: 1),
            enumeration("hardwareSpeedUnitStyle", \.hardwareSpeedUnitStyle,
                        default: .standard, allowed: SpeedUnitStyle.allCases),
            enumeration("hardwareTemperatureUnitStyle",
                        \.hardwareRingConfiguration.temperatureUnitStyle,
                        default: .compact, allowed: TemperatureUnitStyle.allCases),
            boolean("showsHardwareRings", \.showsHardwareRings, default: true),
            boolean("showsHardwareSummaryRow", \.showsHardwareSummaryRow, default: true),
            boolean("showsHardwareTopApps", \.showsHardwareTopApps, default: true),
            enabledHardwareRingSlotsPreference,
            enabledHardwareSummaryMetricsPreference,
            enumeration("memoryRingDisplayMode", \.memoryRingDisplayMode,
                        default: .used, allowed: MemoryRingDisplayMode.allCases),
            boolean("includesPurgeableInMemoryUsed", \.includesPurgeableInMemoryUsed, default: false),
            enumeration("ssdRingDisplayMode", \.ssdRingDisplayMode,
                        default: .used, allowed: RingValueDisplayMode.allCases),
            boolean("hardwareRingSplitGapProgress", \.hardwareRingSplitGapProgress, default: false),
            boolean("hardwareTemperatureMonitoringEnabled",
                    \.hardwareTemperatureMonitoringEnabled, default: true),
            // Apply the temperature switch before restoring the metric it makes available.
            enumeration("bottomIndicatorMetric", \.bottomIndicatorMetric,
                        default: SettingsStore.defaultBottomIndicatorMetric,
                        allowed: BottomIndicatorMetric.allCases.filter { $0.hardwareMetric?.usesStatusSnapshot != true }),
            enumeration("cpuRingCenterContent", \.cpuRingCenterContent,
                        default: .temperature, allowed: HardwareRingCenterContent.allCases),
            enumeration("gpuRingCenterContent", \.gpuRingCenterContent,
                        default: .temperature, allowed: HardwareRingCenterContent.allCases)
            // Appearance-only ring colours (hardwareMonitorMetricColors,
            // hardwareDiskRingColor and the #398 memory-pressure colours) are
            // intentionally excluded from settings transfer: they are
            // per-surface cosmetics, not portable preferences.
        ]
    }

    /// The custom centre glyph travels as its JSON-encoded menu-bar icon spec so
    /// an exported custom middle icon survives import (including the face and
    /// bold choice of a character). Assets are rejected here because the centre
    /// renderer cannot draw them; they stay menu-bar-only.
    private static var customCenterIconPreference: Preference {
        Preference(
            key: "connectionCenterCustomIcon",
            defaultValue: .null,
            read: { store in
                guard let icon = store.connectionCenterCustomIcon,
                      let data = try? JSONEncoder().encode(icon),
                      let json = String(data: data, encoding: .utf8) else {
                    return .null
                }
                return .string(json)
            },
            isValid: { value in
                switch value {
                case .null: true
                case let .string(json): decodedCenterCustomIcon(json) != nil
                default: false
                }
            },
            write: { value, store in
                switch value {
                case .null: store.connectionCenterCustomIcon = nil
                case let .string(json): store.connectionCenterCustomIcon = decodedCenterCustomIcon(json)
                default: break
                }
            }
        )
    }

    private static func decodedCenterCustomIcon(_ json: String) -> MenuBarIconSpec? {
        guard let data = json.data(using: .utf8),
              let icon = try? JSONDecoder().decode(MenuBarIconSpec.self, from: data) else {
            return nil
        }
        return SettingsStore.drawableCenterCustomIcon(icon)
    }

    private static func mapped<T>(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, T>, default defaultValue: T,
        decode: @escaping @MainActor (Value) -> T?, encode: @escaping @MainActor (T) -> Value
    ) -> Preference {
        Preference(key: key, defaultValue: encode(defaultValue),
                   read: { encode($0[keyPath: path]) }, isValid: { decode($0) != nil },
                   write: { value, store in
                       guard let decoded = decode(value) else { return }
                       store[keyPath: path] = decoded
                   })
    }

    private static func boolean(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, Bool>, default defaultValue: Bool
    ) -> Preference {
        mapped(key, path, default: defaultValue, decode: {
            guard case let .bool(value) = $0 else { return nil }
            return value
        }, encode: { .bool($0) })
    }

    private static func optionalBoolean(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, Bool?>
    ) -> Preference {
        Preference(key: key, defaultValue: .null,
                   read: { store in store[keyPath: path].map { .bool($0) } ?? .null },
                   isValid: { value in
                       switch value { case .null, .bool: true; default: false }
                   }, write: { value, store in
                       switch value {
                       case .null: store[keyPath: path] = nil
                       case .bool(let enabled): store[keyPath: path] = enabled
                       default: break
                       }
                   })
    }

    private static var slotBindingsPreference: Preference {
        let shipped = IconSlotBindingsV1(
            schemaVersion: 1,
            outerRing: .init(primary: .init(pluginID: "builtin.system-battery", presentationID: "ring")),
            center: .init(
                primary: .init(pluginID: "builtin.legacy", presentationID: "center"),
                fallback: .init(pluginID: "builtin.network", presentationID: "center")),
            footer: .init(primary: .init(pluginID: "builtin.system-volume", presentationID: "footer"))
        )
        let defaultJSON = (try? IconSlotBindingsCodec.encode(shipped))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        func decode(_ value: SettingsTransferValue) -> IconSlotBindingsV1? {
            guard case let .string(json) = value,
                  let data = json.data(using: .utf8),
                  let decoded = try? IconSlotBindingsCodec.decode(data) else { return nil }
            return decoded
        }
        return Preference(
            key: "iconSlotBindings",
            defaultValue: .string(defaultJSON),
            read: { store in
                let json = (try? IconSlotBindingsCodec.encode(store.iconSlotBindings))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? defaultJSON
                return .string(json)
            },
            isValid: { decode($0) != nil },
            write: { value, store in
                guard let decoded = decode(value) else { return }
                for slot in IconSlot.allCases {
                    let selection = decoded.selection(for: slot)
                    store.setIconSlotBinding(
                        primary: selection.primary, fallback: selection.fallback, for: slot)
                }
                store.applyIconSlotBindings(decoded)
            }
        )
    }

    private static func enumeration<T: RawRepresentable>(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, T>, default defaultValue: T,
        allowed: [T]? = nil
    ) -> Preference where T.RawValue == String {
        mapped(key, path, default: defaultValue, decode: {
            guard case let .string(raw) = $0 else { return nil }
            if let allowed, !allowed.contains(where: { $0.rawValue == raw }) { return nil }
            return T(rawValue: raw)
        }, encode: { .string($0.rawValue) })
    }

    private static func number(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, Double>, default defaultValue: Double,
        range: ClosedRange<Double>, step: Double? = nil
    ) -> Preference {
        mapped(key, path, default: defaultValue, decode: {
            guard case let .number(value) = $0, value.isFinite, range.contains(value) else { return nil }
            if let step, (value / step).rounded() != value / step { return nil }
            return value
        }, encode: { .number($0) })
    }

    private static func integer(
        _ key: String, _ path: ReferenceWritableKeyPath<SettingsStore, Int>, default defaultValue: Int,
        range: ClosedRange<Int>
    ) -> Preference {
        mapped(key, path, default: defaultValue, decode: {
            guard case let .number(value) = $0, value.isFinite,
                  (Double(range.lowerBound)...Double(range.upperBound)).contains(value),
                  value.rounded() == value else { return nil }
            return Int(value)
        }, encode: { .number(Double($0)) })
    }

    private static var bluetoothColorPreference: Preference {
        mapped("bluetoothIconColor", \.bluetoothIconColor, default: .default, decode: { value in
            guard case let .string(raw) = value,
                  raw == "blue" || raw == "primary" || validCustomColor(raw) else { return nil }
            return BluetoothIconColorSelection(storageValue: raw)
        }, encode: { .string($0.storageValue) })
    }

    private static var panelLevelSliderColorPreference: Preference {
        func decode(_ value: Value) -> PanelLevelSliderColorSelection? {
            guard case let .string(raw) = value,
                  raw == "automatic" || validSliderColor(raw) else { return nil }
            return PanelLevelSliderColorSelection(storageValue: raw)
        }
        func encode(_ selection: PanelLevelSliderColorSelection) -> Value {
            .string(selection.storageValue)
        }
        return Preference(
            key: "panelLevelSliderColor",
            defaultValue: encode(.default),
            read: { encode($0.panelLevelSliderColor) },
            isValid: { decode($0) != nil },
            write: { value, store in
                guard let selection = decode(value) else { return }
                store.panelLevelSliderColor = selection
            }
        )
    }

    private static var batteryColorsPreference: Preference {
        Preference(key: "batteryStatusColors", defaultValue: batteryColorValues(.standard),
                   read: { batteryColorValues($0.batteryStatusColors) },
                   isValid: { value in
                       guard case let .object(roles) = value else { return false }
                       return prepareBatteryColors(roles).warnings.isEmpty
                   }, write: { value, store in
                       guard case let .object(roles) = value else { return }
                       var colors = store.batteryStatusColors
                       for (key, value) in roles {
                           guard let role = BatteryStatusColorRole(rawValue: key),
                                 case let .string(raw) = value, validBatteryColor(raw) else { continue }
                           colors.setSelection(BatteryStatusColorSelection(storageValue: raw), for: role)
                       }
                       // #389: an export from before the connected role existed
                       // carries only the merged charging colour. Inherit it for
                       // connected so importing an old file keeps the same look
                       // instead of resetting the new role to system.
                       if !roles.keys.contains(BatteryStatusColorRole.connected.rawValue),
                          let chargingRaw = roles[BatteryStatusColorRole.charging.rawValue],
                          case let .string(raw) = chargingRaw, validBatteryColor(raw) {
                           colors.setSelection(
                               BatteryStatusColorSelection(storageValue: raw), for: .connected)
                       }
                       if colors != store.batteryStatusColors {
                           store.batteryStatusColors = colors
                       }
                   })
    }

    private static func batteryColorValues(_ colors: BatteryStatusColors) -> Value {
        .object(Dictionary(uniqueKeysWithValues: BatteryStatusColorRole.allCases.map {
            ($0.rawValue, .string(colors.selection(for: $0).storageValue))
        }))
    }

    /// A color object may be sparse just like the top-level preferences. Invalid
    /// roles reset only that role, and absent roles preserve the current palette.
    /// The one intentional exception is handled in the write closure above: a
    /// pre-#389 export with no connected role inherits its charging colour.
    private static func prepareBatteryColors(_ roles: [String: Value]) -> (values: [String: Value], warnings: [String]) {
        var result: [String: Value] = [:]
        var warnings: [String] = []
        for key in roles.keys.sorted() {
            guard BatteryStatusColorRole(rawValue: key) != nil else {
                warnings.append("Unknown preference: batteryStatusColors.\(key)")
                continue
            }
            if case let .string(raw) = roles[key], validBatteryColor(raw) {
                result[key] = .string(raw)
            } else {
                result[key] = .string("system")
                warnings.append("Invalid preference; using default: batteryStatusColors.\(key)")
            }
        }
        return (result, warnings)
    }

    private static func validBatteryColor(_ raw: String) -> Bool {
        if raw == "system" || raw == "primary" { return true }
        if raw.hasPrefix("preset:") {
            return BatteryStatusColorPreset(rawValue: String(raw.dropFirst("preset:".count))) != nil
        }
        return validCustomColor(raw)
    }

    private static func validCustomColor(_ raw: String) -> Bool {
        guard raw.hasPrefix("custom:") else { return false }
        let parts = raw.dropFirst("custom:".count).split(separator: ",", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { part in
            guard let value = Double(part), value.isFinite else { return false }
            return (0...1).contains(value)
        }
    }

    /// Slider fill colour: `automatic` or `custom:r,g,b,a` with every component
    /// in 0...1.
    private static func validSliderColor(_ raw: String) -> Bool {
        guard raw.hasPrefix("custom:") else { return false }
        let parts = raw.dropFirst("custom:".count).split(separator: ",", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let value = Double(part), value.isFinite else { return false }
            return (0...1).contains(value)
        }
    }

    private static func sections(_ value: Value, requiresFullOrder: Bool) -> [PopupSection]? {
        guard case let .array(elements) = value else { return nil }
        var result: [PopupSection] = []
        var seen: Set<PopupSection> = []
        for element in elements {
            guard case let .string(raw) = element, let section = PopupSection(rawValue: raw),
                  seen.insert(section).inserted else { return nil }
            result.append(section)
        }
        if requiresFullOrder, seen != Set(PopupSection.allCases) { return nil }
        return result
    }

    private static func sectionValues(_ sections: [PopupSection]) -> Value {
        .array(sections.map { .string($0.rawValue) })
    }

    private static var popupOrderPreference: Preference {
        Preference(key: "popupSectionOrder", defaultValue: sectionValues(SettingsStore.defaultPopupSectionOrder),
                   read: { sectionValues($0.popupSectionOrder) },
                   isValid: { sections($0, requiresFullOrder: true) != nil },
                   write: { value, store in
                       guard let order = sections(value, requiresFullOrder: true) else { return }
                       for (destination, section) in order.enumerated() {
                           guard let source = store.popupSectionOrder.firstIndex(of: section), source != destination else { continue }
                           store.movePopupSections(fromOffsets: IndexSet(integer: source), toOffset: destination)
                       }
                   })
    }

    private static var enabledSectionsPreference: Preference {
        Preference(key: "enabledPopupSections",
                   defaultValue: sectionValues(SettingsStore.defaultEnabledPopupSections.sorted { $0.rawValue < $1.rawValue }),
                   read: { sectionValues($0.enabledPopupSections.sorted { $0.rawValue < $1.rawValue }) },
                   isValid: { sections($0, requiresFullOrder: false) != nil },
                   write: { value, store in
                       guard let selected = sections(value, requiresFullOrder: false) else { return }
                       let enabled = Set(selected)
                       for section in PopupSection.allCases {
                           store.setPopupSection(section, enabled: enabled.contains(section))
                       }
                   })
    }

    private static var menuBarInstancesPreference: Preference {
        let encoder = JSONEncoder()
        // The value is compared and exported as text, so key order must be
        // stable across processes; JSONEncoder does not promise that by default.
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()
        func encode(_ config: MenuBarInstancesConfiguration) -> Value {
            // Instances encode both the complete nested payload and the flat
            // v1.12 text projection, so a new backup remains downgrade-readable.
            guard let data = try? encoder.encode(config), let text = String(data: data, encoding: .utf8) else {
                return .string("")
            }
            return .string(text)
        }
        func decode(_ value: Value) -> MenuBarInstancesConfiguration? {
            guard case .string(let text) = value,
                  let data = text.data(using: .utf8),
                  let config = try? decoder.decode(MenuBarInstancesConfiguration.self, from: data) else {
                return nil
            }
            guard config.instances.count <= 20 else { return nil }
            return MenuBarInstancesPersistence.withoutLegacyStamp(config).validated().config
        }
        return Preference(
            key: "menuBarInstances",
            defaultValue: encode(.empty),
            read: { encode($0.menuBarInstances) },
            isValid: { decode($0) != nil },
            write: { value, store in
                guard let config = decode(value) else { return }
                store.menuBarInstances = config
            }
        )
    }

    /// Merged menu-bar items (issue #454).
    ///
    /// Exported alongside `menuBarInstances` because a group references its
    /// members by instance id and the instance document preserves those ids, so
    /// a transferred document restores the same grouping instead of silently
    /// un-merging everything. The auto-join preference and explicit independent
    /// choices travel in this same payload, so importing never runs a bulk move.
    private static var menuBarGroupsPreference: Preference {
        Preference(
            key: "menuBarGroups",
            defaultValue: encodeMenuBarGroups(.initial),
            read: { encodeMenuBarGroups($0.menuBarGroups) },
            isValid: { decodeMenuBarGroups($0) != nil },
            write: { value, store in
                guard let config = decodeMenuBarGroups(value) else { return }
                let liveInstanceIDs = Set(store.menuBarInstances.instances.map(\.id))
                store.menuBarGroups = config.validated(liveInstanceIDs: liveInstanceIDs).config
            }
        )
    }

    private static func encodeMenuBarGroups(_ config: MenuBarGroupsConfiguration) -> Value {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(config),
              let text = String(data: data, encoding: .utf8) else {
            return .string("")
        }
        return .string(text)
    }

    private static func decodeMenuBarGroups(_ value: Value) -> MenuBarGroupsConfiguration? {
        guard case .string(let text) = value,
              let data = text.data(using: .utf8),
              let config = try? JSONDecoder().decode(MenuBarGroupsConfiguration.self, from: data) else {
            return nil
        }
        // `validated()` preserves the default and up to ten custom groups, so an oversized import is
        // repaired instead of falling back to an empty configuration.
        return config.validated().config
    }

    /// Per-ring visibility for the status-panel summary, exported so a transfer
    /// keeps the user's chosen subset. An empty set is invalid on import.
    private static var enabledHardwareRingSlotsPreference: Preference {
        Preference(
            key: "enabledHardwareRingSlots",
            defaultValue: .array(HardwareRingSlot.allCases.map { $0.rawValue }.sorted().map { .string($0) }),
            read: { store in
                .array(store.enabledHardwareRingSlots.map { $0.rawValue }.sorted().map { .string($0) })
            },
            isValid: { value in
                guard case let .array(items) = value, !items.isEmpty else { return false }
                return items.allSatisfy { item in
                    guard case let .string(raw) = item else { return false }
                    return HardwareRingSlot(rawValue: raw) != nil
                }
            },
            write: { value, store in
                guard case let .array(items) = value else { return }
                let slots = Set(items.compactMap { item -> HardwareRingSlot? in
                    guard case let .string(raw) = item else { return nil }
                    return HardwareRingSlot(rawValue: raw)
                })
                store.setEnabledHardwareRingSlots(slots)
            })
    }

    /// Per-info-bar-metric visibility for the status-panel summary.
    private static var enabledHardwareSummaryMetricsPreference: Preference {
        Preference(
            key: "enabledHardwareSummaryMetrics",
            defaultValue: .array(HardwareSummaryMetric.allCases.map { $0.rawValue }.sorted().map { .string($0) }),
            read: { store in
                .array(store.enabledHardwareSummaryMetrics.map { $0.rawValue }.sorted().map { .string($0) })
            },
            isValid: { value in
                guard case let .array(items) = value, !items.isEmpty else { return false }
                return items.allSatisfy { item in
                    guard case let .string(raw) = item else { return false }
                    return HardwareSummaryMetric(rawValue: raw) != nil
                }
            },
            write: { value, store in
                guard case let .array(items) = value else { return }
                let metrics = Set(items.compactMap { item -> HardwareSummaryMetric? in
                    guard case let .string(raw) = item else { return nil }
                    return HardwareSummaryMetric(rawValue: raw)
                })
                store.setEnabledHardwareSummaryMetrics(metrics)
            })
    }
}
