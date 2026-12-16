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
    /// The selected input source, kept as the whole state so the instance can
    /// bake its own marker style (and the caps/shift modifier label) in. The
    /// main icon receives the same state through `inputSourceController.$state`.
    var inputSourceState: InputSourceState?
    /// The shared whole-machine power sample read by `PowerSamplingService`.
    /// Without it a centre set to `.power` falls back to the battery
    /// percentage, which is the one value that slot must never fake.
    var systemPower: SystemPowerSample?
    /// The system Power Mode switch (#235), which drives the battery ring
    /// colour on both the menu bar and the Dock.
    var isHighPowerMode: Bool

    static let empty = Self(
        snapshot: .placeholder,
        bluetoothDevices: [],
        batteryLevels: [:],
        batteryLevelsUpdatedAt: nil,
        hardwareSnapshot: .empty
    )

    init(
        snapshot: StatusSnapshot,
        bluetoothDevices: [BluetoothDevice],
        batteryLevels: [String: BluetoothBatteryLevel],
        batteryLevelsUpdatedAt: Date?,
        hardwareSnapshot: HardwareMetricsSnapshot,
        inputSourceState: InputSourceState? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false
    ) {
        self.snapshot = snapshot
        self.bluetoothDevices = bluetoothDevices
        self.batteryLevels = batteryLevels
        self.batteryLevelsUpdatedAt = batteryLevelsUpdatedAt
        self.hardwareSnapshot = hardwareSnapshot
        self.inputSourceState = inputSourceState
        self.systemPower = systemPower
        self.isHighPowerMode = isHighPowerMode
    }

    /// Reads the live half a menu-bar icon renders from. Used by
    /// `AppEnvironment` after launch; tests inject a fixture value instead.
    ///
    /// The caller passes the input-source and power halves because they live
    /// outside `SystemStatusStore`'s snapshot: `InputSourceController` owns the
    /// source state and `PowerSamplingService` owns the power rails.
    @MainActor
    init(
        systemStore: SystemStatusStore,
        inputSourceState: InputSourceState? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false
    ) {
        self.init(
            snapshot: systemStore.snapshot,
            bluetoothDevices: systemStore.bluetoothDevices.devices,
            batteryLevels: systemStore.bluetoothDevices.batteryLevels,
            batteryLevelsUpdatedAt: systemStore.bluetoothDevices.batteryLevelsUpdatedAt,
            hardwareSnapshot: systemStore.hardwareMetrics.observable.snapshot,
            inputSourceState: inputSourceState,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode
        )
    }
}

/// What a ring instance scene resolves against besides its own fields.
///
/// `SettingsStore` only holds settings; the live status half and the plugin
/// registry live in the running app. `AppEnvironment` installs the production
/// value, and previews/tests install a fixture instead. `.builtin` is the inert
/// placeholder, never a real environment, and `isInstalled` records that.
@MainActor
struct IconInstanceSceneEnvironment {
    var liveInputs: @MainActor () -> IconInstanceLiveInputs
    var registry: @MainActor () -> IconContentPluginRegistry
    /// `false` for the inert `.builtin` default; `true` for an environment
    /// installed by `AppEnvironment` or by an explicit test fixture.
    var isInstalled: Bool

    static let builtin = Self(
        liveInputs: { .empty },
        registry: { BuiltinIconPlugins.makeRegistry() },
        isInstalled: false
    )

    /// Builds an environment that actually carries live inputs and a registry.
    ///
    /// Production installs it through `AppEnvironment`; tests must install a
    /// deterministic fixture the same way instead of relying on `.builtin`.
    static func installed(
        liveInputs: @escaping @MainActor () -> IconInstanceLiveInputs,
        registry: @escaping @MainActor () -> IconContentPluginRegistry
    ) -> Self {
        Self(liveInputs: liveInputs, registry: registry, isInstalled: true)
    }

    /// The same environment with its live half replaced.
    ///
    /// `MenuBarInstancesRuntime` uses this to resolve from a publisher payload
    /// mirrored on the turn the write landed: `@Published` emits inside
    /// `willSet`, so re-reading the controller here would still see the old
    /// value.
    func withLiveInputs(_ liveInputs: IconInstanceLiveInputs) -> Self {
        var copy = self
        copy.liveInputs = { liveInputs }
        return copy
    }
}

/// Builds one ring instance's scene from its three-layer fields.
///
/// This is the instance counterpart of the main icon's pipeline: the same
/// `StatusIconAppearance` projection, the same `SettingsStore` V1 mapping, the
/// same resolution-input assembly and the same `IconCompositionResolver` call.
/// The three layers come from the instance's ``IconLayerFields``, and the
/// runtime options are rebuilt from those layers. Size, stroke scales, metric
/// colours, caps, plugin bindings and the live status stay global.
@MainActor
enum IconInstanceSceneBuilder {
    /// The live inputs and registry the installed entry points resolve against.
    /// `AppEnvironment` installs the real values at launch; tests install an
    /// explicit deterministic fixture. Until then this is the inert `.builtin`,
    /// whose `isInstalled == false` makes the preview entry points assert in
    /// debug instead of drawing a silent empty scene.
    static var installedEnvironment = IconInstanceSceneEnvironment.builtin

