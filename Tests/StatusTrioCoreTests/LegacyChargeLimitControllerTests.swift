import Combine
import XCTest
@testable import StatusTrioCore

private final class FakeLegacyClient: LegacyChargeLimitClienting, @unchecked Sendable {
    var probeResult: Result<LegacyChargeLimitProbeFacts, any Error> = .success(
        LegacyChargeLimitProbeFacts(
            hasInternalBattery: true,
            intelBCLMPresent: true,
            siliconPairPresent: false,
            siliconCHTEPresent: false
        )
    )
    var setLimitResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)
    var disableResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)
    var chargeToFullResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)
    var cancelResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)
    var verifyResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)
    var reconcileResult: Result<LegacyChargeLimitWriteOutcome, any Error> = .success(.success)

    private(set) var setLimitCalls: [(limit: Int, expected: Int?)] = []
    private(set) var disableCalls: [Int?] = []
    private(set) var chargeToFullCalls = 0
    private(set) var cancelCalls = 0
    private(set) var verifyCalls: [Int] = []
    private(set) var reconcileCalls: [Int] = []
    private(set) var probeCalls = 0
    private(set) var releaseCalls = 0
    private(set) var prepareForSleepCalls = 0

    func probe() async throws -> LegacyChargeLimitProbeFacts {
        probeCalls += 1
        return try probeResult.get()
    }

    func setLimit(_ limit: Int, expectedLimit: Int?) async throws -> LegacyChargeLimitWriteOutcome {
        setLimitCalls.append((limit, expectedLimit))
        return try setLimitResult.get()
    }

    func reconcile(_ limit: Int) async throws -> LegacyChargeLimitWriteOutcome {
        reconcileCalls.append(limit)
        return try reconcileResult.get()
    }

    func chargeToFullOnce() async throws -> LegacyChargeLimitWriteOutcome {
        chargeToFullCalls += 1
        return try chargeToFullResult.get()
    }

    func cancelChargeToFull() async throws -> LegacyChargeLimitWriteOutcome {
        cancelCalls += 1
        return try cancelResult.get()
    }

    func disable(expectedLimit: Int?) async throws -> LegacyChargeLimitWriteOutcome {
        disableCalls.append(expectedLimit)
        return try disableResult.get()
    }

    func verify(_ limit: Int) async throws -> LegacyChargeLimitWriteOutcome {
        verifyCalls.append(limit)
        return try verifyResult.get()
    }

    func prepareForSleep() async throws -> LegacyChargeLimitWriteOutcome {
        prepareForSleepCalls += 1
        return .success
    }

    func releaseConnection() {
        releaseCalls += 1
    }
}

@MainActor
final class LegacyChargeLimitControllerTests: XCTestCase {
    private func makeController(
        client: FakeLegacyClient = FakeLegacyClient(),
        store: any LegacyChargeLimitSessionStoring = VolatileLegacyChargeLimitSessionStore(),
        architecture: LegacyRuntimeArchitecture = .intel,
        osBand: LegacyOSBand = .thirteenToFourteen,
        osBuild: String? = "TEST-BUILD"
    ) -> LegacyChargeLimitController {
        LegacyChargeLimitController(
            client: client,
            sessionStore: store,
            architecture: architecture,
            osBand: osBand,
            osBuildProvider: { osBuild }
        )
    }

