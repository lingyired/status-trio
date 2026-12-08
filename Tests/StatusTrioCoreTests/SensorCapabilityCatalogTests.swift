import XCTest
@testable import StatusTrioCore

final class SensorCapabilityCatalogTests: XCTestCase {
    func testMachineIdentityParsesKnownAndUnknownChips() {
        func identity(_ name: String) -> MachineIdentity {
            MachineIdentity(chipName: name)
        }
        XCTAssertEqual(identity("Apple M1").chipFamily, .m1)
        XCTAssertEqual(identity("Apple M1 Pro").chipVariant, .pro)
        XCTAssertEqual(identity("Apple M2 Max").chipFamily, .m2)
        XCTAssertEqual(identity("Apple M2 Max").chipVariant, .max)
        XCTAssertEqual(identity("Apple M3").chipVariant, .base)
        XCTAssertEqual(identity("Apple M3 Ultra").chipVariant, .ultra)
        XCTAssertEqual(identity("Apple M4 Pro").chipFamily, .m4)
        XCTAssertEqual(identity("Apple M5").chipFamily, .m5)
        XCTAssertEqual(identity("Apple M5 Pro").chipVariant, .pro)
        XCTAssertEqual(identity("Apple M6 Max").chipFamily, .m6)
        XCTAssertEqual(identity("Apple A18 Pro").chipFamily, .a18Pro)
        XCTAssertEqual(identity("Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz").chipFamily, .intel)
        // No silent inheritance from a neighbouring generation.
        XCTAssertEqual(identity("Apple M9").chipFamily, .unknown)
        XCTAssertEqual(identity("Apple A17 Pro").chipFamily, .unknown)
        XCTAssertEqual(identity("").chipFamily, .unknown)
    }

    func testM3BaseGPUUsesSixMeasuredTgPairs() {
        let identity = MachineIdentity(chipName: "Apple M3", modelIdentifier: "Mac15,12")
        let catalog = SensorCapabilityCatalog.catalog(for: identity)
        XCTAssertEqual(catalog.gpuPlan.groups.count, 6)
        XCTAssertEqual(catalog.gpuPlan.evidence, .communityMapped)
        let keys = Set(catalog.gpuPlan.keys)
        XCTAssertEqual(keys, Set(["Tg0O", "Tg0P", "Tg0C", "Tg0D", "Tg0W", "Tg0X",
                                  "Tg0a", "Tg0b", "Tg0i", "Tg0j", "Tg0u", "Tg0v"]))
        XCTAssertFalse(keys.contains("Tf14"))
        // Each pair is one group; the average cannot count 12 probes as 12 cores.
        XCTAssertTrue(catalog.gpuPlan.groups.allSatisfy {
            $0.definitions.count == 2 && $0.aggregation == .maximum
        }, "a pair is probe+max and contributes its maximum")
    }

