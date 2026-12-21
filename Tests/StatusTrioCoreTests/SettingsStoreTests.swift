import AppKit
import Combine
import CoreAudio
import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsStoreTests: XCTestCase {
    func testDefaultsMatchSpecifiedRange() {
        XCTAssertEqual(SettingsStore.iconSizeRange, 16...36)

        let store = SettingsStore(defaults: makeSuite().defaults)
        XCTAssertEqual(store.iconSize, 24, accuracy: 0.001)
    }

    func testBackgroundUITestingHardwareMonitorOverrideDoesNotPersist() {
        let suite = makeSuite()
        defer { clear(suite) }

        let forced = SettingsStore(
            defaults: suite.defaults,
            backgroundUITestingForcesHardwareMonitor: true
        )
        XCTAssertTrue(forced.visiblePopupSections.contains(.hardwareMonitor))

        let normal = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(normal.enabledPopupSections.contains(.hardwareMonitor))
    }

    func testConnectedPowerIndicatorDefaultsToPlugAndFeedsTheIconOptions() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.batteryConnectedIndicator, .plug)
        XCTAssertEqual(store.batteryIconOptions.connectedMarker, .plug)
    }

    func testConnectedPowerIndicatorChoicePersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.batteryConnectedIndicator = .bolt

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.batteryConnectedIndicator, .bolt)
        XCTAssertEqual(second.batteryIconOptions.connectedMarker, .bolt)
    }

    func testSplitGapProgressDefaultsOffAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(first.batterySplitGapProgress)
        XCTAssertFalse(first.batteryIconOptions.splitGapProgress)

        first.batterySplitGapProgress = true

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(second.batterySplitGapProgress)
        XCTAssertTrue(second.batteryIconOptions.splitGapProgress)
    }

    func testConnectedPowerIndicatorMigratesTheLegacyBoolean() {
        let percentageSuite = makeSuite()
        defer { clear(percentageSuite) }
        percentageSuite.defaults.set(
            true,
            forKey: SettingsStore.showsPercentageWhenConnectedDefaultsKey
        )
        XCTAssertEqual(
            SettingsStore(defaults: percentageSuite.defaults).batteryConnectedIndicator,
            .percentage
        )

        let plugSuite = makeSuite()
        defer { clear(plugSuite) }
        plugSuite.defaults.set(
            false,
            forKey: SettingsStore.showsPercentageWhenConnectedDefaultsKey
        )
        XCTAssertEqual(
            SettingsStore(defaults: plugSuite.defaults).batteryConnectedIndicator,
            .plug
        )
    }

    func testBluetoothAudioIconChoiceDefaultsToAutomaticAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(first.bluetoothAudioIconChoice, .automatic)
        XCTAssertEqual(first.bluetoothAudioIconOptions.iconChoice, .automatic)

        first.bluetoothAudioIconChoice = .airpods

        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.bluetoothAudioIconChoice, .airpods)
        XCTAssertEqual(reopened.bluetoothAudioIconOptions.iconChoice, .airpods)
    }

    func testInputSourceMarkerStyleDefaultsToSystemIconAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(first.inputSourceMarkerStyle, .systemIcon)

        first.inputSourceMarkerStyle = .zhong
        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.inputSourceMarkerStyle, .zhong)

        // An unknown stored raw value falls back to the system icon rather than
        // silently turning the marker on.
        suite.defaults.set("some-future-marker", forKey: SettingsStore.inputSourceMarkerStyleDefaultsKey)
        XCTAssertEqual(SettingsStore(defaults: suite.defaults).inputSourceMarkerStyle, .systemIcon)
    }

    func testInputSourceCaseDisplayDefaultsToFollowAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(first.inputSourceCaseDisplay, .follow)

        first.inputSourceCaseDisplay = .uppercase
        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.inputSourceCaseDisplay, .uppercase)

        // Missing or unknown stored raw values keep the historical follow
        // behaviour instead of silently turning the letter off.
        suite.defaults.set("some-future-case", forKey: SettingsStore.inputSourceCaseDisplayDefaultsKey)
        XCTAssertEqual(SettingsStore(defaults: suite.defaults).inputSourceCaseDisplay, .follow)
    }

    func testRefreshIntervalDefaultsAndRange() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.refreshIntervalRange, 5...60)
        XCTAssertEqual(store.refreshIntervalSeconds, 15, accuracy: 0.001)
        XCTAssertEqual(store.refreshInterval, .seconds(15))
    }

    func testRefreshIntervalClampsRoundsAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.refreshIntervalSeconds = 7
        XCTAssertEqual(first.refreshIntervalSeconds, 5, accuracy: 0.001)

        first.refreshIntervalSeconds = 307
        XCTAssertEqual(first.refreshIntervalSeconds, 60, accuracy: 0.001)

        first.refreshIntervalSeconds = 32
        XCTAssertEqual(first.refreshIntervalSeconds, 30, accuracy: 0.001)

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.refreshIntervalSeconds, 30, accuracy: 0.001)
    }

    func testHighEnergyAppsRefreshIntervalDefaultsClampsRoundsAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(SettingsStore.highEnergyAppsRefreshIntervalRange, 5...60)
        XCTAssertEqual(first.highEnergyAppsRefreshIntervalSeconds, 10, accuracy: 0.001)

        first.highEnergyAppsRefreshIntervalSeconds = 7
        XCTAssertEqual(first.highEnergyAppsRefreshIntervalSeconds, 5, accuracy: 0.001)

        first.highEnergyAppsRefreshIntervalSeconds = 307
        XCTAssertEqual(first.highEnergyAppsRefreshIntervalSeconds, 60, accuracy: 0.001)

        first.highEnergyAppsRefreshIntervalSeconds = 33
        XCTAssertEqual(first.highEnergyAppsRefreshIntervalSeconds, 35, accuracy: 0.001)

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.highEnergyAppsRefreshIntervalSeconds, 35, accuracy: 0.001)
    }

    func testBatteryDisplayDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertTrue(store.showsBatteryPercentage)
        XCTAssertTrue(store.showsChargingIndicator)
        XCTAssertTrue(store.usesBatteryStatusColors)
        XCTAssertEqual(store.batteryCriticalThreshold, 20, accuracy: 0.001)
        XCTAssertEqual(store.batterySymbolScale, 1, accuracy: 0.001)
        XCTAssertEqual(store.batteryIconOptions, .standard)
    }

    func testBatteryDisplaySettingsPersistAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.showsBatteryPercentage = false
        first.showsChargingIndicator = false
        first.usesBatteryStatusColors = false
        first.batteryCriticalThreshold = 35
        first.batterySymbolScale = 0.95

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.showsBatteryPercentage)
        XCTAssertFalse(second.showsChargingIndicator)
        XCTAssertFalse(second.usesBatteryStatusColors)
        XCTAssertEqual(second.batteryCriticalThreshold, 35, accuracy: 0.001)
        XCTAssertEqual(second.batterySymbolScale, 0.95, accuracy: 0.001)
    }

    func testChargeToFullNowDefaultsOnAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(first.showsChargeToFullNowButton)

        first.showsChargeToFullNowButton = false
        XCTAssertFalse(SettingsStore(defaults: suite.defaults).showsChargeToFullNowButton)

        first.showsChargeToFullNowButton = true
        XCTAssertTrue(SettingsStore(defaults: suite.defaults).showsChargeToFullNowButton)
    }

    func testAppleBackgroundRefreshDefaultsOffAndIntervalDefaultsToOneMinute() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertFalse(store.refreshesAppleBatteriesInBackground)
        XCTAssertEqual(store.appleBatteryRefreshIntervalMinutes, 1)
    }

    func testAppleDeviceMasterDefaultsOffAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(first.showsAppleDevicesAndBattery)

        first.showsAppleDevicesAndBattery = true
        XCTAssertTrue(SettingsStore(defaults: suite.defaults).showsAppleDevicesAndBattery)

        first.showsAppleDevicesAndBattery = false
        XCTAssertFalse(SettingsStore(defaults: suite.defaults).showsAppleDevicesAndBattery)
    }

    func testAppleBackgroundRefreshIntervalClampsAndPersistsWhenToggleTurnsOff() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.appleBatteryRefreshIntervalMinutes = 0
        XCTAssertEqual(first.appleBatteryRefreshIntervalMinutes, 1)

        first.appleBatteryRefreshIntervalMinutes = 11
        XCTAssertEqual(first.appleBatteryRefreshIntervalMinutes, 10)

        first.appleBatteryRefreshIntervalMinutes = 6
        first.refreshesAppleBatteriesInBackground = true
        first.refreshesAppleBatteriesInBackground = false

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.refreshesAppleBatteriesInBackground)
        XCTAssertEqual(second.appleBatteryRefreshIntervalMinutes, 6)
        second.refreshesAppleBatteriesInBackground = true
        XCTAssertEqual(second.appleBatteryRefreshIntervalMinutes, 6)
    }

    func testStoredAppleBackgroundIntervalClampsToSupportedBoundsAndInvalidDefaults() {
        let low = makeSuite()
        defer { clear(low) }
        low.defaults.set(0, forKey: SettingsStore.appleBatteryRefreshIntervalMinutesDefaultsKey)
        XCTAssertEqual(SettingsStore(defaults: low.defaults).appleBatteryRefreshIntervalMinutes, 1)

        let high = makeSuite()
        defer { clear(high) }
        high.defaults.set(20, forKey: SettingsStore.appleBatteryRefreshIntervalMinutesDefaultsKey)
        XCTAssertEqual(SettingsStore(defaults: high.defaults).appleBatteryRefreshIntervalMinutes, 10)

        let invalid = makeSuite()
        defer { clear(invalid) }
        invalid.defaults.set("bad", forKey: SettingsStore.appleBatteryRefreshIntervalMinutesDefaultsKey)
        XCTAssertEqual(SettingsStore(defaults: invalid.defaults).appleBatteryRefreshIntervalMinutes, 1)
    }

    func testConnectionIconDisplayDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertFalse(store.showsWiFiIconForEthernet)
        XCTAssertFalse(store.showsWiFiIconForHotspot)
        XCTAssertFalse(store.showsWiFiIconForTemporaryConnection)
        XCTAssertFalse(store.showsWiFiIconForInternetSharing)
        XCTAssertEqual(
            store.connectionIconOptions,
            ConnectionIconOptions(wifiScale: SettingsStore.defaultWifiSymbolScale)
        )
    }

    func testConnectionIconDisplaySettingsPersistAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.showsWiFiIconForEthernet = true
        first.showsWiFiIconForHotspot = true
        first.showsWiFiIconForTemporaryConnection = true
        first.showsWiFiIconForInternetSharing = true

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(second.showsWiFiIconForEthernet)
        XCTAssertTrue(second.showsWiFiIconForHotspot)
        XCTAssertTrue(second.showsWiFiIconForTemporaryConnection)
        XCTAssertTrue(second.showsWiFiIconForInternetSharing)
    }

    func testBluetoothAudioDisplayDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertFalse(store.usesBluetoothAudioVolumeColor)
        // Levels are a display-only read: a surface has to claim them, and the
        // claim only exists while a Bluetooth surface is on screen, so the
        // default is on.
        XCTAssertTrue(store.showsBluetoothBatteryLevels)
        XCTAssertEqual(
            store.bluetoothSymbolScale,
            SettingsStore.defaultBluetoothSymbolScale,
            accuracy: 0.001
        )
        XCTAssertEqual(store.bluetoothAudioIconOptions, .standard)
    }

    func testBluetoothPowerControlDefaultsOnAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(first.showsBluetoothPowerControl)

        first.showsBluetoothPowerControl = false

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.showsBluetoothPowerControl)
    }

    func testListeningModeMasterSwitchDefaultsOnAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        // The real listening-mode master switch must default to on so real
        // AirPods/HUAWEI devices keep working out of the box.
        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(first.showsBluetoothListeningMode)

        first.showsBluetoothListeningMode = false

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.showsBluetoothListeningMode)
        // Previewing stays independent and is off by default.
        XCTAssertFalse(second.previewsBluetoothListeningMode)
    }

    func testListeningModePreviewIsPurgedInReleaseBuild() {
        let suite = makeSuite()
        defer { clear(suite) }
        // Simulate a user who turned the developer preview on while a dev build
        // offered it, including the demo device name/count/language.
        suite.defaults.set(true, forKey: SettingsStore.previewsBluetoothListeningModeDefaultsKey)
        suite.defaults.set("Fake AirPods", forKey: SettingsStore.bluetoothListeningModePreviewDeviceNameDefaultsKey)
        suite.defaults.set(3, forKey: SettingsStore.bluetoothListeningModePreviewDeviceCountDefaultsKey)
        suite.defaults.set("ja", forKey: SettingsStore.bluetoothListeningModePreviewLanguageDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults, isDevelopmentBuild: false)

        // A packaged release never previews...
        XCTAssertFalse(store.previewsBluetoothListeningMode)
        XCTAssertFalse(store.isListeningModePreviewActive)
        // ...and the demo data is gone from memory and from storage.
        XCTAssertEqual(store.bluetoothListeningModePreviewDeviceName, "")
        XCTAssertEqual(store.bluetoothListeningModePreviewDeviceCount, SettingsStore.defaultBluetoothListeningModePreviewDeviceCount)
        XCTAssertEqual(store.bluetoothListeningModePreviewLanguage, "")
        XCTAssertNil(suite.defaults.object(forKey: SettingsStore.previewsBluetoothListeningModeDefaultsKey))
        XCTAssertNil(suite.defaults.object(forKey: SettingsStore.bluetoothListeningModePreviewDeviceNameDefaultsKey))
        XCTAssertNil(suite.defaults.object(forKey: SettingsStore.bluetoothListeningModePreviewDeviceCountDefaultsKey))
        XCTAssertNil(suite.defaults.object(forKey: SettingsStore.bluetoothListeningModePreviewLanguageDefaultsKey))
    }

    func testListeningModePreviewRemainsAvailableInDevelopmentBuild() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(true, forKey: SettingsStore.previewsBluetoothListeningModeDefaultsKey)
        suite.defaults.set("Fake AirPods", forKey: SettingsStore.bluetoothListeningModePreviewDeviceNameDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults, isDevelopmentBuild: true)

        XCTAssertTrue(store.previewsBluetoothListeningMode)
        XCTAssertEqual(store.bluetoothListeningModePreviewDeviceName, "Fake AirPods")
        // The master listening-mode switch defaults to on, so preview is active.
        XCTAssertTrue(store.showsBluetoothListeningMode)
        XCTAssertTrue(store.isListeningModePreviewActive)
    }

    func testListeningModePreviewActiveRequiresMasterSwitch() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults, isDevelopmentBuild: true)
        store.previewsBluetoothListeningMode = true
        store.showsBluetoothListeningMode = false
        XCTAssertFalse(store.isListeningModePreviewActive)
        store.showsBluetoothListeningMode = true
        XCTAssertTrue(store.isListeningModePreviewActive)
    }

    func testBluetoothNetworkIconDeviceDefaultsToTheAudioDevice() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertNil(store.bluetoothNetworkIconDeviceAddress)
        XCTAssertNil(store.bluetoothNetworkIconSymbolName)
        XCTAssertNil(store.bluetoothAudioIconOptions.networkIconSymbolOverride)
    }

    /// Picking a device stores its address for the picker's highlight and the
    /// symbol the icon draws, as one atomic choice; picking the audio device
    /// again clears both.
    func testBluetoothNetworkIconDeviceChoicePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.setBluetoothNetworkIconDevice(address: "aa-bb-cc-dd-ee-ff", symbolName: "keyboard")

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.bluetoothNetworkIconDeviceAddress, "aa-bb-cc-dd-ee-ff")
        XCTAssertEqual(second.bluetoothNetworkIconSymbolName, "keyboard")
        XCTAssertEqual(
            second.bluetoothAudioIconOptions.networkIconSymbolOverride,
            "keyboard"
        )

        second.setBluetoothNetworkIconDevice(address: nil, symbolName: nil)
        XCTAssertNil(second.bluetoothNetworkIconDeviceAddress)
        XCTAssertNil(second.bluetoothNetworkIconSymbolName)
        XCTAssertNil(second.bluetoothAudioIconOptions.networkIconSymbolOverride)
    }

    func testNearbyBluetoothBatteryDefaultsOff() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertFalse(store.showsNearbyBluetoothBatteryDevices)
    }

    func testNearbyBluetoothBatteryChoicePersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(first.showsNearbyBluetoothBatteryDevices)
        first.showsNearbyBluetoothBatteryDevices = true

        XCTAssertTrue(SettingsStore(defaults: suite.defaults).showsNearbyBluetoothBatteryDevices)
    }

    func testMobileBatteryDeviceChoiceDefaultsOffAndIsIndependentOfNearbyOptIn() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.showsMobileDeviceBatteryLevels)
        XCTAssertFalse(store.showsNearbyBluetoothBatteryDevices)
        store.showsNearbyBluetoothBatteryDevices = true
        XCTAssertFalse(store.showsMobileDeviceBatteryLevels)
    }

    func testMobileBatteryDeviceChoicePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(first.showsMobileDeviceBatteryLevels)
        first.showsMobileDeviceBatteryLevels = true

        XCTAssertTrue(SettingsStore(defaults: suite.defaults).showsMobileDeviceBatteryLevels)
    }

    func testLowPowerModeControlDefaultsOff() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertFalse(store.controlsLowPowerMode)
    }

    func testLowPowerModeControlPersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(first.controlsLowPowerMode)
        first.controlsLowPowerMode = true

        XCTAssertTrue(SettingsStore(defaults: suite.defaults).controlsLowPowerMode)
    }

    func testBluetoothAudioDisplaySettingsPersistAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.connectionCenterSource = .bluetoothDevice
        first.prioritizesNetworkErrors = false
        first.bluetoothVolumeColor = .custom(BluetoothVolumeColorSelection.legacyBlue)
        first.showsBluetoothBatteryLevels = true
        first.bluetoothSymbolScale = 1.45

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.connectionCenterSource, .bluetoothDevice)
        XCTAssertFalse(second.prioritizesNetworkErrors)
        XCTAssertTrue(second.usesBluetoothAudioVolumeColor)
        XCTAssertTrue(second.showsBluetoothBatteryLevels)
        XCTAssertEqual(second.bluetoothSymbolScale, 1.45, accuracy: 0.001)
        XCTAssertEqual(
            second.bluetoothVolumeColor,
            .custom(BluetoothVolumeColorSelection.legacyBlue)
        )
        XCTAssertEqual(
            second.bluetoothAudioIconOptions,
            BluetoothAudioIconOptions(
                usesVolumeColor: true,
                symbolScale: 1.45,
                volumeColorRole: .custom(BluetoothVolumeColorSelection.legacyBlue)
            )
        )
    }

    func testBluetoothAudioDisplayFallsBackToDefaultsForNonBooleanStoredValues() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "yes",
            forKey: SettingsStore.usesBluetoothAudioVolumeColorDefaultsKey
        )
        suite.defaults.set(
            "yes",
            forKey: SettingsStore.showsBluetoothBatteryLevelsDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.usesBluetoothAudioVolumeColor)
        XCTAssertTrue(store.showsBluetoothBatteryLevels)
    }

    func testWiFiSymbolScaleDefaultsAndClamping() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.wifiSymbolScaleRange, 1.0...1.8)
        XCTAssertEqual(store.wifiSymbolScale, 1.6, accuracy: 0.001)

        store.wifiSymbolScale = 2.5
        XCTAssertEqual(store.wifiSymbolScale, 1.8, accuracy: 0.001)

        store.wifiSymbolScale = 0.5
        XCTAssertEqual(store.wifiSymbolScale, 1.0, accuracy: 0.001)
    }

    func testWiFiAndBluetoothSymbolScaleShareTheSameDefaultsAndRange() {
        XCTAssertEqual(
            SettingsStore.wifiSymbolScaleRange,
            SettingsStore.bluetoothSymbolScaleRange
        )
        XCTAssertEqual(
            SettingsStore.defaultWifiSymbolScale,
            SettingsStore.defaultBluetoothSymbolScale,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SettingsStore.statusCenterSymbolScaleRange,
            SettingsStore.wifiSymbolScaleRange
        )
        XCTAssertEqual(
            SettingsStore.defaultStatusCenterSymbolScale,
            SettingsStore.defaultWifiSymbolScale,
            accuracy: 0.001
        )
    }

    func testWiFiSymbolScalePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.wifiSymbolScale = 1.45

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.wifiSymbolScale, 1.45, accuracy: 0.001)
        XCTAssertEqual(second.connectionIconOptions.wifiScale, 1.45, accuracy: 0.001)
    }

    func testBluetoothSymbolScaleDefaultsAndClamping() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.bluetoothSymbolScaleRange, 1.0...1.8)
        XCTAssertEqual(store.bluetoothSymbolScale, 1.6, accuracy: 0.001)

        store.bluetoothSymbolScale = 2.5
        XCTAssertEqual(store.bluetoothSymbolScale, 1.8, accuracy: 0.001)

        store.bluetoothSymbolScale = 0.5
        XCTAssertEqual(store.bluetoothSymbolScale, 1.0, accuracy: 0.001)
    }

    func testBluetoothSymbolScalePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.bluetoothSymbolScale = 1.45

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.bluetoothSymbolScale, 1.45, accuracy: 0.001)
        XCTAssertEqual(second.bluetoothAudioIconOptions.symbolScale, 1.45, accuracy: 0.001)
    }

    func testVolumeDisplayStyleDefaultsAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(first.volumeDisplayStyle, .dots)
        XCTAssertEqual(first.volumeIconOptions.displayStyle, .dots)

        first.volumeDisplayStyle = .arc

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.volumeDisplayStyle, .arc)
        XCTAssertEqual(second.volumeIconOptions.displayStyle, .arc)
    }

    func testBatteryCriticalThresholdIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.batteryCriticalThreshold = 140
        XCTAssertEqual(store.batteryCriticalThreshold, 100, accuracy: 0.001)

        store.batteryCriticalThreshold = -5
        XCTAssertEqual(store.batteryCriticalThreshold, 0, accuracy: 0.001)
    }

    func testBatterySymbolSizeIsEnabledWhenEitherSymbolIsVisible() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.batteryOnBatteryMarker = .percentage
        store.batteryChargingMarker = .hidden
        store.batteryConnectedMarker = .hidden
        store.batteryNoBatteryMarker = .hidden
        XCTAssertTrue(store.isBatterySymbolSizeEnabled)

        store.batteryOnBatteryMarker = .hidden
        store.batteryChargingMarker = .bolt
        XCTAssertTrue(store.isBatterySymbolSizeEnabled)

        store.batteryChargingMarker = .hidden
        XCTAssertFalse(store.isBatterySymbolSizeEnabled)
    }

    func testBatterySymbolScaleIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.batterySymbolScale = 4
        XCTAssertEqual(store.batterySymbolScale, 1.2, accuracy: 0.001)

        store.batterySymbolScale = 0.5
        XCTAssertEqual(store.batterySymbolScale, 0.9, accuracy: 0.001)
    }

    func testStoredBatterySymbolScaleIsClampedOnLoad() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(4, forKey: SettingsStore.batterySymbolScaleDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.batterySymbolScale, 1.2, accuracy: 0.001)
    }

    func testStoredBatteryCriticalThresholdIsClampedOnLoad() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(150, forKey: SettingsStore.batteryCriticalThresholdDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.batteryCriticalThreshold, 100, accuracy: 0.001)
    }

    /// Issue #105. The default keeps the raw percentage, so an existing install
    /// draws exactly the ring it drew before this setting existed.
    func testBatteryFullThresholdDefaultsToRawPercentage() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.batteryFullThreshold, 100, accuracy: 0.001)
        XCTAssertEqual(store.batteryIconOptions.fullThreshold, 100)
    }

    func testBatteryFullThresholdIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.batteryFullThreshold = 140
        XCTAssertEqual(store.batteryFullThreshold, 100, accuracy: 0.001)

        store.batteryFullThreshold = 10
        XCTAssertEqual(store.batteryFullThreshold, 50, accuracy: 0.001)

        store.batteryFullThreshold = 10
        store.batteryFullThreshold = .nan
        XCTAssertEqual(
            store.batteryFullThreshold,
            SettingsStore.defaultBatteryFullThreshold,
            accuracy: 0.001
        )
    }

    func testBatteryFullThresholdReachesTheIconOptions() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.batteryFullThreshold = 80

        XCTAssertEqual(store.batteryIconOptions.fullThreshold, 80)
    }

    func testChargeToFullCancelIsOptInAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(store.enablesChargeToFullCancel)

        store.enablesChargeToFullCancel = true

        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(reopened.enablesChargeToFullCancel)
    }

    func testChargeToFullRestoreLimitDefaultsToTheSystemLimit() {
        let store = SettingsStore(
            defaults: makeSuite().defaults,
            systemChargeLimit: { 90 }
        )

        XCTAssertEqual(store.chargeToFullRestoreLimit, 90, accuracy: 0.001)
    }

    func testChargeToFullRestoreLimitDefaultsToNinetyFiveWithoutASystemLimit() {
        let store = SettingsStore(
            defaults: makeSuite().defaults,
            systemChargeLimit: { nil }
        )

        XCTAssertEqual(store.chargeToFullRestoreLimit, 95, accuracy: 0.001)
    }

    func testInitialRestoreLimitSurvivesMissingSystemPolicy() {
        let suite = makeSuite()
        defer { clear(suite) }
        let first = SettingsStore(defaults: suite.defaults, systemChargeLimit: { 80 })
        XCTAssertEqual(first.chargeToFullRestoreLimit, 80, accuracy: 0.001)

        let second = SettingsStore(defaults: suite.defaults, systemChargeLimit: { nil })

        XCTAssertEqual(second.chargeToFullRestoreLimit, 80, accuracy: 0.001)
    }

    func testLegacyUnlimitedRestoreLimitMigratesToTheSystemLimit() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            100,
            forKey: SettingsStore.chargeToFullRestoreLimitDefaultsKey
        )

        let migrated = SettingsStore(
            defaults: suite.defaults,
            systemChargeLimit: { 80 }
        )

        XCTAssertEqual(migrated.chargeToFullRestoreLimit, 80, accuracy: 0.001)
        XCTAssertEqual(
            suite.defaults.double(
                forKey: SettingsStore.chargeToFullRestoreLimitDefaultsKey
            ),
            80,
            accuracy: 0.001
        )
    }

    func testStoredChargeToFullRestoreLimitWinsOverTheSystemValue() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            85,
            forKey: SettingsStore.chargeToFullRestoreLimitDefaultsKey
        )

        let store = SettingsStore(
            defaults: suite.defaults,
            systemChargeLimit: { 80 }
        )

        XCTAssertEqual(store.chargeToFullRestoreLimit, 85, accuracy: 0.001)
    }

    func testChargeToFullRestoreLimitIsClampedSnappedAndPersisted() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(
            defaults: suite.defaults,
            systemChargeLimit: { nil }
        )

        store.chargeToFullRestoreLimit = 140
        XCTAssertEqual(store.chargeToFullRestoreLimit, 95, accuracy: 0.001)

        store.chargeToFullRestoreLimit = 10
        XCTAssertEqual(store.chargeToFullRestoreLimit, 80, accuracy: 0.001)

        store.chargeToFullRestoreLimit = 87
        XCTAssertEqual(store.chargeToFullRestoreLimit, 85, accuracy: 0.001)
        XCTAssertEqual(
            suite.defaults.double(
                forKey: SettingsStore.chargeToFullRestoreLimitDefaultsKey
            ),
            85,
            accuracy: 0.001
        )
    }

    func testApplySystemChargeToFullRestoreLimitFillsTheSliderOnce() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let url = try makeChargeLimitPlist(limit: 85)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(
            defaults: suite.defaults,
            systemChargeLimit: { nil }
        )
        store.chargeLimitURLForTesting = url

        store.applySystemChargeToFullRestoreLimit()
        XCTAssertEqual(store.chargeToFullRestoreLimit, 85, accuracy: 0.001)

        store.chargeToFullRestoreLimit = 95
        XCTAssertEqual(
            suite.defaults.double(
                forKey: SettingsStore.chargeToFullRestoreLimitDefaultsKey
            ),
            95,
            accuracy: 0.001
        )
    }

    func testStoredBatteryFullThresholdIsClampedOnLoadAndPersisted() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(150, forKey: SettingsStore.batteryFullThresholdDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.batteryFullThreshold, 100, accuracy: 0.001)

        store.batteryFullThreshold = 85
        XCTAssertEqual(
            suite.defaults.double(forKey: SettingsStore.batteryFullThresholdDefaultsKey),
            85,
            accuracy: 0.001
        )

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reloaded.batteryFullThreshold, 85, accuracy: 0.001)
        XCTAssertEqual(reloaded.batteryIconOptions.fullThreshold, 85)
    }

    /// Issue #105, use-the-system-value path. The macOS charge limit lives in a
    /// private plist no public API exposes, so the test records one instead of
    /// depending on what this particular Mac happens to be set to.
    func testUsingTheSystemValueFillsTheSliderIn() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let url = try makeChargeLimitPlist(limit: 80)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(defaults: suite.defaults)
        store.chargeLimitURLForTesting = url
        store.batteryFullThreshold = 100

        store.applySystemChargeLimit()

        XCTAssertEqual(store.batteryFullThreshold, 80, accuracy: 0.001)
        XCTAssertEqual(store.batteryIconOptions.fullThreshold, 80)
        XCTAssertFalse(store.batteryFullThresholdReadFailed)
    }

    /// The value is a one-shot fill, not a mode: the slider keeps working
    /// afterwards and nothing re-reads the plist behind the user's back.
    func testTheSliderStaysEditableAfterUsingTheSystemValue() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let url = try makeChargeLimitPlist(limit: 80)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(defaults: suite.defaults)
        store.chargeLimitURLForTesting = url
        store.applySystemChargeLimit()
        XCTAssertEqual(store.batteryFullThreshold, 80, accuracy: 0.001)

        store.batteryFullThreshold = 90

        XCTAssertEqual(store.batteryFullThreshold, 90, accuracy: 0.001)
        XCTAssertEqual(
            suite.defaults.double(forKey: SettingsStore.batteryFullThresholdDefaultsKey),
            90,
            accuracy: 0.001
        )
    }

    /// A plist the reader cannot parse must leave the level where it was, so a
    /// press that reads nothing is a no-op rather than a reset.
    func testUnreadableChargeLimitKeepsTheManualLevel() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("plist")
        try Data("not a plist".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(defaults: suite.defaults)
        store.chargeLimitURLForTesting = url
        store.batteryFullThreshold = 75

        store.applySystemChargeLimit()

        XCTAssertEqual(store.batteryFullThreshold, 75, accuracy: 0.001)
        XCTAssertFalse(store.canReadSystemChargeLimit)
        XCTAssertTrue(
            store.batteryFullThresholdReadFailed,
            "A failed press is what surfaces the note."
        )

        // Taking manual control clears the note.
        store.batteryFullThreshold = 70
        XCTAssertFalse(store.batteryFullThresholdReadFailed)
    }

    func testSystemValueIsReportedUnavailableWhenNoLimitIsStored() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["bootSessionUUID": UUID().uuidString],
            format: .binary,
            options: 0
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("plist")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = SettingsStore(defaults: suite.defaults)
        store.chargeLimitURLForTesting = url

        XCTAssertFalse(store.canReadSystemChargeLimit)
    }

    /// Builds the same shape the live plist has: a binary plist whose
    /// `policies` entry is an `NSKeyedArchiver` array of `ChargeCtrlPolicy`.
    private func makeChargeLimitPlist(limit: Int, reason: String = "manualChargeLimit") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("plist")
        let policy = ChargeCtrlPolicyPlaceholder(limit: limit, reason: reason)
        let policies = try NSKeyedArchiver.archivedData(
            withRootObject: [policy],
            requiringSecureCoding: false
        )
        let body: [String: Any] = ["bootSessionUUID": UUID().uuidString, "policies": policies]
        let data = try PropertyListSerialization.data(
            fromPropertyList: body,
            format: .binary,
            options: 0
        )
        try data.write(to: url)
        return url
    }

    func testIconSizeAboveRangeIsClampedToUpperBound() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.iconSize = 120

        XCTAssertEqual(store.iconSize, 36, accuracy: 0.001)
    }

    func testIconSizeBelowRangeIsClampedToLowerBound() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.iconSize = 3

        XCTAssertEqual(store.iconSize, 16, accuracy: 0.001)
    }

    func testIconSizePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        SettingsStore(defaults: suite.defaults).iconSize = 22

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).iconSize, 22, accuracy: 0.001)
    }

    func testStoredValueOutsideRangeIsClampedOnLoad() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(120, forKey: SettingsStore.iconSizeDefaultsKey)

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).iconSize, 36, accuracy: 0.001)
    }

    func testStoredNonNumericValueFallsBackToDefault() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set("huge", forKey: SettingsStore.iconSizeDefaultsKey)

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).iconSize, 24, accuracy: 0.001)
    }

    func testClampHelperRejectsNonFiniteValues() {
        XCTAssertEqual(SettingsStore.clampedIconSize(.nan), 24, accuracy: 0.001)
        XCTAssertEqual(SettingsStore.clampedIconSize(.infinity), 24, accuracy: 0.001)
        XCTAssertEqual(SettingsStore.clampedIconSize(-.infinity), 24, accuracy: 0.001)
        XCTAssertEqual(SettingsStore.clampedBatterySymbolScale(.nan), 1, accuracy: 0.001)
        XCTAssertEqual(SettingsStore.clampedBatterySymbolScale(.infinity), 1, accuracy: 0.001)
        XCTAssertEqual(
            SettingsStore.clampedBluetoothSymbolScale(.nan),
            SettingsStore.defaultBluetoothSymbolScale,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SettingsStore.clampedBluetoothSymbolScale(.infinity),
            SettingsStore.defaultBluetoothSymbolScale,
            accuracy: 0.001
        )
    }

    func testIconSizeChangeNotifiesSubscribers() {
        let store = SettingsStore(defaults: makeSuite().defaults)
        var received: [Double] = []
        let cancellable = store.$iconSize.sink { received.append($0) }

        store.iconSize = 21

        withExtendedLifetime(cancellable) {
            XCTAssertEqual(received, [24, 21])
        }
    }

    func testOutputDeviceDisplayDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.outputDeviceLimitRange, 1...20)
        XCTAssertEqual(store.maxVisibleOutputDevices, 5)
        XCTAssertFalse(store.alwaysShowsAllOutputDevices)
        XCTAssertEqual(store.visibleOutputDeviceLimit, 5)
    }

    func testOutputDeviceDisplaySettingsPersist() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.maxVisibleOutputDevices = 8
        first.alwaysShowsAllOutputDevices = true

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.maxVisibleOutputDevices, 8)
        XCTAssertTrue(second.alwaysShowsAllOutputDevices)
        XCTAssertNil(second.visibleOutputDeviceLimit)
    }

    func testMaxVisibleOutputDevicesIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.maxVisibleOutputDevices = 50
        XCTAssertEqual(store.maxVisibleOutputDevices, 20)

        store.maxVisibleOutputDevices = 0
        XCTAssertEqual(store.maxVisibleOutputDevices, 1)
    }

    func testInputDeviceDisplayDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.inputDeviceLimitRange, 1...20)
        XCTAssertEqual(store.maxVisibleInputDevices, 5)
        XCTAssertFalse(store.alwaysShowsAllInputDevices)
        XCTAssertEqual(store.visibleInputDeviceLimit, 5)
        XCTAssertEqual(store.inputDeviceListPreferences.visibleLimit, 5)
    }

    func testInputDeviceDisplaySettingsPersistIndependentlyOfOutput() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.maxVisibleInputDevices = 3
        first.alwaysShowsAllInputDevices = true

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.maxVisibleInputDevices, 3)
        XCTAssertTrue(second.alwaysShowsAllInputDevices)
        XCTAssertNil(second.visibleInputDeviceLimit)
        XCTAssertNil(second.inputDeviceListPreferences.visibleLimit)
        XCTAssertEqual(second.maxVisibleOutputDevices, 5)
        XCTAssertFalse(second.alwaysShowsAllOutputDevices)
    }

    func testMaxVisibleInputDevicesIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.maxVisibleInputDevices = 50
        XCTAssertEqual(store.maxVisibleInputDevices, 20)

        store.maxVisibleInputDevices = 0
        XCTAssertEqual(store.maxVisibleInputDevices, 1)
    }

    func testBluetoothDeviceListDefaults() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(SettingsStore.bluetoothDeviceLimitRange, 1...20)
        XCTAssertTrue(store.showsBluetoothDeviceList)
        XCTAssertEqual(store.maxVisibleBluetoothDevices, 5)
        XCTAssertEqual(store.bluetoothDeviceOrder, [])
        XCTAssertEqual(
            store.bluetoothDeviceListOptions,
            BluetoothDeviceListOptions(
                showsList: true,
                maxVisibleDevices: 5,
                order: [],
                hidesGhostDevices: true,
                hiddenDeviceAddresses: []
            )
        )
    }

    func testBluetoothDeviceListSettingsPersist() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.showsBluetoothDeviceList = false
        first.maxVisibleBluetoothDevices = 8

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.showsBluetoothDeviceList)
        XCTAssertEqual(second.maxVisibleBluetoothDevices, 8)
    }

    func testMaxVisibleBluetoothDevicesIsClamped() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        store.maxVisibleBluetoothDevices = 50
        XCTAssertEqual(store.maxVisibleBluetoothDevices, 20)

        store.maxVisibleBluetoothDevices = 0
        XCTAssertEqual(store.maxVisibleBluetoothDevices, 1)
    }

    func testMovingBluetoothDevicesPersistsNormalizedAddressOrder() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeBluetoothDevice(address: "AC:90:85:C2:9C:1F", name: "AirPods"),
            makeBluetoothDevice(address: "D3:6D:6C:40:A3:2E", name: "MX Keys"),
            makeBluetoothDevice(address: "AA:BB:CC:DD:EE:FF", name: "Mouse")
        ]
        let store = SettingsStore(defaults: suite.defaults)

        store.moveBluetoothDevices(fromOffsets: IndexSet(integer: 2), toOffset: 0, in: devices)

        XCTAssertEqual(
            store.bluetoothDeviceOrder,
            ["AABBCCDDEEFF", "AC9085C29C1F", "D36D6C40A32E"]
        )
        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults).bluetoothDeviceOrder,
            ["AABBCCDDEEFF", "AC9085C29C1F", "D36D6C40A32E"]
        )
    }

    func testManuallyHiddenBluetoothDevicesPersistAndNormalize() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        store.setBluetoothDeviceHidden("AC:90:85:C2:9C:1F", hidden: true)
        XCTAssertEqual(store.hiddenBluetoothDeviceAddresses, ["AC9085C29C1F"])

        // A second store reading the same suite sees the hide and feeds it into
        // the derived panel options.
        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.hiddenBluetoothDeviceAddresses, ["AC9085C29C1F"])
        XCTAssertTrue(
            reopened.bluetoothDeviceListOptions.hiddenDeviceAddresses.contains("AC9085C29C1F")
        )

        store.setBluetoothDeviceHidden("AC:90:85:C2:9C:1F", hidden: false)
        XCTAssertFalse(store.hiddenBluetoothDeviceAddresses.contains("AC9085C29C1F"))
        XCTAssertEqual(SettingsStore(defaults: suite.defaults).hiddenBluetoothDeviceAddresses, [])
    }

    func testHidesGhostBluetoothDevicesTogglesAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(store.hidesGhostBluetoothDevices)

        store.hidesGhostBluetoothDevices = false
        XCTAssertFalse(store.hidesGhostBluetoothDevices)
        XCTAssertFalse(
            SettingsStore(defaults: suite.defaults).bluetoothDeviceListOptions.hidesGhostDevices
        )
    }

    func testRevealedGhostBluetoothDevicesPersistAndNormalize() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        store.setBluetoothGhostRevealed("AC:90:85:C2:9C:1F", revealed: true)
        XCTAssertEqual(store.revealedGhostBluetoothDeviceAddresses, ["AC9085C29C1F"])

        // A second store reading the same suite sees the reveal and feeds it into
        // the derived panel options, overriding the default ghost filter.
        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reopened.revealedGhostBluetoothDeviceAddresses, ["AC9085C29C1F"])
        XCTAssertTrue(
            reopened.bluetoothDeviceListOptions.revealedGhostDeviceAddresses.contains("AC9085C29C1F")
        )

        store.setBluetoothGhostRevealed("AC:90:85:C2:9C:1F", revealed: false)
        XCTAssertFalse(store.revealedGhostBluetoothDeviceAddresses.contains("AC9085C29C1F"))
        XCTAssertEqual(SettingsStore(defaults: suite.defaults).revealedGhostBluetoothDeviceAddresses, [])
    }

    func testMovingBluetoothDevicesIgnoresOutOfRangeOffsets() {
        let store = SettingsStore(defaults: makeSuite().defaults)
        let devices = [makeBluetoothDevice(address: "AC:90:85:C2:9C:1F", name: "AirPods")]

        store.moveBluetoothDevices(fromOffsets: IndexSet(integer: 5), toOffset: 0, in: devices)
        XCTAssertEqual(store.bluetoothDeviceOrder, [])

        store.moveBluetoothDevices(fromOffsets: IndexSet(), toOffset: 0, in: devices)
        XCTAssertEqual(store.bluetoothDeviceOrder, [])
    }

    /// A destination past the last slot is rejected outright rather than
    /// clamped, so a move SwiftUI could never produce cannot rewrite the order.
    /// The valid destination at the end (`devices.count`) still goes through.
    func testMovingBluetoothDevicesIgnoresAnOutOfRangeDestination() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeBluetoothDevice(address: "AC:90:85:C2:9C:1F", name: "AirPods"),
            makeBluetoothDevice(address: "D3:6D:6C:40:A3:2E", name: "MX Keys")
        ]
        let store = SettingsStore(defaults: suite.defaults)

        store.moveBluetoothDevices(fromOffsets: IndexSet(integer: 0), toOffset: 3, in: devices)
        XCTAssertEqual(store.bluetoothDeviceOrder, [], "an out-of-range destination must be ignored")

        store.moveBluetoothDevices(fromOffsets: IndexSet(integer: 0), toOffset: 2, in: devices)
        XCTAssertEqual(
            store.bluetoothDeviceOrder,
            ["D36D6C40A32E", "AC9085C29C1F"],
            "the destination at the end of the list is in range and must move the device"
        )
    }

    func testMovingOutputDevicesPersistsCustomOrder() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeOutputDevice(id: 1, uid: "device-a"),
            makeOutputDevice(id: 2, uid: "device-b"),
            makeOutputDevice(id: 3, uid: "device-c")
        ]
        let store = SettingsStore(defaults: suite.defaults)

        store.moveOutputDevices(
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0,
            in: devices
        )

        XCTAssertEqual(store.outputDeviceOrder, ["device-c", "device-a", "device-b"])
        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults)
                .orderedOutputDevices(devices)
                .compactMap(\.uid),
            ["device-c", "device-a", "device-b"]
        )
    }

    func testUnlistedOutputDevicesAreAppendedAfterCustomOrder() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeOutputDevice(id: 1, uid: "device-a"),
            makeOutputDevice(id: 2, uid: "device-b")
        ]
        let store = SettingsStore(defaults: suite.defaults)
        store.moveOutputDevices(
            fromOffsets: IndexSet(integer: 1),
            toOffset: 0,
            in: devices
        )

        let updatedDevices = devices + [
            makeOutputDevice(id: 3, uid: "device-c")
        ]

        XCTAssertEqual(
            store.orderedOutputDevices(updatedDevices).compactMap(\.uid),
            ["device-b", "device-a", "device-c"]
        )
    }

    func testHidingAnOutputDeviceKeepsTheSavedOrderAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeOutputDevice(id: 1, uid: "device-a"),
            makeOutputDevice(id: 2, uid: "device-b"),
            makeOutputDevice(id: 3, uid: "device-c")
        ]
        let store = SettingsStore(defaults: suite.defaults)
        store.moveOutputDevices(fromOffsets: IndexSet(integer: 2), toOffset: 0, in: devices)
        XCTAssertEqual(store.outputDeviceOrder, ["device-c", "device-a", "device-b"])

        store.setOutputDeviceHidden("device-a", hidden: true)

        XCTAssertEqual(store.hiddenOutputDeviceUIDs, ["device-a"])
        XCTAssertEqual(
            store.outputDeviceOrder,
            ["device-c", "device-a", "device-b"],
            "hiding a device never changes the saved order"
        )
        XCTAssertEqual(
            store.outputDeviceListPreferences,
            AudioOutputListPreferences(
                order: ["device-c", "device-a", "device-b"],
                hiddenUIDs: ["device-a"],
                visibleLimit: store.visibleOutputDeviceLimit
            )
        )

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reloaded.hiddenOutputDeviceUIDs, ["device-a"])
        XCTAssertEqual(
            reloaded.orderedOutputDevices(devices).compactMap(\.uid),
            ["device-c", "device-a", "device-b"],
            "a hidden device keeps its place in the Settings order list"
        )
    }

    func testHiddenBrightnessDisplaysPersistAndToggleBack() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(store.hiddenBrightnessDisplayIDs.isEmpty)

        store.setBrightnessDisplayHidden("display-a", hidden: true)
        store.setBrightnessDisplayHidden("display-b", hidden: true)
        XCTAssertEqual(store.hiddenBrightnessDisplayIDs, ["display-a", "display-b"])

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            reloaded.hiddenBrightnessDisplayIDs,
            ["display-a", "display-b"],
            "the hidden set survives a relaunch, including temporarily absent displays"
        )

        reloaded.setBrightnessDisplayHidden("display-a", hidden: false)
        XCTAssertEqual(reloaded.hiddenBrightnessDisplayIDs, ["display-b"])
    }

    func testHidingAnUnknownBrightnessDisplayIsANoOp() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        store.setBrightnessDisplayHidden("   ", hidden: true)
        XCTAssertTrue(store.hiddenBrightnessDisplayIDs.isEmpty)
    }

    func testShowingAHiddenOutputDeviceAgainKeepsItsPlace() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            makeOutputDevice(id: 1, uid: "device-a"),
            makeOutputDevice(id: 2, uid: "device-b"),
            makeOutputDevice(id: 3, uid: "device-c")
        ]
        let store = SettingsStore(defaults: suite.defaults)
        store.setOutputDeviceHidden("device-a", hidden: true)
        store.setOutputDeviceHidden("device-b", hidden: true)
        XCTAssertEqual(
            store.orderedOutputDevices(devices).compactMap(\.uid),
            ["device-a", "device-b", "device-c"],
            "hiding never reorders the list"
        )

        store.setOutputDeviceHidden("device-a", hidden: false)

        XCTAssertEqual(store.hiddenOutputDeviceUIDs, ["device-b"])
        XCTAssertEqual(
            store.orderedOutputDevices(devices).compactMap(\.uid),
            ["device-a", "device-b", "device-c"]
        )
    }

    func testRearrangingOutputDevicesKeepsTheSlotOfAnAbsentDevice() {
        let suite = makeSuite()
        defer { clear(suite) }

        let speakers = makeOutputDevice(id: 1, uid: "speakers")
        let airPods = makeOutputDevice(id: 2, uid: "airpods")
        let display = makeOutputDevice(id: 3, uid: "display")
        let interface = makeOutputDevice(id: 4, uid: "interface")
        let store = SettingsStore(defaults: suite.defaults)
        store.moveOutputDevices(
            fromOffsets: IndexSet(integer: 1),
            toOffset: 0,
            in: [speakers, airPods, display, interface]
        )
        XCTAssertEqual(store.outputDeviceOrder, ["airpods", "speakers", "display", "interface"])

        // AirPods are disconnected while the remaining devices are rearranged.
        store.moveOutputDevices(
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0,
            in: store.orderedOutputDevices([speakers, display, interface])
        )

        XCTAssertEqual(store.outputDeviceOrder, ["airpods", "interface", "speakers", "display"])
        XCTAssertEqual(
            store.orderedOutputDevices([speakers, airPods, display, interface]).compactMap(\.uid),
            ["airpods", "interface", "speakers", "display"]
        )
    }

    func testMergedDeviceOrderPlacesAbsentDevicesAfterTheirPreviousNeighbor() {
        XCTAssertEqual(
            SettingsStore.mergedDeviceOrder(["a", "c", "b"], previous: ["a", "gone", "b", "c"]),
            ["a", "gone", "c", "b"]
        )
        XCTAssertEqual(
            SettingsStore.mergedDeviceOrder(["b"], previous: ["gone-1", "gone-2", "b"]),
            ["gone-1", "gone-2", "b"]
        )
        XCTAssertEqual(SettingsStore.mergedDeviceOrder(["a", "b"], previous: []), ["a", "b"])
    }

    func testInputDeviceOrderAndHiddenDevicesPersist() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            AudioInputDevice(id: 1, uid: "built-in", name: "Built-in"),
            AudioInputDevice(id: 2, uid: "airpods", name: "AirPods"),
            AudioInputDevice(id: 3, uid: "usb", name: "USB")
        ]
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.inputDeviceListPreferences, .default)

        store.moveInputDevices(fromOffsets: IndexSet(integer: 2), toOffset: 0, in: devices)
        XCTAssertEqual(store.inputDeviceOrder, ["usb", "built-in", "airpods"])

        store.setInputDeviceHidden("usb", hidden: true)
        XCTAssertEqual(
            store.inputDeviceOrder,
            ["usb", "built-in", "airpods"],
            "hiding an input keeps the saved order"
        )
        XCTAssertEqual(store.hiddenInputDeviceUIDs, ["usb"])

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            reloaded.inputDeviceListPreferences,
            AudioInputListPreferences(order: ["usb", "built-in", "airpods"], hiddenUIDs: ["usb"])
        )

        reloaded.setInputDeviceHidden("usb", hidden: false)
        XCTAssertEqual(reloaded.hiddenInputDeviceUIDs, [])

        let listed = AudioInputPresentation.ordered(
            devices,
            currentID: AudioDeviceID(1),
            order: reloaded.inputDeviceOrder,
            locale: Locale(identifier: "en_US"),
            unknownName: "Unknown"
        )
        XCTAssertEqual(listed.compactMap(\.uid), ["usb", "built-in", "airpods"])
    }

    func testInputDeviceMovesIgnoreOutOfRangeOffsets() {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            AudioInputDevice(id: 1, uid: "a", name: "A"),
            AudioInputDevice(id: 2, uid: "b", name: "B")
        ]
        let store = SettingsStore(defaults: suite.defaults)

        store.moveInputDevices(fromOffsets: IndexSet(integer: 0), toOffset: 3, in: devices)
        store.moveInputDevices(fromOffsets: IndexSet(integer: 5), toOffset: 0, in: devices)

        XCTAssertEqual(store.inputDeviceOrder, [])
    }

    func testPopupSectionOrderDefaultsToBrightnessBelowAudioInput() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(
            store.popupSectionOrder,
            [.hardwareMonitor, .battery, .quickActions, .network, .vpn, .bluetooth, .volume, .audioInput, .brightness, .inputSource]
        )
    }

    func testPopupPanelScrollDefaultsOffWithSystemDirectionAndNaturalScrollingOff() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.popupPanelScrollAdjustsVolume)
        XCTAssertEqual(store.popupVolumeScrollDirection, .up)
        XCTAssertFalse(store.popupVolumeNaturalScrolling)
    }

    func testPopupPanelScrollWheelSliderAdjustmentDefaultsOnAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(first.popupPanelScrollWheelAdjustsSliders)

        first.popupPanelScrollWheelAdjustsSliders = false

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.popupPanelScrollWheelAdjustsSliders)
    }

    func testPopupPanelScrollChoicePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.popupPanelScrollAdjustsVolume = true
        first.popupVolumeScrollDirection = .down
        first.popupVolumeNaturalScrolling = true

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(second.popupPanelScrollAdjustsVolume)
        XCTAssertEqual(second.popupVolumeScrollDirection, .down)
        XCTAssertTrue(second.popupVolumeNaturalScrolling)
    }

    func testLegacyPopupScrollMasterOffMigratesToOff() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(false, forKey: SettingsStore.legacyPopupScrollAdjustsVolumeDefaultsKey)

        XCTAssertFalse(SettingsStore(defaults: suite.defaults).popupPanelScrollAdjustsVolume)
    }

    func testLegacySliderOnlyScopeMigratesToOff() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(true, forKey: SettingsStore.legacyPopupScrollAdjustsVolumeDefaultsKey)
        suite.defaults.set("volumeControl", forKey: SettingsStore.legacyPopupVolumeScrollScopeDefaultsKey)

        XCTAssertFalse(SettingsStore(defaults: suite.defaults).popupPanelScrollAdjustsVolume)
    }

    func testLegacyPanelScopeMigratesToOn() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(true, forKey: SettingsStore.legacyPopupScrollAdjustsVolumeDefaultsKey)
        suite.defaults.set("panel", forKey: SettingsStore.legacyPopupVolumeScrollScopeDefaultsKey)

        XCTAssertTrue(SettingsStore(defaults: suite.defaults).popupPanelScrollAdjustsVolume)
    }

    func testStoredPanelScrollValueWinsOverLegacyKeys() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(true, forKey: SettingsStore.legacyPopupScrollAdjustsVolumeDefaultsKey)
        suite.defaults.set("panel", forKey: SettingsStore.legacyPopupVolumeScrollScopeDefaultsKey)
        suite.defaults.set(false, forKey: SettingsStore.popupPanelScrollAdjustsVolumeDefaultsKey)

        XCTAssertFalse(SettingsStore(defaults: suite.defaults).popupPanelScrollAdjustsVolume)
    }

    func testUntouchedExistingInstallResolvesPanelScrollOn() {
        XCTAssertTrue(
            SettingsStore.resolvedPanelScrollAdjustsVolume(
                storedValue: nil,
                legacyMaster: nil,
                legacyScopeRaw: nil,
                hasExistingInstallation: true
            )
        )
        XCTAssertFalse(
            SettingsStore.resolvedPanelScrollAdjustsVolume(
                storedValue: nil,
                legacyMaster: nil,
                legacyScopeRaw: nil,
                hasExistingInstallation: false
            )
        )
    }

    func testPopupVolumeScrollFeedbackFollowsTheSystemSwitchUntilToggled() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)

        // No stored override: the value tracks the system switch.
        XCTAssertEqual(
            store.popupVolumeScrollFeedback,
            SystemVolumeFeedbackPreference.isEnabled(in: suite.defaults)
        )
    }

    func testPopupVolumeScrollFeedbackOverrideWinsAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.setPopupVolumeScrollFeedbackOverride(false)
        XCTAssertFalse(first.popupVolumeScrollFeedback)

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.popupVolumeScrollFeedbackOverride, false)
        XCTAssertFalse(second.popupVolumeScrollFeedback)

        second.setPopupVolumeScrollFeedbackOverride(true)
        XCTAssertTrue(second.popupVolumeScrollFeedback)
    }

    func testPopupVolumeScrollFeedbackNonBooleanStoredValueFallsBackToSystem() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set("yes", forKey: SettingsStore.popupVolumeScrollFeedbackDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertNil(store.popupVolumeScrollFeedbackOverride)
        XCTAssertEqual(
            store.popupVolumeScrollFeedback,
            SystemVolumeFeedbackPreference.isEnabled(in: suite.defaults)
        )
    }

    func testPopupVolumeNaturalScrollingFallsBackToOffForNonBooleanStoredValue() {        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "yes",
            forKey: SettingsStore.popupVolumeNaturalScrollingDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.popupVolumeNaturalScrolling)
    }

    func testUnknownStoredPopupVolumeScrollDirectionFallsBackToDefault() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "sideways",
            forKey: SettingsStore.popupVolumeScrollDirectionDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.popupVolumeScrollDirection, .up)
        XCTAssertFalse(store.popupVolumeNaturalScrolling)
    }

    func testPopupVolumeScrollDirectionOptionsExposeStableChoices() {
        XCTAssertEqual(PopupVolumeScrollDirection.allCases, [.up, .down])
        XCTAssertEqual(PopupVolumeScrollDirection.up.id, .up)
        XCTAssertTrue(PopupVolumeScrollDirection.up.increasesWithScrollUp)
        XCTAssertFalse(PopupVolumeScrollDirection.down.increasesWithScrollUp)
    }

    func testInputSectionAppendsToOldOrderButDefaultsOff() {
        let freshSuite = makeSuite()
        defer { clear(freshSuite) }
        XCTAssertFalse(
            SettingsStore(defaults: freshSuite.defaults).enabledPopupSections.contains(.audioInput)
        )

        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            ["volume", "battery"],
            forKey: SettingsStore.popupSectionOrderDefaultsKey
        )
        suite.defaults.set(
            ["volume", "battery"],
            forKey: SettingsStore.enabledPopupSectionsDefaultsKey
        )
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            store.popupSectionOrder,
            [.volume, .battery, .hardwareMonitor, .quickActions, .network, .vpn, .bluetooth, .audioInput, .brightness, .inputSource]
        )
        XCTAssertFalse(store.enabledPopupSections.contains(.audioInput))
        store.setPopupSection(.audioInput, enabled: true)
        XCTAssertTrue(
            SettingsStore(defaults: suite.defaults).visiblePopupSections.contains(.audioInput)
        )
    }

    func testHardwareMonitorDefaultsOffAndMigrationPersistsWithoutChangingUserChoices() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            ["inputSource", "volume", "unknown", "volume", "battery"],
            forKey: SettingsStore.popupSectionOrderDefaultsKey
        )
        suite.defaults.set(["volume"], forKey: SettingsStore.enabledPopupSectionsDefaultsKey)

        let first = SettingsStore(defaults: suite.defaults)
        let expectedOrder: [PopupSection] = [
            .inputSource, .volume, .battery, .hardwareMonitor, .quickActions, .network, .vpn, .bluetooth, .audioInput,
            .brightness
        ]
        XCTAssertEqual(first.popupSectionOrder, expectedOrder)
        XCTAssertEqual(first.enabledPopupSections, [.volume])
        // Main's policy: sanitize in memory but never rewrite an existing stored
        // list, so the user's raw choices on disk stay untouched.
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.popupSectionOrderDefaultsKey),
            ["inputSource", "volume", "unknown", "volume", "battery"]
        )
        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.popupSectionOrder, expectedOrder)
        XCTAssertFalse(second.enabledPopupSections.contains(.hardwareMonitor))

        second.setPopupSection(.hardwareMonitor, enabled: true)
        let enabled = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(enabled.enabledPopupSections.contains(.hardwareMonitor))
        enabled.setPopupSection(.hardwareMonitor, enabled: false)
        XCTAssertFalse(SettingsStore(defaults: suite.defaults).enabledPopupSections.contains(.hardwareMonitor))
    }

    func testHardwareMonitorIsFirstAndDisabledOnFreshInstall() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.popupSectionOrder.first, .hardwareMonitor)
        XCTAssertFalse(store.enabledPopupSections.contains(.hardwareMonitor))
        // A fresh install must not freeze today's default order on disk, or
        // sections added in later releases could never reach this user.
        XCTAssertNil(suite.defaults.stringArray(forKey: SettingsStore.popupSectionOrderDefaultsKey))
    }

    func testPopupSectionVisibilityDefaultsToEverythingExceptBluetooth() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(
            store.enabledPopupSections,
            Set([.battery, .quickActions, .network, .volume])
        )
        XCTAssertEqual(
            store.visiblePopupSections,
            [.battery, .quickActions, .network, .volume]
        )
    }

    func testPopupSectionVisibilityFiltersWithoutChangingStoredOrder() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.setPopupSection(.network, enabled: false)
        first.setPopupSection(.bluetooth, enabled: true)

        XCTAssertEqual(
            first.popupSectionOrder,
            [.hardwareMonitor, .battery, .quickActions, .network, .vpn, .bluetooth, .volume, .audioInput, .brightness, .inputSource]
        )
        XCTAssertEqual(
            first.visiblePopupSections,
            [.battery, .quickActions, .bluetooth, .volume]
        )

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            second.enabledPopupSections,
            Set([.battery, .quickActions, .bluetooth, .volume])
        )
    }

    func testMovingPopupSectionsPersistsOrder() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        store.movePopupSections(
            fromOffsets: IndexSet(integer: 4),
            toOffset: 0
        )

        XCTAssertEqual(
            store.popupSectionOrder,
            [.vpn, .hardwareMonitor, .battery, .quickActions, .network, .bluetooth, .volume, .audioInput, .brightness, .inputSource]
        )
        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults).popupSectionOrder,
            [.vpn, .hardwareMonitor, .battery, .quickActions, .network, .bluetooth, .volume, .audioInput, .brightness, .inputSource]
        )
    }

    func testStoredPopupSectionOrderIsSanitizedAndCompleted() {
        let suite = makeSuite()
        defer { clear(suite) }

        suite.defaults.set(
            ["volume", "unknown", "volume", "network"],
            forKey: SettingsStore.popupSectionOrderDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(
            store.popupSectionOrder,
            [.volume, .network, .hardwareMonitor, .battery, .quickActions, .vpn, .bluetooth, .audioInput, .brightness, .inputSource]
        )
    }

    func testStoredPopupSectionVisibilityIgnoresUnknownValues() {
        let suite = makeSuite()
        defer { clear(suite) }

        suite.defaults.set(
            ["network", "unknown", "network"],
            forKey: SettingsStore.enabledPopupSectionsDefaultsKey
        )
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.enabledPopupSections, Set([.network]))
        XCTAssertEqual(store.visiblePopupSections, [.network])
    }

    func testPopupSectionMetadataIncludesVPNAndBluetooth() {
        XCTAssertEqual(PopupSection.vpn.titleKey, .vpnTitle)
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: PopupSection.vpn.systemImage,
                accessibilityDescription: nil
            )
        )
        XCTAssertEqual(PopupSection.bluetooth.titleKey, .bluetoothTitle)
        XCTAssertNotNil(BluetoothIcon.templateImage)
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: PopupSection.bluetooth.systemImage,
                accessibilityDescription: nil
            )
        )
    }

    func testAudioInputPopupSectionMetadata() {
        XCTAssertEqual(PopupSection.audioInput.titleKey, .settingsPopupOrderAudioInput)
        XCTAssertEqual(PopupSection.audioInput.systemImage, "mic")
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: PopupSection.audioInput.systemImage,
                accessibilityDescription: nil
            )
        )
    }

    func testPopupSectionMetadataNamesTheNetworkRowForBothLinks() {
        // The row is the Wi-Fi row while Wi-Fi is primary and the wired row
        // while a cable is, so the settings list may not call it Wi-Fi.
        XCTAssertEqual(PopupSection.network.titleKey, .settingsPopupOrderNetwork)
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: PopupSection.network.systemImage,
                accessibilityDescription: nil
            )
        )
    }

    func testIconGuideCallsTheCentreOfTheIconNetwork() {
        // The guide labels the same part of the icon the popup section does, and
        // its own explanation already says the symbol follows the connection
        // type. A label reading Wi-Fi above that text contradicts it.
        XCTAssertEqual(IconGuidePart.network.titleKey, .settingsPopupOrderNetwork)
    }

    func testEveryConfigurableSizeRendersAtThatSize() throws {

        for value in stride(
            from: SettingsStore.iconSizeRange.lowerBound,
            through: SettingsStore.iconSizeRange.upperBound,
            by: 1
        ) {
            let image = try XCTUnwrap(menuBarFixtureImage(
                snapshot: .placeholder,
                size: value
            ))

            XCTAssertEqual(image.size.width, value, accuracy: 0.01, "width at \(value) pt")
            XCTAssertEqual(image.size.height, value, accuracy: 0.01, "height at \(value) pt")
        }
    }

    func testAppIconPlacementDefaultsToMenuBar() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.appIconPlacement, .menuBar)
    }

    func testAppIconPlacementPersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.appIconPlacement = .both

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).appIconPlacement, .both)
    }

    func testUnknownAppIconPlacementFallsBackToMenuBar() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set("neither", forKey: SettingsStore.appIconPlacementDefaultsKey)

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).appIconPlacement, .menuBar)
    }

    func testAppIconPlacementPublishesChanges() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var published: [AppIconVisibility] = []
        let cancellable = store.$appIconVisibility.dropFirst().sink { published.append($0) }
        defer { cancellable.cancel() }

        store.appIconPlacement = .dock
        store.appIconPlacement = .both

        XCTAssertEqual(
            published,
            [AppIconVisibility(legacy: .dock), AppIconVisibility(legacy: .both)]
        )
    }

    func testAppIconVisibilityDefaultsAndPersistsIndependently() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(first.appIconVisibility, .default)
        XCTAssertEqual(
            suite.defaults.object(forKey: SettingsStore.showsDockIconDefaultsKey) as? Bool,
            nil
        )
        XCTAssertEqual(
            suite.defaults.object(forKey: SettingsStore.showsMenuBarIconsDefaultsKey) as? Bool,
            nil
        )
        XCTAssertEqual(
            suite.defaults.object(
                forKey: SettingsStore.showsMenuBarTextInstancesDefaultsKey
            ) as? Bool,
            nil
        )

        first.showsDockIcon = true
        first.showsMenuBarIcons = false
        first.showsMenuBarTextInstances = false

        XCTAssertEqual(
            suite.defaults.object(forKey: SettingsStore.showsDockIconDefaultsKey) as? Bool,
            true
        )
        XCTAssertEqual(
            suite.defaults.object(forKey: SettingsStore.showsMenuBarIconsDefaultsKey) as? Bool,
            false
        )
        XCTAssertEqual(
            suite.defaults.object(
                forKey: SettingsStore.showsMenuBarTextInstancesDefaultsKey
            ) as? Bool,
            false
        )
        XCTAssertEqual(
            suite.defaults.string(forKey: SettingsStore.appIconPlacementDefaultsKey),
            AppIconPlacement.dockOnly.rawValue
        )

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reloaded.appIconVisibility, AppIconVisibility(
            showsDockIcon: true,
            showsMenuBarIcons: false,
            showsMenuBarTextInstances: false
        ))
    }

    func testLegacyAppIconPlacementSeedsMissingVisibilitySwitches() {
        for placement in AppIconPlacement.allCases {
            let suite = makeSuite()
            defer { clear(suite) }
            suite.defaults.set(
                placement.rawValue,
                forKey: SettingsStore.appIconPlacementDefaultsKey
            )

            XCTAssertEqual(
                SettingsStore(defaults: suite.defaults).appIconVisibility,
                AppIconVisibility(legacy: placement),
                "legacy placement \(placement.rawValue)"
            )
        }
    }

    func testLegacyDockPlacementKeepsTextInstancesVisible() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            AppIconPlacement.dock.rawValue,
            forKey: SettingsStore.appIconPlacementDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        // Accepted compatibility policy for the three-switch model: .dock hides
        // ring instances with the menu-bar icon switch and keeps text visible.
        XCTAssertTrue(store.showsDockIcon)
        XCTAssertFalse(store.showsMenuBarIcons)
        XCTAssertTrue(store.showsMenuBarTextInstances)
        XCTAssertEqual(store.appIconPlacement, .dock)
    }

    func testNewVisibilityKeysWinOverLegacyPlacement() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            AppIconPlacement.dockOnly.rawValue,
            forKey: SettingsStore.appIconPlacementDefaultsKey
        )
        suite.defaults.set(true, forKey: SettingsStore.showsMenuBarIconsDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.appIconVisibility, AppIconVisibility(
            showsDockIcon: true,
            showsMenuBarIcons: true,
            showsMenuBarTextInstances: false
        ))
    }

    func testIndependentVisibilitySwitchesPublishChanges() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        var published: [AppIconVisibility] = []
        let cancellable = store.$appIconVisibility.dropFirst().sink {
            published.append($0)
        }
        defer { cancellable.cancel() }

        store.showsDockIcon = true
        store.showsMenuBarIcons = false
        store.showsMenuBarTextInstances = false

        XCTAssertEqual(published, [
            AppIconVisibility(
                showsDockIcon: true,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: true
            ),
            AppIconVisibility(
                showsDockIcon: true,
                showsMenuBarIcons: false,
                showsMenuBarTextInstances: true
            ),
            AppIconVisibility(
                showsDockIcon: true,
                showsMenuBarIcons: false,
                showsMenuBarTextInstances: false
            ),
        ])
    }

    func testMenuBarRightClickActionDefaultsToContextMenu() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.menuBarRightClickAction, .contextMenu)
    }

    func testMenuBarRightClickActionPersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.menuBarRightClickAction = .toggleMute

        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults).menuBarRightClickAction,
            .toggleMute
        )
    }

    func testUnknownMenuBarRightClickActionFallsBackToContextMenu() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "not-an-action",
            forKey: SettingsStore.menuBarRightClickActionDefaultsKey
        )

        XCTAssertEqual(SettingsStore(defaults: suite.defaults).menuBarRightClickAction, .contextMenu)
    }

    func testMenuBarRightClickActionPublishesChanges() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var published: [MenuBarRightClickAction] = []
        let cancellable = store.$menuBarRightClickAction.dropFirst().sink { published.append($0) }
        defer { cancellable.cancel() }

        store.menuBarRightClickAction = .chargeToFullNow
        store.menuBarRightClickAction = .toggleLowPowerMode

        XCTAssertEqual(published, [.chargeToFullNow, .toggleLowPowerMode])
    }

    func testDockIconBackgroundPreferenceDefaultsToSystem() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.dockIconBackgroundPreference, .system)
    }

    func testDockIconBackgroundPreferencePersistsAcrossStoreInstances() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.dockIconBackgroundPreference = .light

        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults).dockIconBackgroundPreference,
            .light
        )
    }

    func testUnknownDockIconBackgroundPreferenceFallsBackToSystem() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "rainbow",
            forKey: SettingsStore.dockIconBackgroundPreferenceDefaultsKey
        )

        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults).dockIconBackgroundPreference,
            .system
        )
    }

    func testDockIconBackgroundPreferencePublishesChanges() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var published: [DockIconBackgroundPreference] = []
        let cancellable = store.$dockIconBackgroundPreference.dropFirst().sink {
            published.append($0)
        }
        defer { cancellable.cancel() }

        store.dockIconBackgroundPreference = .light
        store.dockIconBackgroundPreference = .system

        XCTAssertEqual(published, [.light, .system])
    }

    func testRingStrokeStyleDefaultsToRegularAndFeedsOptions() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(store.ringStrokeStyle, .regular)
        XCTAssertEqual(store.batteryIconOptions.ringStrokeScale, RingStrokeStyle.regular.scale)
        XCTAssertEqual(store.volumeIconOptions.ringStrokeScale, RingStrokeStyle.regular.scale)
    }

    func testRingStrokeStylePersistsAndFeedsOptions() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.ringStrokeStyle = .bold
        XCTAssertEqual(first.batteryIconOptions.ringStrokeScale, RingStrokeStyle.bold.scale)
        XCTAssertEqual(first.volumeIconOptions.ringStrokeScale, RingStrokeStyle.bold.scale)

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.ringStrokeStyle, .bold)
        XCTAssertEqual(second.batteryIconOptions.ringStrokeScale, RingStrokeStyle.bold.scale)
        XCTAssertEqual(second.volumeIconOptions.ringStrokeScale, RingStrokeStyle.bold.scale)
    }

    func testRingShapeDefaultsToCircle() {
        let store = SettingsStore(defaults: makeSuite().defaults)
        XCTAssertEqual(store.ringShape, .circle)
        XCTAssertEqual(store.iconRuntimePresentationOptions.iconShape, .circle)
    }

    func testRingShapePersistsAndReachesTheRuntimeOptions() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        first.ringShape = .roundedSquare
        XCTAssertEqual(first.iconRuntimePresentationOptions.iconShape, .roundedSquare)

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(second.ringShape, .roundedSquare)
        XCTAssertEqual(second.iconRuntimePresentationOptions.iconShape, .roundedSquare)
    }

    func testUnknownRingShapeFallsBackToCircle() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set("hexagon", forKey: SettingsStore.ringShapeDefaultsKey)

        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.ringShape, .circle)
    }

    func testUnknownRingStrokeStyleFallsBackToRegular() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            "ultra-heavy",
            forKey: SettingsStore.ringStrokeStyleDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.ringStrokeStyle, .regular)
        XCTAssertEqual(store.batteryIconOptions.ringStrokeScale, RingStrokeStyle.regular.scale)
        XCTAssertEqual(store.volumeIconOptions.ringStrokeScale, RingStrokeStyle.regular.scale)
    }

    func testRingStrokeStylePublishesChanges() {
        let suite = makeSuite()
        defer { clear(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var published: [RingStrokeStyle] = []
        let cancellable = store.$ringStrokeStyle.dropFirst().sink {
            published.append($0)
        }
        defer { cancellable.cancel() }

        store.ringStrokeStyle = .light
        store.ringStrokeStyle = .bold

        XCTAssertEqual(published, [.light, .bold])
    }

    func testRingStrokeStyleAcceptsDescriptiveSynonyms() {
        XCTAssertEqual(RingStrokeStyle(rawValue: "standard"), .light)
        XCTAssertEqual(RingStrokeStyle(rawValue: "normal"), .regular)
        XCTAssertEqual(RingStrokeStyle(rawValue: "heavy"), .bold)
        XCTAssertNil(RingStrokeStyle(rawValue: "ultra-heavy"))
        XCTAssertEqual(RingStrokeStyle.allCases, [.light, .regular, .bold])
    }

    /// `.standard` is what the previews, the icon guide, and many tests use, so
    /// it has to track the enum rather than a second hard-coded number.
    func testStandardOptionsShareTheRegularStrokeWidth() {
        XCTAssertEqual(BatteryIconOptions.defaultRingStrokeScale, RingStrokeStyle.regular.scale)
        XCTAssertEqual(VolumeIconOptions.defaultRingStrokeScale, RingStrokeStyle.regular.scale)
        XCTAssertEqual(BatteryIconOptions.standard.ringStrokeScale, RingStrokeStyle.regular.scale)
        XCTAssertEqual(VolumeIconOptions.standard.ringStrokeScale, RingStrokeStyle.regular.scale)
    }

    func testVolumeDotRadiusScalesMoreGentlyThanTheRing() {
        XCTAssertEqual(
            VolumeIconOptions(ringStrokeScale: RingStrokeStyle.light.scale).dotRadiusScale,
            1,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            VolumeIconOptions(ringStrokeScale: RingStrokeStyle.regular.scale).dotRadiusScale,
            1.125,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            VolumeIconOptions(ringStrokeScale: RingStrokeStyle.bold.scale).dotRadiusScale,
            1.25,
            accuracy: 0.0001
        )
    }

    func testExternalVolumeConfigurationDefaultsToDirectDDC() {
        let store = SettingsStore(defaults: makeSuite().defaults)

        XCTAssertEqual(
            store.externalVolumeConfiguration(for: "audio-benq"),
            .default
        )
        XCTAssertEqual(
            store.externalVolumeConfiguration(for: "audio-benq").backend,
            .directDDC
        )
    }

    func testExternalVolumeConfigurationRoundTripsPerOutputUID() {
        let suite = makeSuite()
        defer { clear(suite) }
        let first = SettingsStore(defaults: suite.defaults)
        first.setExternalVolumeConfiguration(
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: "display-a"
            ),
            for: "audio-benq"
        )
        first.setExternalVolumeConfiguration(
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: "display-b"
            ),
            for: "audio-lg"
        )

        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            reopened.externalVolumeConfiguration(for: "audio-benq"),
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: "display-a"
            )
        )
        XCTAssertEqual(
            reopened.externalVolumeConfiguration(for: "audio-lg"),
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: "display-b"
            )
        )
        XCTAssertEqual(
            reopened.externalVolumeConfiguration(for: "audio-other"),
            .default
        )
    }

    func testUnboundBetterDisplayConfigurationPersistsUntilAssociationIsChosen() {
        let suite = makeSuite()
        defer { clear(suite) }
        let first = SettingsStore(defaults: suite.defaults)
        first.setExternalVolumeConfiguration(
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: " display-a "
            ),
            for: "audio-benq"
        )
        first.setExternalVolumeConfiguration(
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: "  "
            ),
            for: "audio-benq"
        )

        let reopened = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(
            reopened.externalVolumeConfiguration(for: "audio-benq"),
            ExternalVolumeConfiguration(
                backend: .betterDisplay,
                betterDisplayUUID: nil
            )
        )

        reopened.setExternalVolumeConfiguration(.default, for: "audio-benq")
        XCTAssertEqual(
            SettingsStore(defaults: suite.defaults)
                .externalVolumeConfiguration(for: "audio-benq"),
            .default
        )
    }

    func testCorruptExternalVolumeConfigurationFallsBackSafely() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set(
            Data("not-json".utf8),
            forKey: SettingsStore.externalVolumeConfigurationsDefaultsKey
        )

        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.externalVolumeConfiguration(for: "audio-benq"), .default)
        XCTAssertTrue(store.externalVolumeConfigurations.isEmpty)
    }

    func testContinuousSliderWritesAreCoalesced() async throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(
            defaults: suite.defaults,
            persistCoalescingInterval: .milliseconds(20)
        )

        for value in stride(from: 20.0, through: 35.0, by: 1) {
            store.setIconSizeFromSlider(value)
        }

        XCTAssertNil(
            suite.defaults.object(forKey: SettingsStore.iconSizeDefaultsKey),
            "a drag must not store one preferences value per frame"
        )

        store.flushPendingPersists()

        XCTAssertEqual(
            (suite.defaults.object(forKey: SettingsStore.iconSizeDefaultsKey) as? NSNumber)?.doubleValue,
            35
        )
    }

    func testCoalescedWriteLandsAfterTheIntervalWithoutAnExplicitFlush() async throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(
            defaults: suite.defaults,
            persistCoalescingInterval: .milliseconds(20)
        )

        store.setBatterySymbolScaleFromSlider(1.05)

        // The write is coalesced, so it must not be in the defaults synchronously.
        XCTAssertNil(
            suite.defaults.object(forKey: SettingsStore.batterySymbolScaleDefaultsKey),
            "a coalesced write must not land before the interval"
        )

        // Wait for the timer to drain instead of assuming a fixed wall-clock
        // delay; a loaded CI runner can schedule the coalescing task later than
        // the interval without the store misbehaving.
        let deadline = ContinuousClock.now + .seconds(2)
        var persisted: Double?
        while ContinuousClock.now < deadline {
            persisted = (suite.defaults.object(forKey: SettingsStore.batterySymbolScaleDefaultsKey) as? NSNumber)?.doubleValue
            if persisted != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(persisted, 1.05)
    }

    func testLidCloseDisplaySleepDefaultsOnAndPersists() {
        let suite = makeSuite()
        defer { clear(suite) }

        let first = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(first.turnsOffBuiltinDisplayOnLidClose)

        first.turnsOffBuiltinDisplayOnLidClose = false

        let second = SettingsStore(defaults: suite.defaults)
        XCTAssertFalse(second.turnsOffBuiltinDisplayOnLidClose)
    }

    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.SettingsStore.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        defaults.removeTestSuite(named: name)
        // Discard the suite when the test ends, so a test that forgets to call
        // `clear` still cannot leave a preference file behind.
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        return (defaults, name)
    }

    private func clear(_ suite: (defaults: UserDefaults, name: String)) {
        suite.defaults.removeTestSuite(named: suite.name)
    }

    private func makeOutputDevice(id: AudioDeviceID, uid: String) -> AudioOutputDevice {
        AudioOutputDevice(
            id: id,
            name: uid,
            uid: uid,
            isCurrent: false
        )
    }

    private func makeBluetoothDevice(address: String, name: String) -> BluetoothDevice {
        BluetoothDevice(id: address, name: name, kind: .audio, isConnected: true)
    }
}
