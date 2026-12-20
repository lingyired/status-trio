import Foundation

/// Reconciles icon composition with Bluetooth's owner-token API. It never
/// starts BLE discovery and battery reads require a separate explicit opt-in.
struct IconSourceDemandBridge {
    static let batteryLevelsToken = "icon.outerRing.airPodsBattery"
    private(set) var activationClaimed = false
    private(set) var batteryLevelsClaimed = false

    mutating func reconcile(
        configuration: IconConfigurationV1,
        dependencies: IconContentDependencies? = nil,
        userOptedInToBackgroundBattery: Bool,
        bluetoothDevices: [BluetoothDevice],
        selectedAirPodsAddress: String?,
        requestActivation: (String) -> Bool,
        releaseActivation: (String) -> Void,
        requestBatteryLevels: (String) -> Void,
        releaseBatteryLevels: (String) -> Void
    ) {
        let resolvedDependencies = dependencies
            ?? IconContentDependencyResolver.dependencies(
                configuration: configuration,
                targetIsAudio: false
            )
        let needsMonitor = IconSourceDemandPolicy.requiresBluetoothMonitor(
            in: resolvedDependencies
        )
        if needsMonitor && !activationClaimed {
            activationClaimed = requestActivation(Self.batteryLevelsToken)
        } else if !needsMonitor && activationClaimed {
            activationClaimed = false
            releaseActivation(Self.batteryLevelsToken)
        }

        let needsBatteryLevels = IconSourceDemandPolicy.shouldReadAirPodsBattery(
            dependencies: resolvedDependencies,
            userOptedIn: userOptedInToBackgroundBattery,
            bluetoothDevices: bluetoothDevices,
            selectedAddress: selectedAirPodsAddress
        )
        if needsBatteryLevels && !batteryLevelsClaimed {
            batteryLevelsClaimed = true
            requestBatteryLevels(Self.batteryLevelsToken)
        } else if !needsBatteryLevels && batteryLevelsClaimed {
            batteryLevelsClaimed = false
            releaseBatteryLevels(Self.batteryLevelsToken)
        }
    }

    mutating func releaseAll(
        releaseActivation: (String) -> Void,
        releaseBatteryLevels: (String) -> Void
    ) {
        if activationClaimed { releaseActivation(Self.batteryLevelsToken) }
        if batteryLevelsClaimed { releaseBatteryLevels(Self.batteryLevelsToken) }
        activationClaimed = false
        batteryLevelsClaimed = false
    }
}

enum IconSourceDemandPolicy {
    static func requiresAirPodsBattery(in dependencies: IconContentDependencies) -> Bool {
        dependencies.requiresAirPodsBattery
    }

    static func requiresAirPodsBattery(in configuration: IconConfigurationV1,
                                       bindings: IconSlotBindingsV1? = nil) -> Bool {
        IconContentDependencyResolver.dependencies(
            configuration: configuration, targetIsAudio: false, bindings: bindings
        ).requiresAirPodsBattery
    }

    static func requiresBluetoothMonitor(in dependencies: IconContentDependencies) -> Bool {
        dependencies.requiresBluetoothMonitor
    }

    static func requiresBluetoothMonitor(in configuration: IconConfigurationV1,
                                         bindings: IconSlotBindingsV1? = nil) -> Bool {
        IconContentDependencyResolver.dependencies(
            configuration: configuration, targetIsAudio: false, bindings: bindings
        ).requiresBluetoothMonitor
    }

    struct HardwareRingDemands: Equatable {
        var menuBar: Set<HardwareMetricID>?
        var dock: Set<HardwareMetricID>?

        static let none = HardwareRingDemands(menuBar: nil, dock: nil)
    }

    /// Which hardware-metric demands the System Monitoring ring needs on each
    /// surface. `nil` means "release that surface's demand". Driven by the
    /// composition, the icon placement, and whether the hardware ring is the
    /// source actually selected right now: a ring kept only as a fallback does
    /// not sample until the fallback is on screen, and the always-available
    /// hardware plugin makes that switch immediately observable.
    static func hardwareRingDemands(configuration: IconConfigurationV1,
                                    visibility: AppIconVisibility,
                                    isHardwareRingSelected: Bool) -> HardwareRingDemands {
        guard isHardwareRingSelected else { return .none }
        let metricIDs = HardwareMetricDemandResolver.iconRingMetrics(
            configuration: configuration.behaviors.hardwareRing
        )
        guard !metricIDs.isEmpty else { return .none }
        return HardwareRingDemands(
            menuBar: visibility.showsMenuBarIcons ? metricIDs : nil,
            dock: visibility.showsDockIcon ? metricIDs : nil
        )
    }

    static func shouldReadAirPodsBattery(
        dependencies: IconContentDependencies,
        userOptedIn: Bool,
        bluetoothDevices: [BluetoothDevice],
        selectedAddress: String?
    ) -> Bool {
        userOptedIn
            && requiresAirPodsBattery(in: dependencies)
            && AirPodsBatteryIconSnapshot.hasConnectedSelection(
                devices: bluetoothDevices,
                selectedAddress: selectedAddress
            )
    }

    static func shouldReadAirPodsBattery(
        configuration: IconConfigurationV1,
        userOptedIn: Bool,
        bluetoothDevices: [BluetoothDevice],
        selectedAddress: String?
    ) -> Bool {
        userOptedIn
            && requiresAirPodsBattery(in: configuration)
            && AirPodsBatteryIconSnapshot.hasConnectedSelection(
                devices: bluetoothDevices,
                selectedAddress: selectedAddress
            )
    }
}
