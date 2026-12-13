import Foundation
import Testing
@testable import StatusTrioCore

@Suite
@MainActor
struct StatusItemWakeRepairTests {
    @Test func repeatedWakeWithinWindowRepairsOnlyOnce() async {
        let sleeper = ManualWakeRepairSleeper()
        var repairs = 0
        let scheduler = makeScheduler(sleeper: sleeper) { repairs += 1 }

        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 1 })
        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 2 })

        // The first wait was cancelled by the second wake. Its sleeper ignores
        // cancellation, so completing it must not repair the item.
        sleeper.resumeCall(0)
        await drainMainActor()
        #expect(repairs == 0)

        sleeper.resumeCall(1)
        #expect(await waitUntil { repairs == 1 })
        #expect(repairs == 1)
        #expect(sleeper.recordedDurations == [.milliseconds(500), .milliseconds(500)])
    }

    @Test func sleepDuringWaitCancelsRepair() async {
        let sleeper = ManualWakeRepairSleeper()
        var repairs = 0
        let scheduler = makeScheduler(sleeper: sleeper) { repairs += 1 }

        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 1 })

        scheduler.cancel()
        sleeper.resumeCall(0)
        await drainMainActor()

        #expect(repairs == 0)
    }

    @Test func cancelledWaitReturnsWithoutRepair() async {
        let sleeper = ManualWakeRepairSleeper()
        var repairs = 0
        let scheduler = makeScheduler(sleeper: sleeper) { repairs += 1 }

        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 1 })

        // Real `Task.sleep` throws when cancelled; the scheduler must return
        // instead of treating the thrown cancellation as a completed wait.
        scheduler.cancel()
        sleeper.failCall(0, with: CancellationError())
        await drainMainActor()

        #expect(repairs == 0)
    }

    @Test func singleWakeRepairsOnceAfterFullWait() async {
        let sleeper = ManualWakeRepairSleeper()
        var repairs = 0
        let scheduler = makeScheduler(sleeper: sleeper) { repairs += 1 }

        // Only one of the two wake notifications is delivered.
        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 1 })
        #expect(repairs == 0)

        sleeper.resumeCall(0)
        #expect(await waitUntil { repairs == 1 })
        #expect(repairs == 1)
    }

    @Test func repairRechecksDisplaySleepAfterWait() async {
        let sleeper = ManualWakeRepairSleeper()
        var isAsleep = false
        var repairs = 0
        let scheduler = StatusItemWakeRepairScheduler(
            sleeper: { duration in try await sleeper.sleep(duration) },
            shouldRepair: { !isAsleep },
            repair: { repairs += 1 }
        )

        scheduler.schedule()
        #expect(await waitUntil { sleeper.callCount == 1 })

        // A sleep that lands during the wait must win over the pending repair.
        isAsleep = true
        sleeper.resumeCall(0)
        await drainMainActor()

        #expect(repairs == 0)
    }

    @Test func cancelBeforeWaitStartsNeverCallsRepair() async {
        let sleeper = ManualWakeRepairSleeper()
        var repairs = 0
        let scheduler = makeScheduler(sleeper: sleeper) { repairs += 1 }

        scheduler.schedule()
        scheduler.cancel()
        await drainMainActor()

        #expect(sleeper.callCount == 0)
        #expect(repairs == 0)
    }

    private func makeScheduler(
        sleeper: ManualWakeRepairSleeper,
        repair: @escaping @MainActor () -> Void
    ) -> StatusItemWakeRepairScheduler {
        StatusItemWakeRepairScheduler(
            sleeper: { duration in try await sleeper.sleep(duration) },
            shouldRepair: { true },
            repair: repair
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    private func drainMainActor(turns: Int = 10) async {
        for _ in 0..<turns {
            await Task.yield()
        }
    }
}

/// A sleeper that parks each call until the test releases it. Cancellation is
/// deliberately ignored so the scheduler's own cancellation checks are what
/// the test observes.
private final class ManualWakeRepairSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Error>] = []
    private var durations: [Duration] = []

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return durations.count
    }

    var recordedDurations: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return durations
    }

    func sleep(_ duration: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            durations.append(duration)
            continuations.append(continuation)
            lock.unlock()
        }
    }

    func resumeCall(_ index: Int) {
        lock.lock()
        guard index < continuations.count else {
            lock.unlock()
            return
        }
        let continuation = continuations[index]
        lock.unlock()
        continuation.resume(returning: ())
    }

    func failCall(_ index: Int, with error: Error) {
        lock.lock()
        guard index < continuations.count else {
            lock.unlock()
            return
        }
        let continuation = continuations[index]
        lock.unlock()
        continuation.resume(throwing: error)
    }
}
