import Foundation
import Testing
@testable import StatusTrioCore

struct CPUFrequencyReaderTests {
    /// Builds one `voltage-states` blob: 8-byte little-endian (frequency, millivolt) entries.
    private func voltageTable(_ frequencies: [UInt32], voltage: UInt32 = 800) -> Data {
        var data = Data(capacity: frequencies.count * 8)
        for frequency in frequencies {
            var littleEndian = frequency.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
            var volts = voltage.littleEndian
            withUnsafeBytes(of: &volts) { data.append(contentsOf: $0) }
        }
        return data
    }

    private let efficiency: [Int32] = [744, 1_044, 1_476, 2_004, 2_268, 2_448]
    private let performance: [Int32] = [1_092, 1_356, 1_596, 1_884, 2_172, 2_424, 2_616, 2_808,
                               2_988, 3_144, 3_288, 3_420, 3_516, 3_576, 3_624, 3_708,
                               3_780, 3_864, 3_960, 4_056]
    private var superCluster: [Int32] { performance + [4_380, 4_608] }

    @Test func decodesHertzEncodedTablesThroughM3() throws {
        let decoded = try #require(CPUFrequencyReader.decodeFrequencyTable(
            voltageTable([1_020_000_000, 1_320_000_000, 1_704_000_000, 2_088_000_000,
                          2_484_000_000, 2_568_000_000])))
        #expect(decoded == [1_020, 1_320, 1_704, 2_088, 2_484, 2_568])
    }

    @Test func weightsClusterAveragesByPhysicalCoreCount() {
        let counts = CPUClusterCoreCounts(efficiency: 4, performance: 12, superCluster: 0)
        let overall = CPUFrequencyReader.overallFrequency(efficiency: 2.0,
                                                         performance: 4.0,
                                                         superCluster: nil,
                                                         coreCounts: counts)
        #expect(overall == 3.5)
    }

    @Test func keepsPerformanceFallbackWhenCoreCountsAreUnknown() {
        let overall = CPUFrequencyReader.overallFrequency(efficiency: 2.0,
                                                         performance: 3.5,
                                                         superCluster: nil,
                                                         coreCounts: CPUClusterCoreCounts())
        #expect(overall == 3.5)
    }

    @Test func decodesKilohertzEncodedTablesFromM4AndM5() throws {
        let m4Efficiency = try #require(CPUFrequencyReader.decodeFrequencyTable(
            voltageTable([912_000, 1_044_000, 1_200_000, 1_476_000,
                          1_740_000, 2_064_000, 2_544_000, 2_892_000])))
        #expect(m4Efficiency == [912, 1_044, 1_200, 1_476, 1_740, 2_064, 2_544, 2_892])

        let m5Performance = try #require(CPUFrequencyReader.decodeFrequencyTable(
            voltageTable([1_308_000, 1_500_000, 4_464_000])))
        #expect(m5Performance == [1_308, 1_500, 4_464])
    }

    @Test func rejectsTablesThatCannotMapOneEntryPerState() {
        #expect(CPUFrequencyReader.decodeFrequencyTable(Data()) == nil)
        #expect(CPUFrequencyReader.decodeFrequencyTable(Data(repeating: 0, count: 7)) == nil)
        #expect(CPUFrequencyReader.decodeFrequencyTable(voltageTable([0, 1_200_000])) == nil)
        #expect(CPUFrequencyReader.decodeFrequencyTable(voltageTable([400_000])) == nil)
        #expect(CPUFrequencyReader.decodeFrequencyTable(voltageTable([60_000_000])) == nil)
    }

    @Test func keepsDistinctClusterTablesAndDropsAccelerators() {
        let gpu: [Int32] = [450, 612, 1_000, 1_398]
        let tables = CPUFrequencyReader.clusterTables(
            from: [performance, gpu, efficiency, performance, superCluster])
        #expect(tables == [efficiency, performance, superCluster])
    }

    @Test func matchesEfficiencyToTheLowestClusterAndPerformanceToTheHighest() {
        let tables = [efficiency, performance, superCluster]
        #expect(CPUFrequencyReader.table(forActiveStateCount: efficiency.count,
                                         tables: tables,
                                         preferHighestPeak: false) == efficiency)
        #expect(CPUFrequencyReader.table(forActiveStateCount: performance.count,
                                         tables: tables,
                                         preferHighestPeak: true) == performance)
        #expect(CPUFrequencyReader.table(forActiveStateCount: superCluster.count,
                                         tables: tables,
                                         preferHighestPeak: true) == superCluster)
        #expect(CPUFrequencyReader.table(forActiveStateCount: 5,
                                         tables: tables,
                                         preferHighestPeak: true) == nil)
    }

    @Test func matchesM5MaxPerformanceAndSuperClusters() {
        // M5 Max: efficiency peaks at 3.0 GHz, the performance cluster at 4.38 GHz,
        // the super cluster at 4.61 GHz, each with its own step count.
        let m5Efficiency: [Int32] = [972, 1_200, 1_728, 2_544, 3_048]
        let m5Performance: [Int32] = [1_308, 1_500, 1_800, 4_380]
        let m5Super: [Int32] = [1_308, 1_500, 1_800, 2_400, 3_000, 3_600, 4_608]
        let tables = CPUFrequencyReader.clusterTables(
            from: [m5Super, m5Efficiency, m5Performance])
        #expect(CPUFrequencyReader.table(forActiveStateCount: m5Efficiency.count,
                                         tables: tables,
                                         preferHighestPeak: false) == m5Efficiency)
        #expect(CPUFrequencyReader.table(forActiveStateCount: m5Performance.count,
                                         tables: tables,
                                         preferHighestPeak: true) == m5Performance)
        #expect(CPUFrequencyReader.table(forActiveStateCount: m5Super.count,
                                         tables: tables,
                                         preferHighestPeak: true) == m5Super)
    }

    /// Decodes a hex fixture captured from a real machine.
    private func data(hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    @Test func decodesRealM5BaseTablesFromTheIssue() throws {
        // Captured from a base M5: 8 efficiency steps and 19 performance steps,
        // both encoded in kHz. The performance table is slightly out of order at
        // the top (4428 before 4416), which is why the reader pairs by index
        // rather than sorting.
        let efficiencyHex = "e0d40e00160300000094110016030000802b18002a03000040651e003e03000080e3230061030000e032290089030000203a2d00ca03000040822e00ca030000"
        let performanceHex = "60f51300160300004089180016030000e07a1d002a030000e0df210048030000e044260052030000a0072b006103000000e02e0084030000a05a3200a203000060a63500b603000040c33800ca030000a0243b00e803000020573d000604000080b83f0024040000c0d1400024040000802f410024040000e019420024040000e0904300240400000062430047040000801d440047040000"

        let efficiency = try #require(CPUFrequencyReader.decodeFrequencyTable(data(hex: efficiencyHex)))
        #expect(efficiency.count == 8)
        #expect(efficiency.first == 972)
        #expect(efficiency.last == 3_048)

        let performance = try #require(CPUFrequencyReader.decodeFrequencyTable(data(hex: performanceHex)))
        #expect(performance.count == 19)
        #expect(performance.first == 1_308)
        #expect(performance.last == 4_464)
    }

    @Test func peakOrderBreaksTiesBetweenEqualLengthTables() {
        let lower: [Int32] = [1_000, 2_000, 3_000]
        let higher: [Int32] = [1_000, 2_000, 4_000]
        #expect(CPUFrequencyReader.table(forActiveStateCount: 3,
                                         tables: [higher, lower],
                                         preferHighestPeak: false) == lower)
        #expect(CPUFrequencyReader.table(forActiveStateCount: 3,
                                         tables: [lower, higher],
                                         preferHighestPeak: true) == higher)
    }

    @Test func classifiesEveryClusterChannelNameVariant() {
        // M1–M4 and the base M5: ECPU is efficiency, PCPU is the top tier.
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "ECPU", hasMidCluster: false) == .efficiency)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPU", hasMidCluster: false) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPU1", hasMidCluster: false) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "DIE_1_PCPU", hasMidCluster: false) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "DIE_1_PCPU1_CPU3", hasMidCluster: false) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "DIE_1_ECPU_CPU0", hasMidCluster: false) == .efficiency)

        // M5 Pro/Max and M6: MCPU is the performance tier, PCPU the super tier.
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "MCPU", hasMidCluster: true) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "MCPU0", hasMidCluster: true) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "MCPU00", hasMidCluster: true) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "DIE_0_MCPU15", hasMidCluster: true) == .performance)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPU", hasMidCluster: true) == .superCluster)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPU0", hasMidCluster: true) == .superCluster)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPU5", hasMidCluster: true) == .superCluster)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "DIE_1_PCPU", hasMidCluster: true) == .superCluster)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "ECPU", hasMidCluster: true) == .efficiency)

        #expect(CPUFrequencyReader.clusterRole(forChannelName: "SCPU", hasMidCluster: false) == .superCluster)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "ECPM", hasMidCluster: true) == nil)
        #expect(CPUFrequencyReader.clusterRole(forChannelName: "PCPM", hasMidCluster: true) == nil)
    }

    @Test func performanceSkipsTheSuperTableWhenStepCountsMatch() {
        // M5 Pro/Max and M6 can publish the same DVFS step count for the
        // performance and super clusters, so the performance lookup must not
        // simply take the highest-peaking table.
        let efficiency: [Int32] = [972, 1_200, 3_048]
        let performance = (0..<20).map { Int32(1_000 + $0 * 100) }
        let superCluster = (0..<20).map { Int32(1_100 + $0 * 100) }
        let tables = [efficiency, performance, superCluster]
        let superTable = CPUFrequencyReader.table(forActiveStateCount: 20,
                                                  tables: tables,
                                                  preferHighestPeak: true)
        #expect(superTable == superCluster)
        let performanceTables = CPUFrequencyReader.removing(superTable, from: tables)
        #expect(CPUFrequencyReader.table(forActiveStateCount: 20,
                                         tables: performanceTables,
                                         preferHighestPeak: true) == performance)
    }

    @Test func decodesRepresentativeTablesForEveryAppleSiliconGeneration() throws {
        // The last step of each generation's efficiency and performance table.
        // M1–M3 are Hz; M4 and later are kHz. M5 Pro/Max adds a super cluster.
        let fixtures: [(name: String, hertz: Bool, steps: [UInt32])] = [
            ("M1", true, [2_064_000_000, 3_204_000_000]),
            ("M1 Pro/Max", true, [2_064_000_000, 3_228_000_000]),
            ("M2", true, [2_424_000_000, 3_492_000_000]),
            ("M2 Pro/Max", true, [2_424_000_000, 3_684_000_000]),
            ("M3", true, [2_748_000_000, 4_056_000_000]),
            ("M3 Pro/Max/Ultra", true, [2_748_000_000, 4_056_000_000]),
            ("M4", false, [2_892_000, 4_464_000]),
            ("M4 Pro/Max", false, [2_892_000, 4_464_000]),
            ("M5", false, [3_048_000, 4_464_000]),
            ("M5 Pro/Max/Ultra", false, [3_048_000, 4_380_000, 4_608_000])
        ]
        for fixture in fixtures {
            var decoded: [[Int32]] = []
            for (index, peak) in fixture.steps.enumerated() {
                // Build a plausible ascending two-step table ending at the peak.
                let base = peak / 2
                let table = try #require(CPUFrequencyReader.decodeFrequencyTable(
                    voltageTable([base, peak])))
                decoded.append(table)
                #expect(table.last == Int32(peak / (fixture.hertz ? 1_000_000 : 1_000)),
                        "\(fixture.name) table \(index)")
            }
            let clusters = CPUFrequencyReader.clusterTables(from: decoded)
            #expect(clusters == decoded, "\(fixture.name) cluster filtering")
        }
    }
}