    func testUnsupportedOSNeverProbesAndShowsUnsupported() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, osBand: .tahoe)
        await controller.refresh()
        XCTAssertEqual(controller.availability, .unavailable(.unsupportedOS))
        XCTAssertEqual(controller.status, .notEnabled)
        XCTAssertEqual(client.probeCalls, 0)
    }

    func testProbeFailureReportsHelperUnavailable() async {
        let client = FakeLegacyClient()
        client.probeResult = .failure(LegacyChargeLimitClientError.helperUnavailable)
        let controller = makeController(client: client)
        await controller.refresh()
        XCTAssertEqual(controller.availability, .unavailable(.helperUnavailable))
        XCTAssertNil(controller.selectedLimit)
        XCTAssertEqual(controller.status, .notEnabled)
    }

    func testProbeFailureKeepsASavedCapVisibleAndRequestsTheHelper() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let client = FakeLegacyClient()
        client.probeResult = .failure(LegacyChargeLimitClientError.helperUnavailable)
        let controller = makeController(client: client, store: store)
        var demands: [Bool] = []
        controller.onHelperDemandChanged = { demands.append($0) }

        await controller.refresh()

        XCTAssertEqual(controller.availability, .unavailable(.helperUnavailable))
        XCTAssertEqual(controller.selectedLimit, 80, "A held cap must stay visible while the helper is down")
        XCTAssertEqual(controller.status, .helperApprovalRequired)
        XCTAssertEqual(demands, [true], "The approval callback needs the shared helper to recover")
        XCTAssertEqual(client.releaseCalls, 0, "Do not release a connection that may own the cap")
    }

    func testProbeFailureKeepsATemporaryFullChargeVisible() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(
            requestedLimit: 80,
            originalLimit: 100,
            isTemporarilyOverridden: true,
            temporaryFullUntil: Date().addingTimeInterval(3600)
        ))
        let client = FakeLegacyClient()
        client.probeResult = .failure(LegacyChargeLimitClientError.helperUnavailable)
        let controller = makeController(client: client, store: store)

        await controller.refresh()

        XCTAssertEqual(controller.status, .temporarilyChargingToFull)
        XCTAssertEqual(controller.selectedLimit, 80)
    }

    func testNoSavedSessionShowsNotEnabled() async {
        let controller = makeController()
        await controller.refresh()
        XCTAssertTrue(controller.isAvailable)
        XCTAssertEqual(controller.status, .notEnabled)
        XCTAssertNil(controller.selectedLimit)
    }

    func testSavedSessionIsReconciledToTheCeiling() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        XCTAssertEqual(client.reconcileCalls, [80])
        XCTAssertEqual(controller.status, .holding(at: 80))
    }

    func testSavedSessionOnStockHardwareIsReapplied() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        // A launch after a restore repairs the ceiling instead of showing "unverified".
        XCTAssertEqual(client.reconcileCalls, [80])
        XCTAssertEqual(controller.status, .holding(at: 80))
        XCTAssertTrue(client.setLimitCalls.isEmpty)
    }

    func testDifferentOSBuildTurnsTheLimitOffInsteadOfReapplying() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(
            requestedLimit: 80, originalLimit: 100, osBuild: "22G100"
        ))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store, osBuild: "23A344")

        await controller.refresh()

        XCTAssertEqual(client.disableCalls, [nil], "The helper restores the stock value")
        XCTAssertTrue(client.reconcileCalls.isEmpty, "An intent from the old build is not carried forward")
        XCTAssertNil(store.load())
        XCTAssertNil(controller.selectedLimit)
        XCTAssertEqual(controller.status, .notEnabled)
        XCTAssertGreaterThan(client.releaseCalls, 0)
    }

    func testDifferentOSBuildReportsAFailedRestoreAndKeepsTheIntent() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(
            requestedLimit: 80, originalLimit: 100, osBuild: "22G100"
        ))
        let client = FakeLegacyClient()
        client.disableResult = .success(LegacyChargeLimitWriteOutcome(
            succeeded: false, verified: false, observedLimit: nil, error: .restoreFailed
        ))
        let controller = makeController(client: client, store: store, osBuild: "23A344")

        await controller.refresh()

        XCTAssertEqual(controller.status, .restoreFailed)
        XCTAssertEqual(controller.selectedLimit, 80)
        XCTAssertNotNil(store.load(), "A failed restore keeps the visible recovery path")
    }

    func testDifferentOSBuildTreatsAnAlreadyRestoredJournalAsOff() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(
            requestedLimit: 80, originalLimit: 100, osBuild: "22G100"
        ))
        let client = FakeLegacyClient()
        client.disableResult = .success(LegacyChargeLimitWriteOutcome(
            succeeded: false, verified: false, observedLimit: nil, error: .cancelled
        ))
        let controller = makeController(client: client, store: store, osBuild: "23A344")

        await controller.refresh()

        XCTAssertNil(store.load())
        XCTAssertEqual(controller.status, .notEnabled)
    }

    func testSessionWithoutABuildStartsTrackingWithoutTurningOff() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store, osBuild: "23A344")

        await controller.refresh()

        XCTAssertTrue(client.disableCalls.isEmpty, "A pre-stamp session is not an update")
        XCTAssertEqual(client.reconcileCalls, [80])
        XCTAssertEqual(store.load()?.osBuild, "23A344")
        XCTAssertEqual(controller.status, .holding(at: 80))
    }

    func testSameOSBuildReconcilesTheSavedCeiling() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(
            requestedLimit: 80, originalLimit: 100, osBuild: "23A344"
        ))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store, osBuild: "23A344")

        await controller.refresh()

        XCTAssertTrue(client.disableCalls.isEmpty)
        XCTAssertEqual(client.reconcileCalls, [80])
        XCTAssertEqual(controller.status, .holding(at: 80))
    }

    func testSetLimitPersistsIntentAndHolds() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()

        let ok = await controller.setLimit(85)
        XCTAssertTrue(ok)
        XCTAssertEqual(controller.status, .holding(at: 85))
        XCTAssertEqual(controller.selectedLimit, 85)
        XCTAssertEqual(store.load()?.requestedLimit, 85)
        XCTAssertEqual(client.setLimitCalls.map(\.limit), [85])
    }

    func testSetLimitConflictPausesAutomaticManagement() async {
        let client = FakeLegacyClient()
        client.setLimitResult = .success(
            LegacyChargeLimitWriteOutcome(succeeded: false, verified: false, observedLimit: nil, error: .ownershipConflict)
        )
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        XCTAssertEqual(controller.status, .externalChange)
    }

    func testDisableClearsIntentAndRestoresSystemManaged() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        let controller = makeController(store: store)
        await controller.refresh()
        _ = await controller.setLimit(80)
        let ok = await controller.disable()
        XCTAssertTrue(ok)
        XCTAssertEqual(controller.status, .notEnabled)
        XCTAssertNil(controller.selectedLimit)
        XCTAssertNil(store.load())
    }

    func testDisableFailureReportsRestoreFailedAndKeepsIntent() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        let client = FakeLegacyClient()
        client.disableResult = .success(
            LegacyChargeLimitWriteOutcome(succeeded: false, verified: false, observedLimit: nil, error: .restoreFailed)
        )
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        _ = await controller.setLimit(80)

        let ok = await controller.disable()
        XCTAssertFalse(ok)
        XCTAssertEqual(controller.status, .restoreFailed)
        XCTAssertNotNil(store.load(), "A failed restore must keep the intent for a recovery path")
    }

    func testChargeToFullThenCancelReturnsToHolding() async {
        let controller = makeController()
        await controller.refresh()
        _ = await controller.setLimit(80)

        _ = await controller.chargeToFullOnce()
        XCTAssertEqual(controller.status, .temporarilyChargingToFull)

        _ = await controller.cancelChargeToFull()
        XCTAssertEqual(controller.status, .holding(at: 80))
    }

    func testWakeDoesNotInterruptATemporaryFullCharge() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        _ = await controller.chargeToFullOnce()
        let callsBefore = client.setLimitCalls.count

        await controller.handleWake()
        XCTAssertEqual(client.setLimitCalls.count, callsBefore, "A temporary override must survive a wake event")
        XCTAssertEqual(controller.status, .temporarilyChargingToFull)
    }

    func testWakeReappliesWhenIdleAndNoSessionDoesNothing() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        await controller.handleWake()
        XCTAssertTrue(client.setLimitCalls.isEmpty, "No session means nothing to reapply")
    }

    func testWakeReappliesTheHeldLimit() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(90)
        await controller.handleWake()
        XCTAssertEqual(client.setLimitCalls.map(\.limit), [90])
        XCTAssertEqual(client.reconcileCalls, [90], "Wake repairs through reconcile")
        XCTAssertEqual(controller.status, .holding(at: 90))
    }

    func testStartWithNoSessionDoesNotProbeOrStartTheHelper() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        controller.start()
        // Give the (possibly scheduled) task a turn to run.
        await Task.yield()
        XCTAssertEqual(client.probeCalls, 0, "An idle app must not spawn the root helper")
        XCTAssertEqual(controller.status, .notEnabled)
    }

    func testStartWithSavedSessionVerifiesIt() async {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        controller.start()
        for _ in 0..<50 where client.reconcileCalls.isEmpty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(client.reconcileCalls, [80])
    }

    func testRefreshAvailabilityProbesWhenThePaneIsShown() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refreshAvailability()
        XCTAssertEqual(client.probeCalls, 1)
    }

    /// The low-version group probes when the pane appears. Before the daemon is
    /// approved that probe fails and the group shows "helper required"; the user
    /// then approves it in Login Items and the view re-probes (activation and
    /// helper-ready triggers). This pins that a later probe resolves availability
    /// from the fresh facts instead of leaving the stale "helper required" state
    /// until relaunch — the trigger-chain gap that `fix(battery): re-probe the
    /// legacy limiter once the helper is approved` closes at the view layer.
    func testRefreshAvailabilityRecoversAfterTheHelperIsApproved() async {
        let client = FakeLegacyClient()
        client.probeResult = .failure(LegacyChargeLimitClientError.helperUnavailable)
        let controller = makeController(client: client)

        await controller.refreshAvailability()
        XCTAssertEqual(controller.availability, .unavailable(.helperUnavailable))
        XCTAssertFalse(controller.isAvailable)
        XCTAssertEqual(client.probeCalls, 1)

        // Approval succeeded: the shared helper now answers the read-only probe.
        client.probeResult = .success(
            LegacyChargeLimitProbeFacts(
                hasInternalBattery: true,
                intelBCLMPresent: true,
                siliconPairPresent: false,
                siliconCHTEPresent: false
            )
        )

        await controller.refreshAvailability()
        XCTAssertEqual(client.probeCalls, 2, "Each pane probe must re-read the helper")
        XCTAssertEqual(controller.availability, .available(.intelBCLM))
        XCTAssertTrue(controller.isAvailable)
    }

    func testDisableReleasesTheHelperConnection() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        let before = client.releaseCalls
        _ = await controller.disable()
        XCTAssertGreaterThan(client.releaseCalls, before, "No limit held means the helper may exit")
    }

    func testIdleRefreshReleasesTheConnection() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        XCTAssertGreaterThan(client.releaseCalls, 0)
    }

    func testBatteryEventInhibitsAtTheCeilingThenHoldsInsideTheBand() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        // First AC event after launch reconciles instead of driving the gate.
        await controller.handleBattery(level: 90, isOnAC: false)
        await controller.handleBattery(level: 90, isOnAC: true)
        let baseline = client.setLimitCalls.count

        await controller.handleBattery(level: 90, isOnAC: true)
        XCTAssertEqual(client.setLimitCalls.count, baseline + 1, "At/above the limit must write the gate")

        // 79 sits inside the 2% band: hold, do not flap.
        await controller.handleBattery(level: 79, isOnAC: true)
        XCTAssertEqual(client.setLimitCalls.count, baseline + 1)

        // 78 is the lower band edge: allow charging.
        await controller.handleBattery(level: 78, isOnAC: true)
        XCTAssertEqual(client.setLimitCalls.count, baseline + 2)
    }

    func testFailedReapplyReportsFailureAndRetriesTheNextEvent() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        await controller.handleBattery(level: 50, isOnAC: true) // AC plug-in reconcile
        let baseline = client.setLimitCalls.count

        client.setLimitResult = .success(LegacyChargeLimitWriteOutcome(
            succeeded: false,
            verified: false,
            observedLimit: nil,
            error: .verificationFailed
        ))
        await controller.handleBattery(level: 85, isOnAC: true)
        XCTAssertEqual(controller.status, .failed, "A failed inhibit must not keep showing 'holding'")
        XCTAssertEqual(client.setLimitCalls.count, baseline + 1)

        // Forgetting the last decision lets the next battery event retry the
        // gate instead of assuming the battery is already inhibited.
        client.setLimitResult = .success(.success)
        await controller.handleBattery(level: 85, isOnAC: true)
        XCTAssertEqual(client.setLimitCalls.count, baseline + 2)
        XCTAssertEqual(controller.status, .holding(at: 80))
    }

    func testBatteryEventOnBatteryPowerNeverWrites() async {        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        let baseline = client.setLimitCalls.count
        await controller.handleBattery(level: 90, isOnAC: false)
        XCTAssertEqual(client.setLimitCalls.count, baseline)
    }

    func testBatteryEventDuringTemporaryFullChargeDoesNotInterrupt() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        _ = await controller.setLimit(80)
        _ = await controller.chargeToFullOnce()
        let baseline = client.setLimitCalls.count
        await controller.handleBattery(level: 90, isOnAC: true)
        XCTAssertEqual(client.setLimitCalls.count, baseline)
        XCTAssertEqual(controller.status, .temporarilyChargingToFull)
    }

    func testBatteryEventWithoutSessionDoesNothing() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        await controller.refresh()
        await controller.handleBattery(level: 90, isOnAC: true)
        XCTAssertTrue(client.setLimitCalls.isEmpty)
    }

    func testAppStartWithPublisherReconcilesSavedIntentAndConsumesFirstRealUpdate() async {
        let client = FakeLegacyClient()
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: 80, originalLimit: 100))
        let controller = makeController(client: client, store: store)
        let batteries = PassthroughSubject<BatteryStatus, Never>()
        controller.start(batteries: batteries.eraseToAnyPublisher())
        await waitUntil { client.reconcileCalls == [80] }
        XCTAssertEqual(controller.status, .holding(at: 80))

        // The first genuine AC event after launch reconciles; the next one drives
        // the gate. AppEnvironment already omitted the store's initial snapshot.
        batteries.send(battery(90))
        await waitUntil { client.reconcileCalls.count == 2 }
        // Distinct level: the publisher removes duplicate consecutive snapshots.
        batteries.send(battery(91))
        await waitUntil { client.setLimitCalls.count == 1 }
        batteries.send(battery(75))
        await waitUntil { client.setLimitCalls.count == 2 }
        XCTAssertEqual(client.setLimitCalls.map(\.limit), [80, 80])
        controller.stop()
    }

    func testTemporaryFullEndsAtAFullBatteryEvenWithinTheDeadline() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client)
        let batteries = PassthroughSubject<BatteryStatus, Never>()
        controller.start(batteries: batteries.eraseToAnyPublisher())
        await controller.refresh()
        _ = await controller.setLimit(85)
        _ = await controller.chargeToFullOnce()
        batteries.send(battery(99))
        batteries.send(battery(100))
        // Reaching 100% ends the override even though the 24h deadline is still
        // in the future; the held ceiling is re-applied.
        await waitUntil { client.cancelCalls == 1 }
        XCTAssertEqual(controller.status, .holding(at: 85))
        XCTAssertEqual(client.setLimitCalls.map(\.limit), [85])
        controller.stop()
    }

    func testWakeFailureShowsFailedAndKeepsTheSavedIntent() async {
        let client = FakeLegacyClient()
        let store = VolatileLegacyChargeLimitSessionStore()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        _ = await controller.setLimit(90)
        client.reconcileResult = .success(LegacyChargeLimitWriteOutcome(
            succeeded: false, verified: false, observedLimit: nil, error: .verificationFailed
        ))
        await controller.handleWake()
        XCTAssertEqual(controller.status, .failed)
        XCTAssertEqual(store.load()?.requestedLimit, 90)
    }

    private func battery(_ level: Int) -> BatteryStatus {
        BatteryStatus(rawPercentage: level, isPresent: true, isCharging: level < 100,
                      isCharged: level == 100, isLowPowerMode: false, isConnectedToPower: true)
    }

    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool
    ) async {
        for _ in 0..<100 {
            if predicate() { return }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Expected asynchronous controller event was not observed", file: file, line: line)
    }

    func testHoldingACapRaisesAndReleasingItWithdrawsTheSharedHelperDemand() async {
        let controller = makeController()
        await controller.refresh()
        var demands: [Bool] = []
        controller.onHelperDemandChanged = { demands.append($0) }
        _ = await controller.setLimit(80)
        XCTAssertEqual(demands, [true])
        _ = await controller.disable()
        XCTAssertEqual(demands, [true, false])
    }

    func testSystemSleepInhibitsAndWakeReapplies() async {
        let client = FakeLegacyClient()
        client.probeResult = .success(LegacyChargeLimitProbeFacts(
            hasInternalBattery: true, intelBCLMPresent: false,
            siliconPairPresent: true, siliconCHTEPresent: false
        ))
        let center = NotificationCenter()
        let controller = LegacyChargeLimitController(
            client: client,
            sessionStore: VolatileLegacyChargeLimitSessionStore(),
            architecture: .appleSilicon,
            osBand: .thirteenToFourteen,
            notificationCenter: center
        )
        let batteries = PassthroughSubject<BatteryStatus, Never>()
        controller.start(batteries: batteries.eraseToAnyPublisher())
        await controller.refresh()
        _ = await controller.setLimit(85)
        let reconcilesBefore = client.reconcileCalls.count

        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        await waitUntil { client.prepareForSleepCalls == 1 }

        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitUntil { client.reconcileCalls.count == reconcilesBefore + 1 }
        XCTAssertEqual(controller.status, .holding(at: 85))
        controller.stop()
    }

    func testSleepIsSkippedDuringATemporaryFullCharge() async {
        let client = FakeLegacyClient()
        client.probeResult = .success(LegacyChargeLimitProbeFacts(
            hasInternalBattery: true, intelBCLMPresent: false,
            siliconPairPresent: true, siliconCHTEPresent: false
        ))
        let controller = LegacyChargeLimitController(
            client: client,
            sessionStore: VolatileLegacyChargeLimitSessionStore(),
            architecture: .appleSilicon,
            osBand: .thirteenToFourteen,
            notificationCenter: NotificationCenter()
        )
        await controller.refresh()
        _ = await controller.setLimit(85)
        _ = await controller.chargeToFullOnce()
        await controller.prepareForSleep()
        XCTAssertEqual(client.prepareForSleepCalls, 0)
        XCTAssertEqual(controller.status, .temporarilyChargingToFull)
    }

    func testUnsupportedOSAlsoReleasesTheHelperConnection() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, osBand: .sixteenToTahoeLegacy)
        await controller.refresh()
        XCTAssertEqual(controller.availability, .unavailable(.unsupportedOS))
        XCTAssertGreaterThan(client.releaseCalls, 0,
                             "macOS 16-26.3 has no legacy backend; do not keep the helper alive")
    }

    func testUnavailableControllerDoesNotIssueCommands() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, osBand: .tahoe)
        await controller.refresh()
        let ok = await controller.setLimit(80)
        XCTAssertFalse(ok)
        XCTAssertEqual(controller.status, .unsupported)
        XCTAssertTrue(client.setLimitCalls.isEmpty)
    }
}
// MARK: - Temporary full-charge switch (24h)

