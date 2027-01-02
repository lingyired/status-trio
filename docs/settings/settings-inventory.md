# Settings Inventory & Coverage Baseline

> **Repository base**: `origin/main` @ `7c125bf87dd8`  
> **Branch**: `feat/settings-semantic-infrastructure`  
> **Phase**: 0 (inventory baseline). Coverage opens at the baseline below and is updated as the semantic registry lands.

This document is the authoritative inventory of every persisted / user-visible setting surface in Status Trio. It is generated from the Swift sources (see *Method*) and reviewed per module. It intentionally does **not** treat the number of `SettingsPreferenceCatalog` entries as the total settings count.

## Method

- Enumerated every `@Published` property across `Sources/StatusTrioCore/Settings/*.swift` (the settings surface), every `static let *DefaultsKey` storage key, and every codec-backed (`Data`) persisted blob.
- Distinguished active persisted properties from **legacy-only** keys (stored keys no longer backing a `@Published` property, retained for migration) and **computed/derived** properties.
- Marked a property **UI-bound (user-visible)** when its name appears as a SwiftUI binding/`$`/member access in `Sources/StatusTrioCore/UI`. UI-visible settings are the coverage target for semantic definitions.
- Runtime snapshots, codec error state and migration inputs are classified as `internalState` and excluded from the writable user-settings surface, with reasons recorded below.

## Summary

| Metric | Count |
|---|---|
| `@Published` properties (settings surface) | 157 |
| UI-bound / user-visible properties | 133 |
| Persisted properties (UserDefaults or codec) | 149 |
| `*DefaultsKey` storage keys | 174 |
| Legacy-only storage keys (migration) | 25 |
| Computed / derived properties | 50 |

### By module

| Module | Properties |
|---|---|
| General / 通用 | 3 |
| Panel / 状态面板 | 14 |
| Icon / 图标 | 40 |
| Battery & Keep Awake / 电池与保持唤醒 | 39 |
| Hardware Monitor / 硬件监控 | 13 |
| Network / 网络 | 7 |
| Bluetooth & AirPods / 蓝牙与 AirPods | 18 |
| Audio / 音量与设备 | 16 |
| Brightness / 亮度 | 4 |
| Internal Runtime State / 内部运行状态 | 2 |

### By state class

| Class | Count | Meaning |
|---|---|---|
| `publicPreference` | 142 | 普通用户设置，可写、可描述 |
| `compositePreference` | 3 | 组合/虚拟设置（由多个底层字段或结构化 blob 表达） |
| `internalState` | 6 | 内部运行/迁移状态，不对用户暴露为可写设置 |
| `restricted` | 3 | 涉及权限、隐私或系统行为，需单独访问策略 |

## Coverage status

| Item | Phase 0 baseline | Target |
|---|---|---|
| User-visible settings with a semantic descriptor | 125 / 125 public (2 internalState 已归类排除) | 125 / 125 |
| Persisted properties with an explicit class | 153 / 153 (this doc) | 153 / 153 |
| Exclusions documented with reason | 100% listed below | 100% |

> `SettingsSemanticCatalog` describes 185 preferences = all public user-visible settings (the residual 2 are `internalState` and excluded; `menuBarRightClickAction` is covered by `general.menuBarRightClickAction`) (see `.agents/skills/status-trio-settings/references/settings-schema.json`). The remaining user-visible settings are the coverage backlog tracked by this inventory. See `docs/settings/settings-semantic-infrastructure.md` for the phase report.

## General / 通用

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `sharesAnonymousAnalytics` | `Bool` | `init` | `sharesAnonymousAnalytics` | SettingsStore.swift:406 | `restricted` | ✅ |
| `telemetryConsentVersion` | `Int` | `init` | `telemetryConsentVersion` | SettingsStore.swift:407 | `restricted` | ✅ |
| `statusTrioAppearance` | `StatusTrioAppearance` | `.system` | `statusTrioAppearance` | SettingsStore.swift:600 | `publicPreference` | ✅ |

## Panel / 状态面板

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `appearanceToggleKeepsAutomatic` | `Bool` | `false` | `appearanceToggleKeepsAutomatic` | SettingsStore.swift:855 | `publicPreference`（深色模式快捷开关在系统「自动」外观下只临时切换，进入导出/导入） | ✅ |
| `enabledPopupSections` | `Set<PopupSection>` | `init` | `enabledPopupSections` | SettingsStore.swift:1934 | `publicPreference` | ✅ |
| `keepsPanelOpenWhenOpeningSettings` | `Bool` | `init` | `keepsStatusPanelOpenWhenOpeningSettings` | SettingsStore.swift:2039 | `publicPreference` | ✅ |
| `menuBarRightClickAction` | `MenuBarRightClickAction` | `init` | `menuBarRightClickAction.v1` | SettingsStore.swift:506 | `publicPreference` | ✅ |
| `panelBackgroundStyle` | `PanelBackgroundStyle` | `init` | `panelBackgroundStyle` | SettingsStore.swift:494 | `publicPreference` | ✅ |
| `panelLevelSliderColor` | `PanelLevelSliderColorSelection` | `.default` | `panelLevelSliderColor` | SettingsStore.swift:518 | `publicPreference` | ✅ |
| `panelOpenAnimation` | `PanelOpenAnimation` | `.fade` | `panelOpenAnimation` | SettingsStore.swift:631 | `publicPreference` | ✅ |
| `popupPanelScrollWheelAdjustsSliders` | `Bool` | `true` | `popupPanelScrollWheelAdjustsSliders` | SettingsStore.swift:2620 | `publicPreference` | ✅ |
| `popupScrollWheelStepPercent` | `Double` | `init` | `popupScrollWheelStepPercent` | SettingsStore.swift:2066 | `publicPreference` | ✅ |
| `popupSectionOrder` | `[PopupSection]` | `init` | `popupSectionOrder` | SettingsStore.swift:1925 | `publicPreference` | ✅ |
| `returnsToSummaryOnOpen` | `Bool` | `init` | `returnsToSummaryOnOpen` | SettingsStore.swift:1975 | `publicPreference` | — |
| `showsPanelDetailsAlongside` | `Bool` | `init` | `showsPanelDetailsAlongside` | SettingsStore.swift:1992 | `publicPreference` | ✅ |
| `showsPanelOnHover` | `Bool` | `init` | `showsPanelOnHover` | SettingsStore.swift:2002 | `publicPreference` | ✅ |
| `statusPanelBoldTextEnabled` | `Bool` | `init` | `statusPanelBoldTextEnabled.v2` | SettingsStore.swift:2011 | `publicPreference` | ✅ |
| `statusPanelMediumTextEnabled` | `Bool` | `init` | `statusPanelMediumTextEnabled.v2` | SettingsStore.swift:2020 | `publicPreference` | ✅ |
| `statusPanelShortcut` | `StatusPanelShortcut?` | `init` | `statusPanelShortcut.v1` | SettingsStore.swift:408 | `restricted` | ✅ |

