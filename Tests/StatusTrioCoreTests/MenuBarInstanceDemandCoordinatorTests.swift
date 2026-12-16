import XCTest
@testable import StatusTrioCore

/// The mapping is a pure function now: the runtime merges every enabled
/// instance into one `.menuBarCenter` demand, so these tests only pin which
/// sampler IDs each instance shape contributes. The production
/// register/release seam lives in `RingIconInstancesRuntimeTests`.
@MainActor
final class MenuBarInstanceDemandCoordinatorTests: XCTestCase {
    private func instance(_ metric: MenuBarMetricID, enabled: Bool = true) -> MenuBarInstance {
        MenuBarInstance(isEnabled: enabled, top: MenuBarLine(segments: [.metric(metric)]))
    }

    func testDisabledInstanceHasNoDemand() {
        // The runtime filters disabled instances before calling the mapping;
        // this pins the union's contribution, not a registry side effect.
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: instance(.cpuUsage)),
            [.cpuUsage]
        )
        XCTAssertTrue(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(
                for: instance(.cpuUsage, enabled: false)
            ).isEmpty,
            "a disabled instance must not contribute a demand even if its fields do"
        )
    }

    func testSharedMetricNeedsOneSample() {
        let ids = [instance(.cpuUsage), instance(.cpuUsage)].flatMap {
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: $0)
        }
        XCTAssertEqual(ids.filter { $0 == .cpuUsage }.count, 2)
        XCTAssertEqual(Set(ids), [.cpuUsage], "the merged demand samples it once")
    }

    func testDerivedDiskMetricsMapEveryCapacitySample() {
        let combined = instance(.diskCombinedUsagePercent)
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: combined),
            [.diskUsedBytes, .diskFreeBytes, .diskExternalTotalBytes, .diskExternalFreeBytes]
        )
    }

    func testExternalVolumePathsNarrowTheDiskDemand() {
        let combined = instance(.diskCombinedUsagePercent)
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(
                for: combined,
                externalVolumePaths: []
            ),
            [.diskUsedBytes, .diskFreeBytes],
            "no selected external volume must not request external reads"
        )
    }

    func testWiFiStatusNeedsNoHardwareDemand() {
        let wifi = instance(.wifiConnectionStatus)
        XCTAssertTrue(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: wifi).isEmpty
        )
    }

    func testCPUFrequencyMetricNeedsTheFrequencySample() {
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: instance(.cpuFrequency)),
            [.cpuFrequency]
        )
    }
}
