import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsPreferenceCatalogTests: XCTestCase {
    func testMenuBarGroupPreferencesRoundTripWithoutRegrouping() {
        withStore { source, _ in
            let independent = MenuBarPreset.network.makeInstance()
            let grouped = MenuBarPreset.cpuTemperature.makeInstance()
            source.updateMenuBarInstance(independent)
            source.setAutoJoinDefaultGroup(true, applyToExisting: false)
            source.updateMenuBarInstance(grouped)
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            let prepared = SettingsPreferenceCatalog.prepare(snapshot)
            XCTAssertTrue(prepared.warnings.isEmpty)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(prepared.values, to: target)
                XCTAssertTrue(target.menuBarGroups.autoJoinDefaultGroup)
                XCTAssertEqual(target.menuBarGroups.groups, source.menuBarGroups.groups)
                XCTAssertTrue(target.menuBarGroups.groupedInstanceIDs.contains(grouped.id))
                XCTAssertFalse(target.menuBarGroups.groupedInstanceIDs.contains(independent.id))
            }
        }
    }

    func testImportedIndependentInstanceJoinsOnlyWhenBulkAddIsChosen() {
        withStore { source, _ in
            let legacy = MenuBarPreset.network.makeInstance()
            let independent = MenuBarPreset.cpuTemperature.makeInstance()
            source.menuBarInstances = MenuBarInstancesConfiguration(instances: [legacy])
            source.updateMenuBarInstance(independent)
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertFalse(target.menuBarGroups.autoJoinDefaultGroup)
                target.setAutoJoinDefaultGroup(true, applyToExisting: false)
                target.applyAutoJoinToUnassignedInstances()
                XCTAssertEqual(target.menuBarGroups.groupedInstanceIDs, [legacy.id])
                target.setAutoJoinDefaultGroup(true, applyToExisting: true)
                XCTAssertEqual(
                    target.menuBarGroups.groupedInstanceIDs,
                    [legacy.id, independent.id]
                )
                XCTAssertTrue(target.menuBarGroups.explicitlyIndependentInstanceIDs.isEmpty)
            }
        }
    }

    func testSlotBindingsRoundTripIncludingAnUnknownExternalID() {
        withStore { source, _ in
            source.setIconSlotBinding(
                primary: .init(pluginID: "com.example.latency", presentationID: "value"),
                fallback: .init(pluginID: "builtin.network", presentationID: "center"),
                for: .center)
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertEqual(target.iconSlotBindings.center.primary?.pluginID, "com.example.latency")
                XCTAssertEqual(target.iconSlotBindings.center.fallback?.pluginID, "builtin.network")
                XCTAssertEqual(
                    SettingsPreferenceCatalog.snapshot(target)["iconSlotBindings"],
                    snapshot["iconSlotBindings"])
            }
        }
    }

    func testQuickActionColumnsRoundTrips() {
        withStore { source, _ in
            source.quickActionColumns = .five
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            XCTAssertEqual(snapshot["quickActionColumns"], .string("five"))
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertEqual(target.quickActionColumns, .five)
            }
        }
    }

    func testQuickActionTileHeightRoundTrips() {
        withStore { source, _ in
            source.quickActionTileHeight = .compact
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            XCTAssertEqual(snapshot["quickActionTileHeight"], .string("compact"))
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertEqual(target.quickActionTileHeight, .compact)
            }
        }
    }

    func testAppearanceToggleKeepsAutomaticRoundTrips() {
        withStore { source, defaults in
            // Pinning an explicit theme stays the shipped default (#439).
            XCTAssertFalse(source.appearanceToggleKeepsAutomatic)
            XCTAssertEqual(
                SettingsPreferenceCatalog.snapshot(source)["appearanceToggleKeepsAutomatic"],
                .bool(false)
            )
            source.appearanceToggleKeepsAutomatic = true
            XCTAssertEqual(
                defaults.object(forKey: "appearanceToggleKeepsAutomatic") as? Bool,
                true
            )
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertTrue(target.appearanceToggleKeepsAutomatic)
            }
        }
    }

    func testCleanKeyboardBlocksPointerRoundTrips() {
        withStore { source, defaults in
            // Blocking the pointer is opt-in: the shipped default keeps it free.
            XCTAssertFalse(source.cleanKeyboardBlocksPointer)
            XCTAssertEqual(
                SettingsPreferenceCatalog.snapshot(source)["cleanKeyboardBlocksPointer"],
                .bool(false)
            )
            source.cleanKeyboardBlocksPointer = true
            XCTAssertEqual(
                defaults.object(forKey: "cleanKeyboardBlocksPointer") as? Bool,
                true
            )
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertTrue(target.cleanKeyboardBlocksPointer)
            }
        }
    }

    func testSnapshotUsesAnExplicitPortableAllowlist() {
        withStore { store, defaults in
            defaults.set("private-value", forKey: "unrecognizedFutureSetting")
            let snapshot = SettingsPreferenceCatalog.snapshot(store)
            let expected: Set<String> = [
                "appIconPlacement", "showsDockIcon", "showsMenuBarIcons", "showsMenuBarTextInstances",
                "dockIconBackgroundPreference", "panelBackgroundStyle",
                "panelLiquidGlassTranslucency", "panelLiquidGlassUsesSystemTranslucency",
                "panelLiquidGlassUsesAccentTint", "panelLiquidGlassLayout",
                "statusTrioAppearance",
                "panelLevelSliderColor", "panelLevelSliderMatchesBrightnessThickness",
                "popupPanelScrollWheelAdjustsSliders", "popupPanelSliderScrollTrigger",
                "quickActionColumns", "quickActionTileHeight", "appearanceToggleKeepsAutomatic",
                "cleanKeyboardBlocksPointer",
                "menuBarRightClickAction", "iconSize", "batteryOnBatteryMarker",
                "batteryChargingMarker", "batteryConnectedMarker", "batteryNoBatteryMarker",
                "showsBatteryPowerFlow", "showsBatteryPowerInfoBar", "showsHighEnergyApps",
                "showsPanelDetailsAlongside", "showsPanelOnHover", "panelOpenAnimation",
                "includesPurgeableInMemoryUsed",
                "highEnergyAppsRefreshIntervalSeconds", "showsChargeToFullNowButton",
                "showsBatteryPowerModeButtons",
                "showsMenuBarChargingEffect", "showsDockChargingEffect", "showsChargingBoltHeartbeat",
                "iconSlotBindings", "bottomIndicatorMetric", "wifiBottomIndicatorStyle",
                "batteryBottomIndicatorStyle", "metricBottomIndicatorStyle",
                "batterySplitGapProgress", "usesBatteryStatusColors", "monochromeChargingRing",
                "batteryStatusColors", "batterySymbolScale", "batteryCriticalThreshold",
                "autoLowPowerThreshold", "lowPowerAutoDisableThreshold", "batteryFullThreshold",
                "showsWiFiIconForEthernet", "showsWiFiIconForHotspot",
                "showsWiFiIconForTemporaryConnection", "showsWiFiIconForInternetSharing",
                "showsLocalIPAddress", "showsSpatialAudioControls", "showsConversationAwarenessControls",
                "connectionCenterSource", "connectionCenterCustomIcon", "connectionCenterMetric", "inputSourceMarkerStyle", "inputSourceCaseDisplay", "prioritizesNetworkErrors",
                "bluetoothIconColor", "usesBluetoothAudioVolumeColor", "bluetoothVolumeColor", "showsBluetoothBatteryLevels",
                "showsWiFiPowerControl", "confirmsWiFiPowerOff", "showsBluetoothPowerControl",
                "autoEnablesLowPowerMode", "autoDisablesLowPowerModeAtThreshold",
                "showsAppleDevicesAndBattery",
                "refreshesAppleBatteriesInBackground", "appleBatteryRefreshIntervalMinutes",
                "showsBluetoothListeningMode", "bluetoothAudioIconChoiceRawValue", "wifiSymbolScale",
                "volumeDisplayStyle", "ringShape", "ringStrokeStyle", "hardwareBackgroundHistoryEnabled", "hardwareCPUUsageRefreshSeconds", "hardwareGPUUsageRefreshSeconds", "hardwareMemoryRefreshSeconds", "hardwareNetworkRefreshSeconds", "hardwareTemperatureRefreshSeconds", "hardwareDiskRefreshSeconds", "hardwareCPUFrequencyRefreshSeconds", "hardwareDiskCapacityRefreshSeconds", "hardwareTopAppsRefreshSeconds", "hardwareUIRefreshIntervalSeconds", "hardwareCPUUsageForegroundRefreshSeconds", "hardwareCPUUsageBackgroundRefreshSeconds", "hardwareCPUFrequencyForegroundRefreshSeconds", "hardwareCPUFrequencyBackgroundRefreshSeconds", "hardwareGPUUsageForegroundRefreshSeconds", "hardwareGPUUsageBackgroundRefreshSeconds", "hardwareMemoryForegroundRefreshSeconds", "hardwareMemoryBackgroundRefreshSeconds", "hardwareNetworkForegroundRefreshSeconds", "hardwareNetworkBackgroundRefreshSeconds", "hardwareDiskForegroundRefreshSeconds", "hardwareDiskBackgroundRefreshSeconds", "hardwareDiskCapacityForegroundRefreshSeconds", "hardwareDiskCapacityBackgroundRefreshSeconds", "hardwareTemperatureForegroundRefreshSeconds", "hardwareTemperatureBackgroundRefreshSeconds", "hardwareFanForegroundRefreshSeconds", "hardwareFanBackgroundRefreshSeconds", "hardwareHistoryWindowMinutes", "hardwareDownloadCapMbps", "hardwareUploadCapMbps", "hardwareSpeedUnitStyle", "hardwareTemperatureUnitStyle", "hardwareNetworkChartFixedScale", "showsHardwareRings", "showsHardwareSummaryRow", "showsHardwareTopApps", "enabledHardwareRingSlots", "enabledHardwareSummaryMetrics", "memoryRingDisplayMode", "ssdRingDisplayMode", "hardwareRingSplitGapProgress", "hardwareTemperatureMonitoringEnabled", "cpuRingCenterContent", "gpuRingCenterContent", "refreshIntervalOnBatterySeconds",
                "refreshIntervalOnPowerSeconds", "maxVisibleOutputDevices", "alwaysShowsAllOutputDevices",
                "maxVisibleInputDevices", "alwaysShowsAllInputDevices", "showsBluetoothDeviceList",
                "maxVisibleBluetoothDevices", "hidesGhostBluetoothDevices", "popupSectionOrder",
                "enabledPopupSections", "useBetterDisplayCombinedBrightness",
                "popupPanelScrollAdjustsVolume", "returnsToSummaryOnOpen",
                "popupVolumeNaturalScrolling", "popupVolumeScrollFeedbackOverride", "popupScrollWheelStepPercent", "menuBarInstances",
                "menuBarGroups",
                "showsLegacyChargeToFullButton", "legacySleepPolicy",
                "statusPanelBoldAllTextEnabled", "statusPanelAllTextWeight"
            ]
            XCTAssertEqual(Set(snapshot.keys), expected)
        }
    }

    func testRoundTripIncludesBothIconSurfacesAndPersistsThroughStoreSetters() {
        withStore { source, _ in
            source.iconSize = 31
            source.showsDockIcon = true
            source.showsMenuBarIcons = false
            source.showsMenuBarTextInstances = false
            source.showsMenuBarChargingEffect = false
            source.showsDockChargingEffect = true
            source.monochromeChargingRing = false
            source.popupScrollWheelStepPercent = 2.5
            source.popupVolumeScrollFeedbackOverride = true
            source.batteryStatusColors.discharging = .preset(.amber)
            source.batteryStatusColors.charging = .custom(.init(hue: 0.2, saturation: 0.6, brightness: 0.8))
            source.bluetoothIconColor = .custom(.init(hue: 0.1, saturation: 0.4, brightness: 0.9))
            source.panelLevelSliderColor = .custom(IconRGBA(red: 0.2, green: 0.45, blue: 0.8, alpha: 1))
            source.panelLevelSliderMatchesBrightnessThickness = true
            source.bluetoothAudioIconChoice = .airpods
            source.setPopupSection(.brightness, enabled: true)
            source.movePopupSections(fromOffsets: IndexSet(integer: 7), toOffset: 0)
            source.setHardwareRingSlot(.gpu, enabled: false)
            source.setHardwareSummaryMetric(.fan, enabled: false)
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            let prepared = SettingsPreferenceCatalog.prepare(snapshot)
            XCTAssertTrue(prepared.warnings.isEmpty)
            XCTAssertEqual(prepared.values, snapshot)
            withStore { target, defaults in
                SettingsPreferenceCatalog.apply(prepared.values, to: target)
                XCTAssertEqual(SettingsPreferenceCatalog.snapshot(target), snapshot)
                let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
                XCTAssertEqual(SettingsPreferenceCatalog.snapshot(reloaded), snapshot)
            }
        }
    }

    func testAppearanceRoundTripsThroughTheTransferCatalog() {
        withStore { source, _ in
            source.statusTrioAppearance = .dark
            source.panelLiquidGlassTranslucency = 82
            source.panelLiquidGlassUsesSystemTranslucency = true
            source.panelLiquidGlassUsesAccentTint = true
            source.panelLiquidGlassLayout = .floatingCards
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            XCTAssertEqual(snapshot["statusTrioAppearance"], .string("dark"))
            XCTAssertEqual(snapshot["panelLiquidGlassTranslucency"], .number(82))
            XCTAssertEqual(snapshot["panelLiquidGlassUsesSystemTranslucency"], .bool(true))
            XCTAssertEqual(snapshot["panelLiquidGlassUsesAccentTint"], .bool(true))
            XCTAssertEqual(snapshot["panelLiquidGlassLayout"], .string("floatingCards"))
            withStore { target, targetDefaults in
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertEqual(target.statusTrioAppearance, .dark)
                XCTAssertEqual(target.panelLiquidGlassTranslucency, 82)
                XCTAssertTrue(target.panelLiquidGlassUsesSystemTranslucency)
                XCTAssertEqual(target.panelLiquidGlassPreset, .system)
                XCTAssertTrue(target.panelLiquidGlassUsesAccentTint)
                XCTAssertEqual(target.panelLiquidGlassLayout, .floatingCards)
                let reloaded = SettingsStore(defaults: targetDefaults, systemChargeLimit: { nil })
                XCTAssertEqual(
                    reloaded.statusTrioAppearance,
                    .dark
                )
                XCTAssertEqual(reloaded.panelLiquidGlassTranslucency, 82)
                XCTAssertTrue(reloaded.panelLiquidGlassUsesSystemTranslucency)
                XCTAssertTrue(reloaded.panelLiquidGlassUsesAccentTint)
                XCTAssertEqual(reloaded.panelLiquidGlassLayout, .floatingCards)
            }
        }

        // An unknown imported value keeps the shipped fallback instead of
        // coercing to something else.
        let prepared = SettingsPreferenceCatalog.prepare([
            "statusTrioAppearance": .string("purple"),
            "panelLiquidGlassTranslucency": .number(120),
            "panelLiquidGlassUsesSystemTranslucency": .string("yes"),
            "panelLiquidGlassUsesAccentTint": .string("yes"),
            "panelLiquidGlassLayout": .string("grid")
        ])
        XCTAssertEqual(prepared.values["statusTrioAppearance"], .string("system"))
        XCTAssertEqual(prepared.values["panelLiquidGlassTranslucency"], .number(LiquidGlassAppearance.defaultTranslucency))
        XCTAssertEqual(prepared.values["panelLiquidGlassUsesSystemTranslucency"], .bool(false))
        XCTAssertEqual(prepared.values["panelLiquidGlassUsesAccentTint"], .bool(false))
        XCTAssertEqual(prepared.values["panelLiquidGlassLayout"], .string("unified"))
        XCTAssertFalse(prepared.warnings.isEmpty)
    }

    func testWheelStepValidatesRangeAndPersistsDefaultAndCustomValues() {
        withStore { store, defaults in
            XCTAssertEqual(store.popupScrollWheelStepPercent, 10)
            for value in [1.0, 2.5, 5, 20] {
                store.popupScrollWheelStepPercent = value
                XCTAssertEqual(SettingsStore(defaults: defaults).popupScrollWheelStepPercent, value)
            }
            for value in [0.0, 21, 2.7, .infinity, .nan] {
                store.popupScrollWheelStepPercent = value
                XCTAssertEqual(store.popupScrollWheelStepPercent, 10)
                XCTAssertEqual(defaults.double(forKey: "popupScrollWheelStepPercent"), 10)
            }
            for value in [-1.0, 21, 2.7] {
                let prepared = SettingsPreferenceCatalog.prepare(["popupScrollWheelStepPercent": .number(value)])
                XCTAssertEqual(prepared.values["popupScrollWheelStepPercent"], .number(10))
                XCTAssertFalse(prepared.warnings.isEmpty)
            }
        }
    }



    func testPanelLevelSliderColorRejectsInvalidValues() {
        withStore { _, _ in
            let invalid: [SettingsTransferValue] = [
                .string("custom:2,0.5,0.5,1"),
                .string("custom:0.5,0.5,0.5"),
                .string("white"),
                .number(1)
            ]
            for value in invalid {
                let prepared = SettingsPreferenceCatalog.prepare(["panelLevelSliderColor": value])
                XCTAssertEqual(prepared.values["panelLevelSliderColor"], .string("automatic"))
                XCTAssertFalse(prepared.warnings.isEmpty)
            }
        }
    }

    func testHardwarePerGroupRefreshClampsAndRoundTrips() {
        withStore { store, defaults in
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 2)
            for value in [3, 4, 5, 6, 7, 8] {
                store.hardwareCPUUsageRefreshSeconds = value
                XCTAssertEqual(SettingsStore(defaults: defaults).hardwareCPUUsageRefreshSeconds, value)
            }
            for belowFloor in [0, -1] {
                store.hardwareCPUUsageRefreshSeconds = belowFloor
                XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 1, "values clamp to the slider range")
            }
            store.hardwareCPUUsageRefreshSeconds = 1
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 1, "CPU usage may be manually set to 1 s")
            store.hardwareCPUUsageRefreshSeconds = 9
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 9, "mid-range values are valid now")
            store.hardwareCPUUsageRefreshSeconds = 31
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 20)
            store.hardwareCPUUsageRefreshSeconds = 5
            XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store)["hardwareCPUUsageRefreshSeconds"], .number(5))

            XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 4)
            store.hardwareTopAppsRefreshSeconds = 20
            XCTAssertEqual(SettingsStore(defaults: defaults).hardwareTopAppsRefreshSeconds, 20)
            store.hardwareTopAppsRefreshSeconds = 0
            XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 1)
            store.hardwareTopAppsRefreshSeconds = 9
            XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store)["hardwareTopAppsRefreshSeconds"], .number(9))
        }
    }

    func testHardwareBackgroundHistoryDefaultsOffAndRoundTrips() {
        withStore { store, defaults in
            XCTAssertFalse(store.hardwareBackgroundHistoryEnabled, "background history is off by default")
            store.hardwareBackgroundHistoryEnabled = true
            XCTAssertTrue(SettingsStore(defaults: defaults).hardwareBackgroundHistoryEnabled)
            let snapshot = SettingsPreferenceCatalog.snapshot(store)
            XCTAssertEqual(snapshot["hardwareBackgroundHistoryEnabled"], .bool(true))
            XCTAssertNil(snapshot["hardwareBackgroundRefreshSeconds"], "the old seconds key is retired")
            let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            XCTAssertTrue(reloaded.hardwareBackgroundHistoryEnabled)
        }
    }

    func testHardwareHistoryWindowDefaultsToThreeMinutesAndRoundTrips() {
        withStore { store, defaults in
            XCTAssertEqual(store.hardwareHistoryWindowMinutes, 3)
            for value in [1, 2, 4, 5] {
                store.hardwareHistoryWindowMinutes = value
                XCTAssertEqual(SettingsStore(defaults: defaults).hardwareHistoryWindowMinutes, value)
            }
            for invalid in [0, 6, -1] {
                store.hardwareHistoryWindowMinutes = invalid
                XCTAssertEqual(store.hardwareHistoryWindowMinutes, 3, "only 1–5 minutes are accepted")
                XCTAssertEqual(defaults.integer(forKey: SettingsStore.hardwareHistoryWindowMinutesDefaultsKey), 3)
            }
            store.hardwareHistoryWindowMinutes = 5
            XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store)["hardwareHistoryWindowMinutes"], .number(5))
        }
    }

    func testRingDisplayModesDefaultUsedAndRoundTrip() {
        withStore { store, defaults in
            XCTAssertEqual(store.memoryRingDisplayMode, .used)
            XCTAssertEqual(store.ssdRingDisplayMode, .used)
            store.memoryRingDisplayMode = .remaining
            let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            XCTAssertEqual(reloaded.memoryRingDisplayMode, .remaining)
            XCTAssertEqual(reloaded.ssdRingDisplayMode, .used)
            let snapshot = SettingsPreferenceCatalog.snapshot(store)
            XCTAssertEqual(snapshot["memoryRingDisplayMode"], .string("remaining"))
            XCTAssertEqual(snapshot["ssdRingDisplayMode"], .string("used"))
            SettingsPreferenceCatalog.apply(["ssdRingDisplayMode": .string("remaining")], to: store)
            XCTAssertEqual(store.ssdRingDisplayMode, .remaining)
        }
    }

    func testSparseApplyPreservesUnspecifiedPreferencesAndPrivateState() {
        withStore { store, _ in
            store.iconSize = 33
            store.showsDockChargingEffect = false
            store.setSharesAnonymousAnalytics(true)
            store.hasCompletedIconGuideOnboarding = true
            let before = SettingsPreferenceCatalog.snapshot(store)
            SettingsPreferenceCatalog.apply(["showsMenuBarChargingEffect": .bool(false)], to: store)
            var expected = before
            expected["showsMenuBarChargingEffect"] = .bool(false)
            XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store), expected)
            XCTAssertTrue(store.sharesAnonymousAnalytics)
            XCTAssertTrue(store.hasCompletedIconGuideOnboarding)
        }
    }

    func testApplyingPreferencesSupersedesPendingSliderWrites() {
        withStore { store, defaults in
            store.setIconSizeFromSlider(36)
            store.setBatterySymbolScaleFromSlider(1.1)
            store.setWiFiSymbolScaleFromSlider(1.8)
            SettingsPreferenceCatalog.apply([
                "iconSize": .number(19.5), "batterySymbolScale": .number(0.95), "wifiSymbolScale": .number(1.3)
            ], to: store)
            store.flushPendingPersists()
            XCTAssertEqual(defaults.double(forKey: SettingsStore.iconSizeDefaultsKey), 19.5)
            XCTAssertEqual(defaults.double(forKey: SettingsStore.batterySymbolScaleDefaultsKey), 0.95)
            XCTAssertEqual(defaults.double(forKey: SettingsStore.wifiSymbolScaleDefaultsKey), 1.3)
        }
    }

    func testInvalidTypesAndUnknownKeysCannotGrantConsentOrChangeDeviceIdentity() {
        let excluded = [
            "sharesAnonymousAnalytics", "telemetryConsentVersion", "statusPanelShortcut", "controlsLowPowerMode",
            "hasCompletedIconGuideOnboarding", "simulatesNoBattery", "testsChargingEffect",
            "previewsBluetoothListeningMode", "bluetoothListeningModePreviewDeviceName",
            "bluetoothListeningModePreviewDeviceCount", "bluetoothListeningModePreviewLanguage",
            "nearbyBLESelections", "trustedAppleDeviceMetadata", "nearbyBLEConsent.v1",
            "appleDeviceSelections", "archivedLegacyNearbyBLESelections", "outputDeviceOrder",
            "hiddenOutputDeviceUIDs", "inputDeviceOrder", "hiddenInputDeviceUIDs",
            "externalVolumeConfigurations", "externalBrightnessConfigurations", "hiddenBrightnessDisplayIDs",
            "bluetoothDeviceOrder", "hiddenBluetoothDeviceAddresses", "revealedGhostBluetoothDeviceAddresses",
            "bluetoothNetworkIconDeviceAddress", "bluetoothNetworkIconSymbolName",
            "showsNearbyBluetoothBatteryDevices", "showsMobileDeviceBatteryLevels",
            "refreshIntervalSeconds", "bluetoothSymbolScale", "showsChargingEffect",
            "popupVolumeScrollDirection", "chargeToFullRestoreLimit",
            "enablesChargeToFullCancel",
            "showsBatteryPercentage", "showsChargingIndicator", "batteryConnectedIndicator"
        ]
        let prepared = SettingsPreferenceCatalog.prepare(Dictionary(uniqueKeysWithValues: excluded.map { ($0, .bool(true)) }))
        XCTAssertTrue(prepared.values.isEmpty)
        XCTAssertEqual(prepared.warnings.count, excluded.count)
        withStore { store, _ in
            SettingsPreferenceCatalog.apply(prepared.values, to: store)
            XCTAssertFalse(store.sharesAnonymousAnalytics)
            XCTAssertTrue(store.outputDeviceOrder.isEmpty)
            XCTAssertTrue(store.trustedAppleDeviceMetadata.isEmpty)
        }
    }

    func testGhostBluetoothFilterTransfersItsSavedBehaviorAndPersists() {
        withStore { store, defaults in
            XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store)["hidesGhostBluetoothDevices"], .bool(true))
            for hidesGhosts in [false, true] {
                let values: [String: SettingsTransferValue] = ["hidesGhostBluetoothDevices": .bool(hidesGhosts)]
                let prepared = SettingsPreferenceCatalog.prepare(values)
                XCTAssertEqual(prepared.values, values)
                XCTAssertTrue(prepared.warnings.isEmpty)
                SettingsPreferenceCatalog.apply(prepared.values, to: store)
                XCTAssertEqual(SettingsPreferenceCatalog.snapshot(store)["hidesGhostBluetoothDevices"], .bool(hidesGhosts))
                XCTAssertEqual(store.bluetoothDeviceListOptions.hidesGhostDevices, hidesGhosts)
                let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
                XCTAssertEqual(reloaded.bluetoothDeviceListOptions.hidesGhostDevices, hidesGhosts)
            }
        }
    }

    func testHelperOptInRemainsLocalWhileAutomationPreferencesTransfer() {
        for localOptIn in [false, true] {
            withStore { store, defaults in
                store.controlsLowPowerMode = localOptIn
                XCTAssertNil(SettingsPreferenceCatalog.snapshot(store)["controlsLowPowerMode"])
                let incoming: [String: SettingsTransferValue] = [
                    "controlsLowPowerMode": .bool(!localOptIn),
                    "autoEnablesLowPowerMode": .bool(true), "autoLowPowerThreshold": .number(37)
                ]
                let prepared = SettingsPreferenceCatalog.prepare(incoming)
                XCTAssertNil(prepared.values["controlsLowPowerMode"])
                XCTAssertEqual(prepared.warnings.count, 1)
                SettingsPreferenceCatalog.apply(incoming, to: store)
                XCTAssertEqual(store.controlsLowPowerMode, localOptIn)
                XCTAssertEqual(defaults.bool(forKey: SettingsStore.controlsLowPowerModeDefaultsKey), localOptIn)
                XCTAssertTrue(store.autoEnablesLowPowerMode)
                XCTAssertEqual(store.autoLowPowerThreshold, 37)
            }
        }
    }

    func testInvalidKnownValuesFallBackToShippedDefaultsWithoutChangingStore() {
        withStore { store, _ in
            let shipped = SettingsPreferenceCatalog.snapshot(store)
            store.iconSize = 34
            let invalid = Dictionary(uniqueKeysWithValues: shipped.keys.map { ($0, SettingsTransferValue.string("invalid")) })
            let result = SettingsPreferenceCatalog.prepare(invalid)
            XCTAssertEqual(result.values, shipped)
            XCTAssertEqual(result.warnings.count, shipped.count)
            XCTAssertEqual(store.iconSize, 34)
        }
    }

    func testNumbersMustBeFiniteInRangeAndRespectShippedSteps() {
        let invalid: [String: SettingsTransferValue] = [
            "iconSize": .number(.infinity), "wifiSymbolScale": .number(.nan),
            "batterySymbolScale": .number(0.8), "batteryCriticalThreshold": .number(20.5),
            "autoLowPowerThreshold": .number(-1), "batteryFullThreshold": .number(49),
            "highEnergyAppsRefreshIntervalSeconds": .number(11),
            "refreshIntervalOnBatterySeconds": .number(5.5), "refreshIntervalOnPowerSeconds": .number(61),
            "maxVisibleOutputDevices": .number(1.5), "maxVisibleInputDevices": .number(21),
            "maxVisibleBluetoothDevices": .number(0), "appleBatteryRefreshIntervalMinutes": .bool(true)
        ]
        withStore { store, _ in
            let defaults = SettingsPreferenceCatalog.snapshot(store)
            let result = SettingsPreferenceCatalog.prepare(invalid)
            XCTAssertEqual(result.warnings.count, invalid.count)
            for key in invalid.keys { XCTAssertEqual(result.values[key], defaults[key], key) }
        }
        let valid: [String: SettingsTransferValue] = [
            "iconSize": .number(16.5), "wifiSymbolScale": .number(1.8),
            "batteryCriticalThreshold": .number(0), "autoLowPowerThreshold": .number(100),
            "batteryFullThreshold": .number(50),
            "highEnergyAppsRefreshIntervalSeconds": .number(60), "refreshIntervalOnBatterySeconds": .number(7),
            "maxVisibleOutputDevices": .number(20), "appleBatteryRefreshIntervalMinutes": .number(10)
        ]
        XCTAssertEqual(SettingsPreferenceCatalog.prepare(valid).values, valid)
        XCTAssertTrue(SettingsPreferenceCatalog.prepare(valid).warnings.isEmpty)
    }

    func testStrictBooleansEnumsAndNullableOverrides() {
        let values: [String: SettingsTransferValue] = [
            "showsMenuBarChargingEffect": .number(0),
            "batteryOnBatteryMarker": .string("invented"), "bluetoothAudioIconChoiceRawValue": .string("private-symbol"),
            "popupVolumeScrollFeedbackOverride": .string("true"), "monochromeChargingRing": .number(1)
        ]
        let result = SettingsPreferenceCatalog.prepare(values)
        XCTAssertEqual(result.warnings.count, values.count)
        XCTAssertEqual(result.values["showsMenuBarChargingEffect"], .bool(true))
        XCTAssertEqual(result.values["batteryOnBatteryMarker"], .string("percentage"))
        XCTAssertEqual(result.values["bluetoothAudioIconChoiceRawValue"], .string("automatic"))
        XCTAssertEqual(result.values["popupVolumeScrollFeedbackOverride"], .null)
        XCTAssertEqual(result.values["monochromeChargingRing"], .null)
        withStore { store, _ in
            store.monochromeChargingRing = true
            store.popupVolumeScrollFeedbackOverride = false
            SettingsPreferenceCatalog.apply(["monochromeChargingRing": .null, "popupVolumeScrollFeedbackOverride": .null], to: store)
            XCTAssertNil(store.monochromeChargingRing)
            XCTAssertNil(store.popupVolumeScrollFeedbackOverride)
        }
    }

    func testSnapshotCarriesLegacyPlacementProjection() {
        withStore { store, _ in
            store.showsDockIcon = true
            store.showsMenuBarIcons = false
            store.showsMenuBarTextInstances = true

            let snapshot = SettingsPreferenceCatalog.snapshot(store)

            XCTAssertEqual(snapshot["showsDockIcon"], .bool(true))
            XCTAssertEqual(snapshot["showsMenuBarIcons"], .bool(false))
            XCTAssertEqual(snapshot["showsMenuBarTextInstances"], .bool(true))
            XCTAssertEqual(snapshot["appIconPlacement"], .string("dock"))
        }
    }

    func testApplyKeepsExplicitVisibilityOverLegacyPlacementProjection() {
        withStore { target, _ in
            SettingsPreferenceCatalog.apply([
                "appIconPlacement": .string("dockOnly"),
                "showsMenuBarIcons": .bool(true),
            ], to: target)

            XCTAssertEqual(target.appIconVisibility, AppIconVisibility(
                showsDockIcon: true,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: false
            ))
        }
    }

    func testLegacyAppIconPlacementImportSeedsMissingVisibilitySwitches() {
        let dock = SettingsPreferenceCatalog.prepare(["appIconPlacement": .string("dock")])
        XCTAssertTrue(dock.warnings.isEmpty)
        XCTAssertEqual(dock.values["showsDockIcon"], .bool(true))
        XCTAssertEqual(dock.values["showsMenuBarIcons"], .bool(false))
        XCTAssertEqual(dock.values["showsMenuBarTextInstances"], .bool(true))

        let dockOnly = SettingsPreferenceCatalog.prepare(["appIconPlacement": .string("dockOnly")])
        XCTAssertTrue(dockOnly.warnings.isEmpty)
        XCTAssertEqual(dockOnly.values["showsDockIcon"], .bool(true))
        XCTAssertEqual(dockOnly.values["showsMenuBarIcons"], .bool(false))
        XCTAssertEqual(dockOnly.values["showsMenuBarTextInstances"], .bool(false))

        // Explicit new keys win over the legacy projection.
        let explicit = SettingsPreferenceCatalog.prepare([
            "appIconPlacement": .string("dockOnly"),
            "showsMenuBarIcons": .bool(true),
        ])
        XCTAssertEqual(explicit.values["showsDockIcon"], .bool(true))
        XCTAssertEqual(explicit.values["showsMenuBarIcons"], .bool(true))
        XCTAssertEqual(explicit.values["showsMenuBarTextInstances"], .bool(false))

        let invalid = SettingsPreferenceCatalog.prepare(["appIconPlacement": .string("invented")])
        XCTAssertEqual(invalid.warnings.count, 1)
        XCTAssertEqual(invalid.values["showsDockIcon"], .bool(false))
        XCTAssertEqual(invalid.values["showsMenuBarIcons"], .bool(true))
        XCTAssertEqual(invalid.values["showsMenuBarTextInstances"], .bool(true))
    }

    func testBatteryMarkersRespectStateSpecificOptions() {
        let invalid: [String: SettingsTransferValue] = [
            "batteryOnBatteryMarker": .string("bolt"), "batteryNoBatteryMarker": .string("percentage")
        ]
        let prepared = SettingsPreferenceCatalog.prepare(invalid)
        XCTAssertEqual(prepared.warnings.count, 2)
        XCTAssertEqual(prepared.values["batteryOnBatteryMarker"], .string("percentage"))
        XCTAssertEqual(prepared.values["batteryNoBatteryMarker"], .string("plug"))
        for marker in BatteryTopMarker.onPowerOptions {
            let values: [String: SettingsTransferValue] = [
                "batteryChargingMarker": .string(marker.rawValue), "batteryConnectedMarker": .string(marker.rawValue)
            ]
            XCTAssertTrue(SettingsPreferenceCatalog.prepare(values).warnings.isEmpty)
        }
    }

    func testSparseColorObjectPreservesMissingRolesAndWarnsForUnknownRoles() {
        withStore { store, _ in
            store.batteryStatusColors.lowPower = .preset(.mint)
            store.batteryStatusColors.highPower = .preset(.sky)
            store.batteryStatusColors.critical = .preset(.rose)
            let prepared = SettingsPreferenceCatalog.prepare([
                "batteryStatusColors": .object(["charging": .string("preset:amber"), "futureRole": .bool(true)])
            ])
            XCTAssertEqual(prepared.warnings.count, 1)
            XCTAssertEqual(prepared.values["batteryStatusColors"], .object(["charging": .string("preset:amber")]))
            SettingsPreferenceCatalog.apply(prepared.values, to: store)
            // #389: an object without a connected role inherits the imported
            // charging colour, so an old export keeps the merged look.
            XCTAssertEqual(store.batteryStatusColors, BatteryStatusColors(
                charging: .preset(.amber), connected: .preset(.amber),
                lowPower: .preset(.mint), highPower: .preset(.sky), critical: .preset(.rose)
            ))
            let invalid = SettingsPreferenceCatalog.prepare(["batteryStatusColors": .object(["charging": .bool(true)])])
            XCTAssertEqual(invalid.warnings.count, 1)
            SettingsPreferenceCatalog.apply(invalid.values, to: store)
            XCTAssertEqual(store.batteryStatusColors.charging, .system)
            XCTAssertEqual(store.batteryStatusColors.lowPower, .preset(.mint))
            let before = store.batteryStatusColors
            SettingsPreferenceCatalog.apply(["batteryStatusColors": .object([:])], to: store)
            XCTAssertEqual(store.batteryStatusColors, before)
        }
    }

    func testColorsRejectClampingNonFiniteAndMalformedComponents() {
        for invalid in ["custom:-0.1,0.2,0.3", "custom:0.1,1.1,0.3", "custom:nan,0.2,0.3", "custom:inf,0.2,0.3", "custom:0.1,,0.3", "custom:0.1,0.2,0.3,", "preset:invented", "unknown"] {
            let result = SettingsPreferenceCatalog.prepare(["bluetoothIconColor": .string(invalid)])
            XCTAssertEqual(result.values["bluetoothIconColor"], .string("blue"), invalid)
            XCTAssertEqual(result.warnings.count, 1, invalid)
        }
        let valid: [String: SettingsTransferValue] = [
            "bluetoothIconColor": .string("custom:0.0,0.4,1.0"),
            "batteryStatusColors": .object([
                "charging": .string("custom:0.0,0.4,1.0"), "lowPower": .string("system"),
                "highPower": .string("preset:sky"), "critical": .string("preset:rose")
            ])
        ]
        XCTAssertEqual(SettingsPreferenceCatalog.prepare(valid).values, valid)
        XCTAssertTrue(SettingsPreferenceCatalog.prepare(valid).warnings.isEmpty)
        let malformed: SettingsTransferValue = .object([
            "discharging": .string("system"), "connected": .string("system"),
            "charging": .string("custom:0.2,0.3,2"), "lowPower": .string("system"),
            "highPower": .string("system"), "critical": .string("system")
        ])
        let result = SettingsPreferenceCatalog.prepare(["batteryStatusColors": malformed])
        XCTAssertEqual(result.warnings.count, 1)
        withStore { store, _ in
            XCTAssertEqual(result.values["batteryStatusColors"], SettingsPreferenceCatalog.snapshot(store)["batteryStatusColors"])
        }
    }

    func testPanelArraysRejectDuplicatesUnknownElementsAndIncompleteOrder() {
        for invalid: SettingsTransferValue in [.array([.string("battery"), .string("battery")]), .array([.string("unknown")]), .array([.bool(true)])] {
            let result = SettingsPreferenceCatalog.prepare(["enabledPopupSections": invalid])
            XCTAssertEqual(result.warnings.count, 1)
        }
        XCTAssertEqual(SettingsPreferenceCatalog.prepare(["popupSectionOrder": .array([.string("battery")])]).warnings.count, 1)
        let empty: [String: SettingsTransferValue] = ["enabledPopupSections": .array([])]
        XCTAssertTrue(SettingsPreferenceCatalog.prepare(empty).warnings.isEmpty)
        withStore { store, _ in
            SettingsPreferenceCatalog.apply(empty, to: store)
            XCTAssertTrue(store.enabledPopupSections.isEmpty)
        }
    }

    func testPanelOrderAppliesACompletePermutationThroughExistingMethods() {
        withStore { store, _ in
            let reversed = Array(SettingsStore.defaultPopupSectionOrder.reversed())
            SettingsPreferenceCatalog.apply([
                "popupSectionOrder": .array(reversed.map { .string($0.rawValue) })
            ], to: store)
            XCTAssertEqual(store.popupSectionOrder, reversed)
            XCTAssertEqual(store.enabledPopupSections, SettingsStore.defaultEnabledPopupSections)
        }
    }

    func testDetailPresentationPreferencesRoundTrip() {
        withStore { store, defaults in
            XCTAssertFalse(store.showsPanelDetailsAlongside)
            XCTAssertTrue(store.restoresPanelDetailsOnOpen)

            let initial = SettingsPreferenceCatalog.snapshot(store)
            XCTAssertEqual(initial["showsPanelDetailsAlongside"], .bool(false))
            XCTAssertEqual(initial["returnsToSummaryOnOpen"], .bool(false))

            store.showsPanelDetailsAlongside = true
            store.restoresPanelDetailsOnOpen = false
            XCTAssertTrue(store.returnsToSummaryOnOpen)
            XCTAssertFalse(store.restoresPanelDetailsOnOpen)

            let saved = SettingsPreferenceCatalog.snapshot(store)
            let reopened = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            XCTAssertTrue(reopened.showsPanelDetailsAlongside)
            XCTAssertTrue(reopened.returnsToSummaryOnOpen)
            XCTAssertFalse(reopened.restoresPanelDetailsOnOpen)

            SettingsPreferenceCatalog.apply(saved, to: reopened)
            XCTAssertTrue(reopened.showsPanelDetailsAlongside)
            XCTAssertTrue(reopened.returnsToSummaryOnOpen)
            XCTAssertFalse(reopened.restoresPanelDetailsOnOpen)
        }
    }

    func testHoverPreferenceIsPortableAndDefaultsOff() {
        withStore { store, defaults in
            XCTAssertFalse(store.showsPanelOnHover)

            let initial = SettingsPreferenceCatalog.snapshot(store)
            XCTAssertEqual(initial["showsPanelOnHover"], .bool(false))

            store.showsPanelOnHover = true
            XCTAssertTrue(store.showsPanelOnHover)

            let saved = SettingsPreferenceCatalog.snapshot(store)
            let reopened = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            XCTAssertTrue(reopened.showsPanelOnHover)

            SettingsPreferenceCatalog.apply(saved, to: reopened)
            XCTAssertTrue(reopened.showsPanelOnHover)

            let invalid = SettingsPreferenceCatalog.prepare(["showsPanelOnHover": .string("yes")])
            XCTAssertEqual(invalid.values["showsPanelOnHover"], .bool(false))
        }
    }

    func testDetailReopenToggleInvertsLegacyPreference() {
        withStore { store, _ in
            XCTAssertTrue(store.restoresPanelDetailsOnOpen)
            store.restoresPanelDetailsOnOpen = false
            XCTAssertTrue(store.returnsToSummaryOnOpen)

            store.returnsToSummaryOnOpen = false
            XCTAssertTrue(store.restoresPanelDetailsOnOpen)
        }
    }

    func testSideDetailsPreferenceUsesTheShippedFallbackForInvalidValues() {
        let result = SettingsPreferenceCatalog.prepare(["showsPanelDetailsAlongside": .string("yes")])

        XCTAssertEqual(result.values["showsPanelDetailsAlongside"], .bool(false))
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testHardwareRingSplitGapProgressDefaultsOffAndRoundTrips() {
        withStore { source, _ in
            XCTAssertFalse(source.hardwareRingSplitGapProgress)
            source.hardwareRingSplitGapProgress = true
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            XCTAssertEqual(snapshot["hardwareRingSplitGapProgress"], .bool(true))
            withStore { target, _ in
                XCTAssertFalse(target.hardwareRingSplitGapProgress)
                SettingsPreferenceCatalog.apply(snapshot, to: target)
                XCTAssertTrue(target.hardwareRingSplitGapProgress)
            }
        }
    }

    func testLegacyPanelRefreshImportsIntoPerGroupCadences() {
        withStore { target, _ in
            let prepared = SettingsPreferenceCatalog.prepare([
                "hardwarePanelRefreshSeconds": .number(5),
            ])
            XCTAssertTrue(prepared.warnings.isEmpty)
            // 5 s is above every group's floor, so each group adopts it.
            for key in [
                "hardwareCPUUsageRefreshSeconds", "hardwareGPUUsageRefreshSeconds",
                "hardwareMemoryRefreshSeconds", "hardwareNetworkRefreshSeconds",
                "hardwareTemperatureRefreshSeconds", "hardwareDiskRefreshSeconds",
            ] {
                XCTAssertEqual(prepared.values[key], .number(5), key)
            }

            SettingsPreferenceCatalog.apply(prepared.values, to: target)
            XCTAssertEqual(target.hardwareCPUUsageRefreshSeconds, 5)
            XCTAssertEqual(target.hardwareGPUUsageRefreshSeconds, 5)
            XCTAssertEqual(target.hardwareMemoryRefreshSeconds, 5)
            XCTAssertEqual(target.hardwareNetworkRefreshSeconds, 5)
            XCTAssertEqual(target.hardwareTemperatureRefreshSeconds, 5)
            XCTAssertEqual(target.hardwareDiskRefreshSeconds, 5)
        }
    }

    func testLegacyPanelRefreshRespectsExplicitNewKeysAndGroupFloors() {
        let prepared = SettingsPreferenceCatalog.prepare([
            "hardwarePanelRefreshSeconds": .number(1),
            "hardwareCPUUsageRefreshSeconds": .number(3),
        ])
        // Explicit new value wins over the legacy seed.
        XCTAssertEqual(prepared.values["hardwareCPUUsageRefreshSeconds"], .number(3))
        // A legacy 1 s cannot go below a group's floor (CPU 2 s, temperature 4 s).
        XCTAssertEqual(prepared.values["hardwareGPUUsageRefreshSeconds"], .number(2))
        XCTAssertEqual(prepared.values["hardwareTemperatureRefreshSeconds"], .number(4))
    }

    func testLegacyPanelRefreshOutsideRangeWarnsAndDoesNotMutate() {
        let prepared = SettingsPreferenceCatalog.prepare([
            "hardwarePanelRefreshSeconds": .number(0),
        ])
        XCTAssertEqual(prepared.warnings.count, 1)
        XCTAssertNil(prepared.values["hardwareCPUUsageRefreshSeconds"])
    }

    func testBoldAllPanelTextPreferencesRoundTrip() {
        withStore { source, _ in
            source.statusPanelBoldAllTextEnabled = true
            source.statusPanelAllTextWeight = .bold
            let snapshot = SettingsPreferenceCatalog.snapshot(source)
            let prepared = SettingsPreferenceCatalog.prepare(snapshot)
            XCTAssertTrue(prepared.warnings.isEmpty)
            withStore { target, _ in
                SettingsPreferenceCatalog.apply(prepared.values, to: target)
                XCTAssertTrue(target.statusPanelBoldAllTextEnabled)
                XCTAssertEqual(target.statusPanelAllTextWeight, .bold)
            }
        }
    }

    private func withStore(_ body: (SettingsStore, UserDefaults) -> Void) {
        let name = "SettingsPreferenceCatalogTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        body(store, defaults)
        store.flushPendingPersists()
    }
}
