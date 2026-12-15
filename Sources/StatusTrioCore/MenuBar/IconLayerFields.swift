import Foundation

/// One ring icon instance's three-layer configuration.
///
/// The main menu-bar icon keeps its flat, global `SettingsStore` settings. A
/// ring instance needs its own outer arc, middle icon and bottom indicator so
/// several rings can live side by side in the menu bar. The fields are the
/// settings' own types, read and written unchanged, so the existing icon
/// pipeline can be fed from either source.
///
/// The appearance fields (size, stroke style and both symbol scales) are
/// per-instance too, with `nil` meaning "keep the main icon's value" so older
/// blobs keep the look they had when those settings were global. `nil` fields
/// are resolved against the store when the scene and the editor are built.
///
/// Global-only settings deliberately stay on `SettingsStore` and apply to every
/// icon surface: `hardwareMonitorMetricColors`, the network caps,
/// `iconSlotBindings` and local icon plugins, the charging-effect switches, and
/// the Dock appearance settings.
/// One icon's size, ring stroke and both symbol scales.
///
/// The whole value is optional on `IconLayerFields`: an icon written before
/// appearance became per-icon (or one the user never edited) keeps inheriting
/// the main icon's current look instead of pinning an old copy.
struct IconAppearanceFields: Codable, Equatable, Sendable {
    var iconSize: Double
    var ringStrokeStyle: RingStrokeStyle
    var batterySymbolScale: Double
    var wifiSymbolScale: Double
    /// `nil` keeps following the main icon's shape, so an icon written before
    /// this control existed is not pinned to `.circle` when the main icon
    /// switches to the square outline.
    var ringShape: IconRingShape? = nil

    /// The store's defaults. Used when no main icon is available to inherit
    /// from, e.g. an instance editor built without a store.
    static let defaults = Self(
        iconSize: 24,
        ringStrokeStyle: .regular,
        batterySymbolScale: 1,
        wifiSymbolScale: 1.6,
        ringShape: .circle
    )

    @MainActor
    static func current(_ store: SettingsStore) -> Self {
        Self(
            iconSize: store.iconSize,
            ringStrokeStyle: store.ringStrokeStyle,
            batterySymbolScale: store.batterySymbolScale,
            wifiSymbolScale: store.wifiSymbolScale,
            ringShape: store.ringShape
        )
    }