## Icon / 图标

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `_airPodsIconDeviceAddress` | `String?` | `init` | `—` | SettingsStore.swift:19 | `internalState` | — |
| `_connectedBluetoothIconDeviceAddress` | `String?` | `init` | `—` | SettingsStore.swift:22 | `internalState` | — |
| `_refreshesAirPodsBatteryForIcon` | `Bool` | `false` | `—` | SettingsStore.swift:25 | `internalState` | — |
| `airPodsRingFallback` | `AirPodsRingFallback` | `.battery` | `airPodsRingFallback` | SettingsStore.swift:1293 | `publicPreference` | ✅ |
| `airPodsRingUsesDualRing` | `Bool` | `true` | `airPodsRingUsesDualRing` | SettingsStore.swift:1282 | `publicPreference` | ✅ |
| `showsDockIcon` | `Bool` | `false` | `showsDockIcon` | SettingsStore.swift:984 | `publicPreference` | ✅ |
| `showsMenuBarIcons` | `Bool` | `true` | `showsMenuBarIcons` | SettingsStore.swift:989 | `publicPreference` | ✅ |
| `showsMenuBarTextInstances` | `Bool` | `true` | `showsMenuBarTextInstances` | SettingsStore.swift:994 | `publicPreference` | ✅ |
| `bluetoothAudioIconChoiceRawValue` | `String` | `init` | `bluetoothAudioIconChoice` | SettingsStore.swift:1578 | `publicPreference` | — |
| `bluetoothIconColor` | `BluetoothIconColorSelection` | `init` | `bluetoothIconColor` | SettingsStore.swift:1030 | `publicPreference` | ✅ |
| `bluetoothNetworkIconDeviceAddress` | `String?` | `init` | `bluetoothNetworkIconDeviceAddress` | SettingsStore.swift:1902 | `publicPreference` | ✅ |
| `bluetoothNetworkIconSymbolName` | `String?` | `init` | `bluetoothNetworkIconSymbolName` | SettingsStore.swift:1916 | `publicPreference` | — |
| `bottomIndicatorSource` | `BottomIndicatorSource` | `init` | `bottomIndicatorSource` | SettingsStore.swift:1619 | `publicPreference` | ✅ |
| `connectionCenterSource` | `ConnectionCenterSource` | `init` | `connectionCenterSource` | SettingsStore.swift:1248 | `publicPreference` | ✅ |
| `connectionCenterMetric` | `HardwareMonitorMetric` | `.cpuUsage` | `connectionCenterMetric` | SettingsStore.swift:1261 | `publicPreference` | ✅ |
| `connectionCenterCustomIcon` | `MenuBarIconSpec?` | `nil` | `connectionCenterCustomIcon` | SettingsStore.swift:1278 | `publicPreference` | ✅ |
| `cpuRingCenterContent` | `HardwareRingCenterContent` | `.temperature` | `cpuRingCenterContentV1` | SettingsStore.swift:1524 | `publicPreference` | ✅ |
| `dockIconBackgroundPreference` | `DockIconBackgroundPreference` | `init` | `dockIconBackgroundPreference` | SettingsStore.swift:482 | `publicPreference` | ✅ |
| `enabledHardwareRingSlots` | `Set<HardwareRingSlot>` | `init` | `enabledHardwareRingSlotsV1` | SettingsStore.swift:1435 | `publicPreference` | ✅ |
| `gpuRingCenterContent` | `HardwareRingCenterContent` | `.temperature` | `gpuRingCenterContentV1` | SettingsStore.swift:1530 | `publicPreference` | ✅ |
| `hardwareDiskRingColor` | `IconRGBA` | `HardwareRingColorConfiguration.solidStateDriveColor` | `hardwareDiskRingColorV1` | SettingsStore.swift:1334 | `publicPreference` | ✅ |
| `hardwareRingConfiguration` | `HardwareRingConfiguration` | `.default` | `hardwareRingConfigurationV1` | SettingsStore.swift:1302 | `publicPreference` | ✅ |
| `hardwareRingSplitGapProgress` | `Bool` | `false` | `hardwareRingSplitGapProgress` | SettingsStore.swift:1468 | `publicPreference` | ✅ |
| `hardwareTemperatureMonitoringEnabled` | `Bool` | `true` | `hardwareTemperatureMonitoringEnabledV1` | SettingsStore.swift:1511 | `publicPreference` | ✅ |
| `hasCompletedIconGuideOnboarding` | `Bool` | `init` | `hasCompletedIconGuideOnboarding.v1` | SettingsStore.swift:467 | `internalState` | ✅ |
| `iconConfiguration` | `IconConfigurationV1` | `.classic` | `iconConfigurationV1` | SettingsStore.swift:11 | `compositePreference` | — |
| `iconConfigurationLoadError` | `IconConfigurationCodecError?` | `init` | `—` | SettingsStore.swift:29 | `internalState` | — |
| `iconSize` | `Double` | `init` | `menuBarIconSize` | SettingsStore.swift:541 | `publicPreference` | ✅ |
| `iconSlotBindings` | `IconSlotBindingsV1` | `.classic` | `iconSlotBindingsV1` | SettingsStore.swift:37 | `compositePreference` | ✅ |
| `iconSlotBindingsLoadError` | `IconSlotBindingsCodecError?` | `init` | `—` | SettingsStore.swift:44 | `internalState` | — |
| `inputSourceMarkerStyle` | `InputSourceMarkerStyle` | `init` | `inputSourceMarkerStyle` | SettingsStore.swift:1013 | `publicPreference` | ✅ |
| `inputSourceCaseDisplay` | `InputSourceCaseDisplay` | `init` | `inputSourceCaseDisplay` | SettingsStore.swift:1364 | `publicPreference` | ✅ |
| `localIconPluginDirectories` | `[String]` | `[]` | `localIconPluginDirectories.v1` | SettingsStore.swift:52 | `compositePreference` | ✅ |
| `memoryRingDisplayMode` | `RingValueDisplayMode` | `init` | `memoryRingDisplayModeV1` | SettingsStore.swift:1455 | `publicPreference` | ✅ |
| `monochromeChargingRing` | `Bool?` | `init` | `monochromeChargingRing` | SettingsStore.swift:785 | `publicPreference` | ✅ |
| `outerRingContent` | `OuterRingContent` | `.systemBattery` | `outerRingContent` | SettingsStore.swift:1274 | `publicPreference` | ✅ |
| `ringShape` | `IconRingShape` | `.circle` | `ringShape` | SettingsStore.swift:2384 | `publicPreference` | ✅ |
| `ringStrokeStyle` | `RingStrokeStyle` | `init` | `ringStrokeStyle` | SettingsStore.swift:1681 | `publicPreference` | ✅ |
| `showsAirPodsTopSymbolInRing` | `Bool` | `true` | `showsAirPodsTopSymbolInRing` | SettingsStore.swift:1287 | `publicPreference` | ✅ |
| `showsHardwareRings` | `Bool` | `true` | `showsHardwareRings` | SettingsStore.swift:1411 | `publicPreference` | ✅ |
| `showsWiFiIconForEthernet` | `Bool` | `init` | `showsWiFiIconForEthernet` | SettingsStore.swift:937 | `publicPreference` | ✅ |
| `showsWiFiIconForHotspot` | `Bool` | `init` | `showsWiFiIconForHotspot` | SettingsStore.swift:946 | `publicPreference` | ✅ |
| `showsWiFiIconForInternetSharing` | `Bool` | `init` | `showsWiFiIconForInternetSharing` | SettingsStore.swift:964 | `publicPreference` | ✅ |
| `showsWiFiIconForTemporaryConnection` | `Bool` | `init` | `showsWiFiIconForTemporaryConnection` | SettingsStore.swift:955 | `publicPreference` | ✅ |
| `ssdRingDisplayMode` | `RingValueDisplayMode` | `init` | `ssdRingDisplayModeV1` | SettingsStore.swift:1460 | `publicPreference` | ✅ |

