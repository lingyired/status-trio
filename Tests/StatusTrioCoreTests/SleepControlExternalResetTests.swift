import Combine
import XCTest
@testable import StatusTrioCore

private final class ExternalResetDisplayAssertion: DisplaySleepAsserting {
    func acquire() -> Bool { true }
    func release() {}
}

private final class ExternalResetClient: DisableSleepClienting, @unchecked Sendable {
    enum Failure: Error { case failed }

    private let lock = NSLock()
    private var storedDisableSleep = false
    private var failSet = false
    private var suspendReads = false
    private var storedSetCalls: [Bool] = []
    private var storedReadCalls = 0
    private var pendingReads: [CheckedContinuation<Bool, Error>] = []

    var disableSleep: Bool { lock.withLock { storedDisableSleep } }
    var setCalls: [Bool] { lock.withLock { storedSetCalls } }
    var readCalls: Int { lock.withLock { storedReadCalls } }
    var pendingReadCount: Int { lock.withLock { pendingReads.count } }

    func externalSet(_ value: Bool) {
        lock.withLock { storedDisableSleep = value }
    }

    func setFailSet(_ value: Bool) {
        lock.withLock { failSet = value }
    }

    func setSuspendReads(_ value: Bool) {
        lock.withLock { suspendReads = value }
    }

    func resumeRead(_ value: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Error>? in
            guard !pendingReads.isEmpty else { return nil }
            return pendingReads.removeFirst()
        }
        continuation?.resume(returning: value)
    }

    func protocolVersion() async throws -> Int { 3 }

    func readDisableSleep() async throws -> Bool {
        let shouldSuspend = lock.withLock { () -> Bool in
            storedReadCalls += 1
            return suspendReads
        }
        guard shouldSuspend else { return disableSleep }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { pendingReads.append(continuation) }
        }
    }

    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        try lock.withLock {
            if failSet { throw Failure.failed }
            storedSetCalls.append(enabled)
            storedDisableSleep = enabled
            return enabled
        }
    }
}

@MainActor
private final class ExternalResetReadiness: HelperReadinessProviding {
    var isReady = true
    private let subject = CurrentValueSubject<Bool, Never>(true)
    var readinessPublisher: AnyPublisher<Bool, Never> { subject.eraseToAnyPublisher() }
    var recoveryProbePublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    func setBackgroundRecoveryNeeded(_ needed: Bool) {}
    func verifyForUse() async -> Bool { isReady }
}

private final class ExternalResetOwnership: SleepOwnershipStoring {
    var ownsDisableSleep = false
}

@MainActor
private final class ExternalResetClamshell: ClamshellDisplayCoordinating {
    var isEnabled = false
    var isLidSleepActive = false
    func start() {}
    func stop() {}
}

private final class ManualPowerManagementNotifications:
    PowerManagementNotificationMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@MainActor () -> Void)?

    func start(handler: @escaping @MainActor () -> Void) {
        lock.withLock { self.handler = handler }
    }

    func stop() {
        lock.withLock { handler = nil }
    }

    func fire() {
        let handler = lock.withLock { self.handler }
        Task { @MainActor in handler?() }
    }
}

private final class ExternalResetClock: @unchecked Sendable {
    private let lock = NSLock()
    private var storedDate: Date

    init(_ date: Date) {
        storedDate = date
    }

    var date: Date { lock.withLock { storedDate } }

    func advance(by interval: TimeInterval) {
        lock.withLock { storedDate = storedDate.addingTimeInterval(interval) }
    }
}

