import Foundation
import XCTest
@testable import StatusTrioCore

/// The middle slot's numeric hardware source (`.hardwareMetric`): it resolves
/// through the hardware-monitor plugin, demands exactly the metric it draws and
/// falls back to a dash instead of inventing a zero.
@MainActor
final class HardwareCenterMetricTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeDefaults() throws -> UserDefaults {
        let suite = "HardwareCenterMetricTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        return defaults
    }

    private func simulatedInputs(
        centerMetric: HardwareMonitorMetric,
        configuration: IconConfigurationV1
    ) -> IconResolutionInputs {
        var inputs = IconPreviewInputBuilder.simulated(
            samples: IconPreviewSampleValues(),
            configuration: configuration,
            target: .currentAudioOutput,
            now: now
        )
        inputs.system.centerMetric = centerMetric
        return inputs
    }

    private func hardwareCenterConfiguration() -> IconConfigurationV1 {
        var configuration = IconConfigurationV1.classic
        configuration.composition.center = SlotSelection(primary: .hardwareMetric, fallback: nil)
        return configuration
    }

    // MARK: - Resolution

    func testHardwareMetricCentreResolvesThroughTheHardwarePlugin() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .cpuUsage, configuration: configuration),
            configuration: configuration,
            now: now
        )
        XCTAssertEqual(
            output.trace.center.binding,
            IconContentBinding(pluginID: "builtin.hardware-monitor", presentationID: "center") as IconContentBinding?
        )
        guard case let .text(text) = output.scene.center else {
            return XCTFail("expected a numeric centre, got \(String(describing: output.scene.center))")
        }
        // The deterministic preview sample is 45% CPU usage. Percentages render
        // as a plain number, exactly like the top-marker reading.
        XCTAssertEqual(text.text, "45")
    }

    func testHardwareMetricCentreDemandsOnlyTheSelectedMetric() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .memoryUsage, configuration: configuration),
            configuration: configuration,
            now: now
        )
        XCTAssertTrue(output.demand.dependencies.requiresHardwareMonitor)
        XCTAssertEqual(output.demand.dependencies.hardwareMetricIDs, [.memoryUsage])
        XCTAssertEqual(output.demand.hardwareMetricIDs, [.memoryUsage])
    }

    func testStatusSnapshotMetricUsesTheSnapshotSampleWithoutHardwareDemand() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .volume, configuration: configuration),
            configuration: configuration,
            now: now
        )
        guard case let .text(text) = output.scene.center else {
            return XCTFail("expected a numeric centre, got \(String(describing: output.scene.center))")
        }
        XCTAssertEqual(text.text, "62")
        XCTAssertFalse(output.demand.dependencies.requiresHardwareMonitor)
        XCTAssertTrue(output.demand.dependencies.hardwareMetricIDs.isEmpty)
    }

    func testCPUFrequencyCentreShowsTheEstimatedClockAndDemandsIt() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .cpuFrequency, configuration: configuration),
            configuration: configuration,
            now: now
        )
        guard case let .text(text) = output.scene.center else {
            return XCTFail("expected a numeric centre, got \(String(describing: output.scene.center))")
        }
        // The preview clock is 3.5 GHz, rendered like the ring centre: one
        // decimal plus a compact G.
        XCTAssertEqual(text.text, "3.5G")
        XCTAssertEqual(output.demand.dependencies.hardwareMetricIDs, [.cpuFrequency])
    }

    func testMissingSampleShowsAPlaceholderInsteadOfZero() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .cpuUsage, configuration: configuration),
            configuration: configuration,
            now: now.addingTimeInterval(60 * 60)
        )
        guard case let .text(text) = output.scene.center else {
            return XCTFail("expected a numeric centre, got \(String(describing: output.scene.center))")
        }
        XCTAssertEqual(text.text, "--")
    }

    func testMemoryPressureUsesTheDiscreteReadingAndItsLevelColour() {
        var snapshot = HardwareMetricsSnapshot()
        snapshot.memoryPressure = MemoryPressureReading(
            level: .warning, percent: 72, sampledAt: now)
        let configuration = HardwareRingConfiguration()
        let state = HardwareRingMapper.centerValueState(
            metric: .memoryPressure,
            snapshot: snapshot,
            configuration: configuration,
            metricColors: [:],
            now: now,
            scale: 1
        )
        guard case let .text(text) = state else {
            return XCTFail("expected text, got \(state)")
        }
        XCTAssertEqual(text.text, "72")
        XCTAssertEqual(text.color, .custom(configuration.color.memoryPressureWarningColor))
    }

    func testSimulatedPreviewShowsTheRepresentativePressureCentre() {
        let configuration = hardwareCenterConfiguration()
        let output = IconCompositionResolver.resolve(
            inputs: simulatedInputs(centerMetric: .memoryPressure, configuration: configuration),
            configuration: configuration,
            now: now
        )
        guard case let .text(text) = output.scene.center else {
            return XCTFail("expected a numeric centre, got \(String(describing: output.scene.center))")
        }
        XCTAssertEqual(text.text, "40")
        XCTAssertEqual(output.demand.dependencies.hardwareMetricIDs, [.memoryPressure])
    }

    func testLongReadingsShrinkToStayInsideTheCentreSlot() {
        XCTAssertEqual(HardwareRingMapper.centerValueLengthScale("45"), 1.0)
        XCTAssertEqual(HardwareRingMapper.centerValueLengthScale("100"), 1.0)
        XCTAssertEqual(HardwareRingMapper.centerValueLengthScale("100°"), 0.8)
        XCTAssertEqual(HardwareRingMapper.centerValueLengthScale("12.5M"), 0.5)
    }

    // MARK: - Persistence and legacy projection

    func testSourceAndMetricPersistAndDeriveTheHardwareBinding() throws {
        let defaults = try makeDefaults()
        let store = SettingsStore(defaults: defaults)
        store.connectionCenterSource = .hardwareMetric
        store.connectionCenterMetric = .memoryUsage

        XCTAssertEqual(store.derivedIconConfigurationFromSettings().composition.center.primary,
                       .hardwareMetric)
        XCTAssertEqual(store.iconRuntimePresentationOptions.connectionCenterMetric, .memoryUsage)
        XCTAssertEqual(store.iconSlotBindings.selection(for: .center).primary,
                       IconContentBinding(pluginID: "builtin.hardware-monitor", presentationID: "center") as IconContentBinding?)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.connectionCenterSource, .hardwareMetric)
        XCTAssertEqual(reloaded.connectionCenterMetric, .memoryUsage)
    }

    func testDisablingTemperatureMonitoringFallsBackToUsage() throws {
        let store = SettingsStore(defaults: try makeDefaults())
        store.connectionCenterSource = .hardwareMetric
        store.connectionCenterMetric = .cpuTemperature

        store.hardwareTemperatureMonitoringEnabled = false

        XCTAssertEqual(store.connectionCenterMetric, .cpuUsage)
    }

    func testDefaultMetricIsCPUUsage() throws {
        let store = SettingsStore(defaults: try makeDefaults())
        XCTAssertEqual(store.connectionCenterSource, .network)
        XCTAssertEqual(store.connectionCenterMetric, .cpuUsage)
    }
}
