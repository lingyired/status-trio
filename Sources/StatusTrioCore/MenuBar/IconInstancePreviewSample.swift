import Foundation

/// Deterministic sample inputs for ring-icon previews.
///
/// The App Icon page lets a user design an instance long before monitoring is
/// enabled. Live-collected readings would leave most slots as "--", so like
/// `MenuBarPreviewReadings` for the text instances, its previews always resolve
/// against one fixed, complete sample instead of `SystemStatusStore`.
///
/// The sample deliberately has no live dependencies. Its timestamps all use
/// `referenceDate`, which is also the `now` preview scenes resolve with, so the
/// existing freshness rules accept every sample and the preview-scene cache gets
/// the same key on every body evaluation.
@MainActor
enum IconInstancePreviewSample {
    /// The single instant every sample and preview scene is stamped with.
    static let referenceDate = Date(timeIntervalSince1970: 1_790_000_000)

    /// The sample input source: a plain ABC keyboard layout.
    static let inputSource = InputSourceState(
        selectedID: "preview.input.abc",
        sources: [
            InputSourceDescriptor(
                id: "preview.input.abc",
                localizedName: "ABC",
                primaryLanguage: "en",
                iconURL: nil,
                shortLabel: "A"
            )
        ]
    )

    static let airPodsAddress = "AA:BB:CC:DD:EE:FF"

    /// Device addresses chosen in settings are honored so an instance bound to
    /// a specific device still previews with a reading instead of needing a
    /// selection it cannot make on a sample device.
    static func liveInputs(
        for store: SettingsStore,
        now: Date = referenceDate
    ) -> IconInstanceLiveInputs {
        let airPodsAddress = nonEmpty(store.airPodsIconDeviceAddress) ?? Self.airPodsAddress
        let connectedAddress = nonEmpty(store.bluetoothNetworkIconDeviceAddress)
            ?? airPodsAddress

        let batteryPercentage = 82
        let volumeScalar = 0.65
        let output = AudioOutputDevice(
            id: 1,
            name: "AirPods Pro",
            uid: "preview.output.airpods",
            isCurrent: true,
            volume: volumeScalar,
            transport: .bluetooth
        )

        let airPods = BluetoothDevice(
            id: airPodsAddress,
            name: "AirPods Pro",
            kind: .audio,
            isConnected: true,
            airPodsModel: .airPodsPro,
            vendorID: AirPodsModel.appleVendorID,
            productID: 0x200F
        )
        var devices = [airPods]
        if connectedAddress != airPodsAddress {
            devices.append(
                BluetoothDevice(
                    id: connectedAddress,
                    name: "Bluetooth Headphones",
                    kind: .audio,
                    isConnected: true
                )
            )
        }

        return IconInstanceLiveInputs(
            snapshot: StatusSnapshot(
                battery: BatteryStatus(
                    rawPercentage: batteryPercentage,
                    isPresent: true,
                    isCharging: false,
                    isLowPowerMode: false,
                    isConnectedToPower: false
                ),
                wifi: WiFiStatus(
                    state: .connected,
                    rssi: -52,
                    ssid: "Preview Wi-Fi"
                ),
                connection: .wifi,
                volume: VolumeStatus(
                    scalar: volumeScalar,
                    isMuted: false,
                    deviceName: output.name,
                    currentDevice: output,
                    outputDevices: [output]
                )
            ),
            bluetoothDevices: devices,
            batteryLevels: [
                BluetoothBatteryReader.normalizedAddress(airPodsAddress): BluetoothBatteryLevel(
                    deviceAddress: airPodsAddress,
                    main: batteryPercentage,
                    left: 78,
                    right: 79,
                    caseLevel: 64
                )
            ],
            batteryLevelsUpdatedAt: now,
            hardwareSnapshot: hardwareSnapshot(now: now),
            inputSourceState: inputSource,
            systemPower: SystemPowerSample(watts: 12.4, readAt: now),
            isHighPowerMode: false
        )
    }

    /// One plausible measured value for every hardware metric the icon slots can
    /// draw. Values match the menu-bar instance preview readings where the two
    /// overlap, so the two editors show one consistent sample status.
    private static func hardwareSnapshot(now: Date) -> HardwareMetricsSnapshot {
        func sample(
            _ value: Double,
            unit: HardwareMetricUnit,
            source: HardwareMetricSource
        ) -> HardwareMetricSample {
            HardwareMetricSample(
                value: value,
                unit: unit,
                sampledAt: now,
                source: source,
                availability: .measured
            )
        }

        var hardware = HardwareMetricsSnapshot()
        hardware.samples = [
            .cpuUsage: sample(42, unit: .percent, source: .mach),
            .cpuFrequency: sample(3.5, unit: .none, source: .mach),
            .gpuUsage: sample(35, unit: .percent, source: .ioAccelerator),
            .memoryUsage: sample(62, unit: .percent, source: .mach),
            .memoryUsedBytes: sample(20 * 1_073_741_824, unit: .none, source: .mach),
            .memoryFreeBytes: sample(12 * 1_073_741_824, unit: .none, source: .mach),
            .memoryPressure: sample(18, unit: .percent, source: .mach),
            .cpuTemperature: sample(58, unit: .celsius, source: .smc),
            .gpuTemperature: sample(52, unit: .celsius, source: .smc),
            .batteryTemperature: sample(34, unit: .celsius, source: .smc),
            .fanRPM(index: 0): sample(1800, unit: .rpm, source: .smc),
            .networkDownload: sample(1_800_000, unit: .bytesPerSecond, source: .network),
            .networkUpload: sample(240_000, unit: .bytesPerSecond, source: .network),
            .diskRead: sample(12_500_000, unit: .bytesPerSecond, source: .ioStorage),
            .diskWrite: sample(8_200_000, unit: .bytesPerSecond, source: .ioStorage),
            .diskTotal: sample(20_700_000, unit: .bytesPerSecond, source: .ioStorage),
            .diskUsedBytes: sample(500_000_000_000, unit: .none, source: .ioStorage),
            .diskFreeBytes: sample(1_000_000_000_000, unit: .none, source: .ioStorage),
            .diskExternalTotalBytes: sample(2_000_000_000_000, unit: .none, source: .ioStorage),
            .diskExternalFreeBytes: sample(1_200_000_000_000, unit: .none, source: .ioStorage),
            .volume: sample(65, unit: .percent, source: .mach),
            .wifiSignal: sample(78, unit: .percent, source: .network),
            .batteryLevel: sample(82, unit: .percent, source: .mach)
        ]
        hardware.fanCount = 1
        hardware.memoryPressure = MemoryPressureReading(
            level: .normal,
            percent: 18,
            sampledAt: now
        )
        return hardware
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
