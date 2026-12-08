import AppKit
import Foundation

@MainActor
enum IconPresentationResourceResolver {
    static let availableBluetoothAudioIconChoices = BluetoothAudioIconChoice.availableChoices(
        isSymbolAvailable: SymbolFallback.isAvailable
    )

    static func inputs(
        snapshot: StatusSnapshot,
        inputSource: InputSourceDescriptor? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false,
        runtimeOptions: IconPresentationRuntimeOptions? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        isSymbolAvailable: (String) -> Bool = SymbolFallback.isAvailable
    ) -> IconPresentationInputs {
        let resolvedInputSource = inputSource?.resolvedForDrawing(fileExists: fileExists)
        guard let device = snapshot.volume.currentDevice else {
            return IconPresentationInputs(
                snapshot: snapshot,
                audioIcon: nil,
                inputSource: resolvedInputSource,
                runtimeOptions: runtimeOptions,
                systemPower: systemPower,
                isHighPowerMode: isHighPowerMode,
                bottomIndicatorSource: runtimeOptions?.bottomIndicatorSource ?? .volume,
                bottomIndicatorMetric: runtimeOptions?.bottomIndicatorMetric ?? .cpuUsage,
                bottomIndicatorStyle: runtimeOptions?.bottomIndicatorStyle ?? .dots
            )
        }

        let source: IconSymbolSource
        if let iconURL = device.iconURL, fileExists(iconURL) {
            source = .image(url: iconURL, fallbackSymbol: "headphones")
        } else {
            let kind = AudioOutputDeviceIcon.kind(for: device)
            let host = HostMacKind(deviceName: device.name)
            let symbol = AudioOutputDeviceIcon.symbolName(for: kind, host: host, isSymbolAvailable: isSymbolAvailable)
            source = .symbol(name: symbol, variableValue: nil, fallback: "headphones")
        }
        return IconPresentationInputs(
            snapshot: snapshot,
            audioIcon: source,
            inputSource: resolvedInputSource,
            runtimeOptions: runtimeOptions,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: runtimeOptions?.bottomIndicatorSource ?? .volume,
            bottomIndicatorMetric: runtimeOptions?.bottomIndicatorMetric ?? .cpuUsage,
            bottomIndicatorStyle: runtimeOptions?.bottomIndicatorStyle ?? .dots
        )
    }

    /// The complete live resolution input for one icon surface.
    ///
    /// `AppEnvironment`'s main-icon closure used to assemble this inline; the
    /// ring instances need the same assembly with their own three-layer choices.
    /// Both call this one function, so the per-instance overrides stay exactly
    /// three — `holdsAirPodsBattery`, `hardwareRingLevels`' configuration, and
    /// `runtimeOptions` (the caller rebuilds them from the instance's middle and
    /// footer fields, because the options describe the layers that surface
    /// draws) — and everything else (device addresses, device batteries, caps,
    /// colours) is the same value the main icon resolves from.
    static func menuBarInputs(
        snapshot: StatusSnapshot,
        settings: SettingsStore,
        bluetoothDevices: [BluetoothDevice] = [],
        batteryLevels: [String: BluetoothBatteryLevel] = [:],
        batteryLevelsUpdatedAt: Date? = nil,
        hardwareSnapshot: HardwareMetricsSnapshot = .empty,
        hardwareRingConfiguration: HardwareRingConfiguration,
        holdsAirPodsBattery: Bool,
        hardwareRingTracker: HardwareRingStatusTracker,
        runtimeOptions: IconPresentationRuntimeOptions?,
        now: Date = .now
    ) -> IconResolutionInputs {
        var inputs = inputs(snapshot: snapshot, runtimeOptions: runtimeOptions)
        inputs.sources = sourceSnapshot(
            snapshot: snapshot,
            bluetoothDevices: bluetoothDevices,
            batteryLevels: batteryLevels,
            batteryLevelsUpdatedAt: batteryLevelsUpdatedAt,
            selectedAirPodsAddress: settings.airPodsIconDeviceAddress,
            selectedConnectedDeviceAddress: settings.bluetoothNetworkIconDeviceAddress,
            holdsAirPodsBattery: holdsAirPodsBattery,
            now: now
        )
        inputs.sources.hardwareMetrics = hardwareSnapshot
        inputs.sources.hardwareMetricColors = settings.hardwareMonitorMetricColors
        inputs.sources.hardwareSpeedCapsMbps = [
            .downloadSpeed: settings.hardwareDownloadCapMbps,
            .uploadSpeed: settings.hardwareUploadCapMbps
        ]
        inputs.sources.hardwareRingLevels = hardwareRingTracker.levels(
            snapshot: hardwareSnapshot,
            configuration: hardwareRingConfiguration,
            now: now
        )
        return IconResolutionInputs(system: inputs, sources: inputs.sources)
    }
}
