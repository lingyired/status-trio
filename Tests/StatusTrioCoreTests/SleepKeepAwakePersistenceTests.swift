import Combine
import XCTest
@testable import StatusTrioCore

private final class PersistedDisplayAssertion: DisplaySleepAsserting {
    var acquireResult = true
    private(set) var isHeld = false
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0

    func acquire() -> Bool {
        acquireCount += 1
        if acquireResult { isHeld = true }
        return acquireResult
    }

    func release() {
        guard isHeld else { return }
        isHeld = false
        releaseCount += 1
    }
}

private final class PersistedSystemAssertion: SystemSleepAsserting {
    var acquireResult = true
    private(set) var isHeld = false
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0

    func acquire() -> Bool {
        acquireCount += 1
        if acquireResult { isHeld = true }
        return acquireResult
    }

    func release() {
        guard isHeld else { return }
        isHeld = false
        releaseCount += 1
    }
}

private final class PersistedDisableSleepClient: DisableSleepClienting, @unchecked Sendable {
    var disableSleep: Bool
    var version = 3
    private(set) var setCalls: [Bool] = []
    private(set) var readCalls = 0

    init(disableSleep: Bool = false) {
        self.disableSleep = disableSleep
    }

    func protocolVersion() async throws -> Int { version }

    func readDisableSleep() async throws -> Bool {
        readCalls += 1
        return disableSleep
    }

    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        setCalls.append(enabled)
        disableSleep = enabled
        return enabled
    }
}

@MainActor
private final class PersistedHelperReadiness: HelperReadinessProviding {
    var isReady: Bool
    private let subject: CurrentValueSubject<Bool, Never>

    var readinessPublisher: AnyPublisher<Bool, Never> { subject.eraseToAnyPublisher() }

    init(isReady: Bool) {
        self.isReady = isReady
        subject = CurrentValueSubject(isReady)
    }

    func setReady(_ value: Bool) {
        isReady = value
        subject.send(value)
    }
}

@MainActor
private final class PersistedClamshellDisplay: ClamshellDisplayCoordinating {
    var isEnabled = true
    var isLidSleepActive = false

    func start() {}
    func stop() {}
}

private final class PersistedOwnership: SleepOwnershipStoring {
    var ownsDisableSleep = false
    var keepsDisplayAwakeUnlimited = false
    var keepsSystemAwakeUnlimited = false
    var keepsLidAwakeUnlimited = false
    var displayTimerPreset: SleepTimerDuration = .unlimited
    var systemTimerPreset: SleepTimerDuration = .unlimited
    var lidTimerPreset: SleepTimerDuration = .unlimited
}

@MainActor
final class SleepKeepAwakePersistenceTests: XCTestCase {
    private func make(
        assertion: PersistedDisplayAssertion = PersistedDisplayAssertion(),
        systemAssertion: PersistedSystemAssertion = PersistedSystemAssertion(),
        client: PersistedDisableSleepClient = PersistedDisableSleepClient(),
        readiness: PersistedHelperReadiness = PersistedHelperReadiness(isReady: true),
        ownership: PersistedOwnership = PersistedOwnership()
    ) -> SleepControlController {
        SleepControlController(
            assertion: assertion,
            systemAssertion: systemAssertion,
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            clamshellDisplay: PersistedClamshellDisplay(),
            powerManagementNotifications: PowerManagementNotificationMonitor(names: []),
            wakeNotificationCenter: NotificationCenter(),
            lidDisableRetryDelays: [0, 0, 0],
            lidRecoveryRetryDelay: 0,
            lidVerificationDebounce: 0,
            lidWakeVerificationDelay: 0,
            lidVerificationInterval: 60,
            lidReadRetryDelays: [0, 0]
        )
    }

    private func battery(connected: Bool, percentage: Int = 80) -> BatteryStatus {
        BatteryStatus(
            rawPercentage: percentage,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: connected
        )
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        iterations: Int = 2_000
    ) async {
        for _ in 0..<iterations {
            if condition() { return }
            await Task.yield()
        }
    }

    private func spin(_ iterations: Int = 100) async {
        for _ in 0..<iterations { await Task.yield() }
    }

    // MARK: - Store