    func testM3ProMaxGPUsesISMCGpuPairsNotTfFabric() {
        for name in ["Apple M3 Pro", "Apple M3 Max"] {
            let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: name))
            XCTAssertEqual(catalog.gpuPlan.groups.count, 21, "M3 Pro/Max has up to 21 GPU pairs")
            XCTAssertTrue(catalog.gpuPlan.keys.contains("Tg04"))
            XCTAssertTrue(catalog.gpuPlan.keys.contains("Tg3y"))
            XCTAssertFalse(catalog.gpuPlan.keys.contains("Tf14"),
                           "Tf1*/Tf2* are fabric, not GPU clusters")
            XCTAssertFalse(catalog.gpuPlan.keys.contains("Tg0O"),
                           "Tg0O/P belongs to the M3 Base plan")
            XCTAssertTrue(catalog.gpuPlan.fallbackGroups.isEmpty)
            XCTAssertTrue(catalog.gpuPlan.groups.allSatisfy {
                $0.definitions.count == 2 && $0.aggregation == .maximum
            })
        }
    }

    func testM3BaseCPUsesISMCoreTripletsNotTfFabric() {
        let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M3", modelIdentifier: "Mac15,12"))
        XCTAssertEqual(catalog.cpuPlan.groups.count, 18, "16 P triplets + 2 E triplets")
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp0y"))
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp10"))
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Te04"))
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Te0K"))
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Tf04"),
                       "Tf* is a fabric block, not a CPU core")
        XCTAssertTrue(catalog.cpuPlan.groups.allSatisfy {
            $0.definitions.count == 3 && $0.aggregation == .maximum
        })
    }

    func testM3ProMaxCPUUsesISMCGroupsNotFabricBlocks() {
        let pro = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M3 Pro"))
        let max = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M3 Max"))
        XCTAssertEqual(max.cpuPlan.groups.count, 14, "12 P triplets + 2 E triplets")
        XCTAssertEqual(pro.cpuPlan.groups.count, 15, "M3 Pro keeps three E triplets")
        for catalog in [pro, max] {
            XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp04"))
            XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp0g"))
            XCTAssertTrue(catalog.cpuPlan.keys.contains("Te04"))
            XCTAssertFalse(catalog.cpuPlan.keys.contains("Tf04"),
                           "Tf* is a fabric block, not a CPU core")
            XCTAssertTrue(catalog.cpuPlan.groups.allSatisfy {
                $0.definitions.count == 3 && $0.aggregation == .maximum
            }, "every group is one A/B/max triplet and contributes its maximum")
        }
        XCTAssertTrue(pro.cpuPlan.keys.contains("Te0G"), "M3 Pro E triplet 2")
        XCTAssertFalse(max.cpuPlan.keys.contains("Te0G"))
    }


    func testM4ProMergesBothPBanksAndDropsBaseOnlyKeys() {
        let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M4 Pro"))
        XCTAssertEqual(catalog.cpuPlan.groups.count, 12, "2 E triplets + 10 merged P groups")
        XCTAssertEqual(catalog.cpuPlan.groups.filter { $0.id.hasPrefix("p-") }.count, 10)
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp1i"))
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp2G"))
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Tp0V"),
                       "Tp0V is a base-M4 group, not a Pro core")
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Tp0e"),
                       "Tp0e is fabric on the Pro")
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Te09"))
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Te0H"))
        XCTAssertTrue(catalog.cpuPlan.groups.allSatisfy { $0.aggregation == .maximum })
        XCTAssertEqual(catalog.gpuPlan.groups.count, 22)
        XCTAssertFalse(catalog.gpuPlan.keys.contains("Tf14"))
    }

    func testM5BaseAndProUseDisjointCPULayouts() {
        let base = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M5"))
        let pro = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M5 Pro"))
        XCTAssertEqual(base.cpuPlan.groups.count, 8, "4 Super + 4 Efficiency groups")
        XCTAssertTrue(base.cpuPlan.keys.contains("Te04"))
        XCTAssertFalse(base.cpuPlan.keys.contains("Tp0O"), "GPU-following probe is not a CPU core")
        XCTAssertEqual(pro.cpuPlan.groups.count, 8, "6 Super groups + 2 P clusters")
        XCTAssertTrue(pro.cpuPlan.keys.contains("Tm00"))
        XCTAssertFalse(pro.cpuPlan.keys.contains("Te04"), "M5 Pro/Max has no E-cores")
        XCTAssertNotEqual(Set(base.gpuPlan.keys), Set(pro.gpuPlan.keys))
    }

    func testM6ExcludesSoCDieProbesFromCPU() {
        let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M6"))
        XCTAssertEqual(catalog.cpuPlan.groups.count, 7, "2 Super + 4 Performance + 1 E-cluster")
        XCTAssertEqual(Set(catalog.cpuPlan.keys).intersection(["Te0c", "Te0h", "Te0i"]), [])
        XCTAssertEqual(catalog.gpuPlan.keys.count, 18)
    }

    func testA18ProHasItsOwnPlan() {
        let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple A18 Pro"))
        XCTAssertEqual(catalog.identity.chipFamily, .a18Pro)
        XCTAssertFalse(catalog.cpuPlan.groups.isEmpty)
        XCTAssertEqual(catalog.gpuPlan.groups.count, 4)
        XCTAssertTrue(catalog.cpuPlan.keys.contains("Tp00"))
        XCTAssertFalse(catalog.cpuPlan.keys.contains("Tf04"))
    }

    func testUnknownChipHasNoTemperaturePlan() {
        let catalog = SensorCapabilityCatalog.catalog(for: MachineIdentity(chipName: "Apple M9"))
        XCTAssertTrue(catalog.cpuPlan.groups.isEmpty)
        XCTAssertTrue(catalog.gpuPlan.groups.isEmpty)
        XCTAssertTrue(catalog.batteryTemperatureKeys.isEmpty)
    }

    func testCacheSkipsKnownMissingKeysAndRetriesAfterBackoff() {
        let now = Date()
        let cache = SensorCapabilityCache(backoff: [30, 60])
        XCTAssertTrue(cache.shouldProbe("Tf14", at: now))
        cache.record("Tf14", value: nil, at: now)
        XCTAssertFalse(cache.shouldProbe("Tf14", at: now.addingTimeInterval(10)))
        XCTAssertTrue(cache.shouldProbe("Tf14", at: now.addingTimeInterval(31)))
        cache.record("Tf14", value: nil, at: now.addingTimeInterval(31))
        XCTAssertFalse(cache.shouldProbe("Tf14", at: now.addingTimeInterval(60)))
        XCTAssertTrue(cache.shouldProbe("Tf14", at: now.addingTimeInterval(92)))
    }

    func testCacheAlwaysProbesReadableKeysAndResets() {
        let now = Date()
        let cache = SensorCapabilityCache(backoff: [30])
        cache.record("Tp00", value: 50, at: now)
        XCTAssertTrue(cache.shouldProbe("Tp00", at: now.addingTimeInterval(1)))
        cache.record("Tf14", value: nil, at: now)
        XCTAssertFalse(cache.shouldProbe("Tf14", at: now.addingTimeInterval(1)))
        cache.reset()
        XCTAssertTrue(cache.shouldProbe("Tf14", at: now.addingTimeInterval(1)))
    }
}
