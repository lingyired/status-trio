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
                centerMetric: runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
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
            centerMetric: runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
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
        /// The selected input source, already drawn for this surface's marker
        /// style. `nil` keeps the centre on its fallback (the pre-fix
        /// behaviour for instances, which is why it must be passed).
        inputSource: InputSourceDescriptor? = nil,
        /// The shared whole-machine power sample; without it a `.power` centre
        /// draws the battery percentage instead of watts.
        systemPower: SystemPowerSample? = nil,
        /// Drives the battery ring colour (#235) on both surfaces.
        isHighPowerMode: Bool = false,
        runtimeOptions: IconPresentationRuntimeOptions?,
        now: Date = .now
    ) -> IconResolutionInputs {
        var inputs = inputs(
            snapshot: snapshot,
            inputSource: inputSource,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode,
            runtimeOptions: runtimeOptions
        )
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

    /// The production menu-bar input resolution, from one live-input snapshot.
    ///
    /// `AppEnvironment`'s main-icon resolve closure and the App Icon page's main
    /// thumbnail (a preview of that very icon) both call this. Keeping the live
    /// half assembled here means a new input added below reaches both surfaces
    /// at once instead of leaving the preview quietly behind. Callers still pass
    /// their own tracker: the live icon keeps one across samples, the preview is
    /// deliberately one-shot.
    static func menuBarLiveInputs(
        snapshot: StatusSnapshot,
        settings: SettingsStore,
        liveInputs: IconInstanceLiveInputs,
        hardwareRingTracker: HardwareRingStatusTracker,
        now: Date = .now
    ) -> IconPresentationInputs {
        menuBarInputs(
            snapshot: snapshot,
            settings: settings,
            bluetoothDevices: liveInputs.bluetoothDevices,
            batteryLevels: liveInputs.batteryLevels,
            batteryLevelsUpdatedAt: liveInputs.batteryLevelsUpdatedAt,
            hardwareSnapshot: liveInputs.hardwareSnapshot,
            hardwareRingConfiguration: settings.hardwareRingConfiguration,
            holdsAirPodsBattery: settings.outerRingContent == .airPodsBattery,
            hardwareRingTracker: hardwareRingTracker,
            inputSource: liveInputs.inputSourceState?.iconDescriptor(
                markerStyle: settings.inputSourceMarkerStyle,
                caseDisplay: settings.inputSourceCaseDisplay
            ),
            systemPower: liveInputs.systemPower,
            isHighPowerMode: liveInputs.isHighPowerMode,
            runtimeOptions: settings.iconRuntimePresentationOptions,
            now: now
        ).system
    }
}