@MainActor
final class SleepControlExternalResetTests: XCTestCase {
    private func make(
        client: ExternalResetClient,
        owner: ExternalResetOwnership,
        notifications: ManualPowerManagementNotifications,
        wakeCenter: NotificationCenter,
        clock: ExternalResetClock,
        readiness: ExternalResetReadiness = ExternalResetReadiness(),
        verificationInterval: TimeInterval = 30
    ) -> SleepControlController {
        SleepControlController(
            assertion: ExternalResetDisplayAssertion(),
            client: client,
            helperReadiness: readiness,
            ownership: owner,
            clamshellDisplay: ExternalResetClamshell(),
            powerManagementNotifications: notifications,
            wakeNotificationCenter: wakeCenter,
            now: { clock.date },
            lidDisableRetryDelays: [0, 0, 0],
            lidRecoveryRetryDelay: 0,
            lidVerificationDebounce: 0,
            lidWakeVerificationDelay: 0,
            lidVerificationInterval: verificationInterval,
            lidReadRetryDelays: [0, 0]
        )
    }

    private func battery(connected: Bool, percentage: Int = 50) -> BatteryStatus {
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

    func testPowerPreferenceWithNoActiveSessionDoesNotRead() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let notifications = ManualPowerManagementNotifications()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()

        notifications.fire()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(client.readCalls, 0)
    }

    func testPowerSourceChangeReassertsExternalResetAndKeepsDeadline() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let notifications = ManualPowerManagementNotifications()
        let control = make(
            client: client,
            owner: owner,
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertEqual(client.setCalls, [true])

        control.setLidTimer(.oneHour)
        let originalExpiry = try! XCTUnwrap(control.lidExpiry)
        clock.advance(by: 300)

        // The system value is rewritten behind the app's back. A source change
        // must read the real value instead of trusting the last session state.
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil {
            client.setCalls.count == 2 && control.isPreventingLidSleep
        }

        XCTAssertEqual(client.setCalls, [true, true])
        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertFalse(control.lidProtectionLost)
        XCTAssertEqual(control.lidTimer, .oneHour)
        XCTAssertEqual(control.lidExpiry, originalExpiry)
    }

    func testPowerPreferenceNotificationReassertsExternalReset() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let notifications = ManualPowerManagementNotifications()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        client.externalSet(false)
        notifications.fire()
        await waitUntil { client.setCalls.count == 2 && control.isPreventingLidSleep }
        XCTAssertEqual(client.setCalls, [true, true])
    }

    func testPanelOpenVerificationReassertsExternalReset() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        client.externalSet(false)
        control.verifyLidStateIfActive()
        await waitUntil { client.setCalls.count == 2 && control.isPreventingLidSleep }
        XCTAssertEqual(client.setCalls, [true, true])
    }

    func testSystemWakeReassertsExternalReset() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let wakeCenter = NotificationCenter()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: wakeCenter,
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        client.externalSet(false)
        wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitUntil { client.setCalls.count == 2 && control.isPreventingLidSleep }
        XCTAssertEqual(client.setCalls, [true, true])
    }

    func testPeriodicSessionCheckReassertsExternalReset() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock,
            verificationInterval: 0.01
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        client.externalSet(false)
        try? await Task.sleep(for: .milliseconds(100))
        await waitUntil { client.setCalls.count == 2 && control.isPreventingLidSleep }
        XCTAssertEqual(client.setCalls, [true, true])
    }

    func testFailedReassertMarksProtectionLost() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        control.setLidTimer(.oneHour)
        XCTAssertNotNil(control.lidExpiry)

        client.externalSet(false)
        client.setFailSet(true)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { control.lidProtectionLost }

        XCTAssertTrue(control.lidProtectionLost)
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertNil(control.lidExpiry)
    }

    func testManualDisableWinsOverInFlightVerification() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let notifications = ManualPowerManagementNotifications()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        control.start()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        client.externalSet(false)
        client.setSuspendReads(true)
        notifications.fire()
        await waitUntil { client.pendingReadCount == 1 }

        control.setLidSleep(false)
        await waitUntil { !control.isPreventingLidSleep }
        XCTAssertEqual(client.setCalls, [true, false])

        client.resumeRead(false)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(client.setCalls, [true, false], "a late verification must not re-enable")
        XCTAssertFalse(control.isPreventingLidSleep)
    }
}
