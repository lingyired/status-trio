import Foundation
import Testing
@testable import StatusTrioCore

struct FrameRateTrackerTests {
    @Test func reportsTheBusiestDisplayInsteadOfTheSum() {
        var tracker = FrameRateTracker()
        #expect(tracker.sample(["DCP": 1_000, "DCPEXT0": 500], at: 10) == nil)
        #expect(tracker.sample(["DCP": 1_240, "DCPEXT0": 620], at: 12) == 120)
    }

    @Test func aStillScreenIsZeroNotMissing() {
        var tracker = FrameRateTracker()
        _ = tracker.sample(["DCP": 1_000], at: 10)
        #expect(tracker.sample(["DCP": 1_000], at: 12) == 0)
    }

    @Test func counterResetAndNewDisplayAreIgnored() {
        var tracker = FrameRateTracker()
        _ = tracker.sample(["DCP": 1_000], at: 10)
        #expect(tracker.sample(["DCP": 5, "DCPEXT0": 9_000], at: 11) == nil)
        #expect(tracker.sample(["DCP": 65, "DCPEXT0": 9_030], at: 12) == 60)
    }

    @Test func tooSoonKeepsTheLastAnswerAndLongGapsStartOver() {
        var tracker = FrameRateTracker()
        _ = tracker.sample(["DCP": 0], at: 10)
        #expect(tracker.sample(["DCP": 6], at: 10.1) == nil)
        #expect(tracker.sample(["DCP": 60], at: 11) == 60)
        #expect(tracker.sample(["DCP": 61], at: 11.1) == 60)
        #expect(tracker.sample(["DCP": 600], at: 100) == nil)
        #expect(tracker.sample(["DCP": 660], at: 101) == 60)
    }

    @Test func formatting() {
        #expect(HardwareDetailFormat.framesPerSecond(118.4) == "118 FPS")
        #expect(HardwareDetailFormat.framesPerSecond(0) == "0 FPS")
        #expect(HardwareDetailFormat.framesPerSecond(nil) == HardwareDetailFormat.dash)
    }
}

/// Reads this Mac's real counters; run with STATUS_TRIO_LIVE_GPU=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STATUS_TRIO_LIVE_GPU"] == "1"))
struct LiveFrameRateTests {
    /// Reads on the queue that owns the reader, as HardwareSampler does.
    private func timedRead(_ reader: FrameRateReader, on queue: DispatchQueue) -> (rate: Double?, cpu: Double) {
        queue.sync {
            let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let rate = reader.read()
            return (rate, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000)
        }
    }

    @Test func readsThisMacWithoutHoldingUpTheQueue() async throws {
        let queue = DispatchQueue(label: "frame-rate-test")
        let reader = FrameRateReader(queue: queue)
        let first = timedRead(reader, on: queue)
        #expect(first.rate == nil)
        try await Task.sleep(for: .seconds(3))
        for _ in 0..<3 {
            print("LIVE fps", try #require(timedRead(reader, on: queue).rate))
            try await Task.sleep(for: .seconds(1))
        }
        // Closing and reopening the page subscribes again without a new lookup.
        queue.sync { reader.reset() }
        let reopened = timedRead(reader, on: queue)
        #expect(reopened.rate == nil)
        try await Task.sleep(for: .seconds(1))
        print("LIVE fps after reopening", try #require(timedRead(reader, on: queue).rate))
        print("LIVE cpu ms on the queue: first", first.cpu, "reopened", reopened.cpu)
        #expect(first.cpu < 50 && reopened.cpu < 50)
    }
}
