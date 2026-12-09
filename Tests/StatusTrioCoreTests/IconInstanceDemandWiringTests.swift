import XCTest
@testable import StatusTrioCore

/// Background demand must count ring instances, not only the main icon: an
/// instance that draws the input source, the AirPods ring or a Bluetooth centre
/// used to fall back silently because nothing started the shared monitor.
final class IconInstanceDemandWiringTests: XCTestCase {
    private func ring(
        center: ConnectionCenterSource = .network,
        outerRing: OuterRingContent = .systemBattery,
        enabled: Bool = true
    ) -> MenuBarInstance {
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = center
        fields.outerRingContent = outerRing
        return MenuBarInstance(name: "Ring", isEnabled: enabled, content: .ring(fields))
    }

    private func configuration(_ instances: [MenuBarInstance]) -> MenuBarInstancesConfiguration {
        MenuBarInstancesConfiguration(instances: instances)
    }

    func testInputSourceDemandCountsRingInstances() {
        XCTAssertTrue(AppEnvironment.ringInstancesNeedInputSource(
            configuration([ring(center: .inputSource)])
        ))
        XCTAssertFalse(AppEnvironment.ringInstancesNeedInputSource(
            configuration([ring(center: .network)])
        ))
        XCTAssertFalse(AppEnvironment.ringInstancesNeedInputSource(
            configuration([ring(center: .inputSource, enabled: false)])
        ), "a disabled instance must not keep the monitor alive")
    }

    func testAirPodsDemandCountsRingInstances() {
        XCTAssertTrue(IconAirPodsDemandWiring.ringInstancesNeedAirPodsBattery(
            configuration([ring(outerRing: .airPodsBattery)])
        ))
        XCTAssertFalse(IconAirPodsDemandWiring.ringInstancesNeedAirPodsBattery(
            configuration([ring(outerRing: .systemBattery)])
        ))
        XCTAssertFalse(IconAirPodsDemandWiring.ringInstancesNeedAirPodsBattery(
            configuration([ring(outerRing: .airPodsBattery, enabled: false)])
        ))
    }

    func testBluetoothDemandCountsRingInstances() {
        XCTAssertTrue(IconAirPodsDemandWiring.ringInstancesNeedBluetoothMonitor(
            configuration([ring(center: .bluetoothDevice)])
        ))
        XCTAssertTrue(IconAirPodsDemandWiring.ringInstancesNeedBluetoothMonitor(
            configuration([ring(outerRing: .airPodsBattery)])
        ))
        XCTAssertFalse(IconAirPodsDemandWiring.ringInstancesNeedBluetoothMonitor(
            configuration([ring(center: .network)])
        ))
        XCTAssertFalse(IconAirPodsDemandWiring.ringInstancesNeedBluetoothMonitor(
            configuration([ring(center: .bluetoothDevice, enabled: false)])
        ))
    }
}
