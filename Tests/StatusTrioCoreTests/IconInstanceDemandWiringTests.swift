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

        func instance(center: ConnectionCenterSource, enabled: Bool = true) -> MenuBarInstance {
            var fields = IconLayerFields.classic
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
    }
}
