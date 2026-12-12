import Combine
import XCTest
@testable import StatusTrioCore

private final class FakeDisplayAssertion: DisplaySleepAsserting {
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

private final class FakeDisableSleepClient: DisableSleepClienting, @unchecked Sendable {
    enum Failure: Error { case failed }

    var disableSleep: Bool
    var version: Int
    var shouldThrow = false
    private(set) var setCalls: [Bool] = []
    private(set) var readCalls = 0

    init(disableSleep: Bool = false, version: Int = 3) {
        self.disableSleep = disableSleep
        self.version = version
    }

    func protocolVersion() async throws -> Int { version }

    func readDisableSleep() async throws -> Bool {
        readCalls += 1
        return disableSleep
    }

    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        if shouldThrow { throw Failure.failed }
        setCalls.append(enabled)
        disableSleep = enabled
        return enabled
    }
}

@MainActor
private final class FakeHelperReadiness: HelperReadinessProviding {
    var isReady: Bool
    private let subject: CurrentValueSubject<Bool, Never>

    var readinessPublisher: AnyPublisher<Bool, Never> { subject.eraseToAnyPublisher() }
    let recoveryProbe = PassthroughSubject<Void, Never>()
    var recoveryProbePublisher: AnyPublisher<Void, Never> { recoveryProbe.eraseToAnyPublisher() }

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
private final class FakeClamshellDisplay: ClamshellDisplayCoordinating {
    var isEnabled = true
    var isLidSleepActive = false
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start() { startCount += 1 }
    func stop() { stopCount += 1 }
}

private final class FakeOwnership: SleepOwnershipStoring {
    var ownsDisableSleep: Bool

    init(owns: Bool = false) { ownsDisableSleep = owns }
}

@MainActor
final class SleepControlControllerTests: XCTestCase {
    private func make(
        assertion: FakeDisplayAssertion = FakeDisplayAssertion(),
        client: FakeDisableSleepClient = FakeDisableSleepClient(),
        readiness: FakeHelperReadiness = FakeHelperReadiness(isReady: true),
        ownership: FakeOwnership = FakeOwnership(),
        clamshellDisplay: FakeClamshellDisplay? = nil
    ) -> SleepControlController {
        SleepControlController(
            assertion: assertion,
            client: client,
            helperReadiness: readiness,
            ownership: ownership,
            clamshellDisplay: clamshellDisplay,
            powerManagementNotifications: PowerManagementNotificationMonitor(names: []),
            wakeNotificationCenter: NotificationCenter()
        )
    }

    private func battery(
        present: Bool = true,
        connected: Bool,
        percentage: Int = 50,
        charging: Bool = false
    ) -> BatteryStatus {
        BatteryStatus(
            rawPercentage: percentage,
            isPresent: present,
            isCharging: charging,
            isLowPowerMode: false,
            isConnectedToPower: connected
        )
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        timeoutIterations: Int = 300
    ) async {
        for _ in 0..<timeoutIterations {
            if condition() { return }
            await Task.yield()
        }
    }

    // MARK: - Display

    func testDisplayToggleAcquiresAndReleasesAssertion() {
        let assertion = FakeDisplayAssertion()
        let control = make(assertion: assertion)

        control.setDisplaySleep(true)
        XCTAssertTrue(control.isPreventingDisplaySleep)
        XCTAssertTrue(assertion.isHeld)

        control.setDisplaySleep(false)
        XCTAssertFalse(control.isPreventingDisplaySleep)
        XCTAssertFalse(assertion.isHeld)
        XCTAssertEqual(assertion.releaseCount, 1)
    }

    func testDisplayAssertionFailureLeavesToggleOff() {
        let assertion = FakeDisplayAssertion()
        assertion.acquireResult = false
        let control = make(assertion: assertion)

        control.setDisplaySleep(true)
        XCTAssertFalse(control.isPreventingDisplaySleep)
        XCTAssertNotNil(control.lastError)
    }

    func testFiniteTimerSetsExpiryAndFiringTurnsOff() {
        let control = make()
        control.setDisplaySleep(true)
        control.setDisplayTimer(.thirtyMinutes)
        XCTAssertNotNil(control.displayExpiry)

        control.displayTimerFired()
        XCTAssertFalse(control.isPreventingDisplaySleep)
        XCTAssertNil(control.displayExpiry)
        XCTAssertEqual(control.notice, .timerEnded)
    }

    func testUnlimitedTimerClearsExpiry() {
        let control = make()
        control.setDisplaySleep(true)
        control.setDisplayTimer(.oneHour)
        XCTAssertNotNil(control.displayExpiry)

        control.setDisplayTimer(.unlimited)
        XCTAssertNil(control.displayExpiry)
        XCTAssertTrue(control.isPreventingDisplaySleep)
    }

    // MARK: - Lid

