import XCTest
@testable import StatusTrioCore

@MainActor
final class DiskCapacityCacheTests: XCTestCase {
    private func sample(_ value: Double, at date: Date) -> HardwareMetricSample {
        HardwareMetricSample(
            value: value,
            unit: .none,
            sampledAt: date,
            source: .ioStorage,
            availability: .measured
        )
    }

    func testCapacityPersistsAcrossStoreInstances() {
        let suite = "DiskCapacityCacheTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        var snapshot = HardwareMetricsSnapshot()
        snapshot.samples[.diskUsedBytes] = sample(600 * 1_000_000_000, at: now)
        snapshot.samples[.diskFreeBytes] = sample(400 * 1_000_000_000, at: now)

        let writer = DiskCapacityCacheStore(defaults: defaults, now: { now })
        writer.record(snapshot)

        let reader = DiskCapacityCacheStore(defaults: defaults, now: { now.addingTimeInterval(30) })
        XCTAssertEqual(reader.cache?.usedBytes?.bytes, 600 * 1_000_000_000)
        XCTAssertEqual(reader.cache?.freeBytes?.bytes, 400 * 1_000_000_000)
    }

    func testExpiredCapacityIsNotOfferedAsCached() {
        let suite = "DiskCapacityCacheTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        var snapshot = HardwareMetricsSnapshot()
        snapshot.samples[.diskUsedBytes] = sample(600 * 1_000_000_000, at: now)
        snapshot.samples[.diskFreeBytes] = sample(400 * 1_000_000_000, at: now)

        let writer = DiskCapacityCacheStore(defaults: defaults, now: { now })
        writer.record(snapshot)
        let future = now.addingTimeInterval(31 * 24 * 60 * 60)
        let reader = DiskCapacityCacheStore(defaults: defaults, now: { future })
        XCTAssertNil(reader.cache)
    }
}
