import SwiftUI

/// One ring instance's editor context: the fields live in memory and every
/// write reports the new snapshot to the owner, which persists it through
/// `SettingsStore.updateMenuBarInstance(_:)`. This type deliberately never
/// touches the store itself, so the instance editor cannot fire the main icon's
/// setters or the shared appearance.
@MainActor
final class InstanceIconEditorContext: IconEditorContext {
    @Published private var current: IconLayerFields
    private let fallbackAppearance: IconAppearanceFields
    private let fallbackCenterMetric: HardwareMonitorMetric
    private let fallbackCenterCustomIcon: MenuBarIconSpec?
    private let fallbackInputSourceCaseDisplay: InputSourceCaseDisplay
    private let onChange: (IconLayerFields) -> Void

    init(
        initial: IconLayerFields,
        fallbackAppearance: IconAppearanceFields = .defaults,
        fallbackCenterMetric: HardwareMonitorMetric = .cpuUsage,
        fallbackCenterCustomIcon: MenuBarIconSpec? = nil,
        fallbackInputSourceCaseDisplay: InputSourceCaseDisplay = .follow,
        onChange: @escaping (IconLayerFields) -> Void
    ) {
        current = initial
        self.fallbackAppearance = fallbackAppearance
        self.fallbackCenterMetric = fallbackCenterMetric
        self.fallbackCenterCustomIcon = fallbackCenterCustomIcon
        self.fallbackInputSourceCaseDisplay = fallbackInputSourceCaseDisplay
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

    private var resolvedAppearance: IconAppearanceFields {
        current.appearance ?? fallbackAppearance
    }

    var iconSize: Double {
        get { resolvedAppearance.iconSize }
        set { updateAppearance { $0.iconSize = newValue } }
    }

    var ringShape: IconRingShape {
        get { resolvedAppearance.ringShape ?? fallbackAppearance.ringShape ?? .circle }
        set { updateAppearance { $0.ringShape = newValue } }
    }

    var ringStrokeStyle: RingStrokeStyle {
        get { resolvedAppearance.ringStrokeStyle }
        set { updateAppearance { $0.ringStrokeStyle = newValue } }
    }

    var batterySymbolScale: Double {
        get { resolvedAppearance.batterySymbolScale }
        set { updateAppearance { $0.batterySymbolScale = newValue } }
    }

    var wifiSymbolScale: Double {
        get { resolvedAppearance.wifiSymbolScale }
        set { updateAppearance { $0.wifiSymbolScale = newValue } }
    }

    /// Editing one appearance control materializes the whole per-icon look, so
    /// later main-icon changes stop flowing into this instance.
    private func updateAppearance(_ mutate: (inout IconAppearanceFields) -> Void) {
        update { fields in
            var look = fields.appearance ?? fallbackAppearance
            mutate(&look)
            fields.appearance = look.validated()
        }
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

    var centerMetric: HardwareMonitorMetric {
        get { current.centerMetric ?? fallbackCenterMetric }
        set { update { $0.centerMetric = newValue } }
    }

    var centerCustomIcon: MenuBarIconSpec? {
        get { current.centerCustomIcon ?? fallbackCenterCustomIcon }
        set { update { $0.centerCustomIcon = newValue } }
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

    var inputSourceCaseDisplay: InputSourceCaseDisplay {
        get { current.inputSourceCaseDisplay ?? fallbackInputSourceCaseDisplay }
        set { update { $0.inputSourceCaseDisplay = newValue } }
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
