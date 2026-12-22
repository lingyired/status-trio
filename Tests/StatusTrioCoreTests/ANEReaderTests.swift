import XCTest
@testable import StatusTrioCore

final class ANEReaderTests: XCTestCase {
    func testPowerRequiresAValidIntervalAndProgressBeforeIdleZero() {
        var advanced = false
        func power(_ joules: Double?, _ elapsed: Double = 2, activity: Double? = 0) -> Double? {
            ANEReader.power(joules: joules, elapsed: elapsed, activity: activity, advanced: &advanced)
        }
        XCTAssertNil(power(0))
        XCTAssertEqual(power(3, 1.5), 2)
        XCTAssertNil(power(0, activity: 30))
        XCTAssertNil(power(0, activity: nil))
        XCTAssertEqual(power(0), 0)
        XCTAssertNil(power(-1))
        XCTAssertNil(power(0))
        XCTAssertNil(power(500))
        XCTAssertNil(power(1, 0))
        XCTAssertNil(power(1, 60))
        XCTAssertNil(power(nil))
    }

    func testComputeAndMemoryBucketsHaveDifferentMeanings() {
        XCTAssertEqual(ANEReading.percent([("0%", 5), ("50%", 2), ("100%", 3)], compute: true), 40)
        XCTAssertEqual(ANEReading.percent([(" 2GB/s", 7), ("4GB/s", 2), ("6GB/s", 1)], compute: false), 30)
        XCTAssertEqual(ANEReading.percent([("0%", 8), ("100%", 0)], compute: true), 0)
        XCTAssertNil(ANEReading.percent([("0%", 0), ("100%", 0)], compute: true))
        XCTAssertNil(ANEReading.percent([("0%", 3), ("100%", -1)], compute: true))
        XCTAssertNil(ANEReading.percent([("0%", 3), ("20%", 1)], compute: true))
        XCTAssertNil(ANEReading.percent([("4GB/s", 1), ("2GB/s", 2)], compute: false))
        XCTAssertNil(ANEReading.percent([("2GB/s", 7), ("4GB/s", 3)], compute: true))
    }

    func testGPUAndANEHaveIndependentDemandAndOneReadPerTick() {
        var calls = 0
        func sample(_ ids: Set<HardwareMetricID>) -> HardwareMetricsSnapshot {
            HardwareSampler.collect(ids: ids, isFirstCPURead: true, at: Date(),
                cpuProvider: { _ in nil },
                gpuProvider: { _ in XCTAssertTrue(ids.contains(.gpuUsage)); return nil },
                aneProvider: { calls += 1; return ANEReading(watts: 1.25, memoryActivity: 42) },
                memoryProvider: { _ in nil }, sensorProvider: { _, _, _, _, date in
                    XCTFail("ANE does not need SMC")
                    return SensorReading(fans: [], sampledAt: date)
                })
        }
        _ = sample([.gpuUsage])
        XCTAssertEqual(calls, 0)
        let snapshot = sample(ANEReading.metrics)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(snapshot[.anePower].value, 1.25)
        XCTAssertEqual(snapshot[.anePower].unit, .watts)
        XCTAssertEqual(snapshot[.aneMemoryActivity].value, 42)
        XCTAssertNil(snapshot[.aneUsage].value)
    }

    @MainActor
    func testPanelDistinguishesUsageFromMemoryActivityAndHidesStaleData() {
        let suite = "ANEReaderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let now = Date()
        var snapshot = HardwareSampler.map(ids: ANEReading.metrics, cpu: nil, gpu: nil,
            ane: ANEReading(watts: 0.003, memoryActivity: 40), sensors: nil, isFirstCPURead: false, at: now)
        func row() -> (power: String, label: String, activity: String) {
            HardwareMonitorSummaryPresentation.ane(snapshot: snapshot, localization: localization, now: now)
        }
        XCTAssertEqual(row().power, "<0.01 W")
        XCTAssertEqual(row().label, "Memory activity")
        XCTAssertEqual(row().activity, "40%")
        snapshot.samples[.aneUsage] = .init(value: 0, unit: .percent, sampledAt: now,
                                            source: .ioReport, availability: .measured)
        XCTAssertEqual(row().label, "Usage")
        XCTAssertEqual(row().activity, "0%")
        snapshot = snapshot.expiring(at: now.addingTimeInterval(60))
        XCTAssertEqual(row().power, "--")
        XCTAssertEqual(row().activity, "--")
    }
}
