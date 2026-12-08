import Foundation

/// The live status data a ring instance's scene is resolved from.
///
/// A ring instance owns its three layers; the status is shared. These are the
/// same values `AppEnvironment`'s main-icon resolve-inputs closure reads, so an
/// instance and the main icon see one snapshot instead of two sources that can
/// drift apart.
struct IconInstanceLiveInputs: Equatable, Sendable {
    var snapshot: StatusSnapshot
    var bluetoothDevices: [BluetoothDevice]
    var batteryLevels: [String: BluetoothBatteryLevel]
    var batteryLevelsUpdatedAt: Date?
    var hardwareSnapshot: HardwareMetricsSnapshot

    static let empty = Self(
        snapshot: .placeholder,
        bluetoothDevices: [],
        batteryLevels: [:],
        batteryLevelsUpdatedAt: nil,
        hardwareSnapshot: .empty
    )

    /// Reads the live half a menu-bar icon renders from. Used by
    /// `AppEnvironment` after launch; tests inject a fixture value instead.
    @MainActor
    init(systemStore: SystemStatusStore) {
        self.init(
            snapshot: systemStore.snapshot,
            bluetoothDevices: systemStore.bluetoothDevices.devices,
            batteryLevels: systemStore.bluetoothDevices.batteryLevels,
            batteryLevelsUpdatedAt: systemStore.bluetoothDevices.batteryLevelsUpdatedAt,
            hardwareSnapshot: systemStore.hardwareMetrics.observable.snapshot
        )
    }

    init(
        snapshot: StatusSnapshot,
        bluetoothDevices: [BluetoothDevice],
        batteryLevels: [String: BluetoothBatteryLevel],
        batteryLevelsUpdatedAt: Date?,
        hardwareSnapshot: HardwareMetricsSnapshot
    ) {
        self.snapshot = snapshot
        self.bluetoothDevices = bluetoothDevices
        self.batteryLevels = batteryLevels
        self.batteryLevelsUpdatedAt = batteryLevelsUpdatedAt
        self.hardwareSnapshot = hardwareSnapshot
    }
}

/// What a ring instance scene resolves against besides its own fields.
///
/// `SettingsStore` only holds settings; the live status half and the plugin
/// registry live in the running app. `AppEnvironment` installs the production
/// value, and previews/tests install a fixture instead.
@MainActor
struct IconInstanceSceneEnvironment {
    var liveInputs: @MainActor () -> IconInstanceLiveInputs
    var registry: @MainActor () -> IconContentPluginRegistry

    static let builtin = Self(
        liveInputs: { .empty },
        registry: { BuiltinIconPlugins.makeRegistry() }
    )
}

/// Builds one ring instance's scene from its three-layer fields.
///
/// This is the instance counterpart of the main icon's pipeline: the same
/// `StatusIconAppearance` projection, the same `SettingsStore` V1 mapping, the
/// same resolution-input assembly and the same `IconCompositionResolver` call.
/// Only the three layers come from the instance's ``IconLayerFields``; size,
/// stroke scales, metric colours, caps, plugin bindings and the live status stay
/// global.
@MainActor
enum IconInstanceSceneBuilder {
    /// The live inputs and registry the signature-fixed entry points resolve
    /// against. `AppEnvironment` installs the real values at launch; tests
    /// install a deterministic fixture.
    static var installedEnvironment = IconInstanceSceneEnvironment.builtin

    // MARK: - Settings