## Battery & Keep Awake / 电池与保持唤醒

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `allowLidSleepOnBattery` | `Bool` | `init` | `allowLidSleepOnBattery` | SettingsStore.swift:642 | `publicPreference` | ✅ |
| `appleBatteryRefreshIntervalMinutes` | `Int` | `init` | `appleBatteryRefreshIntervalMinutes` | SettingsStore.swift:1151 | `publicPreference` | ✅ |
| `autoDisableLidSleepOnLowBattery` | `Bool` | `init` | `autoDisableLidSleepOnLowBattery` | SettingsStore.swift:646 | `publicPreference` | ✅ |
| `turnsOffBuiltinDisplayOnLidClose` | `Bool` | `true` | `turnsOffBuiltinDisplayOnLidClose` | SettingsStore.swift:775 | `publicPreference`（系统副作用，不进入导出/导入） | ✅ |
| `autoEnablesLowPowerMode` | `Bool` | `init` | `autoEnablesLowPowerMode` | SettingsStore.swift:1120 | `publicPreference` | ✅ |
| `autoLowPowerThreshold` | `Double` | `init` | `autoLowPowerThreshold` | SettingsStore.swift:862 | `publicPreference` | ✅ |
| `batteryBottomIndicatorStyle` | `VolumeDisplayStyle` | `init` | `batteryBottomIndicatorStyle` | SettingsStore.swift:1658 | `publicPreference` | ✅ |
| `batteryChargingMarker` | `BatteryTopMarker` | `init` | `batteryChargingMarker` | SettingsStore.swift:586 | `publicPreference` | ✅ |
| `batteryConnectedMarker` | `BatteryTopMarker` | `init` | `batteryConnectedMarker` | SettingsStore.swift:594 | `publicPreference` | ✅ |
| `batteryCriticalThreshold` | `Double` | `init` | `batteryCriticalThreshold` | SettingsStore.swift:850 | `publicPreference` | ✅ |
| `batteryFullThreshold` | `Double` | `init` | `batteryFullThreshold` | SettingsStore.swift:878 | `publicPreference` | ✅ |
| `batteryNoBatteryMarker` | `BatteryTopMarker` | `init` | `batteryNoBatteryMarker` | SettingsStore.swift:603 | `publicPreference` | ✅ |
| `batteryOnBatteryMarker` | `BatteryTopMarker` | `init` | `batteryOnBatteryMarker` | SettingsStore.swift:578 | `publicPreference` | ✅ |
| `batterySplitGapProgress` | `Bool` | `init` | `batterySplitGapProgress` | SettingsStore.swift:736 | `publicPreference` | ✅ |
| `batteryStatusColors` | `BatteryStatusColors` | `init` | `batteryStatusColors.discharging` | SettingsStore.swift:813 | `publicPreference` | ✅ |
| `batterySymbolScale` | `Double` | `init` | `batterySymbolScale` | SettingsStore.swift:839 | `publicPreference` | ✅ |
| `chargeToFullRestoreLimit` | `Double` | `init` | `chargeToFullRestoreLimit` | SettingsStore.swift:897 | `publicPreference` | ✅ |
| `enablesChargeToFullCancel` | `Bool` | `init` | `enablesChargeToFullCancel` | SettingsStore.swift:818 | `publicPreference` | ✅ |
| `confirmsWiFiPowerOff` | `Bool` | `init` | `confirmsWiFiPowerOff` | SettingsStore.swift:1088 | `publicPreference` | ✅ |
| `controlsLowPowerMode` | `Bool` | `init` | `controlsLowPowerMode` | SettingsStore.swift:1111 | `publicPreference` | ✅ |
| `highEnergyAppsRefreshIntervalSeconds` | `Double` | `init` | `highEnergyAppsRefreshIntervalSeconds` | SettingsStore.swift:649 | `publicPreference` | ✅ |
| `refreshIntervalOnBatterySeconds` | `Double` | `init` | `statusRefreshIntervalOnBatterySeconds` | SettingsStore.swift:1701 | `publicPreference` | ✅ |
| `refreshIntervalOnPowerSeconds` | `Double` | `init` | `statusRefreshIntervalOnPowerSeconds` | SettingsStore.swift:1714 | `publicPreference` | ✅ |
| `showsAppleDevicesAndBattery` | `Bool` | `init` | `showsAppleDevicesAndBattery` | SettingsStore.swift:1138 | `publicPreference` | ✅ |
| `showsBatteryPowerFlow` | `Bool` | `init` | `showsBatteryPowerFlow` | SettingsStore.swift:622 | `publicPreference` | ✅ |
| `showsBatteryPowerInfoBar` | `Bool` | `init` | `showsBatteryPowerInfoBar` | SettingsStore.swift:627 | `publicPreference` | ✅ |
| `showsBatteryPowerModeButtons` | `Bool` | `init` | `showsBatteryPowerModeButtons` | SettingsStore.swift:812 | `publicPreference` | ✅ |
| `showsBluetoothBatteryLevels` | `Bool` | `init` | `showsBluetoothBatteryLevels` | SettingsStore.swift:1070 | `publicPreference` | ✅ |
| `showsBluetoothPowerControl` | `Bool` | `init` | `showsBluetoothPowerControl` | SettingsStore.swift:1097 | `publicPreference` | ✅ |
| `showsChargeToFullNowButton` | `Bool` | `init` | `showsChargeToFullNowButton` | SettingsStore.swift:671 | `publicPreference` | ✅ |
| `showsChargingBoltHeartbeat` | `Bool` | `init` | `showsChargingBoltHeartbeat` | SettingsStore.swift:724 | `publicPreference` | ✅ |
| `showsDockChargingEffect` | `Bool` | `init` | `showsDockChargingEffect` | SettingsStore.swift:702 | `publicPreference` | ✅ |
| `quickActionIDs` | `[QuickActionID]` | `QuickActionID.defaultOrder` | `quickActionIDs` | SettingsStore.swift | `publicPreference`（面板布局，不进入导出/导入） | ✅ |
| `quickActionColumns` | `QuickActionColumns` | `init` | `quickActionColumns` | SettingsStore.swift | `publicPreference`（面板网格每行 4/5 个，进入导出/导入） | ✅ |
| `cleanKeyboardBlocksPointer` | `Bool` | `false` | `cleanKeyboardBlocksPointer` | SettingsStore.swift:875 | `publicPreference`（清洁键盘时同时屏蔽触控板与鼠标，进入导出/导入） | ✅ |
| `showsHighEnergyApps` | `Bool` | `init` | `showsHighEnergyApps` | SettingsStore.swift:630 | `publicPreference` | ✅ |
| `showsKeepScreenButton` | `Bool`（computed） | `quickActionIDs` 的成员关系 | `quickActionIDs` | SettingsStore.swift（计算桥接） | `derived` | ✅ |
| `showsKeepSystemButton` | `Bool`（computed） | `quickActionIDs` 的成员关系 | `quickActionIDs` | SettingsStore.swift（计算桥接） | `derived` | ✅ |
| `showsLidSleepButton` | `Bool`（computed） | `quickActionIDs` 的成员关系 | `quickActionIDs` | SettingsStore.swift（计算桥接） | `derived` | ✅ |
| `showsKeepScreenButton`（旧键） | `Bool` | — | `showsKeepScreenButton` | SettingsStore.swift init | `legacyPreference`（仅作为 #395 迁移输入，不再写入） | — |
| `showsLidSleepButton`（旧键） | `Bool` | — | `showsLidSleepButton` | SettingsStore.swift init | `legacyPreference`（仅作为 #395 迁移输入，不再写入） | — |
| `showsMenuBarChargingEffect` | `Bool` | `init` | `showsMenuBarChargingEffect` | SettingsStore.swift:690 | `publicPreference` | ✅ |
| `showsMobileDeviceBatteryLevels` | `Bool` | `init` | `showsMobileDeviceBatteryLevels` | SettingsStore.swift:1171 | `publicPreference` | — |
| `showsNearbyBluetoothBatteryDevices` | `Bool` | `init` | `showsNearbyBluetoothBatteryDevices` | SettingsStore.swift:1129 | `publicPreference` | — |
| `showsWiFiPowerControl` | `Bool` | `init` | `showsWiFiPowerControl` | SettingsStore.swift:1081 | `publicPreference` | ✅ |
| `simulatesNoBattery` | `Bool` | `init` | `simulatesNoBattery` | SettingsStore.swift:797 | `publicPreference` | ✅ |
| `usesBatteryStatusColors` | `Bool` | `init` | `usesBatteryStatusColors` | SettingsStore.swift:777 | `publicPreference` | ✅ |

