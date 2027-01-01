import Foundation
import Testing
@testable import StatusTrioCore

@MainActor
@Suite("Core settings provider")
struct CoreSettingsProviderTests {

    private func makeStore() -> (SettingsStore, UserDefaults) {
        let suite = "CoreSettingsProviderTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = SettingsStore(
            defaults: defaults,
            systemChargeLimit: { nil },
            isDevelopmentBuild: true
        )
        return (store, defaults)
    }

    @Test("Boolean preference round-trips through the store")
    func booleanRoundTrip() {
        let (store, defaults) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.bool(false), for: "panel.behavior.showOnHover")
        #expect(store.showsPanelOnHover == false)
        #expect(provider.value(for: "panel.behavior.showOnHover") == .bool(false))
    }

    @Test("Independent icon visibility switches round-trip through the provider")
    func iconVisibilityRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)

        provider.setValue(.bool(true), for: "icon.showsDockIcon")
        provider.setValue(.bool(false), for: "icon.showsMenuBarIcons")
        provider.setValue(.bool(false), for: "icon.showsMenuBarTextInstances")

        #expect(store.showsDockIcon == true)
        #expect(store.showsMenuBarIcons == false)
        #expect(store.showsMenuBarTextInstances == false)
        #expect(provider.value(for: "icon.showsDockIcon") == .bool(true))
        #expect(provider.value(for: "icon.showsMenuBarIcons") == .bool(false))
        #expect(provider.value(for: "icon.showsMenuBarTextInstances") == .bool(false))
    }

    @Test("Slider wheel preference round-trips through the core provider")
    func sliderWheelRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        #expect(store.popupPanelScrollWheelAdjustsSliders == true)
        provider.setValue(.bool(false), for: "panel.behavior.scrollWheelAdjustsSliders")
        #expect(store.popupPanelScrollWheelAdjustsSliders == false)
        #expect(provider.value(for: "panel.behavior.scrollWheelAdjustsSliders") == .bool(false))
        #expect(store.popupPanelSliderScrollTrigger == .hover)
        provider.setValue(.string("clickToSelectAndAdjust"), for: "panel.behavior.sliderScrollTrigger")
        #expect(store.popupPanelSliderScrollTrigger == .clickToSelectAndAdjust)
        #expect(provider.value(for: "panel.behavior.sliderScrollTrigger") == .string("clickToSelectAndAdjust"))
        provider.setValue(.string("clickToSelectOnly"), for: "panel.behavior.sliderScrollTrigger")
        #expect(store.popupPanelSliderScrollTrigger == .clickToSelectOnly)
        #expect(provider.value(for: "panel.behavior.sliderScrollTrigger") == .string("clickToSelectOnly"))
    }

    @Test("System Liquid Glass preference round-trips through the core provider")
    func systemLiquidGlassRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        #expect(provider.value(for: "panel.appearance.liquidGlassUsesSystemTranslucency") == .bool(false))
        provider.setValue(.bool(true), for: "panel.appearance.liquidGlassUsesSystemTranslucency")
        #expect(store.panelLiquidGlassUsesSystemTranslucency)
        #expect(provider.value(for: "panel.appearance.liquidGlassUsesSystemTranslucency") == .bool(true))
    }

    @Test("Power info bar preference reaches the store, so a dev profile can enable it")
    func powerInfoBarRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        #expect(store.showsBatteryPowerInfoBar == false)
        provider.setValue(.bool(true), for: "battery.powerInfoBar.enabled")
        #expect(store.showsBatteryPowerInfoBar == true)
        #expect(provider.value(for: "battery.powerInfoBar.enabled") == .bool(true))
    }

    @Test("Generic collection job ids read and write the cadence store")
    func genericCollectionJobID() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        let id = CollectionSemanticAdapter.preferenceID(
            jobID: .builtin(.cpuUsage),
            key: .foreground)
        provider.setValue(.number(7), for: id)
        #expect(store.hardwareCadenceSeconds(for: .cpuUsage, context: .foreground) == 7)
        #expect(provider.value(for: id) == .number(7))
        #expect(CoreSettingsProvider.handledPreferenceIDs.contains(id))
    }

    @Test("Hardware ring layout writes the nested configuration")
    func hardwareRingLayout() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.string("dual"), for: "icon.outerRing.hardware.layout")
        #expect(store.hardwareRingConfiguration.layout == .dual)
        #expect(provider.value(for: "icon.outerRing.hardware.layout") == .string("dual"))
    }

    @Test("Top content can be set to memory pressure through a profile")
    func hardwareRingTopContent() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.string("memoryPressure"), for: "icon.outerRing.hardware.topContent")
        #expect(store.hardwareRingConfiguration.topContent == .memoryPressure)
        #expect(provider.value(for: "icon.outerRing.hardware.topContent") == .string("memoryPressure"))

        provider.setValue(.string("value:cpuUsage"), for: "icon.outerRing.hardware.topContent")
        #expect(store.hardwareRingConfiguration.topContent == .value(.cpuUsage))
    }

    @Test("Ring slots use the domain setter")
    func ringSlots() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.array([.string("cpu"), .string("gpu")]), for: "icon.outerRing.hardware.ringSlots")
        #expect(store.enabledHardwareRingSlots == Set([.cpu, .gpu]))
    }

    @Test("Service applies a feature through the real store")
    func serviceAppliesFeature() throws {
        let (store, _) = makeStore()
        let service = SettingsServiceFactory.make(for: store)
        try service.apply(enableFeature: "hardware.panel.gpu.temperature")
        #expect(store.hardwareTemperatureMonitoringEnabled == true)
        #expect(store.outerRingContent == .hardwareMonitor)
        #expect(store.hardwareRingConfiguration.primaryMetric == .gpuUsage)
    }

    @Test("Quick-action column count round-trips through the provider")
    func quickActionColumnsRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.string("five"), for: "quickActions.columns")
        #expect(store.quickActionColumns == .five)
        #expect(provider.value(for: "quickActions.columns") == .string("five"))
    }

    @Test("Keeping Automatic when toggling dark mode round-trips through the provider")
    func appearanceKeepsAutomaticRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        #expect(provider.value(for: "quickActions.appearanceKeepsAutomatic") == .bool(false))
        provider.setValue(.bool(true), for: "quickActions.appearanceKeepsAutomatic")
        #expect(store.appearanceToggleKeepsAutomatic == true)
        #expect(provider.value(for: "quickActions.appearanceKeepsAutomatic") == .bool(true))
    }

    @Test("Blocking the pointer while cleaning the keyboard round-trips through the provider")
    func cleanKeyboardBlocksPointerRoundTrip() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        #expect(provider.value(for: "quickActions.cleanKeyboardBlocksPointer") == .bool(false))
        provider.setValue(.bool(true), for: "quickActions.cleanKeyboardBlocksPointer")
        #expect(store.cleanKeyboardBlocksPointer == true)
        #expect(provider.value(for: "quickActions.cleanKeyboardBlocksPointer") == .bool(true))
    }

    @Test("Every core descriptor is handled by CoreSettingsProvider")
    func allCoreDescriptorsHandled() {
        let registry = SettingsSemanticCatalog.makeRegistry()
        let unhandled = registry.listPreferences()
            .filter { $0.provider == "core" && !CoreSettingsProvider.handledPreferenceIDs.contains($0.id) }
            .map(\.id)
        #expect(unhandled.isEmpty, "unhandled core descriptors: \(unhandled)")
        let unwritable = registry.listPreferences()
            .filter { $0.provider == "core" && ($0.accessPolicy?.developmentProfile ?? false) && !CoreSettingsProvider.handledPreferenceIDs.contains($0.id) }
            .map(\.id)
        #expect(unwritable.isEmpty, "dev-profile-writable but unhandled: \(unwritable)")
    }

    @Test("A newly mapped battery flag round-trips")
    func newlyMappedFlagRoundTrips() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.bool(false), for: "battery.charging.menuBarEffect")
        #expect(store.showsMenuBarChargingEffect == false)
        #expect(provider.value(for: "battery.charging.menuBarEffect") == .bool(false))
    }

    @Test("A battery marker enum round-trips")
    func markerEnumRoundTrips() {
        let (store, _) = makeStore()
        let provider = CoreSettingsProvider(store: store)
        provider.setValue(.string("bolt"), for: "battery.marker.charging")
        #expect(store.batteryChargingMarker == .bolt)
        #expect(provider.value(for: "battery.marker.charging") == .string("bolt"))
    }

}