extension LegacyChargeLimitControllerTests {
    func testASliderValueOf100TurnsLimitingOff() async throws {
        let store = VolatileLegacyChargeLimitSessionStore()
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        _ = await controller.setLimit(85)
        XCTAssertEqual(controller.status, .holding(at: 85))

        _ = await controller.setLimit(100)
        XCTAssertNil(controller.selectedLimit)
        XCTAssertEqual(controller.status, .notEnabled)
        XCTAssertEqual(client.disableCalls.count, 1)
        XCTAssertNil(store.load())
    }

    func testTemporaryFullStoresA24HourDeadline() async throws {
        let store = VolatileLegacyChargeLimitSessionStore()
        let controller = makeController(store: store)
        await controller.refresh()
        _ = await controller.setLimit(85)
        _ = await controller.chargeToFullOnce()

        XCTAssertTrue(controller.isTemporarilyCharging)
        let saved = try XCTUnwrap(store.load())
        XCTAssertTrue(saved.isTemporarilyOverridden)
        let until = try XCTUnwrap(saved.temporaryFullUntil)
        XCTAssertEqual(until.timeIntervalSinceNow, 24 * 60 * 60, accuracy: 10)
    }

    func testExpiredTemporaryFullResumesTheLimitOnTheNextBatteryEvent() async throws {
        let store = VolatileLegacyChargeLimitSessionStore()
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        _ = await controller.setLimit(85)
        _ = await controller.chargeToFullOnce()
        var saved = try XCTUnwrap(store.load())
        saved.temporaryFullUntil = Date(timeIntervalSinceNow: -1)
        store.save(saved)

        // Reloading an expired override restores the held ceiling.
        await controller.refresh()
        XCTAssertFalse(controller.isTemporarilyCharging)
        XCTAssertEqual(controller.status, .holding(at: 85))
        XCTAssertNil(store.load()?.temporaryFullUntil)
        XCTAssertFalse(store.load()?.isTemporarilyOverridden ?? true)
    }