    func testLidUnavailableWithoutHelper() {
        let control = make(readiness: FakeHelperReadiness(isReady: false))
        XCTAssertEqual(control.lidUnavailableReason, .helperUnavailable)

        control.setLidSleep(true)
        XCTAssertFalse(control.isPreventingLidSleep)
    }

    func testLidAllowedOnBatteryByDefault() {
        let control = make()
        control.updatePowerState(battery: battery(connected: false))
        XCTAssertNil(control.lidUnavailableReason, "battery is allowed by default now")
    }

    func testLidUnavailableOnBatteryWhenDisallowed() {
        let control = make()
        control.allowsLidSleepOnBattery = false
        control.updatePowerState(battery: battery(connected: false))
        XCTAssertEqual(control.lidUnavailableReason, .requiresPower)

        control.setLidSleep(true)
        XCTAssertFalse(control.isPreventingLidSleep)
    }

    func testLidEnableWritesHelperAndMarker() async {
        let client = FakeDisableSleepClient()
        let ownership = FakeOwnership()
        let control = make(client: client, ownership: ownership)
        control.updatePowerState(battery: battery(connected: true))

        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        XCTAssertTrue(control.isPreventingLidSleep)
        XCTAssertEqual(client.setCalls.last, true)
        XCTAssertTrue(ownership.ownsDisableSleep)
    }

    func testLidDisableClearsMarker() async {
        let client = FakeDisableSleepClient()
        let ownership = FakeOwnership()
        let control = make(client: client, ownership: ownership)
        control.updatePowerState(battery: battery(connected: true))

        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }
        control.setLidSleep(false)
        await waitUntil { !control.isPreventingLidSleep }

        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertFalse(ownership.ownsDisableSleep)
        XCTAssertEqual(client.setCalls.last, false)
    }

    func testUnplugKeepsLidOnWhenBatteryAllowed() async {
        let client = FakeDisableSleepClient()
        let ownership = FakeOwnership()
        let control = make(client: client, ownership: ownership)
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        control.updatePowerState(battery: battery(connected: false, percentage: 50))
        for _ in 0..<80 { await Task.yield() }

        XCTAssertTrue(control.isPreventingLidSleep, "battery is allowed, so unplug keeps it on")
        XCTAssertNil(control.notice)
        XCTAssertTrue(ownership.ownsDisableSleep)
    }

    func testUnplugTurnsLidOffWhenBatteryDisallowed() async {
        let client = FakeDisableSleepClient()
        let ownership = FakeOwnership()
        let control = make(client: client, ownership: ownership)
        control.allowsLidSleepOnBattery = false
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        control.updatePowerState(battery: battery(connected: false, percentage: 50))
        await waitUntil { !control.isPreventingLidSleep }

        XCTAssertFalse(control.isPreventingLidSleep)
        XCTAssertFalse(ownership.ownsDisableSleep)
        XCTAssertEqual(control.notice, .turnedOffUnplugged)
    }

    func testLowBatteryTurnsLidOffWithNotice() async {
        let control = make()
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        control.updatePowerState(battery: battery(connected: false, percentage: 12))
        await waitUntil { !control.isPreventingLidSleep }

        XCTAssertEqual(control.notice, .turnedOffLowBattery)
    }

    func testLowBatteryKeepsLidOnWhenAutoOffDisabled() async {
        let control = make()
        control.autoDisablesLidSleepOnLowBattery = false
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        control.updatePowerState(battery: battery(connected: false, percentage: 10))
        for _ in 0..<80 { await Task.yield() }

        XCTAssertTrue(control.isPreventingLidSleep, "auto-off disabled keeps it running on low battery")
    }

    func testLidTimerFiringTurnsOff() async {
        let client = FakeDisableSleepClient()
        let control = make(client: client)
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        control.setLidTimer(.oneHour)
        XCTAssertNotNil(control.lidExpiry)

        control.lidTimerFired()
        await waitUntil { !control.isPreventingLidSleep }
        XCTAssertEqual(control.notice, .timerEnded)
    }

    // MARK: - Residual recovery / shutdown

    func testRecoveryClearsOnlyOwnedResidual() async {
        let client = FakeDisableSleepClient(disableSleep: true)
        let ownership = FakeOwnership(owns: true)
        let control = make(client: client, ownership: ownership)

        control.start()
        // Wait for the observable outcome (marker cleared), not the write call —
        // the write is appended before the async recovery resumes.
        await waitUntil { !ownership.ownsDisableSleep }

        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(ownership.ownsDisableSleep)
    }

    func testRecoveryLeavesForeignDisableSleepAlone() async {
        let client = FakeDisableSleepClient(disableSleep: true)
        let ownership = FakeOwnership(owns: false)
        let control = make(client: client, ownership: ownership)

        control.start()
        // Give the probe a chance to run; nothing should be written.
        await waitUntil { client.readCalls > 0 }
        await Task.yield()

        XCTAssertTrue(client.disableSleep)
        XCTAssertTrue(client.setCalls.isEmpty)
        XCTAssertFalse(ownership.ownsDisableSleep)
    }

