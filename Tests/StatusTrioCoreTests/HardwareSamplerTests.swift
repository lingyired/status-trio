import XCTest
@testable import StatusTrioCore

final class HardwareSamplerTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_000)

    private final class DiskReadCounts: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]

        func record(_ key: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            counts[key, default: 0] += 1
            return counts[key, default: 0]
        }

        subscript(key: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            return counts[key, default: 0]
        }
    }

    func testDiskDetailSharesCountersAndScansVolumesOnlyOnCapacityTicks() async throws {
        let calls = DiskReadCounts()
        let sampler = HardwareSampler(
            diskCapacityProvider: { date in
                let count = calls.record("capacity")
                return .init(totalBytes: 1000, freeBytes: UInt64(500 - count),
                             usedBytes: UInt64(500 + count), fileSystem: nil, sampledAt: date)
            },
            diskVolumesProvider: { _ = calls.record("volumes"); return [] },
            diskTotalsProvider: {
                let count = UInt64(calls.record("counters"))
                return [1: .init(read: count * 200, written: count * 100)]
            }
        )
        let t0 = date
        let rates: Set<HardwareMetricID> = [.diskRead, .diskWrite]
        let capacity: Set<HardwareMetricID> = [.diskUsedBytes, .diskFreeBytes]
        _ = await sampler.read(ids: rates.union(capacity).union([.diskExternalTotalBytes]), at: t0, details: [.disk])
        XCTAssertEqual(calls["capacity"], 1)
        XCTAssertEqual(calls["volumes"], 1, "external instance and detail share the same inventory")
        XCTAssertEqual(calls["counters"], 1, "aggregate and per-volume rates share the raw counters")

        let live = await sampler.read(ids: rates, at: t0.addingTimeInterval(2), details: [.disk])
        let previous = try XCTUnwrap(live.diskDetail)
        XCTAssertEqual(previous.readBytesPerSecond, 100)
        XCTAssertEqual(previous.capacity?.freeBytes, 499)
        XCTAssertEqual(calls["counters"], 2)
        XCTAssertEqual(calls["volumes"], 1)

        let updated = await sampler.read(ids: capacity, at: t0.addingTimeInterval(15), details: [.disk])
        XCTAssertEqual(updated.diskDetail?.capacity?.freeBytes, 498)
        XCTAssertEqual(updated.diskDetail?.readBytesPerSecond, previous.readBytesPerSecond)
        XCTAssertEqual(updated.diskDetail?.sampledAt, previous.sampledAt)
        XCTAssertEqual(calls["capacity"], 2)
        XCTAssertEqual(calls["volumes"], 2)
        XCTAssertEqual(calls["counters"], 2, "capacity-only ticks don't advance the rate baseline")
    }

    func testMissingReadingsProduceExplicitStatesForEveryRequestedID() {
        let ids: Set<HardwareMetricID> = [.cpuUsage, .gpuUsage, .cpuTemperature, .gpuTemperature, .fanRPM(index: 0)]
        let first = HardwareSampler.map(ids: ids, cpu: nil, gpu: nil, sensors: nil, isFirstCPURead: true, at: date)
        XCTAssertEqual(Set(first.samples.keys), ids)
        XCTAssertEqual(first[.cpuUsage].availability, .collecting)
        for id in ids.subtracting([.cpuUsage]) {
            XCTAssertEqual(first[id].availability, .temporarilyUnavailable)
            XCTAssertNil(first[id].value)
        }
        XCTAssertNil(first.fanCount)
        XCTAssertFalse(first[.fanRPM(index: 0)].metadata.isFanless)
        let next = HardwareSampler.map(ids: [.cpuUsage], cpu: nil, gpu: nil, sensors: nil, isFirstCPURead: false, at: date)
        XCTAssertEqual(next[.cpuUsage].availability, .temporarilyUnavailable)
    }

    func testUnknownFanCountIsNotFanlessAndZeroCountIs() {
        let counts: [Int?] = [nil, 0]
        for count in counts {
            let snapshot = HardwareSampler.map(ids: [.fanRPM(index: 0)], cpu: nil, gpu: nil,
                                               sensors: sensors(fanCount: count), isFirstCPURead: false, at: date)
            let fan = snapshot[.fanRPM(index: 0)]
            XCTAssertNil(fan.value)
            XCTAssertEqual(fan.availability, count == 0 ? .unsupported : .temporarilyUnavailable)
            XCTAssertEqual(fan.metadata.isFanless, count == 0)
            XCTAssertEqual(snapshot.fanCount, count)
        }
    }

    func testFanDemandReturnsEveryFanWithItsOwnLimitsAndPreservesStoppedFan() {
        let raw = sensors(fanCount: 2, fans: [
            FanReading(index: 0, rpm: 0, minRPM: 1_000, maxRPM: 5_349),
            FanReading(index: 1, rpm: 3_500, minRPM: 1_200, maxRPM: 6_000)
        ])
        let snapshot = HardwareSampler.map(ids: [.fanRPM(index: 0)], cpu: nil, gpu: nil,
                                           sensors: raw, isFirstCPURead: false, at: date)
        XCTAssertEqual(Set(snapshot.samples.keys), [.fanRPM(index: 0), .fanRPM(index: 1)])
        XCTAssertEqual(snapshot[.fanRPM(index: 0)].value, 0)
        XCTAssertEqual(snapshot[.fanRPM(index: 0)].availability, .measured)
        XCTAssertEqual(snapshot[.fanRPM(index: 0)].metadata.maximum, 5_349)
        XCTAssertEqual(snapshot[.fanRPM(index: 1)].metadata.minimum, 1_200)
        XCTAssertEqual(snapshot[.fanRPM(index: 1)].metadata.maximum, 6_000)
        XCTAssertEqual(snapshot[.fanRPM(index: 1)].value, 3_500)
    }

    func testFanReadFailureAndOutOfRangeRequestedIndexGetExplicitStates() {
        let snapshot = HardwareSampler.map(ids: [.fanRPM(index: 0), .fanRPM(index: 3)], cpu: nil, gpu: nil,
                                           sensors: sensors(fanCount: 2, fans: [FanReading(index: 0, rpm: nil, minRPM: nil, maxRPM: nil)]),
                                           isFirstCPURead: false, at: date)
        XCTAssertEqual(snapshot[.fanRPM(index: 0)].availability, .temporarilyUnavailable)
        XCTAssertEqual(snapshot[.fanRPM(index: 1)].availability, .temporarilyUnavailable)
        XCTAssertEqual(snapshot[.fanRPM(index: 3)].availability, .unsupported)
        XCTAssertFalse(snapshot[.fanRPM(index: 3)].metadata.isFanless)
    }

    func testGPUTemperatureMapsIndependentlyWithoutLeakingUnrequestedCPU() {
        let snapshot = HardwareSampler.map(ids: [.gpuTemperature], cpu: nil, gpu: nil,
                                           sensors: sensors(cpu: 70, gpu: 55), isFirstCPURead: false, at: date)
        XCTAssertEqual(Set(snapshot.samples.keys), [.gpuTemperature])
        XCTAssertEqual(snapshot[.gpuTemperature].value, 55)
        XCTAssertEqual(snapshot[.gpuTemperature].unit, .celsius)
        XCTAssertEqual(snapshot[.gpuTemperature].source, .smc)
    }

    func testCPUOnlyDoesNotCallGPUOrSMCAndIgnoresOtherInjectedReadings() {
        var cpuCalls = 0
        let snapshot = HardwareSampler.collect(ids: [.cpuUsage], isFirstCPURead: true, at: date,
                                               cpuProvider: { _ in cpuCalls += 1; return CPUReading(usage: 25, perCoreUsage: [25], sampledAt: self.date) },
                                               gpuProvider: { _ in XCTFail("CPUOnly must not read GPU"); return nil },
                                               memoryProvider: { _ in XCTFail("CPUOnly must not read memory"); return nil },
                                               pressureProvider: { XCTFail("CPUOnly must not read pressure"); return .unknown },
                                               sensorProvider: { _, _, _, _, _ in XCTFail("CPUOnly must not read SMC"); return self.sensors() })
        XCTAssertEqual(cpuCalls, 1)
        XCTAssertEqual(Set(snapshot.samples.keys), [.cpuUsage])
        XCTAssertEqual(snapshot[.cpuUsage].value, 25)
        XCTAssertEqual(snapshot[.cpuUsage].availability, .measured)
    }

    func testTemperatureOnlyDoesNotReadGPUUsageAndRequestsSMCTemperatureOnly() {
        for id in [HardwareMetricID.cpuTemperature, .gpuTemperature] {
            var sensorCalls = 0
            let snapshot = HardwareSampler.collect(ids: [id], isFirstCPURead: true, at: date,
                                                   cpuProvider: { _ in XCTFail("temperature must not read CPU usage"); return nil },
                                                   gpuProvider: { _ in XCTFail("temperature must not read GPU usage"); return nil },
                                                   memoryProvider: { _ in XCTFail("temperature must not read memory"); return nil },
                                                   sensorProvider: { temperature, gpuTemperature, batteryTemperature, fans, _ in
                sensorCalls += 1
                XCTAssertEqual(temperature, id == .cpuTemperature)
                XCTAssertEqual(gpuTemperature, id == .gpuTemperature)
                XCTAssertEqual(batteryTemperature, id == .batteryTemperature)
                XCTAssertFalse(fans)
                return self.sensors(cpu: 60, gpu: 50, battery: 32)
            })
            XCTAssertEqual(sensorCalls, 1)
            XCTAssertEqual(Set(snapshot.samples.keys), [id])
            XCTAssertEqual(snapshot[id].value, id == .cpuTemperature ? 60 : 50)
        }
    }

    func testZeroGPUUsageIsMeasuredAndTemperatureMetadataIsPreserved() {
        let snapshot = HardwareSampler.map(ids: [.gpuUsage, .cpuTemperature], cpu: nil,
                                           gpu: GPUReading(usage: 0, deviceName: "AGX", sampledAt: date),
                                           sensors: sensors(cpu: 70), isFirstCPURead: false, at: date)
        XCTAssertEqual(snapshot[.gpuUsage].value, 0)
        XCTAssertEqual(snapshot[.gpuUsage].availability, .measured)
        XCTAssertEqual(snapshot[.cpuTemperature].metadata.sourceCount, 2)
        XCTAssertEqual(snapshot[.cpuTemperature].sensorLabel, "CPU average")
    }

    func testMemoryAndBatteryTemperatureMapToTheirOwnMetrics() {
        let memory = MemoryReader.Reading(percent: 38.5, usedBytes: 50_000, totalBytes: 131_072, sampledAt: date)
        let snapshot = HardwareSampler.map(ids: [.memoryUsage, .batteryTemperature], cpu: nil, gpu: nil,
                                           memory: memory, sensors: sensors(battery: 32.3),
                                           isFirstCPURead: false, at: date)
        XCTAssertEqual(Set(snapshot.samples.keys), [.memoryUsage, .batteryTemperature])
        XCTAssertEqual(snapshot[.memoryUsage].value, 38.5)
        XCTAssertEqual(snapshot[.memoryUsage].unit, .percent)
        XCTAssertEqual(snapshot[.memoryUsage].availability, .measured)
        XCTAssertEqual(snapshot[.batteryTemperature].value ?? 0, 32.3, accuracy: 0.001)
        XCTAssertEqual(snapshot[.batteryTemperature].unit, .celsius)
    }

    func testPressureOnlyReadsTheDiscreteLevelWithoutReadingMemoryUsage() {
        var pressureCalls = 0
        let snapshot = HardwareSampler.collect(
            ids: [.memoryPressure], isFirstCPURead: false, at: date,
            cpuProvider: { _ in XCTFail("pressure must not read CPU"); return nil },
            gpuProvider: { _ in XCTFail("pressure must not read GPU"); return nil },
            memoryProvider: { _ in XCTFail("pressure must not read memory usage"); return nil },
            pressureProvider: { pressureCalls += 1; return .warning },
            sensorProvider: { _, _, _, _, _ in XCTFail("pressure must not read SMC"); return self.sensors() })
        XCTAssertEqual(pressureCalls, 1)
        XCTAssertEqual(snapshot.memoryPressure, .init(level: .warning, percent: nil, sampledAt: date))
        XCTAssertTrue(snapshot.samples.isEmpty)
    }

    func testMemoryAndDiskCapacityMetricsUseSingleReaderValues() {
        let memory = MemoryReader.Reading(percent: 25,
                                          usedBytes: 2_000_000_000,
                                          totalBytes: 8_000_000_000,
                                          sampledAt: date)
        let capacity = DiskCapacityReading(totalBytes: 1_000_000_000_000,
                                           freeBytes: 400_000_000_000,
                                           usedBytes: 600_000_000_000,
                                           fileSystem: "APFS",
                                           sampledAt: date)
        let snapshot = HardwareSampler.collect(
            ids: [.memoryUsedBytes, .memoryFreeBytes, .diskUsedBytes, .diskFreeBytes],
            isFirstCPURead: true, at: date,
            cpuProvider: { _ in XCTFail("capacity must not read CPU"); return nil },
            gpuProvider: { _ in XCTFail("capacity must not read GPU"); return nil },
            memoryProvider: { _ in memory },
            sensorProvider: { _, _, _, _, _ in XCTFail("capacity must not read SMC"); return self.sensors() },
            diskProvider: { _ in XCTFail("capacity must not read disk throughput"); return nil },
            diskCapacity: capacity)
        XCTAssertEqual(snapshot[.memoryUsedBytes].value, 2_000_000_000)
        XCTAssertEqual(snapshot[.memoryFreeBytes].value, 6_000_000_000)
        XCTAssertEqual(snapshot[.diskUsedBytes].value, 600_000_000_000)
        XCTAssertEqual(snapshot[.diskFreeBytes].value, 400_000_000_000)
    }

    func testDiskTotalAddsReadAndWriteThroughput() {
        let snapshot = HardwareSampler.collect(
            ids: [.diskTotal], isFirstCPURead: true, at: date,
            cpuProvider: { _ in XCTFail("disk total must not read CPU"); return nil },
            gpuProvider: { _ in XCTFail("disk total must not read GPU"); return nil },
            memoryProvider: { _ in XCTFail("disk total must not read memory"); return nil },
            sensorProvider: { _, _, _, _, _ in XCTFail("disk total must not read SMC"); return self.sensors() },
            diskProvider: { _ in
                DiskThroughputReading(readBytesPerSecond: 1_200_000,
                                      writeBytesPerSecond: 800_000,
                                      sampledAt: self.date)
            })
        XCTAssertEqual(snapshot[.diskTotal].value, 2_000_000)
        XCTAssertEqual(snapshot[.diskTotal].unit, .bytesPerSecond)
    }

    func testCPUFrequencyMetricReadsFrequencyWithoutUsageSample() {
        let cpu = CPUReading(usage: 10, perCoreUsage: [], sampledAt: date)
        let frequency = CPUFrequencyReading(efficiencyGHz: 2.0,
                                            performanceGHz: 3.5,
                                            superGHz: nil,
                                            sampledAt: date)
        let snapshot = HardwareSampler.collect(
            ids: [.cpuFrequency], isFirstCPURead: false, at: date,
            cpuProvider: { _ in cpu },
            frequencyProvider: { _ in frequency },
            includeCPUFrequency: true,
            gpuProvider: { _ in XCTFail("frequency must not read GPU"); return nil },
            memoryProvider: { _ in XCTFail("frequency must not read memory"); return nil },
            sensorProvider: { _, _, _, _, _ in XCTFail("frequency must not read SMC"); return self.sensors() })
        XCTAssertEqual(snapshot[.cpuFrequency].value, 3.5)
    }

    func testCPUFrequencyMetricUsesCoreWeightedOverallValue() {
        let cpu = CPUReading(usage: 10, perCoreUsage: [], sampledAt: date)
        let frequency = CPUFrequencyReading(efficiencyGHz: 2.0,
                                            performanceGHz: 4.0,
                                            superGHz: nil,
                                            overallGHz: 3.2,
                                            sampledAt: date)
        let snapshot = HardwareSampler.collect(
            ids: [.cpuFrequency], isFirstCPURead: false, at: date,
            cpuProvider: { _ in cpu },
            frequencyProvider: { _ in frequency },
            includeCPUFrequency: true,
            gpuProvider: { _ in nil },
            memoryProvider: { _ in nil },
            sensorProvider: { _, _, _, _, _ in self.sensors() })
        XCTAssertEqual(snapshot[.cpuFrequency].value, 3.2)
    }

    func testMemoryOnlyDoesNotTouchCPUOrSMC() {
        let snapshot = HardwareSampler.collect(ids: [.memoryUsage], isFirstCPURead: true, at: date,
                                               cpuProvider: { _ in XCTFail("memory must not read CPU"); return nil },
                                               gpuProvider: { _ in XCTFail("memory must not read GPU"); return nil },
                                               memoryProvider: { _ in MemoryReader.Reading(percent: 20, usedBytes: 1, totalBytes: 10, sampledAt: self.date) },
                                               sensorProvider: { _, _, _, _, _ in XCTFail("memory must not read SMC"); return self.sensors() })
        XCTAssertEqual(snapshot[.memoryUsage].value, 20)
    }


    func testDiskNotRequestedNeverReadsDisk() {
        _ = HardwareSampler.collect(ids: [.cpuUsage, .networkDownload], isFirstCPURead: true, at: date,
                                    cpuProvider: { _ in nil }, gpuProvider: { _ in nil },
                                    memoryProvider: { _ in nil }, sensorProvider: { _, _, _, _, _ in self.sensors() },
                                    networkProvider: { _ in nil },
                                    diskProvider: { _ in XCTFail("disk must not be read when not requested"); return nil })
    }

    func testDiskRequestedReadsOnceAndMapsStorageSource() {
        var calls = 0
        let reading = DiskThroughputReading(readBytesPerSecond: 2_000_000, writeBytesPerSecond: 500_000, sampledAt: date)
        let snapshot = HardwareSampler.collect(ids: [.diskRead, .diskWrite], isFirstCPURead: true, at: date,
                                               cpuProvider: { _ in XCTFail("disk must not read CPU"); return nil },
                                               gpuProvider: { _ in XCTFail("disk must not read GPU"); return nil },
                                               memoryProvider: { _ in XCTFail("disk must not read memory"); return nil },
                                               sensorProvider: { _, _, _, _, _ in XCTFail("disk must not read SMC"); return self.sensors() },
                                               networkProvider: { _ in XCTFail("disk must not read network"); return nil },
                                               diskProvider: { _ in calls += 1; return reading })
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(snapshot[.diskRead].value, 2_000_000)
        XCTAssertEqual(snapshot[.diskWrite].value, 500_000)
        XCTAssertEqual(snapshot[.diskRead].unit, .bytesPerSecond)
        XCTAssertEqual(snapshot[.diskRead].source, .ioStorage)
        XCTAssertEqual(snapshot[.diskWrite].source, .ioStorage)
        XCTAssertEqual(snapshot[.diskRead].availability, .measured)
        XCTAssertEqual(snapshot[.diskWrite].availability, .measured)
    }

    func testDiskMissingIsCollectingNotZero() {
        let snapshot = HardwareSampler.collect(ids: [.diskRead, .diskWrite], isFirstCPURead: true, at: date,
                                               cpuProvider: { _ in nil }, gpuProvider: { _ in nil },
                                               memoryProvider: { _ in nil }, sensorProvider: { _, _, _, _, _ in self.sensors() },
                                               diskProvider: { _ in nil })
        XCTAssertNil(snapshot[.diskRead].value)
        XCTAssertNil(snapshot[.diskWrite].value)
        XCTAssertEqual(snapshot[.diskRead].availability, .collecting)
        XCTAssertEqual(snapshot[.diskWrite].availability, .collecting)
    }

    func testDetailPayloadsOnlyBuildForThisTicksDueFamilies() {
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.gpu, .memory, .disk], ids: [.cpuUsage]), Set<HardwareDetailKind>())
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.gpu], ids: [.gpuUsage]), [.gpu])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.gpu], ids: [.gpuTemperature]), Set<HardwareDetailKind>())
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.memory], ids: [.memoryUsage]), [.memory])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.disk], ids: [.diskRead]), [.disk])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.disk], ids: [.diskWrite]), [.disk])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.disk], ids: [.cpuUsage]), Set<HardwareDetailKind>())
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.network], ids: [.cpuUsage]), [.network])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.fan], ids: [.fanRPM(index: 0)]), [.fan])
        XCTAssertEqual(HardwareSampler.detailKindsToBuild([.fan], ids: [.cpuUsage]), Set<HardwareDetailKind>())
    }

    func testHIDCPUTemperatureCarriesHIDSourceCountAndLabel() {
        var reading = SensorReading(cpuTemperature: 61, cpuTemperatureSource: .average(3),
                                    gpuTemperature: nil, fans: [], fanCount: nil, sampledAt: date)
        reading.cpuTemperatureOrigin = .hid
        let snapshot = HardwareSampler.map(ids: [.cpuTemperature], cpu: nil, gpu: nil,
                                           sensors: reading, isFirstCPURead: false, at: date)
        let sample = snapshot[.cpuTemperature]
        XCTAssertEqual(sample.source, .hid)
        XCTAssertEqual(sample.value, 61)
        XCTAssertEqual(sample.metadata.sourceCount, 3)
        XCTAssertEqual(sample.sensorLabel, "CPU HID average")
    }

    func testHIDCPUSingleSensorUsesSingleLabel() {
        var reading = SensorReading(cpuTemperature: 61, cpuTemperatureSource: .single,
                                    gpuTemperature: nil, fans: [], fanCount: nil, sampledAt: date)
        reading.cpuTemperatureOrigin = .hid
        let snapshot = HardwareSampler.map(ids: [.cpuTemperature], cpu: nil, gpu: nil,
                                           sensors: reading, isFirstCPURead: false, at: date)
        XCTAssertEqual(snapshot[.cpuTemperature].sensorLabel, "CPU HID sensor")
        XCTAssertEqual(snapshot[.cpuTemperature].metadata.sourceCount, 1)
    }

    func testHIDGPUTemperatureReportsHIDSourceAndLabel() {
        var reading = SensorReading(cpuTemperature: nil, cpuTemperatureSource: nil,
                                    gpuTemperature: 52, fans: [], fanCount: nil, sampledAt: date)
        reading.gpuTemperatureOrigin = .hid
        let snapshot = HardwareSampler.map(ids: [.gpuTemperature], cpu: nil, gpu: nil,
                                           sensors: reading, isFirstCPURead: false, at: date)
        XCTAssertEqual(snapshot[.gpuTemperature].source, .hid)
        XCTAssertEqual(snapshot[.gpuTemperature].value, 52)
        XCTAssertEqual(snapshot[.gpuTemperature].sensorLabel, "GPU HID")
    }

    func testSMTemperatureStaysSMCByDefault() {
        let snapshot = HardwareSampler.map(ids: [.cpuTemperature, .gpuTemperature], cpu: nil, gpu: nil,
                                           sensors: sensors(cpu: 60, gpu: 55), isFirstCPURead: false, at: date)
        XCTAssertEqual(snapshot[.cpuTemperature].source, .smc)
        XCTAssertEqual(snapshot[.gpuTemperature].source, .smc)
        XCTAssertEqual(snapshot[.gpuTemperature].sensorLabel, "GPU area")
    }

    func testFixedVMMemoryBasisMatchesUsageBytesAndDetail() {
        let stats = MemoryReader.MemoryStatistics(
            activeBytes: 0,
            speculativeBytes: 20,
            purgeableBytes: 200,
            wiredBytes: 0,
            compressedBytes: 0,
            internalBytes: 300,
            externalBytes: 50,
            freeBytes: 100,
            totalBytes: 1_000
        )
        for includePurgeable in [false, true] {
            let expectedUsed: UInt64 = includePurgeable ? 870 : 670
            let expectedPercent = Double(expectedUsed) / 10
            let reading = MemoryReader.reading(
                from: stats, at: date, includePurgeable: includePurgeable
            )
            let detail = MemoryReader.detail(
                from: stats,
                swapUsedBytes: 10,
                swapTotalBytes: 20,
                pressure: .normal,
                includePurgeable: includePurgeable,
                at: date
            )
            XCTAssertEqual(reading?.usedBytes, expectedUsed)
            XCTAssertEqual(detail.usedBytes, expectedUsed)
            XCTAssertEqual(reading?.percent ?? 0, expectedPercent, accuracy: 0.0001)
            XCTAssertEqual(detail.percent, expectedPercent, accuracy: 0.0001)

            let snapshot = HardwareSampler.map(
                ids: [.memoryUsage, .memoryUsedBytes, .memoryFreeBytes],
                cpu: nil,
                gpu: nil,
                memory: reading,
                sensors: nil,
                isFirstCPURead: false,
                at: date
            )
            XCTAssertEqual(snapshot[.memoryUsage].value, detail.percent)
            XCTAssertEqual(snapshot[.memoryUsedBytes].value, Double(detail.usedBytes))
            XCTAssertEqual(
                snapshot[.memoryFreeBytes].value,
                Double(stats.totalBytes - detail.usedBytes)
            )
        }
    }

    private func sensors(cpu: Double? = nil, gpu: Double? = nil, battery: Double? = nil,
                         fanCount: Int? = nil, fans: [FanReading] = []) -> SensorReading {
        SensorReading(cpuTemperature: cpu, cpuTemperatureSource: cpu == nil ? nil : .average(2),
                      gpuTemperature: gpu, batteryTemperature: battery,
                      fans: fans, fanCount: fanCount, sampledAt: date)
    }
}