    // MARK: - Settings

    /// The main icon's appearance with the instance's three layers swapped in.
    static func appearance(fields: IconLayerFields, store: SettingsStore) -> StatusIconAppearance {
        var appearance = StatusIconAppearance(settings: store)

        // Appearance is per instance now. A `nil` field keeps the main icon's
        // current value, which is how blobs written before this change keep the
        // look they had.
        let look = fields.appearance ?? IconAppearanceFields.current(store)
        let iconSize = look.iconSize
        let strokeStyle = look.ringStrokeStyle
        let batteryScale = look.batterySymbolScale
        let centerScale = look.wifiSymbolScale
        appearance.iconSize = iconSize
        appearance.iconShape = look.ringShape ?? appearance.iconShape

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
            textScale: batteryScale * BatteryIconOptions.defaultTextScale,
            ringStrokeScale: strokeStyle.scale,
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
            centerMetric: fields.centerMetric ?? store.connectionCenterMetric,
            centerCustomIcon: fields.centerCustomIcon ?? store.connectionCenterCustomIcon,
            prioritizesNetworkErrors: fields.prioritizesNetworkErrors,
            wifiScale: centerScale
        )

        // Bottom indicator. Its dot/arc style belongs to the footer layer; it
        // reaches the scene through the runtime options below.
        appearance.volumeOptions = VolumeIconOptions(
            displayStyle: fields.volumeDisplayStyle,
            ringStrokeScale: strokeStyle.scale
        )

        // Bluetooth glyph colour, symbol scale and the picked network-device
        // symbol stay global; the icon choice and volume colour are the
        // instance's middle/footer fields.
        appearance.bluetoothAudioOptions = BluetoothAudioIconOptions(
            iconColor: store.bluetoothIconColor,
            usesVolumeColor: store.usesBluetoothAudioVolumeColor,
            symbolScale: centerScale,
            networkIconSymbolOverride: store.bluetoothNetworkIconSymbolName,
            iconChoice: fields.bluetoothAudioIconChoice,
            volumeColorRole: SettingsStore.iconColorRole(for: fields.bluetoothVolumeColor)
        )

