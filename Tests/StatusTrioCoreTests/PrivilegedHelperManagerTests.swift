import Combine
import Testing
import XCTest
@testable import StatusTrioCore

@MainActor
struct PrivilegedHelperIdleTests {
    @Test func enabledHelperDoesNotKeepCheckingAfterStartup() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(5),
            enabledHealthCheckInterval: .milliseconds(25)
        )
        try await waitForTestCondition { manager.isReady }
        let reads = service.statusReadCount
        let probes = service.verificationCallCount

        try await Task.sleep(for: .milliseconds(150))

        #expect(manager.isReady)
        #expect(service.statusReadCount == reads)
        #expect(service.verificationCallCount == probes)
    }

    @Test(arguments: [true, false])
    func pendingStatusStopsBeingPolledAfterApprovalWindow(reachable: Bool) async throws {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = reachable
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(5),
            healthCheckInterval: .seconds(5)
        )
        if reachable {
            try await waitForTestCondition { manager.isReady }
        } else {
            // Make sure the startup sequence and approval polling actually began
            // before asserting they stop; the exact final count is left to the
            // quiescence check below rather than a brittle magic number.
            try await waitForTestCondition {
                service.verificationCallCount >= 1 && service.statusReadCount >= 2
            }
        }
        // Wait for the approval window to close and both counters to stop
        // moving, instead of a fixed read count and a fixed delay: a loaded CI
        // runner can stretch either. A manager that kept polling would never go
        // quiet, so quiescence is the real end state this asserts.
        try await waitForQuiet { service.statusReadCount + service.verificationCallCount }
        let reads = service.statusReadCount
        let probes = service.verificationCallCount

        try await Task.sleep(for: .milliseconds(100))

        #expect(manager.requiresApproval)
        #expect(manager.isReady == reachable)
        #expect(service.statusReadCount == reads)
        #expect(service.verificationCallCount == probes)
        #expect(service.registerCallCount == 0)
        #expect(service.recoveryUnregisterCallCount == 0)
    }

    @Test func backgroundRecoveryStopsAfterItsProbeBudget() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            healthCheckInterval: .milliseconds(20),
            enabledHealthCheckInterval: .milliseconds(20)
        )
        try await waitForTestCondition { manager.isReady }
        let probes = service.verificationCallCount

        manager.setBackgroundRecoveryNeeded(true)
        try await waitForTestCondition { service.verificationCallCount >= probes + 5 }
        try await Task.sleep(for: .milliseconds(150))

        #expect(service.verificationCallCount == probes + 5)
        manager.setBackgroundRecoveryNeeded(false)
    }

    @Test func repeatedActivationCoalescesToOneStatusRead() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service)
        try await waitForTestCondition { manager.isReady }
        let reads = service.statusReadCount
        let probes = service.verificationCallCount

        // Ten rapid activations share a single status read.
        for _ in 0..<10 { manager.refreshAfterActivation() }
        await Task.yield()

        #expect(service.statusReadCount == reads + 1)
        #expect(service.verificationCallCount == probes)
    }

    @Test func activationAfterTheIntervalRefreshesAgain() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            activationStatusRefreshInterval: .milliseconds(30)
        )
        try await waitForTestCondition { manager.isReady }
        let reads = service.statusReadCount

        manager.refreshAfterActivation()
        #expect(service.statusReadCount == reads + 1)

        try await Task.sleep(for: .milliseconds(80))
        manager.refreshAfterActivation()
        #expect(service.statusReadCount == reads + 2)
    }

    @Test func successfulOperationChecksXPCWithoutReadingNativeStatus() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service)
        try await waitForTestCondition { manager.isReady }
        let reads = service.statusReadCount
        let probes = service.verificationCallCount

        let ready = await manager.verifyForUse()

        #expect(ready)
        #expect(service.statusReadCount == reads)
        #expect(service.verificationCallCount == probes + 1)
    }

    @Test func repeatedActivationSharesOneNativeStatusRead() async throws {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service)
        try await waitForTestCondition { manager.isReady }
        let reads = service.statusReadCount
        let probes = service.verificationCallCount

        manager.openLoginItemsSettings()
        manager.refreshAfterActivation()
        manager.refreshAfterActivation()
        try await waitForTestCondition { service.verificationCallCount > probes }

        #expect(service.verificationCallCount == probes + 1)
        #expect(service.statusReadCount == reads + 1)
    }

    private func waitForTestCondition(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(20))
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }

    /// Waits until `sample()` stops changing for a short quiet window, so a
    /// straggler tick still in flight on a loaded runner is not mistaken for a
    /// poller that never stopped.
    private func waitForQuiet(
        _ sample: () -> Int,
        quiet: Duration = .milliseconds(300),
        timeout: Duration = .seconds(20)
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var last = sample()
        var stableSince = clock.now
        while clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            let value = sample()
            if value != last {
                last = value
                stableSince = clock.now
            } else if clock.now - stableSince >= quiet {
                return
            }
        }
        Issue.record("Timed out waiting for the poller to go quiet")
    }
}