    /// The main icon's appearance with the instance's three layers swapped in.
    static func appearance(fields: IconLayerFields, store: SettingsStore) -> StatusIconAppearance {
        var appearance = StatusIconAppearance(settings: store)

        // Outer ring.
        appearance.outerRingContent = fields.outerRingContent
        appearance.airPodsRingUsesDualRing = fields.airPodsRingUsesDualRing
        appearance.showsAirPodsTopSymbolInRing = fields.showsAirPodsTopSymbolInRing
        appearance.airPodsRingFallback = fields.airPodsRingFallback
        appearance.airPodsLeftArcColor = fields.airPodsLeftArcColor
        appearance.airPodsRightArcColor = fields.airPodsRightArcColor
        appearance.airPodsSingleArcColor = fields.airPodsSingleArcColor
        appearance.hardwareRingConfiguration = fields.hardwareRingConfiguration

        // Battery arc. The shared behaviour switches and scales stay global.
        appearance.batteryOptions = BatteryIconOptions(
            showsChargingEffect: store.showsChargingEffect,
            showsChargingBoltHeartbeat: store.showsChargingBoltHeartbeat,
            splitGapProgress: fields.batterySplitGapProgress,
            usesStatusColors: fields.usesBatteryStatusColors,
            criticalThreshold: Int(fields.batteryCriticalThreshold.rounded()),
            fullThreshold: Int(fields.batteryFullThreshold.rounded()),
            textScale: store.batterySymbolScale * BatteryIconOptions.defaultTextScale,
            ringStrokeScale: store.ringStrokeStyle.scale,
            batteryStatusColors: fields.batteryStatusColors,
            onBatteryMarker: fields.batteryOnBatteryMarker,
            chargingMarker: fields.batteryChargingMarker,
            connectedMarker: fields.batteryConnectedMarker,
            noBatteryMarker: fields.batteryNoBatteryMarker,
            monochromeCharging: fields.monochromeChargingRing
        )

        // Middle icon. The network glyph scale stays global.
        appearance.connectionOptions = ConnectionIconOptions(
            showsWiFiIconForEthernet: fields.showsWiFiIconForEthernet,
            showsWiFiIconForHotspot: fields.showsWiFiIconForHotspot,
            showsWiFiIconForTemporaryConnection: fields.showsWiFiIconForTemporaryConnection,
            showsWiFiIconForInternetSharing: fields.showsWiFiIconForInternetSharing,
            centerSource: fields.connectionCenterSource,
            prioritizesNetworkErrors: fields.prioritizesNetworkErrors,
            wifiScale: store.wifiSymbolScale
        )

        // Bottom indicator. Its dot/arc style belongs to the footer layer; it
        // reaches the scene through the runtime options below.
        appearance.volumeOptions = VolumeIconOptions(
            displayStyle: fields.volumeDisplayStyle,
            ringStrokeScale: store.ringStrokeStyle.scale
        )

        // Bluetooth glyph colour, symbol scale and the picked network-device
        // symbol stay global; the icon choice and volume colour are the
        // instance's middle/footer fields.
        appearance.bluetoothAudioOptions = BluetoothAudioIconOptions(
            iconColor: store.bluetoothIconColor,
            usesVolumeColor: store.usesBluetoothAudioVolumeColor,
            symbolScale: store.wifiSymbolScale,
            networkIconSymbolOverride: store.bluetoothNetworkIconSymbolName,
            iconChoice: fields.bluetoothAudioIconChoice,
            volumeColorRole: SettingsStore.iconColorRole(for: fields.bluetoothVolumeColor)
        )

        return appearance
    }

    /// The runtime settings snapshot the instance renders from.
    static func presentationSettings(
        fields: IconLayerFields,
        store: SettingsStore,
        chargingEffectEnabled: Bool
    ) -> IconPresentationSettings {
        let appearance = appearance(fields: fields, store: store)
        // Plugin bindings themselves stay global, but the builtin selections
        // they merge over depend on this instance's centre/footer choices.
        let slotBindings = store.effectiveIconSlotBindings(
            appearance: appearance,
            inputSourceMarkerStyle: fields.inputSourceMarkerStyle,
            bottomIndicatorSource: fields.bottomIndicatorSource,
            bottomIndicatorMetric: fields.bottomIndicatorMetric
        )
        return SettingsStore.iconPresentationSettings(
            appearance: appearance,
            testsChargingEffect: chargingEffectEnabled,
            inputSourceMarkerStyle: fields.inputSourceMarkerStyle,
            bottomIndicatorSource: fields.bottomIndicatorSource,
            bottomIndicatorMetric: fields.bottomIndicatorMetric,
            bottomIndicatorStyle: bottomIndicatorStyle(fields),
            bluetoothVolumeColor: fields.bluetoothVolumeColor,
            slotBindings: slotBindings
        )
    }

