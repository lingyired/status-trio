import XCTest
@testable import StatusTrioCore

/// Background demand must count ring instances, not only the main icon: an
/// instance that draws the input source, the AirPods ring or a Bluetooth centre
/// used to fall back silently because nothing started the shared monitor.
///
/// Bluetooth/AirPods demand now comes from the same dependency resolver the
/// scene uses, so these tests pin that the resolver sees ring instances too.
final class IconInstanceDemandWiringTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "StatusTrioCoreTests.IconInstanceDemandWiring.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func ring(
        center: ConnectionCenterSource = .network,
        outerRing: OuterRingContent = .systemBattery,
        enabled: Bool = true
    ) -> MenuBarInstance {
        var fields = IconLayerFields.classic
        fields.outerRingContent = outerRing
        fields.connectionCenterSource = center
        return MenuBarInstance(name: "Ring", isEnabled: enabled, content: .ring(fields))
    }

    @MainActor
    func testTheDependencyResolverSeesRingInstances() throws {
        let store = SettingsStore(defaults: defaults)
        store.updateMenuBarInstance(ring(outerRing: .airPodsBattery))

        let dependencies = IconAirPodsDemandWiring.ringInstanceDependencies(settings: store)
        XCTAssertTrue(dependencies.requiresAirPodsBattery)
        XCTAssertTrue(
            dependencies.requiresBluetoothMonitor,
            "an AirPods ring needs the shared Bluetooth device monitor"
        )
    }

    @MainActor
    func testADisabledInstanceAddsNoDemand() throws {
        let store = SettingsStore(defaults: defaults)
        store.updateMenuBarInstance(ring(outerRing: .airPodsBattery, enabled: false))

        let dependencies = IconAirPodsDemandWiring.ringInstanceDependencies(settings: store)
        XCTAssertFalse(dependencies.requiresAirPodsBattery)
        XCTAssertFalse(dependencies.requiresBluetoothMonitor)
    }

    @MainActor
    func testABluetoothCentreNeedsTheBluetoothMonitor() throws {
        let store = SettingsStore(defaults: defaults)
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .bluetoothDevice
        store.updateMenuBarInstance(MenuBarInstance(name: "BT", content: .ring(fields)))

        let dependencies = IconAirPodsDemandWiring.ringInstanceDependencies(settings: store)
        XCTAssertTrue(dependencies.requiresBluetoothMonitor)
        XCTAssertFalse(dependencies.requiresAirPodsBattery)
    }

    func testInputSourceDemandCountsRingInstances() {
        func configuration(_ instances: [MenuBarInstance]) -> MenuBarInstancesConfiguration {
            MenuBarInstancesConfiguration(instances: instances)
        }

        func instance(
            center: ConnectionCenterSource,
            enabled: Bool = true,
            caseDisplay: InputSourceCaseDisplay? = nil
        ) -> MenuBarInstance {
            var fields = IconLayerFields.classic
            fields.inputSourceCaseDisplay = caseDisplay
            fields.connectionCenterSource = center
            return MenuBarInstance(name: "Ring", isEnabled: enabled, content: .ring(fields))
        }

        XCTAssertTrue(AppEnvironment.ringInstancesNeedInputSource(
            configuration([instance(center: .inputSource)])
        ))
        XCTAssertFalse(AppEnvironment.ringInstancesNeedInputSource(
            configuration([instance(center: .network)])
        ))
        XCTAssertFalse(AppEnvironment.ringInstancesNeedInputSource(
            configuration([instance(center: .inputSource, enabled: false)])
        ), "a disabled instance must not keep the monitor alive")

        // The Caps Lock / Shift observer is a narrower demand than the TIS
        // reads: only `.follow` needs it. Fixed-letter and off modes (even
        // though they still draw the selected input source) must not start it.
        let panelOnly: Set<PopupSection> = [.inputSource]
        XCTAssertTrue(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .inputSource, enabledSections: [],
            instances: configuration([]), caseDisplay: .follow
        ))
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .inputSource, enabledSections: [],
            instances: configuration([]), caseDisplay: .uppercase
        ))
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .inputSource, enabledSections: [],
            instances: configuration([]), caseDisplay: .lowercase
        ))
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .inputSource, enabledSections: [],
            instances: configuration([]), caseDisplay: .off
        ))
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .network, enabledSections: panelOnly,
            instances: configuration([]), caseDisplay: .follow
        ), "the panel's input-source list never needs the modifier observer")

        // An instance with no explicit choice inherits the global one.
        XCTAssertTrue(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .network, enabledSections: [],
            instances: configuration([instance(center: .inputSource)]), caseDisplay: .follow
        ))
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .network, enabledSections: [],
            instances: configuration([instance(center: .inputSource)]), caseDisplay: .off
        ))
        XCTAssertTrue(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .network, enabledSections: [],
            instances: configuration([
                instance(center: .inputSource, caseDisplay: .follow)
            ]), caseDisplay: .lowercase
        ), "an instance that explicitly follows modifiers keeps the observer alive")
        XCTAssertFalse(AppEnvironment.inputSourceNeedsModifierObservation(
            centerSource: .inputSource, enabledSections: [],
            instances: configuration([
                instance(center: .inputSource, enabled: false, caseDisplay: .follow)
            ]), caseDisplay: .off
        ), "a disabled instance cannot demand the modifier observer")
    }
}
