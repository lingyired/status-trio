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
    private var landSetAndThrowOnce = false
    private var suspendReads = false
    private var suspendReadOnCall: Int?
    private var failReadOnCall: Int?
    private var suspendSetOnCall: Int?
    private var storedSetCalls: [Bool] = []
    private var storedReadCalls = 0
    private var pendingReads: [CheckedContinuation<Bool, Error>] = []
    private var pendingSets: [(Bool, CheckedContinuation<Bool, Error>)] = []

    var disableSleep: Bool { lock.withLock { storedDisableSleep } }
    var setCalls: [Bool] { lock.withLock { storedSetCalls } }
    var readCalls: Int { lock.withLock { storedReadCalls } }
    var pendingReadCount: Int { lock.withLock { pendingReads.count } }
    var pendingSetCount: Int { lock.withLock { pendingSets.count } }

    func externalSet(_ value: Bool) {
        lock.withLock { storedDisableSleep = value }
    }

    func setFailSet(_ value: Bool) {
        lock.withLock { failSet = value }
    }

    func setLandSetAndThrowOnce() {
        lock.withLock { landSetAndThrowOnce = true }
    }

    func setSuspendReads(_ value: Bool) {
        lock.withLock { suspendReads = value }
    }

    func setSuspendReadOnCall(_ call: Int) {
        lock.withLock { suspendReadOnCall = call }
    }

    func setFailReadOnCall(_ call: Int) {
        lock.withLock { failReadOnCall = call }
    }

    func setSuspendSetOnCall(_ call: Int) {
        lock.withLock { suspendSetOnCall = call }
    }

    func resumeRead(_ value: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Error>? in
            guard !pendingReads.isEmpty else { return nil }
            return pendingReads.removeFirst()
        }
        continuation?.resume(returning: value)
    }

    func failPendingRead() {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Error>? in
            guard !pendingReads.isEmpty else { return nil }
            return pendingReads.removeFirst()
        }
        continuation?.resume(
            throwing: HighPowerModeClientError.rejected("DS-R5: unparseable pmset output")
        )
    }

    func resumeSet(_ value: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Error>? in
            guard !pendingSets.isEmpty else { return nil }
            storedDisableSleep = value
            return pendingSets.removeFirst().1
        }
        continuation?.resume(returning: value)
    }

    func protocolVersion() async throws -> Int { 3 }

    func readDisableSleep() async throws -> Bool {
        enum ReadDecision {
            case value(Bool)
            case fail
            case suspend
        }
        let decision = lock.withLock { () -> ReadDecision in
            storedReadCalls += 1
            if failReadOnCall == storedReadCalls {
                failReadOnCall = nil
                return .fail
            }
            if suspendReads || suspendReadOnCall == storedReadCalls {
                suspendReadOnCall = nil
                return .suspend
            }
            return .value(storedDisableSleep)
        }
        switch decision {
        case .value(let value):
            return value
        case .fail:
            throw Failure.failed
        case .suspend:
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { pendingReads.append(continuation) }
            }
        }
    }

    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        enum SetDecision {
            case complete(Bool)
            case fail
            case landAndThrow
            case suspend
        }
        let decision = lock.withLock { () -> SetDecision in
            storedSetCalls.append(enabled)
            if failSet { return .fail }
            if landSetAndThrowOnce {
                landSetAndThrowOnce = false
                storedDisableSleep = enabled
                return .landAndThrow
            }
            if suspendSetOnCall == storedSetCalls.count {
                suspendSetOnCall = nil
                return .suspend
            }
            storedDisableSleep = enabled
            return .complete(enabled)
        }
        switch decision {
        case .complete(let value):
            return value
        case .fail, .landAndThrow:
            throw Failure.failed
        case .suspend:
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { pendingSets.append((enabled, continuation)) }
            }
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
    func setReady(_ value: Bool) {
        isReady = value
        subject.send(value)
    }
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
        verificationInterval: TimeInterval = 30,
        recoveryRetryDelay: TimeInterval = 0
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
            lidRecoveryRetryDelay: recoveryRetryDelay,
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

    private func startOwnedLidSleep(_ control: SleepControlController) async {
        control.start()
        await waitUntil { control.helperCapability == .available }
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertTrue(control.isPreventingLidSleep)
    }

    private func triggerUnconfirmedReassert(
        client: ExternalResetClient,
        control: SleepControlController
    ) async {
        client.setLandSetAndThrowOnce()
        client.setFailReadOnCall(5)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.setCalls.count == 2 }
        await waitUntil { !control.isApplyingLidSleep }
        for _ in 0..<20 { await Task.yield() }
    }

    private func suspendReassertWrite(
        client: ExternalResetClient,
        control: SleepControlController
    ) async {
        client.setSuspendSetOnCall(2)
        client.externalSet(false)
        control.verifyLidStateIfActive()
        await waitUntil { client.pendingSetCount == 1 }
        XCTAssertFalse(control.isPreventingLidSleep)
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
        await waitUntil { client.pendingReadCount == 2 }
        XCTAssertEqual(client.setCalls, [true, false])

        client.resumeRead(false)
        client.resumeRead(false)
        await waitUntil { !control.isPreventingLidSleep }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(client.setCalls, [true, false], "a late verification must not re-enable")
        XCTAssertFalse(control.isPreventingLidSleep)
    }

    // MARK: - Task 1: durable ownership and bounded cleanup

    func testLostReassertReplyAndReadbackRetainDurableOwnership() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            recoveryRetryDelay: 60
        )
        await startOwnedLidSleep(control)

        await triggerUnconfirmedReassert(client: client, control: control)

        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(owner.ownsDisableSleep)
        XCTAssertTrue(control.needsTerminationCleanup)
        XCTAssertFalse(control.isPreventingLidSleep)
        control.stop()
    }

    func testFailedReassertReadDoesNotCleanUpLaterExternalEnable() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            recoveryRetryDelay: 60
        )
        await startOwnedLidSleep(control)
        XCTAssertTrue(owner.ownsDisableSleep)

        // The drift check conclusively reads false. Hold the re-assert's own
        // read so this app never gets to attempt an enable write.
        let reassertReadCall = client.readCalls + 2
        client.setSuspendReadOnCall(reassertReadCall)
        client.externalSet(false)
        control.verifyLidStateIfActive()
        await waitUntil { client.pendingReadCount == 1 }
        XCTAssertEqual(client.readCalls, reassertReadCall)
        XCTAssertFalse(
            owner.ownsDisableSleep,
            "the confirmed off value must not stay covered by our old ownership claim"
        )

        // Another tool enables the value, then the re-assert read fails without
        // ever writing. Shutdown must not treat that external value as residue.
        client.externalSet(true)
        client.failPendingRead()
        await waitUntil { control.lidProtectionLost && !control.isApplyingLidSleep }
        XCTAssertFalse(control.needsTerminationCleanup)

        await control.shutdown()
        XCTAssertEqual(
            client.setCalls,
            [true],
            "a re-assert that never wrote must not clean up another tool's later value"
        )
        XCTAssertTrue(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        control.stop()
    }

    func testReconnectClearsUnconfirmedReassertOwnership() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let readiness = ExternalResetReadiness()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            readiness: readiness,
            recoveryRetryDelay: 60
        )
        await startOwnedLidSleep(control)
        await triggerUnconfirmedReassert(client: client, control: control)
        XCTAssertTrue(owner.ownsDisableSleep)

        readiness.setReady(false)
        await waitUntil { control.helperCapability == .unavailable }
        readiness.setReady(true)
        await waitUntil { !owner.ownsDisableSleep }

        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(control.needsTerminationCleanup)
        control.stop()
    }

    func testShutdownClearsUnconfirmedReassertOwnership() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            recoveryRetryDelay: 60
        )
        await startOwnedLidSleep(control)
        await triggerUnconfirmedReassert(client: client, control: control)
        XCTAssertTrue(owner.ownsDisableSleep)

        await control.shutdown()

        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
    }

    func testRestartClearsOwnershipAfterDisconnectedShutdown() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let readiness = ExternalResetReadiness()
        let notifications = ManualPowerManagementNotifications()
        let control = make(
            client: client,
            owner: owner,
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            readiness: readiness,
            recoveryRetryDelay: 60
        )
        await startOwnedLidSleep(control)
        await triggerUnconfirmedReassert(client: client, control: control)
        XCTAssertTrue(owner.ownsDisableSleep)

        readiness.setReady(false)
        await waitUntil { control.helperCapability == .unavailable }
        await control.shutdown()
        XCTAssertTrue(owner.ownsDisableSleep)
        XCTAssertTrue(client.disableSleep)

        let restarted = make(
            client: client,
            owner: owner,
            notifications: notifications,
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_001))
        )
        restarted.start()
        await waitUntil { !owner.ownsDisableSleep }

        XCTAssertFalse(client.disableSleep)
        restarted.stop()
    }

    func testStartupLeavesUnownedExternalDisableSleepAlone() async {
        let client = ExternalResetClient()
        client.externalSet(true)
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )

        control.start()
        await waitUntil { control.helperCapability == .available }
        for _ in 0..<40 { await Task.yield() }

        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertFalse(owner.ownsDisableSleep)
        control.stop()
    }

    func testSupersededReadFailureDoesNotClearNewerEnableIntent() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )
        control.start()
        await waitUntil { control.helperCapability == .available }
        client.setSuspendReadOnCall(1)
        control.setLidSleep(true)
        await waitUntil { client.pendingReadCount == 1 }

        control.setLidSleep(false)
        control.setLidSleep(true)
        client.failPendingRead()
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertTrue(owner.ownsDisableSleep)
        XCTAssertEqual(client.setCalls, [true])
        XCTAssertEqual(
            client.readCalls,
            3,
            "the superseded read must not enter the retry loop; the write still needs confirmation"
        )
        control.stop()
    }

    // MARK: - Task 2: timer expiry wins over residual re-assertion

    func testTimerExpiryDuringReassertReadbackDoesNotReenable() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }
        XCTAssertEqual(client.setCalls, [true])

        control.lidTimerFired()
        client.resumeRead(false)
        await waitUntil { client.pendingReadCount == 0 }
        await waitUntil { !control.isApplyingLidSleep }
        for _ in 0..<40 { await Task.yield() }

        XCTAssertEqual(client.setCalls, [true])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertNil(control.lidExpiry)
        XCTAssertEqual(control.notice, .timerEnded)
        control.stop()
    }

    func testTimerExpiryDuringReassertWriteClosesAfterWriteLands() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendSetOnCall(2)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingSetCount == 1 }
        XCTAssertEqual(client.setCalls, [true, true])

        control.lidTimerFired()
        client.resumeSet(true)
        await waitUntil { client.setCalls.count == 3 }
        await waitUntil { !control.isApplyingLidSleep }
        for _ in 0..<40 { await Task.yield() }

        XCTAssertEqual(client.setCalls, [true, true, false])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertEqual(control.notice, .timerEnded)
        control.stop()
    }

    func testTimerChangeDuringReassertUsesNewDeadline() async {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let clock = ExternalResetClock(start)
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }

        clock.advance(by: 60)
        control.setLidTimer(.thirtyMinutes)
        client.resumeRead(false)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        XCTAssertEqual(control.lidTimer, .thirtyMinutes)
        XCTAssertEqual(control.lidExpiry, clock.date.addingTimeInterval(30 * 60))
        XCTAssertEqual(client.setCalls, [true, true])
        control.stop()
    }

    func testManualDisableDuringReassertWriteClosesAfterWriteLands() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )
        await startOwnedLidSleep(control)
        await suspendReassertWrite(client: client, control: control)

        control.setLidSleep(false)
        client.resumeSet(true)
        await waitUntil { client.setCalls.count == 3 }
        await waitUntil { !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true, false])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        control.stop()
    }

    func testUnplugDuringReassertWriteClosesAfterWriteLands() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )
        control.allowsLidSleepOnBattery = false
        await startOwnedLidSleep(control)
        await suspendReassertWrite(client: client, control: control)

        control.updatePowerState(battery: battery(connected: false, percentage: 50))
        client.resumeSet(true)
        await waitUntil { client.setCalls.count == 3 }
        await waitUntil { !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true, false])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertEqual(control.notice, .turnedOffUnplugged)
        control.stop()
    }

    func testLowBatteryDuringReassertWriteClosesAfterWriteLands() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )
        await startOwnedLidSleep(control)
        await suspendReassertWrite(client: client, control: control)

        control.updatePowerState(battery: battery(connected: false, percentage: 10))
        client.resumeSet(true)
        await waitUntil { client.setCalls.count == 3 }
        await waitUntil { !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true, false])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertEqual(control.notice, .turnedOffLowBattery)
        control.stop()
    }

    // MARK: - Task 6: recovery must re-check the lid deadline around writes

    func testRecoveryPrecheckDoesNotWriteAfterDeadlinePasses() async {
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
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)
        XCTAssertNotNil(control.lidExpiry)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }
        XCTAssertEqual(client.setCalls, [true])

        clock.advance(by: 60 * 60)
        client.resumeRead(false)
        await waitUntil { !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true])
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertNil(control.lidExpiry)
        XCTAssertEqual(control.notice, .timerEnded)
        control.stop()
    }

    func testRecoveryWriteThatLandsAfterDeadlineIsClosedAgain() async {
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
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendSetOnCall(2)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingSetCount == 1 }
        XCTAssertEqual(client.setCalls, [true, true])

        clock.advance(by: 60 * 60)
        client.resumeSet(true)
        await waitUntil { client.setCalls.count == 3 }
        await waitUntil { !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true, false])
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertNil(control.lidExpiry)
        XCTAssertEqual(control.notice, .timerEnded)
        control.stop()
    }

    func testRecoveryRespectsExtendedTimerAfterOldDeadline() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }

        clock.advance(by: 60 * 60)
        control.setLidTimer(.twoHours)
        let extendedExpiry = try! XCTUnwrap(control.lidExpiry)
        client.resumeRead(false)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true])
        XCTAssertEqual(control.lidTimer, .twoHours)
        XCTAssertEqual(control.lidExpiry, extendedExpiry)
        XCTAssertNil(control.notice)
        control.stop()
    }

    func testRecoveryRespectsCanceledTimerAfterOldDeadline() async {
        let clock = ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        let client = ExternalResetClient()
        let control = make(
            client: client,
            owner: ExternalResetOwnership(),
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: clock
        )
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }

        clock.advance(by: 60 * 60)
        control.setLidTimer(.unlimited)
        client.resumeRead(false)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }

        XCTAssertEqual(client.setCalls, [true, true])
        XCTAssertNil(control.lidExpiry)
        XCTAssertNil(control.notice)
        control.stop()
    }

    func testRecoveryIntentChangeWinsOverDeadline() async {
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
        await startOwnedLidSleep(control)
        control.setLidTimer(.oneHour)

        client.setSuspendReadOnCall(4)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))
        await waitUntil { client.pendingReadCount == 1 }

        clock.advance(by: 60 * 60)
        control.setLidSleep(false)
        client.resumeRead(false)
        await waitUntil { !control.isApplyingLidSleep }
        for _ in 0..<40 { await Task.yield() }

        XCTAssertEqual(client.setCalls, [true])
        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertNil(control.notice)
        control.stop()
    }

    // MARK: - Task 7: cleanup must not clear a lost-protection notice

    func testAutoCleanupAfterLostReassertKeepsProtectionLostUntilReenabled() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000)),
            recoveryRetryDelay: 0
        )
        await startOwnedLidSleep(control)

        client.setLandSetAndThrowOnce()
        client.setFailReadOnCall(5)
        client.setSuspendSetOnCall(3)
        client.externalSet(false)
        control.updatePowerState(battery: battery(connected: false, percentage: 99))

        await waitUntil { client.pendingSetCount == 1 }
        XCTAssertTrue(control.lidProtectionLost)
        XCTAssertTrue(owner.ownsDisableSleep)
        client.resumeSet(false)

        await waitUntil { !owner.ownsDisableSleep && !control.isApplyingLidSleep }
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertTrue(control.lidProtectionLost)
        XCTAssertFalse(control.needsTerminationCleanup)

        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertFalse(control.lidProtectionLost)
        XCTAssertTrue(client.disableSleep)
        control.stop()
    }

    func testNormalDisableAndTimerEndNeverMarkProtectionLost() async {
        let client = ExternalResetClient()
        let owner = ExternalResetOwnership()
        let control = make(
            client: client,
            owner: owner,
            notifications: ManualPowerManagementNotifications(),
            wakeCenter: NotificationCenter(),
            clock: ExternalResetClock(Date(timeIntervalSince1970: 1_000_000))
        )
        await startOwnedLidSleep(control)

        control.setLidSleep(false)
        await waitUntil { !control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertFalse(control.lidProtectionLost)

        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertFalse(control.lidProtectionLost)

        control.lidTimerFired()
        await waitUntil { !control.isPreventingLidSleep && !control.isApplyingLidSleep }
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(owner.ownsDisableSleep)
        XCTAssertFalse(control.lidProtectionLost)
        XCTAssertEqual(control.notice, .timerEnded)
        control.stop()
    }
}
