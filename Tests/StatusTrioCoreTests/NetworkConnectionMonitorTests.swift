import Network
import XCTest
@testable import StatusTrioCore

@MainActor
final class NetworkConnectionMonitorTests: XCTestCase {
    func testWiredPathUpdatePublishesTheWholePath() async {
        let pathMonitor = FakeNetworkPathMonitor()
        let monitor = NetworkConnectionMonitor(pathMonitor: pathMonitor)
        let updated = expectation(description: "path update published")
        let updateTask = Task {
            var iterator = monitor.updates.makeAsyncIterator()
            let path = await iterator.next()
            XCTAssertEqual(path?.connection, .ethernet)
            // The snapshot is forwarded whole: the popover reads the restriction
            // off the same update the connection arrives on, so dropping it here
            // would silently cost the row its second clause.
            XCTAssertEqual(path?.constrained, true)
            updated.fulfill()
        }

        monitor.start()
        pathMonitor.send(
            NetworkPathSnapshot(
                connected: true,
                wired: true,
                wireless: true,
                constrained: true
            )
        )
        await fulfillment(of: [updated], timeout: 1)

        XCTAssertEqual(pathMonitor.startCount, 1)
        updateTask.cancel()
        monitor.stop()
    }

    func testRecoverRestartsPathMonitoring() {
        let pathMonitor = FakeNetworkPathMonitor()
        let monitor = NetworkConnectionMonitor(pathMonitor: pathMonitor)

        monitor.start()
        monitor.recover()

        XCTAssertEqual(pathMonitor.startCount, 2)
        XCTAssertEqual(pathMonitor.cancelCount, 1)
        monitor.stop()
    }

    func testTunnelPathFallsBackToAvailableWiredInterface() {
        let snapshot = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ],
            constrained: false
        )

        XCTAssertTrue(snapshot.wired)
        XCTAssertFalse(snapshot.wireless)
        XCTAssertEqual(snapshot.connection, .ethernet)
    }

    func testTunnelPathFallsBackToAvailableWiFiInterface() {
        let snapshot = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en0", type: .wifi)
            ]
        )

        XCTAssertFalse(snapshot.wired)
        XCTAssertTrue(snapshot.wireless)
        XCTAssertEqual(snapshot.connection, .wifi)
    }

    func testTunnelPathRespectsPhysicalInterfaceOrder() {
        let wiredFirst = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet),
                NetworkPathInterface(name: "en0", type: .wifi)
            ],
            constrained: true
        )
        XCTAssertEqual(wiredFirst.connection, .ethernet)
        XCTAssertTrue(wiredFirst.wired)
        XCTAssertFalse(wiredFirst.wireless)
        XCTAssertTrue(wiredFirst.constrained)

        let wifiFirst = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en0", type: .wifi),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        XCTAssertEqual(wifiFirst.connection, .wifi)
        XCTAssertFalse(wifiFirst.wired)
        XCTAssertTrue(wifiFirst.wireless)
    }

    func testNonTunnelOtherPathDoesNotFallBackToPhysicalInterface() {
        let bridgeAndWired = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "bridge0", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        let bridgeAndWiFi = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "bridge0", type: .other),
                NetworkPathInterface(name: "en0", type: .wifi)
            ]
        )
        let bridgeBeforeTunnelAndWired = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "bridge0", type: .other),
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        let missingOther = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "en0", type: .wifi),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        let notUsingOther = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: false,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )

        for (name, snapshot) in [
            ("bridge + wired", bridgeAndWired),
            ("bridge + Wi-Fi", bridgeAndWiFi),
            ("bridge before tunnel + wired", bridgeBeforeTunnelAndWired),
            ("missing other", missingOther),
            ("usesOther == false", notUsingOther)
        ] {
            XCTAssertFalse(snapshot.wired, name)
            XCTAssertFalse(snapshot.wireless, name)
            XCTAssertEqual(snapshot.connection, .other, name)
        }
    }

    func testExplicitWiredAndWirelessSignalsAreNotOverriddenByAvailableInterfaces() {
        let wired = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: true,
            usesWireless: false,
            usesOther: false,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en0", type: .wifi)
            ]
        )
        XCTAssertTrue(wired.wired)
        XCTAssertFalse(wired.wireless)
        XCTAssertEqual(wired.connection, .ethernet)

        let wireless = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: true,
            usesOther: false,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        XCTAssertFalse(wireless.wired)
        XCTAssertTrue(wireless.wireless)
        XCTAssertEqual(wireless.connection, .wifi)

        let explicitSignalWithOther = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: true,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )
        XCTAssertFalse(explicitSignalWithOther.wired)
        XCTAssertTrue(explicitSignalWithOther.wireless)
        XCTAssertEqual(explicitSignalWithOther.connection, .wifi)
    }

    func testTunnelPathWithoutPhysicalInterfacesRemainsOther() {
        let snapshot = NetworkPathSnapshot.resolve(
            connected: true,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "lo0", type: .loopback)
            ]
        )

        XCTAssertEqual(snapshot.connection, .other)
    }

    func testDisconnectedTunnelPathRemainsOffline() {
        let snapshot = NetworkPathSnapshot.resolve(
            connected: false,
            usesWired: false,
            usesWireless: false,
            usesOther: true,
            availableInterfaces: [
                NetworkPathInterface(name: "utun4", type: .other),
                NetworkPathInterface(name: "en5", type: .wiredEthernet)
            ]
        )

        XCTAssertFalse(snapshot.wired)
        XCTAssertFalse(snapshot.wireless)
        XCTAssertEqual(snapshot.connection, .offline)
    }
}

private final class FakeNetworkPathMonitor: NetworkPathMonitoring {
    private(set) var startCount = 0
    private(set) var cancelCount = 0
    private var handler: ((NetworkPathSnapshot) -> Void)?

    func start(
        queue: DispatchQueue,
        handler: @escaping (NetworkPathSnapshot) -> Void
    ) {
        startCount += 1
        self.handler = handler
    }

    func cancel() {
        cancelCount += 1
        handler = nil
    }

    func send(_ snapshot: NetworkPathSnapshot) {
        handler?(snapshot)
    }
}