    func testUserDefaultsStoreRoundTripsUnlimitedKeepAwakeFlags() throws {
        let suite = "StatusTrioCoreTests.SleepKeepAwake.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }

        let store = UserDefaultsSleepOwnershipStore(defaults: defaults)
        XCTAssertFalse(store.ownsDisableSleep)
        XCTAssertFalse(store.keepsDisplayAwakeUnlimited)
        XCTAssertFalse(store.keepsSystemAwakeUnlimited)
        XCTAssertFalse(store.keepsLidAwakeUnlimited)

        store.keepsDisplayAwakeUnlimited = true
        store.keepsLidAwakeUnlimited = true
        store.displayTimerPreset = .thirtyMinutes
        store.systemTimerPreset = .twoHours
        store.lidTimerPreset = .fourHours

        let reloaded = UserDefaultsSleepOwnershipStore(defaults: defaults)
        XCTAssertTrue(reloaded.keepsDisplayAwakeUnlimited)
        XCTAssertFalse(reloaded.keepsSystemAwakeUnlimited)
        XCTAssertTrue(reloaded.keepsLidAwakeUnlimited)
        XCTAssertEqual(reloaded.displayTimerPreset, .thirtyMinutes)
        XCTAssertEqual(reloaded.systemTimerPreset, .twoHours)
        XCTAssertEqual(reloaded.lidTimerPreset, .fourHours)
        XCTAssertFalse(reloaded.ownsDisableSleep)
        XCTAssertTrue(defaults.bool(forKey: UserDefaultsSleepOwnershipStore.keepsDisplayAwakeKey))
        XCTAssertTrue(defaults.bool(forKey: UserDefaultsSleepOwnershipStore.keepsLidAwakeKey))

        defaults.set("invalid-duration", forKey: UserDefaultsSleepOwnershipStore.displayTimerKey)
        XCTAssertEqual(reloaded.displayTimerPreset, .unlimited)
    }

    // MARK: - Local assertions

    func testUnlimitedDisplayAndSystemAwakeRestoreAfterRelaunch() {
        let store = PersistedOwnership()
        let firstDisplay = PersistedDisplayAssertion()
        let firstSystem = PersistedSystemAssertion()
        let first = make(
            assertion: firstDisplay,
            systemAssertion: firstSystem,
            ownership: store
        )
        first.setDisplaySleep(true)
        first.setSystemSleep(true)
        XCTAssertTrue(store.keepsDisplayAwakeUnlimited)
        XCTAssertTrue(store.keepsSystemAwakeUnlimited)

        first.stop()
        XCTAssertFalse(firstDisplay.isHeld)
        XCTAssertFalse(firstSystem.isHeld)
        XCTAssertTrue(store.keepsDisplayAwakeUnlimited)
        XCTAssertTrue(store.keepsSystemAwakeUnlimited)

        let secondDisplay = PersistedDisplayAssertion()
        let secondSystem = PersistedSystemAssertion()
        let second = make(
            assertion: secondDisplay,
            systemAssertion: secondSystem,
            ownership: store
        )
        second.start()
        defer { second.stop() }

        XCTAssertTrue(second.isPreventingDisplaySleep)
        XCTAssertTrue(secondDisplay.isHeld)
        XCTAssertEqual(second.displayTimer, .unlimited)
        XCTAssertTrue(second.isPreventingSystemSleep)
        XCTAssertTrue(secondSystem.isHeld)
        XCTAssertEqual(second.systemTimer, .unlimited)
    }

    func testFiniteTimersAreNotRestoredAfterRelaunch() {
        let store = PersistedOwnership()
        let first = make(ownership: store)
        first.setDisplaySleep(true)
        first.setDisplayTimer(.oneHour)
        first.setSystemSleep(true)
        first.setSystemTimer(.twoHours)
        XCTAssertFalse(store.keepsDisplayAwakeUnlimited)
        XCTAssertFalse(store.keepsSystemAwakeUnlimited)
        first.stop()

        let secondDisplay = PersistedDisplayAssertion()
        let secondSystem = PersistedSystemAssertion()
        let second = make(
            assertion: secondDisplay,
            systemAssertion: secondSystem,
            ownership: store
        )
        second.start()
        defer { second.stop() }

        XCTAssertFalse(second.isPreventingDisplaySleep)
        XCTAssertFalse(secondDisplay.isHeld)
        XCTAssertEqual(second.displayTimer, .oneHour)
        XCTAssertFalse(second.isPreventingSystemSleep)
        XCTAssertFalse(secondSystem.isHeld)
        XCTAssertEqual(second.systemTimer, .twoHours)
    }

