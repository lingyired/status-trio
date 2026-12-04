import AppKit
import Combine
import Foundation
import PowerHelperProtocol
import XCTest
@testable import StatusTrioCore

@MainActor
final class FanControlControllerTests: XCTestCase {
    func testRemainsDormantAtLaunchWhenDisabledAndNoResidualExists() async throws {
        let client = FakeFanControlClient(modes: [.automatic, .automatic])
        let readiness = FakeFanHelperReadiness(isReady: true)
        let ownership = InMemoryFanOwnershipStore(ownsFanOverride: false)
        let controller = FanControlController(
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            sleepNotificationCenter: NotificationCenter(),
            readRetryDelays: []
        )

        controller.start()
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(client.protocolVersionCalls, 0)
        XCTAssertEqual(client.readCalls, 0)
        XCTAssertEqual(client.writeCalls.count, 0)
        XCTAssertFalse(controller.needsTerminationCleanup)
        controller.stop()
    }

    func testUnifiedAndIndependentModesAndCollapsingMixedState() async throws {
        let client = FakeFanControlClient(modes: [.automatic, .automatic])
        let readiness = FakeFanHelperReadiness(isReady: true)
        let ownership = InMemoryFanOwnershipStore()
        let controller = FanControlController(
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            sleepNotificationCenter: NotificationCenter(),
            readRetryDelays: []
        )

        controller.start()
        controller.setEnabled(true)
        await waitUntil { controller.modes == [.automatic, .automatic] }
        XCTAssertEqual(controller.unifiedSelection(fanCount: 2), .automatic)

        // Independent control on fan 0 -> mixed selection.
        controller.setIndependent(true)
        controller.setFan(0, mode: .max)
        await waitUntil { controller.modes == [.max, .automatic] }
        XCTAssertTrue(ownership.ownsFanOverride)
        XCTAssertEqual(controller.unifiedSelection(fanCount: 2), .mixed)

        // Turning independent mode off while mixed safely normalizes back to Auto.
        controller.setIndependent(false)
        await waitUntil { controller.modes == [.automatic, .automatic] }
        XCTAssertFalse(ownership.ownsFanOverride)
        XCTAssertEqual(controller.unifiedSelection(fanCount: 2), .automatic)

        // Unified Full Speed sets all fans and marks termination cleanup needed.
        controller.setAllFans(.max)
        await waitUntil { controller.modes == [.max, .max] }
        XCTAssertTrue(ownership.ownsFanOverride)
        XCTAssertTrue(controller.needsTerminationCleanup)
        XCTAssertEqual(controller.unifiedSelection(fanCount: 2), .max)

        await controller.shutdown()
        XCTAssertFalse(ownership.ownsFanOverride)
        let afterShutdown = await client.currentModes()
        XCTAssertEqual(afterShutdown, [.automatic, .automatic])
    }

    func testOptOutAndSystemSleepAutomaticallyRestoreAutomaticCooling() async throws {
        let client = FakeFanControlClient(modes: [.automatic, .automatic])
        let readiness = FakeFanHelperReadiness(isReady: true)
        let ownership = InMemoryFanOwnershipStore()
        let sleepCenter = NotificationCenter()
        let controller = FanControlController(
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            sleepNotificationCenter: sleepCenter,
            readRetryDelays: []
        )

        controller.start()
        controller.setEnabled(true)
        controller.setAllFans(.max)
        await waitUntil { controller.modes == [.max, .max] }

        // System sleep restores automatic mode immediately.
        sleepCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        await waitUntil { controller.modes == [.automatic, .automatic] }
        XCTAssertFalse(ownership.ownsFanOverride)

        // Re-enable Max, then turn off `controlsFans` in Settings -> restores Auto.
        controller.setAllFans(.max)
        await waitUntil { controller.modes == [.max, .max] }
        controller.setEnabled(false)
        await waitUntil { !ownership.ownsFanOverride }
        let afterOptOut = await client.currentModes()
        XCTAssertEqual(afterOptOut, [.automatic, .automatic])
        controller.stop()
    }

    func testPostCrashResidualMarkerRecoversAutomaticOnNextLaunch() async throws {
        let client = FakeFanControlClient(modes: [.max, .max])
        let readiness = FakeFanHelperReadiness(isReady: true)
        let ownership = InMemoryFanOwnershipStore(ownsFanOverride: true)
        let controller = FanControlController(
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            sleepNotificationCenter: NotificationCenter(),
            readRetryDelays: []
        )

        // Even with `controlsFans` still off, startup cleans up our leftover override.
        controller.start()
        await waitUntil { !ownership.ownsFanOverride }
        let recovered = await client.currentModes()
        XCTAssertEqual(recovered, [.automatic, .automatic])
        controller.stop()
    }

