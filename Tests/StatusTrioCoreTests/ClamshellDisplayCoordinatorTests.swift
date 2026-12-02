import os
import XCTest
@testable import StatusTrioCore

private final class FakeLidMonitor: LidStateMonitoring {
    private(set) var currentState: ClamshellLidState = .unknown
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var onChange: ((ClamshellLidState) -> Void)?

    func start(onChange: @escaping (ClamshellLidState) -> Void) {
        startCount += 1
        self.onChange = onChange
        onChange(currentState)
    }

    func stop() {
        stopCount += 1
        onChange = nil
    }

    func send(_ state: ClamshellLidState) {
        currentState = state
        onChange?(state)
    }
}

private final class FakeTopologyProvider: DisplayTopologyProviding, @unchecked Sendable {
    var topology: DisplayTopology = .internalOnly
    var onRead: (() -> Void)?

    func currentTopology() -> DisplayTopology {
        onRead?()
        return topology
    }
}

private final class FakeDisplaySleepCommand: DisplaySleepCommandRunning, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: 0)
    var gate: AsyncGate?

    var callCount: Int {
        lock.withLock { $0 }
    }

    func sleepDisplays() async -> Bool {
        lock.withLock { $0 += 1 }
        if let gate {
            await gate.wait()
        }
        return true
    }
}

private actor AsyncGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
final class ClamshellDisplayCoordinatorTests: XCTestCase {
    private struct Harness {
        let coordinator: ClamshellDisplayCoordinator
        let monitor: FakeLidMonitor
        let topology: FakeTopologyProvider
        let command: FakeDisplaySleepCommand
    }

    private func make() -> Harness {
        let monitor = FakeLidMonitor()
        let topology = FakeTopologyProvider()
        let command = FakeDisplaySleepCommand()
        let coordinator = ClamshellDisplayCoordinator(
            lidMonitor: monitor,
            topologyProvider: topology,
            displaySleepCommand: command
        )
        return Harness(
            coordinator: coordinator,
            monitor: monitor,
            topology: topology,
            command: command
        )
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        iterations: Int = 300
    ) async {
        for _ in 0..<iterations {
            if condition() { return }
            await Task.yield()
        }
    }

    func testClosedLidDoesNothingWhileLidSleepIsInactive() async {
        let harness = make()
        harness.coordinator.start()
        harness.monitor.send(.closed)

        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 0)
    }

    func testClosedLidDoesNothingWhenSettingIsOff() async {
        let harness = make()
        harness.coordinator.isEnabled = false
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 0)
    }

    func testInternalOnlyDisplaySleepsOnceOnClose() async {
        let harness = make()
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await waitUntil { harness.command.callCount == 1 }
        XCTAssertEqual(harness.command.callCount, 1)
    }

    func testExternalDisplaySkipsGlobalDisplaySleep() async {
        let harness = make()
        harness.topology.topology = .externalPresent
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await Task.yield()
        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 0)
    }

    func testUnknownTopologySkipsGlobalDisplaySleep() async {
        let harness = make()
        harness.topology.topology = .unknown
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await Task.yield()
        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 0)
    }

    func testDuplicateClosedNotificationsRunOneCommand() async {
        let harness = make()
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)
        harness.monitor.send(.closed)

        await waitUntil { harness.command.callCount == 1 }
        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 1)
    }

    func testEnablingWhileLidIsAlreadyClosedSleepsDisplay() async {
        let harness = make()
        harness.monitor.send(.closed)
        harness.coordinator.start()
        XCTAssertEqual(harness.command.callCount, 0)

        harness.coordinator.isLidSleepActive = true

        await waitUntil { harness.command.callCount == 1 }
        XCTAssertEqual(harness.command.callCount, 1)
    }

    func testOpenCancelsPendingRequestBeforeCommandRuns() async {
        let harness = make()
        let readStarted = expectation(description: "topology read started")
        let release = DispatchSemaphore(value: 0)
        harness.topology.onRead = {
            readStarted.fulfill()
            release.wait()
        }
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await fulfillment(of: [readStarted], timeout: 2)
        harness.monitor.send(.open)
        release.signal()
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(harness.command.callCount, 0)
    }

    func testTurningOffLidSleepCancelsInFlightCommand() async {
        let harness = make()
        let gate = AsyncGate()
        harness.command.gate = gate
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)

        await waitUntil { harness.command.callCount == 1 }
        harness.coordinator.isLidSleepActive = false
        await gate.open()

        // Re-enabling while the lid is still closed is allowed to request a
        // fresh sleep; the cancelled request must not run a second command.
        harness.coordinator.isLidSleepActive = true
        await waitUntil { harness.command.callCount == 2 }
        await Task.yield()
        XCTAssertEqual(harness.command.callCount, 2)
    }

    func testOpenThenCloseRequestsOnlyTheLatestClose() async {
        let harness = make()
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)
        await waitUntil { harness.command.callCount == 1 }

        harness.monitor.send(.open)
        harness.monitor.send(.closed)
        await waitUntil { harness.command.callCount == 2 }
        await Task.yield()

        XCTAssertEqual(harness.command.callCount, 2)
    }

    func testStopCancelsPendingRequestAndStopsMonitor() async {
        let harness = make()
        let readStarted = expectation(description: "topology read started")
        let release = DispatchSemaphore(value: 0)
        harness.topology.onRead = {
            readStarted.fulfill()
            release.wait()
        }
        harness.coordinator.start()
        harness.coordinator.isLidSleepActive = true
        harness.monitor.send(.closed)
        await fulfillment(of: [readStarted], timeout: 2)

        harness.coordinator.stop()
        release.signal()
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(harness.command.callCount, 0)
        XCTAssertEqual(harness.monitor.stopCount, 1)
    }
}