    func testTimerPresetsPersistAcrossRelaunchWhileOff() {
        let store = PersistedOwnership()
        let first = make(ownership: store)
        first.setDisplayTimer(.thirtyMinutes)
        first.setSystemTimer(.oneHour)
        first.setLidTimer(.twoHours)
        XCTAssertEqual(store.displayTimerPreset, .thirtyMinutes)
        XCTAssertEqual(store.systemTimerPreset, .oneHour)
        XCTAssertEqual(store.lidTimerPreset, .twoHours)
        first.stop()

        let second = make(ownership: store)
        second.start()
        defer { second.stop() }

        XCTAssertEqual(second.displayTimer, .thirtyMinutes)
        XCTAssertEqual(second.systemTimer, .oneHour)
        XCTAssertEqual(second.lidTimer, .twoHours)
        XCTAssertFalse(second.isPreventingDisplaySleep)
        XCTAssertFalse(second.isPreventingSystemSleep)
        XCTAssertFalse(second.isPreventingLidSleep)
    }

    func testSwitchingBackToUnlimitedPersistsAgain() {
        let store = PersistedOwnership()
        let control = make(ownership: store)
        control.setDisplaySleep(true)
        control.setDisplayTimer(.oneHour)
        XCTAssertFalse(store.keepsDisplayAwakeUnlimited)

        control.setDisplayTimer(.unlimited)
        XCTAssertTrue(store.keepsDisplayAwakeUnlimited)
        control.stop()

        let assertion = PersistedDisplayAssertion()
        let restored = make(assertion: assertion, ownership: store)
        restored.start()
        defer { restored.stop() }
        XCTAssertTrue(restored.isPreventingDisplaySleep)
        XCTAssertTrue(assertion.isHeld)
    }

    func testTurningLocalKeepAwakeOffClearsPersistedIntent() {
        let store = PersistedOwnership()
        let control = make(ownership: store)
        control.setDisplaySleep(true)
        control.setSystemSleep(true)
        control.setDisplaySleep(false)
        control.setSystemSleep(false)
        XCTAssertFalse(store.keepsDisplayAwakeUnlimited)
        XCTAssertFalse(store.keepsSystemAwakeUnlimited)

        let assertion = PersistedDisplayAssertion()
        let systemAssertion = PersistedSystemAssertion()
        let restored = make(
            assertion: assertion,
            systemAssertion: systemAssertion,
            ownership: store
        )
        restored.start()
        defer { restored.stop() }
        XCTAssertFalse(restored.isPreventingDisplaySleep)
        XCTAssertFalse(assertion.isHeld)
        XCTAssertFalse(restored.isPreventingSystemSleep)
        XCTAssertFalse(systemAssertion.isHeld)
    }

    func testRefusedAssertionOnRestoreClearsOnlyThatIntent() {
        let store = PersistedOwnership()
        store.keepsDisplayAwakeUnlimited = true
        store.keepsSystemAwakeUnlimited = true
        let display = PersistedDisplayAssertion()
        display.acquireResult = false
        let system = PersistedSystemAssertion()

        let control = make(
            assertion: display,
            systemAssertion: system,
            ownership: store
        )
        control.start()
        defer { control.stop() }

        XCTAssertFalse(control.isPreventingDisplaySleep)
        XCTAssertFalse(store.keepsDisplayAwakeUnlimited)
        XCTAssertTrue(control.isPreventingSystemSleep)
        XCTAssertTrue(system.isHeld)
        XCTAssertTrue(store.keepsSystemAwakeUnlimited)
    }

    // MARK: - Lid sleep