    // MARK: - Live inputs

    static func resolutionInputs(fields: IconLayerFields, store: SettingsStore) -> IconResolutionInputs {
        resolutionInputs(
            fields: fields,
            store: store,
            environment: installedEnvironment,
            hardwareRingTracker: HardwareRingStatusTracker()
        )
    }

    /// The shared live-input assembly with the instance's two per-layer
    /// overrides:
    ///
    /// - `holdsAirPodsBattery` follows the instance's outer ring, so an instance
    ///   whose ring is not AirPods cannot keep a stale AirPods reading alive.
    /// - `hardwareRingLevels` is recomputed from the instance's hardware ring
    ///   thresholds instead of the global configuration.
    ///
    /// Everything else — device addresses, device batteries, colours, caps,
    /// runtime options — is the global value.
    static func resolutionInputs(
        fields: IconLayerFields,
        store: SettingsStore,
        environment: IconInstanceSceneEnvironment,
        hardwareRingTracker: HardwareRingStatusTracker
    ) -> IconResolutionInputs {
        let live = environment.liveInputs()
        let runtimeOptions = SettingsStore.iconRuntimePresentationOptions(
            appearance: appearance(fields: fields, store: store),
            bottomIndicatorSource: fields.bottomIndicatorSource,
            bottomIndicatorMetric: fields.bottomIndicatorMetric,
            bottomIndicatorStyle: bottomIndicatorStyle(fields),
            bluetoothVolumeColor: fields.bluetoothVolumeColor
        )
        return IconPresentationResourceResolver.menuBarInputs(
            snapshot: live.snapshot,
            settings: store,
            bluetoothDevices: live.bluetoothDevices,
            batteryLevels: live.batteryLevels,
            batteryLevelsUpdatedAt: live.batteryLevelsUpdatedAt,
            hardwareSnapshot: live.hardwareSnapshot,
            hardwareRingConfiguration: fields.hardwareRingConfiguration,
            holdsAirPodsBattery: fields.outerRingContent == .airPodsBattery,
            hardwareRingTracker: hardwareRingTracker,
            runtimeOptions: runtimeOptions
        )
    }

    // MARK: - Scene

    static func scene(fields: IconLayerFields, store: SettingsStore, now: Date) -> IconSceneState {
        scene(
            fields: fields,
            store: store,
            now: now,
            environment: installedEnvironment,
            hardwareRingTracker: HardwareRingStatusTracker()
        )
    }

    /// The main icon's resolution call, parameterized by one instance's fields.
    ///
    /// The passed `now` makes an instance scene comparable with a main-icon
    /// scene resolved at the same instant; the live app resolves both with
    /// `Date.now`.
    static func scene(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date,
        environment: IconInstanceSceneEnvironment,
        hardwareRingTracker: HardwareRingStatusTracker
    ) -> IconSceneState {
        let settings = presentationSettings(
            fields: fields,
            store: store,
            chargingEffectEnabled: store.testsChargingEffect
        )
        let resolution = IconCompositionResolver.resolve(
            inputs: resolutionInputs(
                fields: fields,
                store: store,
                environment: environment,
                hardwareRingTracker: hardwareRingTracker
            ),
            configuration: settings.iconConfiguration,
            now: now,
            bindings: settings.slotBindings,
            registry: environment.registry()
        )
        return resolution.scene
    }

    // MARK: - Helpers

    private static func bottomIndicatorStyle(_ fields: IconLayerFields) -> VolumeDisplayStyle {
        SettingsStore.iconBottomIndicatorStyle(
            for: fields.bottomIndicatorSource,
            volume: fields.volumeDisplayStyle,
            wifi: fields.wifiBottomIndicatorStyle,
            battery: fields.batteryBottomIndicatorStyle,
            metric: fields.metricBottomIndicatorStyle
        )
    }
}