@MainActor
final class PrivilegedHelperManagerTests: XCTestCase {
    func testReachableHelperIsUsableWhileNativeApprovalStillLags() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { manager.isReady }

        XCTAssertTrue(manager.isReady)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertGreaterThan(service.verificationCallCount, 0)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testEnabledHelperIsNotPolledAtTheApprovalCadence() async {
        // Once the system reports `.enabled`, the status only changes through a
        // user action. The 2 s approval poll exists to catch the
        // `requiresApproval → enabled` transition, not to re-read a settled
        // helper; and each read costs an SMAppService XPC plus, before the
        // support cache, a code-signature decode.
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(10)
        )
        await waitUntil { manager.isReady }
        // Let the tick that was already scheduled at the approval cadence
        // finish before measuring; the interval is chosen before each sleep.
        try? await Task.sleep(for: .milliseconds(50))
        let readsAfterReady = service.statusReadCount
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(
            service.statusReadCount,
            readsAfterReady,
            "an enabled helper must not be polled at the approval cadence"
        )
        _ = manager.isEnabled
    }

    func testHelperSupportIsResolvedOncePerProcess() {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        manager.refresh()
        manager.refresh()
        manager.refresh()
        XCTAssertEqual(service.isSupportedReadCount, 1)
    }

    func testPendingHelperCanBecomeReachableWithoutANativeStatusChange() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(
            service: service, pollInterval: .milliseconds(20), healthCheckInterval: .milliseconds(40)
        )
        await waitUntil { service.verificationCallCount > 0 }
        XCTAssertGreaterThan(service.verificationCallCount, 0)
        XCTAssertFalse(manager.isReady)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)

        service.allowsPendingVerification = true
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testActivationRechecksAReachablePendingHelperWithoutRewritingRegistration() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        service.allowsPendingVerification = false

        manager.openLoginItemsSettings()
        manager.refreshAfterActivation()
        await waitUntil { !manager.isReady }

        XCTAssertFalse(manager.isReady)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testVerifiedPendingHelperIsNotProbedAtTheApprovalPollFrequency() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        let reads = service.verificationCallCount
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(service.verificationCallCount, reads)
    }

    func testPendingHealthCheckStaysFarSlowerThanTheApprovalPoll() {
        // Each pending probe starts the root daemon, which idle-exits about
        // five seconds later. A native status that never leaves pending must
        // not turn that into a continuous daemon restart loop.
        XCTAssertGreaterThanOrEqual(
            PrivilegedHelperManager.defaultPendingHealthCheckInterval, .seconds(30)
        )
    }

    func testUnreachablePendingHelperIsNotProbedOnEveryPoll() async {
        // A native status that never leaves pending must not turn the 2-second
        // approval poll into a probe loop: each probe starts the root daemon.
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(
            service: service, pollInterval: .milliseconds(10), healthCheckInterval: .milliseconds(300)
        )
        await waitUntil { service.verificationCallCount > 0 }
        let probesAfterFirst = service.verificationCallCount
        XCTAssertEqual(probesAfterFirst, 1)

        try? await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(service.verificationCallCount, probesAfterFirst)
        XCTAssertFalse(manager.isReady)
        XCTAssertEqual(manager.status, .requiresApproval)

        await waitUntil { service.verificationCallCount > probesAfterFirst }
        XCTAssertGreaterThan(service.verificationCallCount, probesAfterFirst)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testUserInitiatedReadFailureIsRetriedSoonerThanTheHealthInterval() async {
        // Flipping the helper off and on in System Settings never moves the
        // native status, so the app only learns about it from the forced read
        // it makes when the user comes back. That read can land inside the
        // transition; without a short window it failed and then left the status
        // line on "not verified" for the whole health-check interval, which is
        // what made the same gesture look randomly broken.
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(10),
            healthCheckInterval: .seconds(30),
            pendingProbeBackoff: [.milliseconds(30)]
        )
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        let readsWhileReachable = service.verificationCallCount

        // The helper goes away, and the user's gesture is the only signal the
        // app gets: the native status never moves.
        service.allowsPendingVerification = false
        manager.openLoginItemsSettings()
        manager.refreshAfterActivation()

        // The failed gesture is retried within its window — far inside the
        // thirty seconds the health timer would otherwise have waited out.
        await waitUntil { service.verificationCallCount > readsWhileReachable + 1 }

        XCTAssertGreaterThanOrEqual(service.verificationCallCount, readsWhileReachable + 2)
        XCTAssertFalse(manager.isReady)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testUserInitiatedReadFailureBackoffIsBounded() async {
        // The short window may only spend itself on the gesture that opened it.
        // Once it is used up the steady interval rules again, so a helper that
        // can never be read does not keep starting the root daemon.
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(10),
            healthCheckInterval: .seconds(30),
            pendingProbeBackoff: [.milliseconds(20), .milliseconds(20)]
        )
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        service.allowsPendingVerification = false
        manager.openLoginItemsSettings()
        manager.refreshAfterActivation()
        // Let the window spend itself, then confirm the reads stop arriving.
        try? await Task.sleep(for: .milliseconds(200))
        let readsAfterWindow = service.verificationCallCount
        try? await Task.sleep(for: .milliseconds(150))

        // The forced read plus both offsets of the window.
        XCTAssertGreaterThanOrEqual(readsAfterWindow, 3)
        XCTAssertLessThanOrEqual(readsAfterWindow, 4)
        XCTAssertEqual(service.verificationCallCount, readsAfterWindow)
        XCTAssertFalse(manager.isReady)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testPendingProbeBackoffStaysShortAndBounded() {
        let backoff = PrivilegedHelperManager.defaultPendingProbeBackoff
        XCTAssertFalse(backoff.isEmpty)
        XCTAssertLessThanOrEqual(backoff.count, 4)
        XCTAssertLessThan(
            backoff.reduce(Duration.zero, +),
            PrivilegedHelperManager.defaultPendingHealthCheckInterval
        )
    }

    func testPendingReadinessIsRecheckedEvenWhenNativeStatusNeverChanges() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(
            service: service, pollInterval: .milliseconds(5), healthCheckInterval: .milliseconds(40)
        )
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        manager.setBackgroundRecoveryNeeded(true)
        service.allowsPendingVerification = false
        await waitUntil { !manager.isReady }
        XCTAssertFalse(manager.isReady)
        XCTAssertEqual(manager.status, .requiresApproval)
        service.allowsPendingVerification = true
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testPendingReadReplyAfterOptOutCannotRestoreReadiness() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        service.holdVerification = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        await waitUntil { service.verificationContinuation != nil }
        XCTAssertNotNil(service.verificationContinuation)
        manager.setEnabled(false)
        let reads = service.verificationCallCount
        service.verificationContinuation?.resume()
        await waitUntil { service.verificationContinuation == nil }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(manager.isReady)
        XCTAssertFalse(manager.isHelperResponsive)
        XCTAssertEqual(service.verificationCallCount, reads)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testSuccessfulPendingReadStopsRegistrationRetryWindow() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.allowsPendingVerification = true
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(5))
        manager.setEnabled(true)
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        let attempts = service.registerCallCount
        try? await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(service.registerCallCount, attempts)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testOptOutPreservesApprovalAndStopsHelperReads() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        await waitUntil { manager.isReady }
        let reads = service.verificationCallCount

        manager.setEnabled(false)
        manager.refreshAfterActivation()
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.isReady)
        XCTAssertFalse(manager.isHelperResponsive)
        XCTAssertEqual(service.status, .enabled)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(service.verificationCallCount, reads)
    }

    func testRepeatedOptInChangesDoNotRewriteApprovedRegistration() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        await waitUntil { manager.isReady }
        for _ in 0..<5 {
            manager.setEnabled(false)
            XCTAssertFalse(manager.isReady)
            manager.setEnabled(true)
            await waitUntil { manager.isReady }
            XCTAssertTrue(manager.isReady)
        }
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testPermissionDenialBeforeApprovalStatusSettlesShowsOnlyWaiting() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertNil(manager.lastErrorMessage)
        XCTAssertEqual(manager.status, .notRegistered)
    }

    func testPersistentPermissionErrorWithoutPendingRegistrationIsExposedAfterRetries() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(5))
        manager.setEnabled(true)
        XCTAssertTrue(manager.requiresApproval)
        await waitUntil { service.registerCallCount == 6 }
        await waitUntil { manager.didFailLastOperation }
        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertFalse(manager.requiresApproval)
        XCTAssertNotNil(manager.lastErrorMessage)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(service.registerCallCount, 6)
    }

    func testPendingRegistrationRetriesAfterPermissionArrivesWithoutAnotherToggle() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        manager.setEnabled(true)
        service.registerError = nil
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testRegistrationRetryAlsoRecoversAnUnregisteredTransientFailure() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        manager.setEnabled(true)
        XCTAssertTrue(manager.didFailLastOperation)
        service.registerError = nil
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testOpeningApprovalSettingsStartsANewBoundedRetryWindow() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(5))
        manager.setEnabled(true)
        await waitUntil { service.registerCallCount == 6 }
        let attempts = service.registerCallCount
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(service.registerCallCount, attempts)
        service.registerError = nil
        manager.openLoginItemsSettings()
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertGreaterThan(service.registerCallCount, attempts)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testOptOutCancelsPendingRegistrationRetries() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        manager.setEnabled(true)
        manager.setEnabled(false)
        let attempts = service.registerCallCount
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(service.registerCallCount, attempts)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
    }

    func testRemoveRegistrationClearsIntentAndUnregistersDaemon() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)

        let removed = await manager.removeRegistration()

        XCTAssertTrue(removed)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.sharedHelperDemand)
        XCTAssertEqual(manager.status, .notRegistered)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
    }

    func testRemoveRegistrationFailureKeepsSystemStatusAndReportsError() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.unregisterError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)

        let removed = await manager.removeRegistration()

        XCTAssertFalse(removed)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertNotNil(manager.lastErrorMessage)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
    }

    func testRegistrationRetryDoesNotHideUnrelatedPermissionErrors() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = NSError(domain: "OtherRegistrationFailure", code: 1)
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertFalse(manager.requiresApproval)
        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertNotNil(manager.lastErrorMessage)
    }

    func testFailedRecoveryRegistrationGetsADelayedRegisterOnlyRetry() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 1
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        await waitUntil { manager.didFailLastOperation }
        service.registerError = nil
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
    }

    func testRecoveryThatRegistersIntoPendingApprovalGetsDelayedRetries() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 1
        service.statusAfterRegister = .requiresApproval
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(10))
        await waitUntil { manager.status == .requiresApproval }
        service.statusAfterRegister = .enabled
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 1)
    }

    func testEnabledServiceMustAnswerAReadBeforeItIsApproved() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        XCTAssertFalse(manager.isReady)
        await waitUntil { service.verificationCallCount > 0 && manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testEnabledButUnreachableHelperIsRecovered() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 1
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { service.recoveryUnregisterCallCount > 0 && manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
        XCTAssertEqual(service.registerCallCount, 1)
    }

    func testDeniedRegistrationAwaitingApprovalIsNotAnOperationFailure() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        service.statusOnRegistrationFailure = .requiresApproval
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertNil(manager.lastErrorMessage)
    }

    func testFailedHealthRecoveryHasATwoAttemptLimit() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 100
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { service.verificationCallCount >= 4 }
        let readsAfterExhaustion = service.verificationCallCount
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(service.recoveryUnregisterCallCount, 2)
        XCTAssertEqual(service.verificationCallCount, readsAfterExhaustion)
        XCTAssertFalse(manager.isReady)
        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertTrue(manager.isEnabled)
        service.status = .requiresApproval
        manager.refresh()
        service.status = .enabled
        manager.refresh()
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(service.recoveryUnregisterCallCount, 2)
    }

    func testOptOutDuringRecoveryPreventsReregistration() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 1
        service.holdRecoveryUnregister = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { service.recoveryContinuation != nil }
        XCTAssertNotNil(service.recoveryContinuation)
        manager.setEnabled(false)
        service.recoveryContinuation?.resume()
        await waitUntil { service.recoveryContinuation == nil }
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertFalse(manager.isEnabled)
    }

    func testPollDoesNotCancelAnUnregisterThatIsStillCompleting() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        service.verificationFailuresRemaining = 1
        service.holdRecoveryUnregister = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { service.recoveryContinuation != nil }
        service.status = .notRegistered
        try? await Task.sleep(for: .milliseconds(80))
        service.recoveryContinuation?.resume()
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
    }

    func testPendingCleanupKeepsCheckingAnEnabledHelper() async {
        // An unfinished lid-sleep cleanup still needs health checks when the
        // user is away from the app.
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(5),
            enabledHealthCheckInterval: .milliseconds(30)
        )
        await waitUntil { manager.isReady }
        let readsAfterReady = service.verificationCallCount
        let nativeReads = service.statusReadCount
        manager.setBackgroundRecoveryNeeded(true)

        // Wait for the re-probes instead of a fixed sleep: a loaded CI runner can
        // starve the poll loop and make a fixed window flaky.
        await waitUntil { service.verificationCallCount >= readsAfterReady + 2 }

        XCTAssertGreaterThanOrEqual(service.verificationCallCount, readsAfterReady + 2)
        XCTAssertTrue(manager.isReady)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(service.statusReadCount, nativeReads)
        manager.setBackgroundRecoveryNeeded(false)
        // Drain the tick that may already be in flight, then assert the poller
        // really stopped instead of racing a fixed 100 ms window.
        await waitForQuiet { service.verificationCallCount }
        let probesAfterCleanup = service.verificationCallCount
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(service.verificationCallCount, probesAfterCleanup)
        // Re-probing must not churn the registration of a healthy helper.
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testSuccessfulRecoveryRestoresTheRecoveryBudget() async {
        // Two unrelated transient failures used to spend the whole budget: every
        // later recovery was refused for the rest of the session because the
        // counter only reset when the user flipped the switch.
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(
            service: service,
            pollInterval: .milliseconds(5),
            enabledHealthCheckInterval: .milliseconds(20)
        )
        await waitUntil { manager.isReady }
        manager.setBackgroundRecoveryNeeded(true)

        for expected in 1...3 {
            service.verificationFailuresRemaining = 1
            await waitUntil { service.recoveryUnregisterCallCount == expected }
            service.verificationFailuresRemaining = 0
            await waitUntil { manager.isReady }
        }

        XCTAssertEqual(service.recoveryUnregisterCallCount, 3)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertTrue(manager.isReady)
    }

    func testSharedHelperDemandRegistersWithoutEnablingLowPowerModeIntent() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        XCTAssertFalse(manager.isEnabled)

        manager.ensureSharedHelperRegistered()

        XCTAssertFalse(manager.isEnabled, "Approving the shared helper must not opt into LPM control")
        XCTAssertTrue(manager.sharedHelperDemand)
        XCTAssertEqual(service.registerCallCount, 1)
    }

    func testSharedHelperReadinessTracksTheHelperNotTheLowPowerModeSwitch() async {
        // A never-registered machine starts with the LPM intent off; only the
        // shared demand is raised here.
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.statusAfterRegister = .requiresApproval
        service.allowsPendingVerification = true
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        manager.ensureSharedHelperRegistered()

        await waitUntil { manager.isSharedHelperReady }
        XCTAssertTrue(manager.isSharedHelperReady)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.isReady, "LPM readiness still requires the LPM intent")
    }

    func testReleasingSharedHelperDemandStopsPollingWhenLowPowerModeIsOff() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        manager.ensureSharedHelperRegistered()
        await waitUntil { manager.isSharedHelperReady }
        manager.releaseSharedHelperDemand()
        XCTAssertFalse(manager.sharedHelperDemand)
        XCTAssertFalse(manager.isSharedHelperReady)
    }

    func testSharedHelperFailureDoesNotUnregisterAChargeOwnersDaemon() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.verificationFailuresRemaining = 1
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        manager.ensureSharedHelperRegistered()
        await waitUntil { manager.didFailLastOperation }
        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0,
                       "Unregistering a shared helper can abandon the charge session")
        XCTAssertEqual(service.registerCallCount, 1)
        manager.releaseSharedHelperDemand()
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !predicate(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Waits until a counter stops changing for a short quiet window, so an
    /// in-flight poll tick on a loaded runner is not seen as continued polling.
    private func waitForQuiet(
        _ sample: () -> Int,
        quiet: TimeInterval = 0.3,
        timeout: TimeInterval = 20
    ) async {
        let start = Date()
        var last = sample()
        var stableSince = Date()
        while Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(for: .milliseconds(10))
            let value = sample()
            if value != last {
                last = value
                stableSince = Date()
            } else if Date().timeIntervalSince(stableSince) >= quiet {
                return
            }
        }
        XCTFail("Timed out waiting for the poller to go quiet")
    }

    func testVerifiedHelperIsNotKeptAliveByStatusPolling() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        await waitUntil { manager.isReady }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(service.verificationCallCount, 1)
        XCTAssertEqual(service.recoveryUnregisterCallCount, 0)
    }

    func testActivationRetryWhileWaitingIsBoundedAndDoesNotUnregister() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(5))
        manager.openLoginItemsSettings()
        for _ in 0..<10 { manager.refreshAfterActivation() }
        await waitUntil { service.registerCallCount == 5 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(service.registerCallCount, 5)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertGreaterThan(service.verificationCallCount, 0)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertFalse(manager.didFailLastOperation)
    }

    func testRefreshDoesNotUnregisterApprovalThatArrivedBeforeThePoll() {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service)
        service.status = .enabled
        service.registerError = TestFailure.registration

        manager.refresh()

        XCTAssertEqual(manager.status, .enabled)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertFalse(manager.didFailLastOperation)
    }

    func testOptOutReadsButPreservesRegistrationThatArrivedBeforeThePoll() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service)
        service.registerError = TestFailure.registration
        manager.setEnabled(true)
        service.status = .enabled

        manager.setEnabled(false)

        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(service.status, .enabled)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.isReady)
    }

    func testOptOutBeforeVerificationStopsHelperContact() async {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        manager.setEnabled(false)
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertEqual(service.verificationCallCount, 0)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testStatusAndAvailabilityReflectTheService() {
        let enabled = PrivilegedHelperManager(service: FakePrivilegedHelperService(status: .enabled))
        XCTAssertEqual(enabled.status, .enabled)
        XCTAssertTrue(enabled.isEnabled)
        XCTAssertTrue(enabled.isAvailable)
        XCTAssertFalse(enabled.requiresApproval)

        let notRegistered = PrivilegedHelperManager(
            service: FakePrivilegedHelperService(status: .notRegistered)
        )
        XCTAssertFalse(notRegistered.isEnabled)
        XCTAssertTrue(notRegistered.isAvailable)
    }

    func testUnsupportedBuildDisablesTheToggle() {
        let service = FakePrivilegedHelperService(status: .notRegistered, isSupported: false)
        let manager = PrivilegedHelperManager(service: service)

        XCTAssertFalse(manager.isAvailable)

        manager.setEnabled(true)
        XCTAssertEqual(service.registerCallCount, 0)
    }

    func testSystemNotFoundIsTreatedAsNotRegistered() {
        // macOS answers `notFound` for a daemon that has never registered.
        XCTAssertEqual(SystemPrivilegedHelperService.status(for: .notFound), .notRegistered)
        XCTAssertEqual(SystemPrivilegedHelperService.status(for: .notRegistered), .notRegistered)
        XCTAssertEqual(SystemPrivilegedHelperService.status(for: .enabled), .enabled)
        XCTAssertEqual(
            SystemPrivilegedHelperService.status(for: .requiresApproval),
            .requiresApproval
        )
    }

    func testEnablingRegistersAndPublishesEnabled() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service)

        manager.setEnabled(true)

        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.didFailLastOperation)
    }

    func testOptOutKeepsRegistrationButMakesTheFeatureUnavailable() {
        let service = FakePrivilegedHelperService(status: .enabled)
        let manager = PrivilegedHelperManager(service: service)

        manager.setEnabled(false)

        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(manager.status, .enabled)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.isReady)
    }

    func testReenablingWhileWaitingRetriesRegistration() {
        // A LaunchDaemon needs an administrator to approve it before launchd
        // starts it, so `requiresApproval` is an expected intermediate state.
        // Flicking the switch on again re-asks, because the approval the system
        // is waiting for arrives outside the app.
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.statusAfterRegister = .requiresApproval
        let manager = PrivilegedHelperManager(service: service)

        manager.setEnabled(true)

        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertTrue(manager.requiresApproval)
        XCTAssertEqual(service.registerCallCount, 1)

        manager.setEnabled(true)
        XCTAssertEqual(service.registerCallCount, 2)
    }

    func testOptOutPreservesAPendingRegistrationWithoutShowingApprovalWarning() {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service)
        XCTAssertTrue(manager.isEnabled)

        manager.setEnabled(false)

        XCTAssertEqual(service.unregisterCallCount, 0)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertFalse(manager.requiresApproval)
    }

    func testRegistrationFailureIsReportedAndLeavesStatusUnchanged() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)

        manager.setEnabled(true)

        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertEqual(manager.status, .notRegistered)
        // The switch follows what the user asked for; the banner and the note
        // underneath explain why the helper is not working yet.
        XCTAssertTrue(manager.isEnabled)
    }

    func testLaterSuccessfulOperationClearsTheFailureFlag() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.didFailLastOperation)

        service.registerError = nil
        manager.setEnabled(true)

        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(manager.status, .enabled)
    }

    func testRefreshObservesPendingApprovalWithoutRewritingRegistration() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)

        service.status = .requiresApproval
        manager.refresh()
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 0)

        service.status = .enabled
        manager.refresh()
        await waitUntil { manager.isReady }
        XCTAssertTrue(manager.isReady)
        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertNil(manager.lastErrorMessage)
        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testRefreshClearsAFailureOnceTheDaemonIsApproved() async {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.didFailLastOperation)

        service.status = .enabled
        manager.refresh()
        await waitUntil { manager.isReady }

        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertTrue(manager.isReady)
    }

    func testRefreshKeepsAFailureThatIsStillUnsettled() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.didFailLastOperation)

        manager.refresh()

        XCTAssertTrue(manager.didFailLastOperation)
        XCTAssertEqual(manager.status, .notRegistered)
    }

    func testOptOutClearsAnUnsettledRegistrationFailure() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        service.registerError = TestFailure.registration
        let manager = PrivilegedHelperManager(service: service)
        manager.setEnabled(true)
        XCTAssertTrue(manager.didFailLastOperation)
        manager.setEnabled(false)

        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertNil(manager.lastErrorMessage)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testRefreshWithoutAFailureLeavesTheFlagClear() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service)

        service.status = .enabled
        manager.refresh()

        XCTAssertFalse(manager.didFailLastOperation)
        XCTAssertEqual(manager.status, .enabled)
    }

    func testPendingRegistrationIsPickedUpWhenTheSystemApprovesIt() async {
        // macOS posts nothing when the user enables the app under System
        // Settings › Login Items, so the registration that is waiting has to be
        // watched — and watched without touching it, because unregistering and
        // re-registering in a loop leaves the item flapping.
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))
        XCTAssertTrue(manager.isEnabled)

        service.status = .enabled

        let deadline = Date().addingTimeInterval(5)
        while !manager.isReady, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(manager.status, .enabled)
        XCTAssertTrue(manager.isReady)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testPendingRegistrationIsNotRewrittenByThePoll() async {
        // The flapping regression: a poll that unregisters and re-registers the
        // pending item made the status alternate between `requiresApproval` and
        // `notRegistered` every couple of seconds.
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))

        try? await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertEqual(service.registerCallCount, 0)
        XCTAssertEqual(service.unregisterCallCount, 0)
    }

    func testFeatureOptOutStopsWatchingTheSystem() async {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service, pollInterval: .milliseconds(20))

        manager.setEnabled(false)
        XCTAssertEqual(manager.status, .requiresApproval)
        XCTAssertFalse(manager.isEnabled)

        service.status = .enabled
        try? await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(manager.status, .requiresApproval)
    }

    func testOpenLoginItemsSettingsIsForwardedToTheService() {
        let service = FakePrivilegedHelperService(status: .requiresApproval)
        let manager = PrivilegedHelperManager(service: service)

        manager.openLoginItemsSettings()

        XCTAssertEqual(service.openLoginItemsCallCount, 1)
    }

    func testEnabledBindingReadsAndWritesManagerState() {
        let service = FakePrivilegedHelperService(status: .notRegistered)
        let manager = PrivilegedHelperManager(service: service)

        XCTAssertFalse(manager.isEnabledBinding.wrappedValue)

        manager.isEnabledBinding.wrappedValue = true
        XCTAssertEqual(service.registerCallCount, 1)
        XCTAssertTrue(manager.isEnabledBinding.wrappedValue)
    }

    private enum TestFailure: Error {
        case registration
        case unregistration
    }
}