    func testUnlimitedLidSleepRestoresAfterUpdateShutdownAndRelaunch() async {
        let store = PersistedOwnership()
        let client = PersistedDisableSleepClient()
        let first = make(client: client, ownership: store)
        first.updatePowerState(battery: battery(connected: true))
        first.setLidSleep(true)
        await waitUntil { first.isPreventingLidSleep && !first.isApplyingLidSleep }
        XCTAssertTrue(first.isPreventingLidSleep)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        await first.shutdown()
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(store.ownsDisableSleep)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        let second = make(client: client, ownership: store)
        second.start()
        defer { second.stop() }
        second.updatePowerState(battery: battery(connected: true))
        await waitUntil { second.isPreventingLidSleep && !second.isApplyingLidSleep }

        XCTAssertTrue(second.isPreventingLidSleep)
        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(store.ownsDisableSleep)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)
        XCTAssertEqual(client.setCalls.last, true)
    }

    func testFiniteLidTimerIsNotRestoredAfterRelaunch() async {
        let store = PersistedOwnership()
        let client = PersistedDisableSleepClient()
        let first = make(client: client, ownership: store)
        first.updatePowerState(battery: battery(connected: true))
        first.setLidTimer(.oneHour)
        first.setLidSleep(true)
        await waitUntil { first.isPreventingLidSleep && !first.isApplyingLidSleep }
        XCTAssertFalse(store.keepsLidAwakeUnlimited)

        await first.shutdown()
        let second = make(client: client, ownership: store)
        second.start()
        defer { second.stop() }
        second.updatePowerState(battery: battery(connected: true))
        await spin()

        XCTAssertFalse(second.isPreventingLidSleep)
        XCTAssertFalse(client.disableSleep)
        XCTAssertEqual(second.lidTimer, .oneHour)
        XCTAssertEqual(client.setCalls, [true, false])
    }

    func testTurningLidSleepOffClearsPersistedIntent() async {
        let store = PersistedOwnership()
        let client = PersistedDisableSleepClient()
        let first = make(client: client, ownership: store)
        first.updatePowerState(battery: battery(connected: true))
        first.setLidSleep(true)
        await waitUntil { first.isPreventingLidSleep && !first.isApplyingLidSleep }
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        first.setLidSleep(false)
        await waitUntil { !first.isPreventingLidSleep }
        XCTAssertFalse(store.keepsLidAwakeUnlimited)

        let callsBeforeRelaunch = client.setCalls.count
        let second = make(client: client, ownership: store)
        second.start()
        defer { second.stop() }
        second.updatePowerState(battery: battery(connected: true))
        await spin()

        XCTAssertFalse(second.isPreventingLidSleep)
        XCTAssertEqual(client.setCalls.count, callsBeforeRelaunch)
    }

    func testLidRestoreWaitsForHelperReadiness() async {
        let store = PersistedOwnership()
        store.keepsLidAwakeUnlimited = true
        let client = PersistedDisableSleepClient()
        let readiness = PersistedHelperReadiness(isReady: false)
        let control = make(client: client, readiness: readiness, ownership: store)
        control.start()
        defer { control.stop() }
        control.updatePowerState(battery: battery(connected: true))
        await spin()

        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        readiness.setReady(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(store.ownsDisableSleep)
    }

    func testLidRestoreWaitsForAllowedPowerPolicy() async {
        let store = PersistedOwnership()
        store.keepsLidAwakeUnlimited = true
        let client = PersistedDisableSleepClient()
        let control = make(client: client, ownership: store)
        control.allowsLidSleepOnBattery = false
        control.start()
        defer { control.stop() }
        control.updatePowerState(battery: battery(connected: false))
        await waitUntil { control.helperCapability == .available }
        await spin()

        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        control.updatePowerState(battery: battery(connected: true))
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(store.ownsDisableSleep)
    }

    func testLidRestoreAdoptsOwnedResidualWithoutClearingIt() async {
        let store = PersistedOwnership()
        store.keepsLidAwakeUnlimited = true
        store.ownsDisableSleep = true
        let client = PersistedDisableSleepClient(disableSleep: true)
        let control = make(client: client, ownership: store)
        control.start()
        defer { control.stop() }
        control.updatePowerState(battery: battery(connected: true))
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertTrue(store.ownsDisableSleep)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)
    }

    func testLidRestoreSurvivesLowBatteryUntilPowerReturns() async {
        let store = PersistedOwnership()
        store.keepsLidAwakeUnlimited = true
        let client = PersistedDisableSleepClient()
        let control = make(client: client, ownership: store)
        control.start()
        defer { control.stop() }
        control.updatePowerState(battery: battery(connected: false, percentage: 10))
        await waitUntil { control.helperCapability == .available }
        await spin()

        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertTrue(store.keepsLidAwakeUnlimited)

        control.updatePowerState(battery: battery(connected: true, percentage: 10))
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertTrue(client.disableSleep)
    }
}
