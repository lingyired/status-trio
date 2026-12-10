import SwiftUI

/// Values an instance editor shows for appearance fields the instance has not
/// materialized yet.
///
/// A `nil` field means "keep the main icon's value"; the editor needs a
/// concrete number to draw a slider, so it captures the main icon's values when
/// the instance is selected. Editing one of them materializes that field in the
/// instance from then on.
struct IconAppearanceFallbacks: Equatable, Sendable {
    var iconSize: Double = 24
    var ringStrokeStyle: RingStrokeStyle = .regular
    var batterySymbolScale: Double = 1
    var wifiSymbolScale: Double = 1.6

    @MainActor
    static func current(_ store: SettingsStore) -> Self {
        Self(
            iconSize: store.iconSize,
            ringStrokeStyle: store.ringStrokeStyle,
            batterySymbolScale: store.batterySymbolScale,
            wifiSymbolScale: store.wifiSymbolScale
        )
    }
}

/// One ring instance's editor context: the fields live in memory and every
/// write reports the new snapshot to the owner, which persists it through
/// `SettingsStore.updateMenuBarInstance(_:)`. This type deliberately never
/// touches the store itself, so the instance editor cannot fire the main icon's
/// setters or the shared appearance.
@MainActor
final class InstanceIconEditorContext: IconEditorContext {
    @Published private var current: IconLayerFields
    private let fallbacks: IconAppearanceFallbacks
    private let onChange: (IconLayerFields) -> Void

    init(
        initial: IconLayerFields,
        fallbacks: IconAppearanceFallbacks = IconAppearanceFallbacks(),
        onChange: @escaping (IconLayerFields) -> Void
    ) {
        current = initial
        self.fallbacks = fallbacks
        self.onChange = onChange
    }

    var fields: IconLayerFields { current }
    var showsSharedAppearanceControls: Bool { false }

    /// Copies, applies the edit, and only then writes and reports. Writing the
    /// unchanged value does nothing, so a binding that re-sets the same value
    /// does not persist a redundant instance update.
    private func update(_ mutate: (inout IconLayerFields) -> Void) {
        var next = current
        mutate(&next)
        guard next != current else { return }
        current = next
        onChange(current)
    }

    // MARK: - Appearance

    var iconSize: Double {
        get { current.iconSize ?? fallbacks.iconSize }
        set { update { $0.iconSize = newValue } }
    }

    var ringStrokeStyle: RingStrokeStyle {
        get { current.ringStrokeStyle ?? fallbacks.ringStrokeStyle }
        set { update { $0.ringStrokeStyle = newValue } }
    }

    var batterySymbolScale: Double {
        get { current.batterySymbolScale ?? fallbacks.batterySymbolScale }
        set { update { $0.batterySymbolScale = newValue } }
    }

    var wifiSymbolScale: Double {
        get { current.wifiSymbolScale ?? fallbacks.wifiSymbolScale }
        set { update { $0.wifiSymbolScale = newValue } }
    }

    // MARK: - Outer ring

    var outerRingContent: OuterRingContent {
        get { current.outerRingContent }
        set { update { $0.outerRingContent = newValue } }
    }

    var airPodsRingUsesDualRing: Bool {
        get { current.airPodsRingUsesDualRing }
        set { update { $0.airPodsRingUsesDualRing = newValue } }
    }

    var showsAirPodsTopSymbolInRing: Bool {
        get { current.showsAirPodsTopSymbolInRing }
        set { update { $0.showsAirPodsTopSymbolInRing = newValue } }
    }

    var airPodsRingFallback: AirPodsRingFallback {
        get { current.airPodsRingFallback }
        set { update { $0.airPodsRingFallback = newValue } }
    }

    var airPodsLeftArcColor: BluetoothIconColorSelection {
        get { current.airPodsLeftArcColor }
        set { update { $0.airPodsLeftArcColor = newValue } }
    }

    var airPodsRightArcColor: BluetoothIconColorSelection {
        get { current.airPodsRightArcColor }
        set { update { $0.airPodsRightArcColor = newValue } }
    }

    var airPodsSingleArcColor: BluetoothIconColorSelection {
        get { current.airPodsSingleArcColor }
        set { update { $0.airPodsSingleArcColor = newValue } }
    }

    var hardwareRingConfiguration: HardwareRingConfiguration {
        get { current.hardwareRingConfiguration }
        set { update { $0.hardwareRingConfiguration = newValue } }
    }

    // MARK: - Battery arc

    var batteryOnBatteryMarker: BatteryTopMarker {
        get { current.batteryOnBatteryMarker }
        set { update { $0.batteryOnBatteryMarker = newValue } }
    }