@MainActor
final class FakePrivilegedHelperService: PrivilegedHelperServicing {
    var statusAfterRegister: PrivilegedHelperStatus?
    var registerError: Error?
    var unregisterError: Error?
    var statusOnRegistrationFailure: PrivilegedHelperStatus?
    var verificationFailuresRemaining = 0
    var allowsPendingVerification = false
    var holdVerification = false
    var verificationContinuation: CheckedContinuation<Void, Never>?
    var holdRecoveryUnregister = false
    var recoveryContinuation: CheckedContinuation<Void, any Error>?
    private(set) var verificationCallCount = 0
    private(set) var recoveryUnregisterCallCount = 0
    private(set) var registerCallCount = 0
    private(set) var unregisterCallCount = 0
    private(set) var openLoginItemsCallCount = 0
    private(set) var statusReadCount = 0
    private(set) var isSupportedReadCount = 0
    private var storedStatus: PrivilegedHelperStatus
    private let supported: Bool

    var status: PrivilegedHelperStatus {
        get {
            statusReadCount += 1
            return storedStatus
        }
        set {
            storedStatus = newValue
        }
    }

    var isSupported: Bool {
        isSupportedReadCount += 1
        return supported
    }

    init(status: PrivilegedHelperStatus, isSupported: Bool = true) {
        self.storedStatus = status
        self.supported = isSupported
    }

    func register() throws {
        registerCallCount += 1
        if let registerError {
            if let statusOnRegistrationFailure { status = statusOnRegistrationFailure }
            throw registerError
        }
        status = statusAfterRegister ?? .enabled
    }

    func unregister() throws {
        unregisterCallCount += 1
        if let unregisterError {
            throw unregisterError
        }
        status = .notRegistered
    }

    func openLoginItemsSettings() {
        openLoginItemsCallCount += 1
    }

    func verifyConnection() async throws {
        verificationCallCount += 1
        if holdVerification {
            await withCheckedContinuation { verificationContinuation = $0 }
            verificationContinuation = nil
        }
        if storedStatus == .requiresApproval, !allowsPendingVerification {
            throw NSError(domain: "XPCProbe", code: 4099)
        }
        if verificationFailuresRemaining > 0 {
            verificationFailuresRemaining -= 1
            throw NSError(domain: "XPCProbe", code: 4099)
        }
    }

    func unregisterForRecovery() async throws {
        recoveryUnregisterCallCount += 1
        if holdRecoveryUnregister {
            try await withCheckedThrowingContinuation { recoveryContinuation = $0 }
            recoveryContinuation = nil
        }
        try unregister()
    }
}