> `quickActionConfigurationVersion`（`quickActionConfigurationVersion`）记录 #395
> 的快捷操作迁移版本，属于内部迁移状态（`internalState`），不是用户可见设置，
> 也不进入导出/导入。

## Hardware Monitor / 硬件监控

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `bottomIndicatorMetric` | `BottomIndicatorMetric` | `init` | `bottomIndicatorMetric` | SettingsStore.swift:1630 | `publicPreference` | ✅ |
| `enabledHardwareMonitorMetrics` | `Set<HardwareMonitorMetric>` | `init` | `enabledHardwareMonitorMetrics` | SettingsStore.swift:1952 | `publicPreference` | — |
| `enabledHardwareSummaryMetrics` | `Set<HardwareSummaryMetric>` | `download, upload, fan, disk` (optional `ane`, foreground only) | `enabledHardwareSummaryMetricsV1` | SettingsStore.swift:1445 | `publicPreference` | ✅ |
| `hardwareBackgroundHistoryEnabled` | `Bool` | `SettingsStore.defaultHardwareBackgroundHistoryEnabled` | `hardwareBackgroundHistoryEnabled` | SettingsStore.swift:1375 | `publicPreference` | ✅ |
| `hardwareHistoryWindowMinutes` | `Int` | `SettingsStore.defaultHardwareHistoryWindowMinutes` | `hardwareHistoryWindowMinutes` | SettingsStore.swift:1395 | `publicPreference` | ✅ |
| `hardwareMonitorMetricColors` | `[HardwareMonitorMetric: IconRGBA]` | `[:]` | `hardwareMonitorMetricColorsV1` | SettingsStore.swift:1320 | `publicPreference` | ✅ |
| `hardwareMonitorMetricOrder` | `[HardwareMonitorMetric]` | `init` | `hardwareMonitorMetricOrder` | SettingsStore.swift:1943 | `publicPreference` | — |
| `hardwareCPUUsageForegroundRefreshSeconds` | `Int` | `2` | `hardwareCPUUsageForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareCPUUsageBackgroundRefreshSeconds` | `Int` | `2` | `hardwareCPUUsageBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareCPUFrequencyForegroundRefreshSeconds` | `Int` | `5` | `hardwareCPUFrequencyForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareCPUFrequencyBackgroundRefreshSeconds` | `Int` | `5` | `hardwareCPUFrequencyBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareGPUUsageForegroundRefreshSeconds` | `Int` | `2` | `hardwareGPUUsageForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareGPUUsageBackgroundRefreshSeconds` | `Int` | `2` | `hardwareGPUUsageBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareMemoryForegroundRefreshSeconds` | `Int` | `2` | `hardwareMemoryForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareMemoryBackgroundRefreshSeconds` | `Int` | `2` | `hardwareMemoryBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareNetworkForegroundRefreshSeconds` | `Int` | `1` | `hardwareNetworkForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareNetworkBackgroundRefreshSeconds` | `Int` | `1` | `hardwareNetworkBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareDiskForegroundRefreshSeconds` | `Int` | `1` | `hardwareDiskForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareDiskBackgroundRefreshSeconds` | `Int` | `1` | `hardwareDiskBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareDiskCapacityForegroundRefreshSeconds` | `Int` | `15` | `hardwareDiskCapacityForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareDiskCapacityBackgroundRefreshSeconds` | `Int` | `15` | `hardwareDiskCapacityBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareTemperatureForegroundRefreshSeconds` | `Int` | `4` | `hardwareTemperatureForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareTemperatureBackgroundRefreshSeconds` | `Int` | `4` | `hardwareTemperatureBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareFanForegroundRefreshSeconds` | `Int` | `4` | `hardwareFanForegroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| `hardwareFanBackgroundRefreshSeconds` | `Int` | `4` | `hardwareFanBackgroundRefreshSeconds` | SettingsStore.swift | `publicPreference` | ✅ |
| legacy single keys | `Int` | foreground alias | `hardware<Collector>RefreshSeconds` | SettingsStore.swift | `legacyPreference` | — |
| `hardwareTopAppsRefreshSeconds` | `Int` | `SettingsStore.defaultHardwareTopAppsRefreshSeconds` | `hardwareTopAppsRefreshSeconds` | SettingsStore.swift:1476 | `publicPreference` | ✅ |
| `hardwareSSDIncludeExternalInPercent` | `Bool` | `false` | `hardwareSSDIncludeExternalInPercentV1` | SettingsStore.swift:1480 | `publicPreference` | ✅ |
| `metricBottomIndicatorStyle` | `VolumeDisplayStyle` | `init` | `metricBottomIndicatorStyle` | SettingsStore.swift:1642 | `publicPreference` | ✅ |
| `hardwareSpeedUnitStyle` | `SpeedUnitStyle` | `.standard` | `hardwareSpeedUnitStyleV1` | SettingsStore.swift | `publicPreference` | ✅ |
| `includesPurgeableInMemoryUsed` | `Bool` | `false` | `includesPurgeableInMemoryUsed` | SettingsStore.swift:2267 | `publicPreference` | ✅ |
| `hardwareRingConfiguration.temperatureUnitStyle` | `TemperatureUnitStyle` | `.compact` | `hardwareRingConfigurationV1` (nested) | HardwareRingConfiguration.swift | `compositePreference` | ✅ |
| `refreshIntervalSeconds` | `Double` | `init` | `statusRefreshIntervalSeconds` | SettingsStore.swift:1687 | `publicPreference` | — |
| `showsHardwareSummaryRow` | `Bool` | `true` | `showsHardwareSummaryRow` | SettingsStore.swift:1415 | `publicPreference` | ✅ |
| `showsHardwareTopApps` | `Bool` | `true` | `showsHardwareTopApps` | SettingsStore.swift:1422 | `publicPreference` | ✅ |

## Network / 网络

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `hardwareDownloadCapMbps` | `Double` | `SettingsStore.defaultHardwareDownloadCapMbps` | `hardwareDownloadCapMbps` | SettingsStore.swift:1357 | `publicPreference` | ✅ |
| `hardwareNetworkChartFixedScale` | `Bool` | `false` | `hardwareNetworkChartFixedScale` | SettingsStore.swift:1428 | `publicPreference` | ✅ |
| `hardwareUploadCapMbps` | `Double` | `SettingsStore.defaultHardwareUploadCapMbps` | `hardwareUploadCapMbps` | SettingsStore.swift:1365 | `publicPreference` | ✅ |
| `prioritizesNetworkErrors` | `Bool` | `init` | `prioritizesNetworkErrors` | SettingsStore.swift:1022 | `publicPreference` | ✅ |
| `showsLocalIPAddress` | `Bool` | `init` | `showsLocalIPAddress` | SettingsStore.swift:973 | `publicPreference` | ✅ |
| `wifiBottomIndicatorStyle` | `VolumeDisplayStyle` | `init` | `wifiBottomIndicatorStyle` | SettingsStore.swift:1650 | `publicPreference` | ✅ |
| `wifiSymbolScale` | `Double` | `init` | `wifiSymbolScale` | SettingsStore.swift:1591 | `publicPreference` | ✅ |

## Bluetooth & AirPods / 蓝牙与 AirPods

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `archivedLegacyNearbyBLESelections` | `[NearbyBLEDeviceSelection]` | `init` | `archivedLegacyNearbyBLESelections` | SettingsStore.swift:1162 | `publicPreference` | — |
| `bluetoothDeviceOrder` | `[String]` | `init` | `bluetoothDeviceOrder` | SettingsStore.swift:1860 | `publicPreference` | ✅ |
| `bluetoothListeningModePreviewDeviceCount` | `Int` | `init` | `bluetoothListeningModePreviewDeviceCount` | SettingsStore.swift:1241 | `publicPreference` | ✅ |
| `bluetoothListeningModePreviewDeviceName` | `String` | `init` | `bluetoothListeningModePreviewDeviceName` | SettingsStore.swift:1229 | `publicPreference` | ✅ |
| `bluetoothListeningModePreviewLanguage` | `String` | `init` | `bluetoothListeningModePreviewLanguage` | SettingsStore.swift:1262 | `publicPreference` | ✅ |
| `bluetoothVolumeColor` | `BluetoothVolumeColorSelection` | `.automatic` | `bluetoothVolumeColor` | SettingsStore.swift:1049 | `publicPreference` | ✅ |
| `hiddenBluetoothDeviceAddresses` | `Set<String>` | `init` | `hiddenBluetoothDeviceAddresses` | SettingsStore.swift:1879 | `publicPreference` | ✅ |
| `hidesGhostBluetoothDevices` | `Bool` | `init` | `hidesGhostBluetoothDevices` | SettingsStore.swift:1873 | `publicPreference` | — |
| `maxVisibleBluetoothDevices` | `Int` | `init` | `maxVisibleBluetoothDevices` | SettingsStore.swift:1849 | `publicPreference` | ✅ |
| `nearbyBLESelections` | `[NearbyBLEDeviceSelection]` | `init` | `nearbyBLEConsent.v1` | SettingsStore.swift:1866 | `publicPreference` | ✅ |
| `previewsBluetoothListeningMode` | `Bool` | `init` | `previewsBluetoothListeningMode` | SettingsStore.swift:1204 | `publicPreference` | ✅ |
| `refreshesAppleBatteriesInBackground` | `Bool` | `init` | `refreshesAppleBatteriesInBackground` | SettingsStore.swift:1142 | `publicPreference` | ✅ |
| `revealedGhostBluetoothDeviceAddresses` | `Set<String>` | `init` | `revealedGhostBluetoothDeviceAddresses` | SettingsStore.swift:1889 | `publicPreference` | — |
| `showsBluetoothDeviceList` | `Bool` | `init` | `showsBluetoothDeviceList` | SettingsStore.swift:1840 | `publicPreference` | ✅ |
| `showsBluetoothListeningMode` | `Bool` | `init` | `showsBluetoothListeningMode` | SettingsStore.swift:1187 | `publicPreference` | ✅ |
| `showsConversationAwarenessControls` | `Bool` | `init` | `showsConversationAwarenessControls` | SettingsStore.swift:991 | `publicPreference` | ✅ |
| `trustedAppleDeviceMetadata` | `[AppleDeviceCandidate]` | `init` | `trustedAppleDeviceMetadata.v1` | SettingsStore.swift:1164 | `publicPreference` | ✅ |
| `usesBluetoothAudioVolumeColor` | `Bool` | `init` | `usesBluetoothAudioVolumeColor` | SettingsStore.swift:1039 | `publicPreference` | — |

## Audio / 音量与设备

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `alwaysShowsAllInputDevices` | `Bool` | `init` | `alwaysShowsAllInputDevices` | SettingsStore.swift:1756 | `publicPreference` | ✅ |
| `alwaysShowsAllOutputDevices` | `Bool` | `init` | `alwaysShowsAllOutputDevices` | SettingsStore.swift:1736 | `publicPreference` | ✅ |
| `externalVolumeConfigurations` | `[String: ExternalVolumeConfiguration]` | `init` | `externalVolumeConfigurations.v1` | SettingsStore.swift:1793 | `publicPreference` | — |
| `hardwareSSDExternalVolumePaths` | `Set<String>` | `[]` | `hardwareSSDExternalVolumePathsV1` | SettingsStore.swift:1492 | `publicPreference` | ✅ |
| `hiddenInputDeviceUIDs` | `Set<String>` | `init` | `hiddenInputDeviceUIDs` | SettingsStore.swift:1787 | `publicPreference` | ✅ |
| `hiddenOutputDeviceUIDs` | `Set<String>` | `init` | `hiddenOutputDeviceUIDs` | SettingsStore.swift:1773 | `publicPreference` | ✅ |
| `inputDeviceOrder` | `[String]` | `init` | `inputDeviceOrder` | SettingsStore.swift:1779 | `publicPreference` | — |
| `maxVisibleInputDevices` | `Int` | `init` | `maxVisibleInputDevices` | SettingsStore.swift:1745 | `publicPreference` | ✅ |
| `maxVisibleOutputDevices` | `Int` | `init` | `maxVisibleOutputDevices` | SettingsStore.swift:1725 | `publicPreference` | ✅ |
| `outputDeviceOrder` | `[String]` | `init` | `outputDeviceOrder` | SettingsStore.swift:1765 | `publicPreference` | — |
| `popupPanelScrollAdjustsVolume` | `Bool` | `init` | `popupPanelScrollAdjustsVolume` | SettingsStore.swift:1966 | `publicPreference` | ✅ |
| `popupVolumeNaturalScrolling` | `Bool` | `init` | `popupVolumeNaturalScrolling` | SettingsStore.swift:2057 | `publicPreference` | ✅ |
| `popupVolumeScrollDirection` | `PopupVolumeScrollDirection` | `init` | `popupVolumeScrollDirection` | SettingsStore.swift:2048 | `publicPreference` | — |
| `popupVolumeScrollFeedbackOverride` | `Bool?` | `init` | `—` | SettingsStore.swift:2079 | `publicPreference` | — |
| `showsSpatialAudioControls` | `Bool` | `init` | `showsSpatialAudioControls` | SettingsStore.swift:982 | `publicPreference` | ✅ |
| `volumeDisplayStyle` | `VolumeDisplayStyle` | `init` | `volumeDisplayStyle` | SettingsStore.swift:1609 | `publicPreference` | ✅ |

## Brightness / 亮度

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `externalBrightnessConfigurations` | `[String: ExternalBrightnessConfiguration]` | `init` | `externalBrightnessConfigurations.v1` | SettingsStore.swift:1805 | `publicPreference` | — |
| `hiddenBrightnessDisplayIDs` | `Set<String>` | `init` | `hiddenBrightnessDisplayIDs` | SettingsStore.swift:1819 | `publicPreference` | ✅ |
| `panelLevelSliderMatchesBrightnessThickness` | `Bool` | `false` | `panelLevelSliderMatchesBrightnessThickness` | SettingsStore.swift:531 | `publicPreference` | ✅ |
| `useBetterDisplayCombinedBrightness` | `Bool` | `init` | `useBetterDisplayCombinedBrightness` | SettingsStore.swift:1831 | `publicPreference` | ✅ |

## Internal Runtime State / 内部运行状态

| Property | Type | Default | Storage key | Line | State | UI |
|---|---|---|---|---|---|---|
| `lastBackupURL` | `URL?` | `init` | `—` | SettingsTransferSession.swift:21 | `publicPreference` | ✅ |
| `preview` | `SettingsTransferPreview?` | `init` | `—` | SettingsTransferSession.swift:20 | `publicPreference` | ✅ |

## Legacy & migration-only storage keys

These keys are still read for migration/data continuity but are **not** the authority for a writable user setting. They must remain readable; they must not be exposed as ordinary writable settings.

| Key constant | Stored key | File:Line |
|---|---|---|
| `sparkleHasLaunchedBefore` | `SUHasLaunchedBefore` | SettingsStore.swift:63 |
| `airPodsIconDeviceAddress` | `airPodsIconDeviceAddress` | SettingsStore+IconCompatibility.swift:194 |
| `appleDeviceSelections` | `appleDeviceSelections` | SettingsStore.swift:190 |
| `appleDeviceSettingsMigrationVersion` | `appleDeviceSettingsMigrationVersion` | SettingsStore.swift:191 |
| `batteryConnectedIndicator` | `batteryConnectedIndicator` | SettingsStore.swift:109 |
| `batteryStatusColorsCharging` | `batteryStatusColors.charging` | SettingsStore.swift:122 |
| `batteryStatusColorsCritical` | `batteryStatusColors.critical` | SettingsStore.swift:125 |
| `batteryStatusColorsHighPower` | `batteryStatusColors.highPower` | SettingsStore.swift:124 |
| `batteryStatusColorsLowPower` | `batteryStatusColors.lowPower` | SettingsStore.swift:123 |
| `bluetoothSymbolScale` | `bluetoothSymbolScale` | SettingsStore.swift:205 |
| `connectedBluetoothIconDeviceAddress` | `connectedBluetoothIconDeviceAddress` | SettingsStore+IconCompatibility.swift:195 |
| `hasSeenIconGuide` | `hasSeenIconGuide` | SettingsStore.swift:59 |
| `nearbyBLESelections` | `nearbyBLESelections` | SettingsStore.swift:310 |
| `legacyPopupScrollAdjustsVolume` | `popupScrollAdjustsVolume` | SettingsStore.swift:357 |
| `legacyPopupVolumeScrollScope` | `popupVolumeScrollScope` | SettingsStore.swift:358 |
| `prioritizesNetworkErrorsOverBluetoothAudio` | `prioritizesNetworkErrorsOverBluetoothAudio` | SettingsStore.swift:176 |
| `prioritizesNetworkErrorsOverInputSource` | `prioritizesNetworkErrorsOverInputSource` | SettingsStore.swift:171 |
| `refreshesAirPodsBatteryForIcon` | `refreshesAirPodsBatteryForIcon` | SettingsStore+IconCompatibility.swift:196 |
| `replacesNetworkIconWithBluetoothAudio` | `replacesNetworkIconWithBluetoothAudio` | SettingsStore.swift:172 |
| `showsBatteryPercentage` | `showsBatteryPercentage` | SettingsStore.swift:88 |
| `showsBatteryPercentageInConnectionSlot` | `showsBatteryPercentageInConnectionSlot` | SettingsStore.swift:147 |
| `showsChargingEffect` | `showsChargingEffect` | SettingsStore.swift:104 |
| `showsChargingIndicator` | `showsChargingIndicator` | SettingsStore.swift:102 |
| `showsInlineAirPodsControls` | `showsInlineAirPodsControls` | SettingsStore.swift:144 |
| `showsPercentageWhenConnected` | `showsPercentageWhenConnected` | SettingsStore.swift:112 |

> Note: a few entries above (e.g. `batteryStatusColors.*`, `appleDeviceSelections`, `nearbyBLESelections`) are component keys of a composite property and are listed here only for completeness; the composite property is the semantic authority.

## Composite / codec-backed settings

| Setting | Underlying representation | Authority |
|---|---|---|
| `iconConfiguration` | `IconConfigurationV1` encoded as `Data` (`IconConfigurationCodec`) | authoritative icon config blob |
| `iconSlotBindings` | `IconSlotBindingsV1` encoded as `Data` (`IconSlotBindingsCodec`) | slot bindings blob; must stay in sync with source settings |
| `localIconPluginDirectories` | `[String]` directory paths | explicit plugin opt-in |

## Exclusions (not ordinary writable user settings)

| Surface | Class | Reason |
|---|---|---|
| Properties prefixed `_` (e.g. `_airPodsIconDeviceAddress`) | internalState | device-identity/runtime cache, not a preference |
| `*LoadError` properties | internalState | codec decode error state |
| `hasCompletedIconGuideOnboarding`, `hasSeenIconGuide` | internalState | onboarding progress, not user preference |
| `sharesAnonymousAnalytics`, `telemetryConsentVersion` | restricted | privacy/telemetry consent, separate access policy; never auto-modified |
| `statusPanelShortcut` | restricted | global shortcut, device/OS-scoped, excluded from transfer |
| `lastBackupURL`, `preview` | internalState | transient runtime state |
| Legacy storage keys (see table above) | legacy | migration/data continuity only |
| `SettingsPreferenceCatalog` allowlist | — | export/import allowlist is deliberately narrower than persistence; unrelated to this inventory's writability |

## Source references

- `Sources/StatusTrioCore/Settings/SettingsStore.swift`
- `Sources/StatusTrioCore/Settings/SettingsStore+IconAppearance.swift`
- `Sources/StatusTrioCore/Settings/SettingsStore+IconCompatibility.swift`
- `Sources/StatusTrioCore/Settings/SettingsStore+IconPresentation.swift`
- `Sources/StatusTrioCore/Settings/SettingsStore+LocalIconPlugins.swift`
- `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift`
- `Sources/StatusTrioCore/Settings/SettingsTransferDocument.swift`
- `Sources/StatusTrioCore/Settings/SettingsTransferSession.swift`
- `Sources/StatusTrioCore/Settings/SettingsTransferValue.swift`


## Menu Bar Instances (2026-11-27)

| Setting | Storage key | Type | Semantic id | Transfer | Notes |
|---|---|---|---|---|---|
| `menuBarGroups` | `menuBarGroups.v1` | 分组、顺序、间隙和独立显示选择 | `icon.menuBarGroups.autoJoin`、`icon.menuBarGroups.membership` | yes | 仅影响菜单栏布局。主图标与默认分组绑定，另有两个可删除的初始空组。新实例自动加入默认关闭。旧未分组实例和内置预设可保留未指定状态，首次批量加入跳过显式独立和已有分组。关闭时可仅移出默认组内的实例。归属随集合导入导出，开发配置只允许设置开关，不执行批量操作。 |
| `menuBarInstances` | `menuBarInstances.v1` + `menuBarInstances.v3` | ordered list of instance objects | — (not in catalog) | yes | User-defined menu-bar status items. Menu-bar only; independent of the main icon and never touches the Dock. `v1` stays a `v1.12.0`-readable text projection; `v3` is the complete snapshot plus the previous and pending projections used to finish or merge an interrupted save. Persisted as versioned JSON (`schemaVersion`), validated on load/import against the shipped limits (cap 20). Intentionally excluded from `SettingsSemanticCatalog`: it is a collection-shaped blob, not a single-value preference, and the development profile has no per-instance switch. |

Text instances store `lineSpacing` in points inside this same transferable
collection. The editor accepts −3 through 8. Missing or non-finite values
default to 0. The gap applies only when both rows are visible.

Each line element may also carry per-element overrides inside the same blob
(no separate key): `color`, `fontFamily`, `fontSize` (clamped to 8–18),
`isBold` and `usesMonospacedDigits`. When set, they win over the row's style;
`nil` follows the row (and the layout's default size), which keeps old
instances unchanged. The element inspector in the menu-bar editor exposes the
size / bold / monospaced overrides with an「自动」reset. Row style lists each
element with independent typography. 「跟随行字体」clears the four font overrides
on that element and preserves its color.

## 图标实例 / Ring Icon Instances (2026-12-08)

A ring instance is one `MenuBarInstance` whose `content` is `.ring(IconLayerFields)`
(schema v3); text instances keep `.lines`. It adds **no preference key and no
`SettingsPreferenceCatalog` entry of its own**: the instance and its three-layer
payload travel inside the existing `menuBarInstances` / `menuBarInstances.v3`
blob described above. `menuBarInstances.v1` receives a readable text row for each
ring, using the instance name (or `Ring` when unnamed).

Every encoded instance carries both the nested `content` payload and the
top-level text fields (`layoutMode`, `top`, `bottom`, `leadingIcon`, spacing and
width) that `v1.12.0` reads. A downgrade therefore stays usable. On the next
upgrade, the store compares the current `v1` projection with the last committed
and pending projections: it completes an interrupted write, or merges legacy
edits by stable instance and element UUIDs. The merge is field-by-field: only
an old-visible field the old build actually changed relative to the committed
projection overrides `v3`; unchanged old rows cannot revert a newer rename,
style or layout edit. If both sides changed the same field, the old value wins.
Instance and element order stays on the `v3` order unless the old build
explicitly reordered shared rows, in which case the old order wins. Ring
payloads and newer per-element size/bold/monospaced fields remain from `v3`.
`v1.12.0` can drag an element between the top and bottom rows without changing
its UUID, so element identity is resolved across the whole instance: the same
UUID appears in exactly one final row, a pending cross-row move keeps its row
when the old build only edited shared fields, and an explicit old cross-row
move wins the layout conflict.
If the current `v1` matches neither stored projection, only the last committed
projection is treated as old-visible: a pending write may have been interrupted
before the old key was written, so new-only instances and elements are
preserved instead of being read as deletions. A non-empty `v1` instance array
is trusted only when its raw structure is complete (unique ids, required
instance fields and complete element rows); a malformed non-empty array is
ignored in favor of the complete `v3` snapshot. A valid empty array still means
the old build deleted all instances.

**Detail presentation (`detailPresentation`, 2026-12-15).** A menu-bar
instance's click action can open a detail route in two ways: `detailOnly` (the
default, the detail owns the panel and the summary/footer are hidden) or
`withSummary` (the summary stays in the main panel and the detail opens beside
it via the existing attached-detail window). The setting is a field on
`MenuBarInstance`, not a new `InstanceActivation` case, so `v1.12.0` ignores
the unknown key and keeps the instance (opening it detail-only). It travels
inside the same `menuBarInstances` blob and the settings export/import, and
the downgrade merge always keeps the `v3` value because the old build never
writes the key. The click menu in both instance editors lists the detail kinds
twice: a detail-only group, then a「主面板 + …」group. Only detail routes carry
the flag; selecting the summary or an external-app action resets it to
`detailOnly`. `withSummary` forces alongside presentation even when the global
「详情面板并排展开」 preference is off, still falls back to an inline detail
when the screen has no room, and behaves like other instance deep links when
the matching summary module is hidden. Returning to the summary ends the
mode for that presentation.

**Semantic catalog: intentionally not included.** Menu-bar instances — text and
ring alike — have no `SettingsSemanticCatalog` descriptor. The value is a
collection-shaped blob rather than a single-value setting, the existing text
instances were already absent, and adding only ring instances would make one
category inconsistent. The development profile therefore exposes no per-instance
switch, and there is no icon-instance feature to enable either: a profile entry for
it would be rejected as `unknownFeature`. Open the page manually for acceptance.

| Surface | Owner | Notes |
|---|---|---|
| Outer arc, middle icon, bottom indicator | One instance (`IconLayerFields`) | Per-instance editor: ring / middle / bottom / interaction segments. |
| `iconSize`, `ringShape`, `ringStrokeStyle`, symbol scales | Each icon (`IconLayerFields`) | Per icon: the main icon and each ring instance own their look; the Dock follows the main icon. |
| Charging-effect switches, metric colours, network caps | `SettingsStore` (main icon) | Global: the instance editor hides these rows and its persistent notice says where they live. |
| `iconSlotBindings` and local JSON plugin sources/directories | `SettingsStore` (main icon) | Global. Used by instance scenes at render time, but only the main-icon editor may change them; the instance editor hides the slot pickers and package management. |
| Dock icon and `appIconVisibility` | Main icon | Ring instances are menu-bar-only and never touch the Dock; the icon switch owns the main icon and ring instances, while the text switch owns text instances. |
| `clickAction` / `hoverAction` / `rightClick` | Each instance | Stored with the instance; the ring interaction segment currently edits `clickAction` only (hover resolves through `clickAction`; `rightClick` is not wired at runtime). |

Limits: at most 20 instances (shared with text instances), names are free-form,
and a new ring starts from the current main-icon snapshot. Only-legacy installs
decode the older flat rows and the short-lived nested-only v3 rows; both migrate
to the two-key shape. A ring payload that fails to decode is dropped with a
warning rather than crashing. `SettingsPreferenceCatalog` keeps its existing
`menuBarInstances` entry; its new-backup JSON also carries the flat v1.12 rows,
so an old build can import text while a current build restores rings and newer
fields. The main icon's flat settings are unchanged.

## Data collection cadence page (2026-11-29, dual cadence 2026-11-30)

Settings → 采集频率 owns every cadence. The 12 collectors are declared by
`CollectionCollector`; each of the eight hardware collectors stores a
foreground/background pair:

- `hardware<Collector>ForegroundRefreshSeconds`
- `hardware<Collector>BackgroundRefreshSeconds`

The old single keys (`hardwareCPUUsageRefreshSeconds`, …) remain as
compatibility accessors for the foreground value and are copied to both
channels on first launch. CPU frequency and disk capacity keep their later
standalone defaults instead of inheriting the legacy panel interval.

Foreground demand comes from the visible panel/detail page; background demand
comes from menu bar, app icon, Dock and background history. The sampler uses one
target at a time, and `min(foreground, background)` while both demand classes
are active. The same page also exposes the existing system-status pair
(`refreshIntervalOnBatterySeconds` / `refreshIntervalOnPowerSeconds`), the
top-apps preference (`hardwareTopAppsRefreshSeconds`), and the app-energy
background interval (`highEnergyAppsRefreshIntervalSeconds`). Battery details
stay on demand and show their fixed cadence.

The preset row is derived, not stored: it matches every hardware pair plus the
four single cadences, and falls back to “自定义” after any single edit.
`SettingsPreferenceCatalog` exports the 16 new pair keys; the eight legacy keys
remain for compatibility with older transfer documents. It never exports the
derived preset name.

Hardware menus use each collector's own range: CPU usage 1–20 s (default 2 s,
manual 1 s allowed), CPU frequency/GPU/memory 2–20 s, network/disk 1–20 s,
disk capacity 10–300 s, temperature 4–20 s. System status is 5–60 s, top apps
1–20 s, app energy 10–60 s. The history window is a 1–5 minute menu. Values clamp to
their range instead of snapping to an old option list.

`hardwareUIRefreshIntervalSeconds` (1–5 s, default 1 s) throttles only UI
publication: panel, menu bar and Dock redraw at most once per interval, while
`HardwareMetricsService` keeps every sample for history and freshness.

### 程序坞（2026-12-09）
- 新页面：「外观 → 显示位置与程序坞」（原「程序坞」；侧栏入口和搜索入口已同步改名，
  因为该页同时负责三个显示开关和程序坞图标背景）。
- 内容：`showsDockIcon`（是否显示程序坞）、`showsMenuBarIcons`（是否在菜单栏显示主图标和图标实例）、
  `showsMenuBarTextInstances`（是否在菜单栏显示文字实例）、Dock 退出提示、
  `dockIconBackgroundPreference`。隐藏类型会保留实例设置和菜单位置，并释放对应采样与动效。
- `appIconPlacement` 保留为旧四选一配置、遥测和面向旧版本的设置导出兼容投影；新代码读写三个独立开关。
  旧 `.dock` 偏好迁移为程序坞可见、菜单栏主图标和圆环实例隐藏、菜单栏文字实例可见。
- 图形界面的图标外观（尺寸、描边、顶部标识字号、中间图标字号）自本日起为**每图标独立**：
  主图标写在 `SettingsStore`，圆环实例写入 `menuBarInstances` 的实例字段（`nil` 时沿用主图标）。

### 颜色总览页（2026-12-11）
- 新页面：「外观 → 颜色」（原「图标与菜单栏」文件夹改名为「外观」），作为颜色的**只读镜像总览**，不是新设置。
- 内容：电池状态色、蓝牙中图标色与音量色、AirPods 三条弧色、系统监控指标色与
  内存压力三档色、状态面板音量滑块色。全部复用原页面控件，读写同一份
  `SettingsStore` / `IconEditorContextBox`；原页面入口保留。
- **不新增任何持久化字段**，因此 `SettingsPreferenceCatalog` 与导入导出不变。
- 第一版只编辑主图标；实例颜色仍在实例编辑器里改。
- 附带把监控页的指标颜色分组抽为共享视图 `HardwareMonitorColorGroup`，监控页与
  颜色页共用，避免两份实现。