    var batteryChargingMarker: BatteryTopMarker {
        get { current.batteryChargingMarker }
        set { update { $0.batteryChargingMarker = newValue } }
    }

    var batteryConnectedMarker: BatteryTopMarker {
        get { current.batteryConnectedMarker }
        set { update { $0.batteryConnectedMarker = newValue } }
    }

    var batteryNoBatteryMarker: BatteryTopMarker {
        get { current.batteryNoBatteryMarker }
        set { update { $0.batteryNoBatteryMarker = newValue } }
    }

    var batterySplitGapProgress: Bool {
        get { current.batterySplitGapProgress }
        set { update { $0.batterySplitGapProgress = newValue } }
    }

    var usesBatteryStatusColors: Bool {
        get { current.usesBatteryStatusColors }
        set { update { $0.usesBatteryStatusColors = newValue } }
    }

    var batteryCriticalThreshold: Double {
        get { current.batteryCriticalThreshold }
        set { update { $0.batteryCriticalThreshold = newValue } }
    }

    var batteryFullThreshold: Double {
        get { current.batteryFullThreshold }
        set { update { $0.batteryFullThreshold = newValue } }
    }

    var batteryStatusColors: BatteryStatusColors {
        get { current.batteryStatusColors }
        set { update { $0.batteryStatusColors = newValue } }
    }

    var monochromeChargingRing: Bool? {
        get { current.monochromeChargingRing }
        set { update { $0.monochromeChargingRing = newValue } }
    }

    // MARK: - Middle icon

    var connectionCenterSource: ConnectionCenterSource {
        get { current.connectionCenterSource }
        set { update { $0.connectionCenterSource = newValue } }
    }

    var showsWiFiIconForEthernet: Bool {
        get { current.showsWiFiIconForEthernet }
        set { update { $0.showsWiFiIconForEthernet = newValue } }
    }

    var showsWiFiIconForHotspot: Bool {
        get { current.showsWiFiIconForHotspot }
        set { update { $0.showsWiFiIconForHotspot = newValue } }
    }

    var showsWiFiIconForTemporaryConnection: Bool {
        get { current.showsWiFiIconForTemporaryConnection }
        set { update { $0.showsWiFiIconForTemporaryConnection = newValue } }
    }

    var showsWiFiIconForInternetSharing: Bool {
        get { current.showsWiFiIconForInternetSharing }
        set { update { $0.showsWiFiIconForInternetSharing = newValue } }
    }

    var prioritizesNetworkErrors: Bool {
        get { current.prioritizesNetworkErrors }
        set { update { $0.prioritizesNetworkErrors = newValue } }
    }

    var bluetoothAudioIconChoice: BluetoothAudioIconChoice {
        get { current.bluetoothAudioIconChoice }
        set { update { $0.bluetoothAudioIconChoice = newValue } }
    }

    var inputSourceMarkerStyle: InputSourceMarkerStyle {
        get { current.inputSourceMarkerStyle }
        set { update { $0.inputSourceMarkerStyle = newValue } }
    }

    // MARK: - Bottom indicator

    var bottomIndicatorSource: BottomIndicatorSource {
        get { current.bottomIndicatorSource }
        set { update { $0.bottomIndicatorSource = newValue } }
    }

    var bottomIndicatorMetric: BottomIndicatorMetric {
        get { current.bottomIndicatorMetric }
        set { update { $0.bottomIndicatorMetric = newValue } }
    }

    var wifiBottomIndicatorStyle: VolumeDisplayStyle {
        get { current.wifiBottomIndicatorStyle }
        set { update { $0.wifiBottomIndicatorStyle = newValue } }
    }

    var batteryBottomIndicatorStyle: VolumeDisplayStyle {
        get { current.batteryBottomIndicatorStyle }
        set { update { $0.batteryBottomIndicatorStyle = newValue } }
    }

    var metricBottomIndicatorStyle: VolumeDisplayStyle {
        get { current.metricBottomIndicatorStyle }
        set { update { $0.metricBottomIndicatorStyle = newValue } }
    }

    var volumeDisplayStyle: VolumeDisplayStyle {
        get { current.volumeDisplayStyle }
        set { update { $0.volumeDisplayStyle = newValue } }
    }

    var bluetoothVolumeColor: BluetoothVolumeColorSelection {
        get { current.bluetoothVolumeColor }
        set { update { $0.bluetoothVolumeColor = newValue } }
    }

    /// Replaces the snapshot after the instance changed outside this editor —
    /// an external write, a normalization, or an import undo. This is not an
    /// edit, so `onChange` is not called: the owner must not be asked to
    /// persist the value it just wrote.
    func refresh(_ fields: IconLayerFields) {
        guard fields != current else { return }
        current = fields
    }
}