    func testRecoveryRetriesWhenHelperNotReadyYet() async {
        let client = FakeDisableSleepClient(disableSleep: true)
        let ownership = FakeOwnership(owns: true)
        let readiness = FakeHelperReadiness(isReady: false)
        let control = make(client: client, readiness: readiness, ownership: ownership)

        control.start()
        await Task.yield()
        XCTAssertTrue(client.disableSleep)

        readiness.setReady(true)
        await waitUntil { client.setCalls.contains(false) }
        XCTAssertFalse(client.disableSleep)
    }

    func testHealthyProbeRetriesOwnedCleanupAfterAWriteFailure() async {
        let client = FakeDisableSleepClient(disableSleep: true)
        client.shouldThrow = true
        let ownership = FakeOwnership(owns: true)
        let readiness = FakeHelperReadiness(isReady: true)
        let control = make(client: client, readiness: readiness, ownership: ownership)
        control.start()
        defer { control.stop() }
        await waitUntil { client.readCalls > 0 && !control.isApplyingLidSleep }
        XCTAssertTrue(ownership.ownsDisableSleep)

        client.shouldThrow = false
        readiness.recoveryProbe.send()
        await waitUntil { !ownership.ownsDisableSleep }
        XCTAssertFalse(client.disableSleep)
    }

    func testShutdownResetsOwnedDisableSleep() async {
        let client = FakeDisableSleepClient()
        let ownership = FakeOwnership()
        let control = make(client: client, ownership: ownership)
        control.updatePowerState(battery: battery(connected: true))
        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }

        await control.shutdown()
        XCTAssertFalse(client.disableSleep)
        XCTAssertFalse(ownership.ownsDisableSleep)
    }

    // MARK: - Four-hour timer / restarting a countdown

    func testFourHourTimerUsesConfiguredExpiry() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let control = SleepControlController(
            assertion: FakeDisplayAssertion(),
            client: FakeDisableSleepClient(),
            helperReadiness: FakeHelperReadiness(isReady: true),
            ownership: FakeOwnership(),
            now: { fixed }
        )

        control.setDisplaySleep(true)
        control.setDisplayTimer(.fourHours)

        XCTAssertEqual(control.displayExpiry, fixed.addingTimeInterval(4 * 60 * 60))
    }

    func testSelectingNewDurationRestartsCountdownFromNow() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let control = SleepControlController(
            assertion: FakeDisplayAssertion(),
            client: FakeDisableSleepClient(),
            helperReadiness: FakeHelperReadiness(isReady: true),
            ownership: FakeOwnership(),
            now: { fixed }
        )

        control.setDisplaySleep(true)
        control.setDisplayTimer(.oneHour)
        XCTAssertEqual(control.displayExpiry, fixed.addingTimeInterval(60 * 60))

        control.setDisplayTimer(.thirtyMinutes)
        XCTAssertEqual(control.displayExpiry, fixed.addingTimeInterval(30 * 60))
        XCTAssertTrue(control.isPreventingDisplaySleep)
    }
    // MARK: - Clamshell display integration

    func testStartStartsClamshellDisplayWithSetting() {
        let display = FakeClamshellDisplay()
        let control = make(clamshellDisplay: display)
        defer { control.stop() }
        control.turnsOffBuiltinDisplayOnLidClose = false

        control.start()

        XCTAssertEqual(display.startCount, 1)
        XCTAssertFalse(display.isEnabled)
        XCTAssertFalse(display.isLidSleepActive)
    }

    func testLidSleepEnableAndDisableDriveClamshellDisplay() async {
        let display = FakeClamshellDisplay()
        let control = make(clamshellDisplay: display)
        defer { control.stop() }
        control.start()

        control.setLidSleep(true)
        await waitUntil { control.isPreventingLidSleep }
        XCTAssertTrue(display.isLidSleepActive)

        control.setLidSleep(false)
        await waitUntil { !control.isPreventingLidSleep }
        XCTAssertFalse(display.isLidSleepActive)
    }

    func testSettingChangePropagatesToClamshellDisplay() {
        let display = FakeClamshellDisplay()
        let control = make(clamshellDisplay: display)
        control.start()
        defer { control.stop() }

        XCTAssertTrue(display.isEnabled)
        control.turnsOffBuiltinDisplayOnLidClose = false
        XCTAssertFalse(display.isEnabled)
        control.turnsOffBuiltinDisplayOnLidClose = true
        XCTAssertTrue(display.isEnabled)
    }

    func testStopStopsClamshellDisplay() {
        let display = FakeClamshellDisplay()
        let control = make(clamshellDisplay: display)
        control.start()

        control.stop()

        XCTAssertEqual(display.stopCount, 1)
    }
}