    func testOutdatedHelperReportsNeedsUpdateWithoutSendingFanWrites() async throws {
        let client = FakeFanControlClient(
            protocolVersion: PowerHelperProtocolVersion.disableSleep,
            modes: [.automatic]
        )
        let readiness = FakeFanHelperReadiness(isReady: true)
        let controller = FanControlController(
            client: client,
            helperReadiness: readiness,
            ownership: InMemoryFanOwnershipStore(),
            sleepNotificationCenter: NotificationCenter(),
            readRetryDelays: []
        )

        controller.start()
        controller.setEnabled(true)
        await waitUntil { controller.helperCapability == .needsUpdate }
        XCTAssertEqual(controller.unavailableReason, .helperNeedsUpdate)

        controller.setAllFans(.max)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(client.writeCalls.count, 0)
        controller.stop()
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "Timed out waiting for condition")
    }
}

// MARK: - Test Doubles

private final class InMemoryFanOwnershipStore: FanControlOwnershipStoring {
    var ownsFanOverride: Bool

    init(ownsFanOverride: Bool = false) {
        self.ownsFanOverride = ownsFanOverride
    }
}

@MainActor
private final class FakeFanHelperReadiness: HelperReadinessProviding {
    var isReady: Bool {
        didSet { readinessSubject.send(isReady) }
    }
    private let readinessSubject: CurrentValueSubject<Bool, Never>
    private let recoverySubject = PassthroughSubject<Void, Never>()
    private(set) var recoveryOwners: Set<String> = []

    init(isReady: Bool) {
        self.isReady = isReady
        self.readinessSubject = CurrentValueSubject(isReady)
    }

    var readinessPublisher: AnyPublisher<Bool, Never> {
        readinessSubject.eraseToAnyPublisher()
    }

    var recoveryProbePublisher: AnyPublisher<Void, Never> {
        recoverySubject.eraseToAnyPublisher()
    }

    func setBackgroundRecoveryNeeded(_ needed: Bool, owner: String) {
        if needed {
            recoveryOwners.insert(owner)
        } else {
            recoveryOwners.remove(owner)
        }
    }
}

private actor FakeFanControlClientState {
    var modes: [FanControlMode]
    var protocolVersionCalls = 0
    var readCalls = 0
    var writeCalls: [(FanControlMode, Int)] = []

    init(modes: [FanControlMode]) {
        self.modes = modes
    }

    func recordProtocol() { protocolVersionCalls += 1 }
    func read() -> [FanControlMode] {
        readCalls += 1
        return modes
    }
    func write(_ mode: FanControlMode, fanIndex: Int) -> [FanControlMode] {
        writeCalls.append((mode, fanIndex))
        if fanIndex == FanControlCommand.allFansIndex {
            modes = Array(repeating: mode, count: modes.count)
        } else if modes.indices.contains(fanIndex) {
            modes[fanIndex] = mode
        }
        return modes
    }
}

private final class FakeFanControlClient: FanControlClienting, @unchecked Sendable {
    private let version: Int
    private let state: FakeFanControlClientState

    init(
        protocolVersion: Int = PowerHelperProtocolVersion.fanControl,
        modes: [FanControlMode]
    ) {
        self.version = protocolVersion
        self.state = FakeFanControlClientState(modes: modes)
    }

    private let lock = NSLock()
    private var _protocolVersionCalls = 0
    private var _readCalls = 0
    private var _writeCalls: [(FanControlMode, Int)] = []

    var protocolVersionCalls: Int {
        lock.lock()
        defer { lock.unlock() }
        return _protocolVersionCalls
    }

    var readCalls: Int {
        lock.lock()
        defer { lock.unlock() }
        return _readCalls
    }

    var writeCalls: [(FanControlMode, Int)] {
        lock.lock()
        defer { lock.unlock() }
        return _writeCalls
    }

    func protocolVersion() async throws -> Int {
        lock.withLock { _protocolVersionCalls += 1 }
        await state.recordProtocol()
        return version
    }

    func readFanControlModes() async throws -> [FanControlMode] {
        lock.withLock { _readCalls += 1 }
        return await state.read()
    }

    func setFanControlMode(_ mode: FanControlMode, fanIndex: Int) async throws -> [FanControlMode] {
        lock.withLock { _writeCalls.append((mode, fanIndex)) }
        return await state.write(mode, fanIndex: fanIndex)
    }

    func currentModes() async -> [FanControlMode] {
        await state.modes
    }
}
