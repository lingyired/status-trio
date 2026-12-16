import Combine
import XCTest
@testable import StatusTrioCore

/// The icon editor's three pages talk to one of two contexts: the main icon's
/// `SettingsStore`, or a single ring instance's own fields. These tests pin that
/// contract — the store context writes through, the instance context never
/// touches the store, and neither leaks values into the other.
@MainActor
final class IconEditorContextTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: SettingsStore!
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() async throws {
        suiteName = "StatusTrioCoreTests.IconEditorContext.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        store = SettingsStore(
            defaults: defaults,
            systemChargeLimit: { nil },
            isDevelopmentBuild: false
        )
    }

    override func tearDown() async throws {
        cancellables.removeAll()
        defaults.removeTestSuite(named: suiteName)
        defaults = nil
        store = nil
    }

    /// Every field differs from `IconLayerFields.classic`, so a member the
    /// context forgets to forward shows up as a mismatched snapshot instead of
    /// silently matching the default.
    private func makeEditedFields() -> IconLayerFields {
        var fields = IconLayerFields.classic
        // Appearance.
        fields.appearance = IconAppearanceFields(
            iconSize: 30,
            ringStrokeStyle: .bold,
            batterySymbolScale: 1.2,
            wifiSymbolScale: 1.2,
            ringShape: .roundedSquare
        )
        // Outer ring.
        fields.outerRingContent = .airPodsBattery
        fields.airPodsRingUsesDualRing = false
        fields.showsAirPodsTopSymbolInRing = false
        fields.airPodsRingFallback = .hardwareMonitor
        fields.airPodsLeftArcColor = .primary
        fields.airPodsRightArcColor = .systemBlue
        fields.airPodsSingleArcColor = .systemBlue
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .gpuUsage,
            secondaryMetric: .memoryUsage
        )
        // Battery arc.
        fields.batteryOnBatteryMarker = .hidden
        fields.batteryChargingMarker = .percentage
        fields.batteryConnectedMarker = .hidden
        fields.batteryNoBatteryMarker = .bolt
        fields.batterySplitGapProgress = true
        fields.usesBatteryStatusColors = false
        fields.batteryCriticalThreshold = 30
        fields.batteryFullThreshold = 85
        fields.batteryStatusColors = BatteryStatusColors(discharging: .preset(.mint))
        fields.monochromeChargingRing = true
        // Middle icon.
        fields.centerMetric = .gpuUsage
        fields.centerCustomIcon = MenuBarIconSpec(source: .sfSymbol("bolt.fill"), tint: false)
        fields.connectionCenterSource = .bluetoothDevice
        fields.showsWiFiIconForEthernet = true
        fields.showsWiFiIconForHotspot = true
        fields.showsWiFiIconForTemporaryConnection = true
        fields.showsWiFiIconForInternetSharing = true
        fields.prioritizesNetworkErrors = false
        fields.bluetoothAudioIconChoice = .headphones
        fields.inputSourceMarkerStyle = .zhong
        fields.inputSourceCaseDisplay = .uppercase
        // Bottom indicator.
        fields.bottomIndicatorSource = .metric
        fields.bottomIndicatorMetric = .gpuUsage
        fields.wifiBottomIndicatorStyle = .arc
        fields.batteryBottomIndicatorStyle = .arc
        fields.metricBottomIndicatorStyle = .dots
        fields.volumeDisplayStyle = .arc
        fields.bluetoothVolumeColor = .custom(IconRGBA(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        return fields
    }

    /// Writes every protocol field from `fields`. A field the protocol does not
    /// declare fails to compile here, which keeps the member list honest for the
    /// pages that are migrated next.
    private func writeAllFields(_ fields: IconLayerFields, through context: any IconEditorContext) {
        context.outerRingContent = fields.outerRingContent
        context.airPodsRingUsesDualRing = fields.airPodsRingUsesDualRing
        context.showsAirPodsTopSymbolInRing = fields.showsAirPodsTopSymbolInRing
        context.airPodsRingFallback = fields.airPodsRingFallback
        context.airPodsLeftArcColor = fields.airPodsLeftArcColor
        context.airPodsRightArcColor = fields.airPodsRightArcColor
        context.airPodsSingleArcColor = fields.airPodsSingleArcColor
        context.hardwareRingConfiguration = fields.hardwareRingConfiguration
        context.batteryOnBatteryMarker = fields.batteryOnBatteryMarker
        context.batteryChargingMarker = fields.batteryChargingMarker
        context.batteryConnectedMarker = fields.batteryConnectedMarker
        context.batteryNoBatteryMarker = fields.batteryNoBatteryMarker
        context.batterySplitGapProgress = fields.batterySplitGapProgress
        context.usesBatteryStatusColors = fields.usesBatteryStatusColors
        context.batteryCriticalThreshold = fields.batteryCriticalThreshold
        context.batteryFullThreshold = fields.batteryFullThreshold
        context.batteryStatusColors = fields.batteryStatusColors
        context.monochromeChargingRing = fields.monochromeChargingRing
        let look = fields.appearance ?? .defaults
        context.iconSize = look.iconSize
        context.ringShape = look.ringShape ?? .circle
        context.ringStrokeStyle = look.ringStrokeStyle
        context.batterySymbolScale = look.batterySymbolScale
        context.wifiSymbolScale = look.wifiSymbolScale
        context.connectionCenterSource = fields.connectionCenterSource
        context.centerMetric = fields.centerMetric ?? .cpuUsage
        context.centerCustomIcon = fields.centerCustomIcon
        context.showsWiFiIconForEthernet = fields.showsWiFiIconForEthernet
        context.showsWiFiIconForHotspot = fields.showsWiFiIconForHotspot
        context.showsWiFiIconForTemporaryConnection = fields.showsWiFiIconForTemporaryConnection
        context.showsWiFiIconForInternetSharing = fields.showsWiFiIconForInternetSharing
        context.prioritizesNetworkErrors = fields.prioritizesNetworkErrors
        context.bluetoothAudioIconChoice = fields.bluetoothAudioIconChoice
        context.inputSourceMarkerStyle = fields.inputSourceMarkerStyle
        context.inputSourceCaseDisplay = fields.inputSourceCaseDisplay ?? .follow
        context.bottomIndicatorSource = fields.bottomIndicatorSource
        context.bottomIndicatorMetric = fields.bottomIndicatorMetric
        context.wifiBottomIndicatorStyle = fields.wifiBottomIndicatorStyle
        context.batteryBottomIndicatorStyle = fields.batteryBottomIndicatorStyle
        context.metricBottomIndicatorStyle = fields.metricBottomIndicatorStyle
        context.volumeDisplayStyle = fields.volumeDisplayStyle
        context.bluetoothVolumeColor = fields.bluetoothVolumeColor
    }

    /// The main icon's editor edits the real settings: every protocol write has
    /// to land in `SettingsStore`, and the context's own snapshot has to agree.
    func testStoreContextWritesStore() {
        let context = SettingsIconEditorContext(store: store)
        XCTAssertTrue(context.showsSharedAppearanceControls)
        XCTAssertEqual(context.fields, IconLayerFields(settings: store))

        let expected = makeEditedFields()
        writeAllFields(expected, through: context)

        XCTAssertEqual(IconLayerFields(settings: store), expected)
        XCTAssertEqual(context.fields, expected)
        // Spot-check the properties the three pages bind to directly.
        XCTAssertEqual(store.outerRingContent, .airPodsBattery)
        XCTAssertEqual(store.hardwareRingConfiguration, expected.hardwareRingConfiguration)
        XCTAssertEqual(store.batteryStatusColors, expected.batteryStatusColors)
        XCTAssertEqual(store.connectionCenterSource, .bluetoothDevice)
        XCTAssertEqual(store.bottomIndicatorSource, .metric)
        XCTAssertEqual(store.ringShape, .roundedSquare)
    }

    /// A ring instance owns its own copy: edits call back with the new fields,
    /// never reach `SettingsStore`, and emit no store change.
    func testInstanceContextDoesNotTouchStore() {
        let before = IconLayerFields(settings: store)
        var storeChangeCount = 0
        store.objectWillChange
            .sink { _ in storeChangeCount += 1 }
            .store(in: &cancellables)

        var snapshots: [IconLayerFields] = []
        let context = InstanceIconEditorContext(initial: .classic) { snapshots.append($0) }
        XCTAssertFalse(context.showsSharedAppearanceControls)
        XCTAssertEqual(context.fields, .classic)

        let expected = makeEditedFields()
        writeAllFields(expected, through: context)

        XCTAssertEqual(context.fields, expected)
        XCTAssertEqual(snapshots.last, expected)
        XCTAssertEqual(snapshots.count, 41, "every distinct write reports one new snapshot")
        XCTAssertEqual(storeChangeCount, 0, "an instance editor must never touch the store")
        XCTAssertEqual(IconLayerFields(settings: store), before)

        // Writing the current value again is not a change and must not persist
        // or report anything.
        context.outerRingContent = expected.outerRingContent
        XCTAssertEqual(snapshots.count, 41)
    }

    /// The two contexts are independent: alternating writes never bleed across,
    /// and the instance callback keeps reporting only the instance's own values.
    func testContextsDoNotShareValues() {
        let storeContext = SettingsIconEditorContext(store: store)
        var instanceSnapshots: [IconLayerFields] = []
        let instanceContext = InstanceIconEditorContext(initial: .classic) {
            instanceSnapshots.append($0)
        }

        storeContext.outerRingContent = .hardwareMonitor
        instanceContext.outerRingContent = .airPodsBattery
        XCTAssertEqual(storeContext.outerRingContent, .hardwareMonitor)
        XCTAssertEqual(instanceContext.outerRingContent, .airPodsBattery)
        XCTAssertEqual(store.outerRingContent, .hardwareMonitor)
        XCTAssertEqual(instanceSnapshots.last?.outerRingContent, .airPodsBattery)

        instanceContext.batteryCriticalThreshold = 45
        storeContext.batteryCriticalThreshold = 15
        XCTAssertEqual(instanceContext.batteryCriticalThreshold, 45)
        XCTAssertEqual(storeContext.batteryCriticalThreshold, 15)
        XCTAssertEqual(store.batteryCriticalThreshold, 15)
        XCTAssertEqual(instanceSnapshots.last?.batteryCriticalThreshold, 45)
        XCTAssertEqual(instanceSnapshots.count, 2)

        storeContext.connectionCenterSource = .batteryPercentage
        instanceContext.connectionCenterSource = .inputSource
        storeContext.bottomIndicatorSource = .battery
        instanceContext.bottomIndicatorSource = .metric
        XCTAssertEqual(storeContext.connectionCenterSource, .batteryPercentage)
        XCTAssertEqual(instanceContext.connectionCenterSource, .inputSource)
        XCTAssertEqual(storeContext.bottomIndicatorSource, .battery)
        XCTAssertEqual(instanceContext.bottomIndicatorSource, .metric)
        XCTAssertEqual(store.connectionCenterSource, .batteryPercentage)
        XCTAssertEqual(store.bottomIndicatorSource, .battery)
        XCTAssertEqual(instanceSnapshots.last?.connectionCenterSource, .inputSource)
        XCTAssertEqual(instanceSnapshots.last?.bottomIndicatorSource, .metric)

        // The pages read the store context's snapshot for previews; it has to
        // track the store without adopting anything from the instance.
        XCTAssertEqual(storeContext.fields, IconLayerFields(settings: store))
        XCTAssertEqual(instanceContext.fields.batteryCriticalThreshold, 45)
        XCTAssertEqual(instanceContext.fields.bottomIndicatorSource, .metric)
    }

    /// The pages only see the context, so a store edit made elsewhere (menu bar,
    /// settings transfer, another bounds check) still has to invalidate them.
    func testStoreContextPublishesStoreChanges() {
        let context = SettingsIconEditorContext(store: store)
        let expectation = expectation(description: "context forwards store changes")
        var publishCount = 0
        context.objectWillChange
            .sink { _ in
                publishCount += 1
                if publishCount == 1 { expectation.fulfill() }
            }
            .store(in: &cancellables)

        store.outerRingContent = .airPodsBattery

        wait(for: [expectation], timeout: 1)
        XCTAssertGreaterThanOrEqual(publishCount, 1)
        XCTAssertEqual(context.outerRingContent, .airPodsBattery)
    }
}
