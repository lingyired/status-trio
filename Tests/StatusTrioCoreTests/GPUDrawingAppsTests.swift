import Foundation
import Testing
@testable import StatusTrioCore

struct GPUDrawingTrackerTests {
    private let now: UInt64 = 1_000_000_000_000

    private func client(pid: Int32 = 10, startedAt: UInt64 = 1, entryID: UInt64 = 1, idle: UInt64?) -> GPUClientCounter {
        GPUClientCounter(entryID: entryID,
                         metadata: ProcessMetadata(identity: ProcessIdentity(pid: pid, startedAt: startedAt),
                                                   name: "P", executablePath: nil, responsiblePID: nil),
                         gpuTime: 0, queueCount: 1,
                         lastSubmittedTime: idle.map { now - $0 })
    }

    @Test func marksAfterSixRecentLooksAndReleasesLate() {
        var tracker = GPUDrawingTracker()
        for _ in 0..<5 { tracker.record([client(idle: 5_000_000)], at: now) }
        #expect(tracker.drawing.isEmpty)
        tracker.record([client(idle: 5_000_000)], at: now)
        #expect(tracker.drawing.count == 1)
        // Looks slide out of the window; it stays marked until two are left.
        for _ in 0..<7 { tracker.record([client(idle: 900_000_000)], at: now) }
        #expect(tracker.drawing.count == 1)
        tracker.record([client(idle: 900_000_000)], at: now)
        #expect(tracker.drawing.isEmpty)
    }

    @Test func occasionalOrUnknownSubmissionsAreNotMarked() {
        var tracker = GPUDrawingTracker()
        for turn in 0..<30 {
            tracker.record([client(pid: 1, idle: turn % 2 == 0 ? 0 : 50_000_000), client(pid: 2, idle: nil)], at: now)
        }
        #expect(tracker.drawing.isEmpty)
    }

    @Test func anyClientOfTheProcessCountsAndWorkDuringTheReadIsRecent() {
        var tracker = GPUDrawingTracker()
        var late = client(entryID: 2, idle: nil)
        late.lastSubmittedTime = now + 3_000_000
        for _ in 0..<6 { tracker.record([late, client(idle: 900_000_000)], at: now) }
        #expect(tracker.drawing.count == 1)
    }

    @Test func aReusedPIDStartsOver() {
        var tracker = GPUDrawingTracker()
        for _ in 0..<6 { tracker.record([client(idle: 0)], at: now) }
        tracker.record([client(startedAt: 2, idle: 0)], at: now)
        #expect(tracker.drawing.isEmpty)
    }

    @Test func parserKeepsTheNewestSubmission() {
        struct Stub: ProcessMetadataReading {
            func metadata(for pid: Int32, fallbackName: String) -> ProcessMetadata? { nil }
        }
        let properties: [String: Any] = [
            "IOUserClientCreator": "pid 10, Game",
            "AppUsage": [["accumulatedGPUTime": 5, "lastSubmittedTime": 70],
                         ["accumulatedGPUTime": 6, "lastSubmittedTime": 90]]
        ]
        guard case .client(let parsed) = GPUClientParser.parse(properties: properties, entryID: 1,
                                                               metadataReader: Stub()) else {
            Issue.record("expected a client")
            return
        }
        #expect(parsed.lastSubmittedTime == 90)
    }

    @Test func oneDrawingHelperMarksTheApplication() {
        func sample(_ pid: Int32, drawing: Bool) -> ProcessUsageSample {
            var sample = ProcessUsageSample(
                metadata: ProcessMetadata(identity: ProcessIdentity(pid: pid, startedAt: 1), name: "Helper",
                                          executablePath: nil, responsiblePID: 10),
                value: 2)
            sample.isDrawing = drawing
            return sample
        }
        let rows = TopAppAggregator.rows(
            metric: .gpu, samples: [sample(11, drawing: true), sample(12, drawing: false)],
            applications: [ProcessApplication(pid: 10, path: "/Applications/Game.app", bundleID: "g", name: "Game")])
        #expect(rows.count == 1)
        #expect(rows.first?.isDrawing == true)
    }
}

private actor ActivitySampler: TopAppsSampling {
    private(set) var events: [String] = []
    func read(_ metric: TopAppMetric, applications: [ProcessApplication]) async -> TopAppsReadResult {
        events.append("read")
        return .measured([])
    }
    func reset() async {}
    func observeActivity(_ metric: TopAppMetric) async { events.append("look") }
}

private final class VirtualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var nanoseconds: UInt64 = 0

    var now: UInt64 { lock.withLock { nanoseconds } }

    func advance(_ seconds: Double) {
        lock.withLock { nanoseconds += UInt64((seconds * 1_000_000_000).rounded()) }
    }
}

/// Every look takes time, as walking the real GPU clients does.
private actor SlowLookSampler: TopAppsSampling {
    private let clock: VirtualClock
    private(set) var readTimes: [UInt64] = []

    init(clock: VirtualClock) { self.clock = clock }

    func read(_ metric: TopAppMetric, applications: [ProcessApplication]) async -> TopAppsReadResult {
        readTimes.append(clock.now)
        return .measured([])
    }
    func reset() async {}
    func observeActivity(_ metric: TopAppMetric) async { clock.advance(0.03) }
}

