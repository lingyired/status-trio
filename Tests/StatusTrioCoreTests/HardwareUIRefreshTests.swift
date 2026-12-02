import Combine
import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class HardwareUIRefreshTests: XCTestCase {
    private func snapshot(_ value: Double, at date: Date) -> HardwareMetricsSnapshot {
        var snapshot = HardwareMetricsSnapshot.empty
        snapshot.samples[.cpuUsage] = HardwareMetricSample(
            value: value, unit: .percent, sampledAt: date,
            source: .mach, availability: .measured)
        return snapshot
    }

    func testDisplayPublisherThrottlesWhileSnapshotsKeepEverySample() async {
        let observable = HardwareMonitorObservable()
        observable.setDisplayInterval(0.2)
        var displayCount = 0
        var snapshotCount = 0
        let display = observable.displayPublisher.sink { _ in displayCount += 1 }
        let snapshots = observable.snapshotPublisher.sink { _ in snapshotCount += 1 }
        let start = Date()

        observable.update(snapshot(1, at: start), now: start)
        observable.update(snapshot(2, at: start.addingTimeInterval(0.05)),
                         now: start.addingTimeInterval(0.05))

        XCTAssertEqual(displayCount, 1, "the first frame is immediate")
        XCTAssertEqual(snapshotCount, 2, "history must still receive every sample")
        XCTAssertEqual(observable.snapshot.samples[.cpuUsage]?.value, 2,
                       "stored data is current even while the UI waits")

        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(displayCount, 2, "the trailing frame is delivered")
        XCTAssertEqual(snapshotCount, 2)
        withExtendedLifetime((display, snapshots)) {}
    }

    func testZeroIntervalDisablesThrottling() {
        let observable = HardwareMonitorObservable()
        observable.setDisplayInterval(0)
        var displayCount = 0
        let display = observable.displayPublisher.sink { _ in displayCount += 1 }
        let start = Date()
        observable.update(snapshot(1, at: start), now: start)
        observable.update(snapshot(2, at: start.addingTimeInterval(0.05)),
                         now: start.addingTimeInterval(0.05))
        XCTAssertEqual(displayCount, 2)
        withExtendedLifetime(display) {}
    }

    func testStalenessStateWaitsForTheDisplayInterval() {
        let observable = HardwareMonitorObservable()
        observable.setDisplayInterval(10)
        var delivered: [HardwareMetricsSnapshot] = []
        let display = observable.displayPublisher.sink { delivered.append($0) }
        let start = Date()
        observable.update(snapshot(1, at: start), now: start)
        XCTAssertEqual(delivered.count, 1)

        // Expiring the retained frame is a UI-state change, not fresh data; it
        // must not repaint the menu bar ahead of the configured interval. The
        // sample is 9 s old here, past the 8 s freshness floor.
        observable.markStale(now: start.addingTimeInterval(9))
        XCTAssertEqual(delivered.count, 1, "staleness must not jump the throttle")
        XCTAssertEqual(observable.snapshot.samples[.cpuUsage]?.availability, .stale)
        withExtendedLifetime(display) {}
    }
}
