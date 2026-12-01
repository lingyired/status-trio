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
}