    func testTurningTheSwitchOffCancelsImmediately() async throws {
        let store = VolatileLegacyChargeLimitSessionStore()
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: store)
        await controller.refresh()
        _ = await controller.setLimit(85)
        _ = await controller.chargeToFullOnce()
        _ = await controller.cancelChargeToFull()
        XCTAssertFalse(controller.isTemporarilyCharging)
        let saved = try XCTUnwrap(store.load())
        XCTAssertFalse(saved.isTemporarilyOverridden)
        XCTAssertNil(saved.temporaryFullUntil)
    }
}

// MARK: - Reconcile on launch / wake / AC plug-in

extension LegacyChargeLimitControllerTests {
    private func storeWithSession(_ limit: Int) -> VolatileLegacyChargeLimitSessionStore {
        let store = VolatileLegacyChargeLimitSessionStore()
        store.save(LegacyChargeLimitSession(requestedLimit: limit, originalLimit: 100))
        return store
    }

    func testRefreshReconcilesTheSavedCeiling() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: storeWithSession(85))
        await controller.refresh()
        XCTAssertEqual(controller.status, .holding(at: 85))
        XCTAssertEqual(client.reconcileCalls, [85])
        XCTAssertTrue(client.setLimitCalls.isEmpty)
    }

    func testForeignOwnerDuringReconcileShowsExternalChange() async {
        let client = FakeLegacyClient()
        client.reconcileResult = .success(
            LegacyChargeLimitWriteOutcome(
                succeeded: false, verified: false, observedLimit: nil,
                error: .ownershipConflict
            )
        )
        let controller = makeController(client: client, store: storeWithSession(85))
        await controller.refresh()
        XCTAssertEqual(controller.status, .externalChange)
        XCTAssertTrue(client.setLimitCalls.isEmpty)
    }

    func testWakeReconcilesTheHeldCeiling() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: storeWithSession(85))
        await controller.refresh()
        let before = client.reconcileCalls.count
        await controller.handleWake()
        XCTAssertEqual(client.reconcileCalls.count, before + 1)
        XCTAssertEqual(client.reconcileCalls.last, 85)
        XCTAssertEqual(controller.status, .holding(at: 85))
    }

    func testACPlugInReconcilesOnce() async {
        let client = FakeLegacyClient()
        let controller = makeController(client: client, store: storeWithSession(85))
        await controller.refresh()
        await controller.handleBattery(level: 60, isOnAC: false)
        let before = client.reconcileCalls.count
        await controller.handleBattery(level: 60, isOnAC: true)
        XCTAssertEqual(client.reconcileCalls.count, before + 1)
        await controller.handleBattery(level: 61, isOnAC: true)
        XCTAssertEqual(client.reconcileCalls.count, before + 1, "Only the AC transition reconciles")
    }
}