    func validated() -> Self {
        // Ranges mirror `SettingsStore`'s constants; that type is main-actor
        // isolated, so the literals live here and are pinned by tests.
        Self(
            iconSize: Self.clamped(iconSize, to: 16...36),
            ringStrokeStyle: ringStrokeStyle,
            batterySymbolScale: Self.clamped(batterySymbolScale, to: 0.9...1.2),
            wifiSymbolScale: Self.clamped(wifiSymbolScale, to: 1.0...1.8),
            ringShape: ringShape
        )
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

struct IconLayerFields: Codable, Equatable, Sendable {
    // MARK: - Appearance

    /// Per-instance look. `nil` resolves to the main icon's current value.
    var appearance: IconAppearanceFields?

    // MARK: - Outer ring

    var outerRingContent: OuterRingContent
    var airPodsRingUsesDualRing: Bool
    var showsAirPodsTopSymbolInRing: Bool
    var airPodsRingFallback: AirPodsRingFallback
    var airPodsLeftArcColor: BluetoothIconColorSelection
    var airPodsRightArcColor: BluetoothIconColorSelection
    var airPodsSingleArcColor: BluetoothIconColorSelection
    var hardwareRingConfiguration: HardwareRingConfiguration

    // MARK: - Battery arc

    var batteryOnBatteryMarker: BatteryTopMarker
    var batteryChargingMarker: BatteryTopMarker
    var batteryConnectedMarker: BatteryTopMarker
    var batteryNoBatteryMarker: BatteryTopMarker
    var batterySplitGapProgress: Bool
    var usesBatteryStatusColors: Bool
    var batteryCriticalThreshold: Double
    var batteryFullThreshold: Double
    var batteryStatusColors: BatteryStatusColors
    var monochromeChargingRing: Bool?

    // MARK: - Middle icon

    var connectionCenterSource: ConnectionCenterSource
    /// The metric the `.hardwareMetric` centre draws; `nil` keeps the main icon's.
    var centerMetric: HardwareMonitorMetric?
    /// The glyph the `.customIcon` centre draws; `nil` keeps the main icon's.
    var centerCustomIcon: MenuBarIconSpec?
    var showsWiFiIconForEthernet: Bool
    var showsWiFiIconForHotspot: Bool
    var showsWiFiIconForTemporaryConnection: Bool
    var showsWiFiIconForInternetSharing: Bool
    var prioritizesNetworkErrors: Bool
    var bluetoothAudioIconChoice: BluetoothAudioIconChoice
    var inputSourceMarkerStyle: InputSourceMarkerStyle
    /// How the English-layout input source draws its letter case. `nil` keeps
    /// following the main icon's current value, like the other optional
    /// appearance fields, so instances saved before this option existed keep
    /// decoding and inherit the main icon's `.follow` default.
    var inputSourceCaseDisplay: InputSourceCaseDisplay? = nil

    // MARK: - Bottom indicator

    var bottomIndicatorSource: BottomIndicatorSource
    var bottomIndicatorMetric: BottomIndicatorMetric
    var wifiBottomIndicatorStyle: VolumeDisplayStyle
    var batteryBottomIndicatorStyle: VolumeDisplayStyle
    var metricBottomIndicatorStyle: VolumeDisplayStyle
    var volumeDisplayStyle: VolumeDisplayStyle
    var bluetoothVolumeColor: BluetoothVolumeColorSelection

    /// What the single, global icon shows today: a `SettingsStore` created in an
    /// empty defaults domain, field for field. A new ring instance and the
    /// editor's "reset to main icon" both start here, which keeps the classic
    /// ring looking exactly like the current menu-bar icon.
    static let classic = Self(
        appearance: nil,
        outerRingContent: .systemBattery,
        airPodsRingUsesDualRing: true,
        showsAirPodsTopSymbolInRing: true,
        airPodsRingFallback: .battery,
        airPodsLeftArcColor: .systemBlue,
        airPodsRightArcColor: .primary,
        airPodsSingleArcColor: .primary,
        // The store migrates the pre-#315 "automatic" top content to an explicit
        // metric, so the classic ring must carry the migrated shape.
        hardwareRingConfiguration: HardwareRingConfiguration.default.migratingLegacyTopIcon(),
        batteryOnBatteryMarker: .percentage,
        batteryChargingMarker: .bolt,
        batteryConnectedMarker: .plug,
        batteryNoBatteryMarker: .plug,
        batterySplitGapProgress: false,
        usesBatteryStatusColors: true,
        // `SettingsStore.defaultBatteryCriticalThreshold` (20) and
        // `BatteryIconOptions.defaultFullThreshold` (100); the store's statics
        // are main-actor isolated, so the literals are repeated here and pinned
        // by `IconLayerFieldsTests.testSnapshotMatchesFreshStore`.
        batteryCriticalThreshold: 20,
        batteryFullThreshold: 100,
        batteryStatusColors: BatteryStatusColors(),
        monochromeChargingRing: nil,
        connectionCenterSource: .network,
        centerMetric: nil,
        centerCustomIcon: nil,
        showsWiFiIconForEthernet: false,
        showsWiFiIconForHotspot: false,
        showsWiFiIconForTemporaryConnection: false,
        showsWiFiIconForInternetSharing: false,
        prioritizesNetworkErrors: true,
        bluetoothAudioIconChoice: .automatic,
        inputSourceMarkerStyle: .systemIcon,
        bottomIndicatorSource: .volume,
        bottomIndicatorMetric: .cpuUsage,
        wifiBottomIndicatorStyle: .dots,
        batteryBottomIndicatorStyle: .dots,
        metricBottomIndicatorStyle: .arc,
        volumeDisplayStyle: .dots,
        bluetoothVolumeColor: .automatic
    )

    /// Clamps the only free-form numbers in this value type: the two battery
    /// thresholds are percentages. Deliberately does no business reasoning —
    /// combos such as "critical above full" are the editor's and renderer's
    /// concern, not the stored shape's.
    func validated() -> Self {
        var copy = self
        copy.batteryCriticalThreshold = Self.clampedPercentage(batteryCriticalThreshold)
        copy.batteryFullThreshold = Self.clampedPercentage(batteryFullThreshold)
        // Ranges mirror `SettingsStore`'s constants; that type is main-actor
        // isolated, so the literals live here and are pinned by tests.
        copy.appearance = appearance?.validated()
        return copy
    }

    private static func clampedPercentage(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(100, max(0, value))
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

extension IconLayerFields {
    /// Snapshots the main icon's current configuration. `SettingsStore` is main
    /// actor isolated, so this read is too; a ring instance's own fields are a
    /// plain value type and stay nonisolated.
    @MainActor
    init(settings store: SettingsStore) {
        self.init(
            appearance: .current(store),
            outerRingContent: store.outerRingContent,
            airPodsRingUsesDualRing: store.airPodsRingUsesDualRing,
            showsAirPodsTopSymbolInRing: store.showsAirPodsTopSymbolInRing,
            airPodsRingFallback: store.airPodsRingFallback,
            airPodsLeftArcColor: store.airPodsLeftArcColor,
            airPodsRightArcColor: store.airPodsRightArcColor,
            airPodsSingleArcColor: store.airPodsSingleArcColor,
            hardwareRingConfiguration: store.hardwareRingConfiguration,
            batteryOnBatteryMarker: store.batteryOnBatteryMarker,
            batteryChargingMarker: store.batteryChargingMarker,
            batteryConnectedMarker: store.batteryConnectedMarker,
            batteryNoBatteryMarker: store.batteryNoBatteryMarker,
            batterySplitGapProgress: store.batterySplitGapProgress,
            usesBatteryStatusColors: store.usesBatteryStatusColors,
            batteryCriticalThreshold: store.batteryCriticalThreshold,
            batteryFullThreshold: store.batteryFullThreshold,
            batteryStatusColors: store.batteryStatusColors,
            monochromeChargingRing: store.monochromeChargingRing,
            connectionCenterSource: store.connectionCenterSource,
            centerMetric: store.connectionCenterMetric,
            centerCustomIcon: store.connectionCenterCustomIcon,
            showsWiFiIconForEthernet: store.showsWiFiIconForEthernet,
            showsWiFiIconForHotspot: store.showsWiFiIconForHotspot,
            showsWiFiIconForTemporaryConnection: store.showsWiFiIconForTemporaryConnection,
            showsWiFiIconForInternetSharing: store.showsWiFiIconForInternetSharing,
            prioritizesNetworkErrors: store.prioritizesNetworkErrors,
            bluetoothAudioIconChoice: store.bluetoothAudioIconChoice,
            inputSourceMarkerStyle: store.inputSourceMarkerStyle,
            inputSourceCaseDisplay: store.inputSourceCaseDisplay,
            bottomIndicatorSource: store.bottomIndicatorSource,
            bottomIndicatorMetric: store.bottomIndicatorMetric,
            wifiBottomIndicatorStyle: store.wifiBottomIndicatorStyle,
            batteryBottomIndicatorStyle: store.batteryBottomIndicatorStyle,
            metricBottomIndicatorStyle: store.metricBottomIndicatorStyle,
            volumeDisplayStyle: store.volumeDisplayStyle,
            bluetoothVolumeColor: store.bluetoothVolumeColor
        )
    }
}

// MARK: - Codable support

// The layer fields include value types that predate this payload and are not
// codable on their own: the flat settings store persists them as raw strings or
// through a settings-shaped wrapper. The instance blob reuses those exact
// textual shapes so a stored ring stays hand-parseable and reads the same way as
// the global preference it came from.

extension OuterRingContent: Codable {}

extension ConnectionCenterSource: Codable {}

extension BluetoothAudioIconChoice: Codable {}

extension BottomIndicatorMetric: Codable {}

extension BluetoothIconColorSelection: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storageValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

extension BluetoothVolumeColorSelection: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(storageValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

extension BatteryStatusColors: Codable {
    init(from decoder: Decoder) throws {
        self = try BatteryStatusColorsConfiguration(from: decoder).colors
    }

    func encode(to encoder: Encoder) throws {
        try BatteryStatusColorsConfiguration(self).encode(to: encoder)
    }
}
