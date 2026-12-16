import Foundation
import Testing
@testable import StatusTrioCore

struct CPUTopologyTests {
    @Test func mapsPreM5ClusterTypes() {
        #expect(CPUReader.coreKind(fromClusterType: "E") == .efficiency)
        #expect(CPUReader.coreKind(fromClusterType: "P") == .performance)
        #expect(CPUReader.coreKind(fromClusterType: "S") == .superCore)
        #expect(CPUReader.coreKind(fromClusterType: "Q") == .other)
        #expect(CPUReader.coreKind(fromClusterType: " ") == .unknown)
    }

    @Test func mapsM5PerformanceAndSuperTiers() {
        // M5 Pro/Max/Ultra report M (performance) and P (super), with no E tier.
        #expect(CPUReader.coreKind(fromClusterType: "M", hasMidCluster: true) == .performance)
        #expect(CPUReader.coreKind(fromClusterType: "P", hasMidCluster: true) == .superCore)
        // Without an M cluster, P is the existing performance tier (M1–M4 and
        // the base M5), so those chips keep their labels and grouping.
        #expect(CPUReader.coreKind(fromClusterType: "P", hasMidCluster: false) == .performance)
        #expect(CPUReader.coreKind(fromClusterType: "E", hasMidCluster: true) == .efficiency)
    }

    @Test func readsLogicalCPUIndexInsteadOfGappedNodeName() {
        // M5 Pro skips cpu5/cpu11; the node suffix would shift every later core.
        #expect(CPUReader.logicalCPUIndex(from: ["logical-cpu-id": Data([10, 0, 0, 0])],
                                          nodeName: "cpu15") == 10)
        #expect(CPUReader.logicalCPUIndex(from: ["logical-cpu-id": NSNumber(value: 7)],
                                          nodeName: "cpu99") == 7)
        #expect(CPUReader.logicalCPUIndex(from: [:], nodeName: "cpu3") == 3)
        #expect(CPUReader.logicalCPUIndex(from: [:], nodeName: "bus") == nil)
    }

    @Test func buildsSuperPerformanceTopologyForM5Pro() {
        // 10 M cores followed by 5 P cores, as the device tree reports on M5 Pro.
        var kinds = Array(repeating: CPUCoreKind.performance, count: 10)
        kinds += Array(repeating: .superCore, count: 5)
        let topology = CPUCoreTopology(kinds: kinds)
        #expect(topology.performanceCoreCount == 10)
        #expect(topology.superCoreCount == 5)
        #expect(topology.efficiencyCoreCount == 0)
        #expect(topology.isRecognized)
    }
}