        return appearance
    }

    /// The runtime settings snapshot the instance renders from.
    ///
    /// `testsChargingEffect` is carried with the store's value so this snapshot
    /// has the same shape as the main icon's, but instances only read that
    /// field; they never build the synthetic charging-test scene. That
    /// synthesized state stays a main-icon/Dock preview concern, while an
    /// instance always resolves the shared live data scene and gets the real
    /// charging effect from the render surface through
    /// `IconSceneState.withChargingEffectEnabled(_:)`.
    static func presentationSettings(
        fields: IconLayerFields,
        store: SettingsStore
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
            testsChargingEffect: store.testsChargingEffect,
            inputSourceMarkerStyle: fields.inputSourceMarkerStyle,
            inputSourceCaseDisplay: resolvedInputSourceCaseDisplay(fields: fields, store: store),
            bottomIndicatorSource: fields.bottomIndicatorSource,
            bottomIndicatorMetric: fields.bottomIndicatorMetric,
            bottomIndicatorStyle: bottomIndicatorStyle(fields),
            bluetoothVolumeColor: fields.bluetoothVolumeColor,
            slotBindings: slotBindings
        )
    }

    /// `nil` on a ring instance keeps following the main icon's current
    /// case-display choice, the same inheritance rule as the optional
    /// appearance fields.
    static func resolvedInputSourceCaseDisplay(
        fields: IconLayerFields,
        store: SettingsStore
    ) -> InputSourceCaseDisplay {
        fields.inputSourceCaseDisplay ?? store.inputSourceCaseDisplay
    }

    // MARK: - Live inputs

    /// A one-frame preview of the instance resolution inputs.
    ///
    /// Not for production rendering: every call creates a fresh
    /// `HardwareRingStatusTracker`, so `hardwareRingLevels` can never leave
    /// `.normal` — the threshold engine needs
    /// `HardwareRingThresholdEngine.requiredConsecutiveSamples` samples from one
    /// tracker owned by the rendered surface. Production passes its own tracker
    /// to `resolutionInputs(fields:store:environment:tracker:)`; this entry
    /// exists for previews and one-off diagnostics.
    ///
    /// The environment must be installed: `AppEnvironment` does that in the app,
    /// and tests must install an explicit fixture.
    static func previewResolutionInputs(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date = .now
    ) -> IconResolutionInputs {
        assert(
            installedEnvironment.isInstalled,
            "previewResolutionInputs needs an installed environment; AppEnvironment installs it in the app and tests must install a fixture"
        )
        return resolutionInputs(
            fields: fields,
            store: store,
            environment: installedEnvironment,
            tracker: HardwareRingStatusTracker(),
            now: now
        )
    }

    /// The shared live-input assembly with the instance's three per-layer
    /// overrides:
    ///
    /// - `holdsAirPodsBattery` follows the instance's outer ring, so an instance
    ///   whose ring is not AirPods cannot keep a stale AirPods reading alive.
    /// - `hardwareRingLevels` is recomputed from the instance's hardware ring
    ///   thresholds instead of the global configuration.
    /// - `runtimeOptions` is rebuilt from the instance's middle/footer fields:
    ///   the options describe the layers this scene draws, so they cannot be the
    ///   main icon's global value.
    ///
    /// Everything else — device addresses, device batteries, colours, caps — is
    /// the global value.
    ///
    /// `now` is the same instant the scene resolves at: the tracker uses it to
    /// tell fresh hardware samples from stale ones, so a deterministic scene
    /// must pass its `now` through instead of letting the tracker read the wall
    /// clock.
    static func resolutionInputs(
        fields: IconLayerFields,
        store: SettingsStore,
        environment: IconInstanceSceneEnvironment,
        tracker: HardwareRingStatusTracker,
        now: Date = .now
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
            hardwareRingTracker: tracker,
            // The same live half the main icon gets, resolved through the same
            // `menuBarInputs` function; an instance must not assemble its own
            // copy of these mappings.
            inputSource: live.inputSourceState?.iconDescriptor(
                markerStyle: fields.inputSourceMarkerStyle,
                caseDisplay: resolvedInputSourceCaseDisplay(fields: fields, store: store)
            ),
            systemPower: live.systemPower,
            isHighPowerMode: live.isHighPowerMode,
            runtimeOptions: runtimeOptions,
            now: now
        )
    }

    // MARK: - Scene

    /// A one-frame preview of the instance scene.
    ///
    /// Not for production rendering: every call creates a fresh
    /// `HardwareRingStatusTracker`, so the hardware ring thresholds stay at
    /// `.normal` and never escalate. Production installs the environment through
    /// `AppEnvironment` and passes the tracker it owns (one per rendered surface)
    /// to `scene(fields:store:now:tracker:)`.
    ///
    /// The environment must be installed: `AppEnvironment` does that in the app,
    /// and tests must install an explicit fixture.
    static func previewScene(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date
    ) -> IconSceneState {
        assert(
            installedEnvironment.isInstalled,
            "previewScene needs an installed environment; AppEnvironment installs it in the app and tests must install a fixture"
        )
        return scene(
            fields: fields,
            store: store,
            now: now,
            environment: installedEnvironment,
            tracker: HardwareRingStatusTracker()
        )
    }

    /// The App Icon page's preview scene.
    ///
    /// Unlike `previewScene`, the live half is replaced with
    /// `IconInstancePreviewSample` so the thumbnail shows complete sample
    /// readings whether or not monitoring is enabled. The installed registry is
    /// kept, so local plugins still resolve these sample inputs.
    static func samplePreviewScene(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date = IconInstancePreviewSample.referenceDate
    ) -> IconSceneState {
        let sample = IconInstancePreviewSample.liveInputs(for: store, now: now)
        return scene(
            fields: fields,
            store: store,
            now: now,
            environment: installedEnvironment.withLiveInputs(sample),
            tracker: HardwareRingStatusTracker()
        )
    }

    /// The main icon's resolution call for one instance, with a tracker the
    /// caller owns.
    ///
    /// The tracker must live as long as the rendered surface: warning/critical
    /// colours only escalate after `requiredConsecutiveSamples` from the same
    /// tracker. Uses the installed environment, which production installs
    /// through `AppEnvironment`.
    static func scene(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date,
        tracker: HardwareRingStatusTracker
    ) -> IconSceneState {
        assert(
            installedEnvironment.isInstalled,
            "scene needs an installed environment; AppEnvironment installs it in the app and tests must install a fixture"
        )
        return scene(
            fields: fields,
            store: store,
            now: now,
            environment: installedEnvironment,
            tracker: tracker
        )
    }

    /// The main icon's resolution call, parameterized by one instance's fields.
    ///
    /// The passed `now` makes an instance scene comparable with a main-icon
    /// scene resolved at the same instant; the live app resolves both with
    /// `Date.now`. The scene is the shared data scene: whether this instance
    /// paints the charging effect is decided by the render surface through
    /// `withChargingEffectEnabled(_:)`, never by a builder parameter.
    static func scene(
        fields: IconLayerFields,
        store: SettingsStore,
        now: Date,
        environment: IconInstanceSceneEnvironment,
        tracker: HardwareRingStatusTracker
    ) -> IconSceneState {
        let settings = presentationSettings(fields: fields, store: store)
        let resolution = IconCompositionResolver.resolve(
            inputs: resolutionInputs(
                fields: fields,
                store: store,
                environment: environment,
                tracker: tracker,
                now: now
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