/// Answers with one marked row, then only with the baseline of a new session.
private actor MarkedRowSampler: TopAppsSampling {
    private var hasAnswered = false

    func read(_ metric: TopAppMetric, applications: [ProcessApplication]) async -> TopAppsReadResult {
        guard !hasAnswered else { return .collecting }
        hasAnswered = true
        var row = TopAppRow(id: .application(path: "/Applications/Game.app"), name: "Game",
                            applicationPath: "/Applications/Game.app", value: 20, upload: nil)
        row.isDrawing = true
        return .measured([row])
    }
    func reset() async {}
}

@MainActor
struct TopAppsActivityTests {
    @Test func anUnsupportedGPUIsNotLookedAtBetweenListReads() async {
        let counter = ReadCounter()
        let sampler = TopAppsSampler(gpuReader: TopAppGPUReader(isSupported: { counter.increment(); return false }))
        #expect(await sampler.read(.gpu, applications: []) == .unsupported)
        await sampler.observeActivity(.gpu)
        #expect(counter.calls == 1)
    }

    @Test func looksDoNotStretchTheListCadence() async {
        let clock = VirtualClock()
        let sampler = SlowLookSampler(clock: clock)
        let service = TopAppsService(sampler: sampler, applications: { [] },
                                     sleepFor: { duration in
                                         let parts = duration.components
                                         clock.advance(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
                                         try await Task.sleep(for: .milliseconds(1))
                                     },
                                     clock: { clock.now }, intervalSeconds: { _ in 4 })
        service.setDemand(.gpu)
        while await sampler.readTimes.count < 4 { try? await Task.sleep(for: .milliseconds(1)) }
        service.setDemand(nil)
        let times = await sampler.readTimes.prefix(4).map { (Double($0) / 1_000_000).rounded() }
        #expect(times == [0, 4_000, 8_000, 12_000])
    }

    @Test func aReopenedPageEarnsItsMarksAgain() async {
        let service = TopAppsService(sampler: MarkedRowSampler(), applications: { [] },
                                     automaticScheduling: false, sleepFor: { _ in },
                                     clock: { 0 }, intervalSeconds: { _ in 4 })
        func marks() -> [Bool] {
            guard case .measured(_, let rows) = service.observable.state else { return [] }
            return rows.map(\.isDrawing)
        }
        service.setDemand(.gpu)
        await service.sampleNowForTesting()
        #expect(marks() == [true])
        service.setDemand(nil)
        service.setDemand(.gpu)
        #expect(marks() == [false])
        await service.sampleNowForTesting()
        #expect(marks() == [false])
    }

    private func events(for metric: TopAppMetric) async -> [String] {
        let sampler = ActivitySampler()
        let service = TopAppsService(sampler: sampler, applications: { [] },
                                     sleepFor: { _ in try await Task.sleep(for: .milliseconds(2)) },
                                     clock: { 0 }, intervalSeconds: { _ in 4 })
        service.setDemand(metric)
        while await sampler.events.count < 6 { try? await Task.sleep(for: .milliseconds(2)) }
        service.setDemand(nil)
        try? await Task.sleep(for: .milliseconds(20))
        let stopped = await sampler.events.count
        try? await Task.sleep(for: .milliseconds(40))
        #expect(await sampler.events.count == stopped)
        return Array(await sampler.events.prefix(6))
    }

    @Test func gpuLooksEverySecondBetweenListReads() async {
        #expect(await events(for: .gpu) == ["read", "look", "look", "look", "read", "look"])
    }

    @Test func otherPagesOnlyReadTheList() async {
        #expect(await events(for: .cpu) == Array(repeating: "read", count: 6))
    }

    @Test func processRowsHaveNoAppToShow() {
        let row = TopAppRow(id: .process(ProcessIdentity(pid: 1, startedAt: 1)), name: "launchd",
                            applicationPath: nil, value: 1, upload: nil)
        #expect(AppActivator.target(for: row) == nil)
        #expect(!AppActivator.isDoubleClick(nil))
    }
}

/// Reads this Mac's real counters; run with STATUS_TRIO_LIVE_GPU=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STATUS_TRIO_LIVE_GPU"] == "1"))
struct LiveGPUDrawingTests {
    @Test func readsThisMac() async throws {
        let sampler = TopAppsSampler()
        _ = await sampler.read(.gpu, applications: [])
        for _ in 0..<8 {
            try await Task.sleep(for: .seconds(1))
            let started = ContinuousClock.now
            await sampler.observeActivity(.gpu)
            print("LIVE look", ContinuousClock.now - started)
        }
        if case .measured(let rows) = await sampler.read(.gpu, applications: []) {
            for row in rows { print("LIVE row", row.name, row.value, row.isDrawing) }
        }
    }
}
