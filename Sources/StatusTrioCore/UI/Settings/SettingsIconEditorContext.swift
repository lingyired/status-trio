import Combine
import SwiftUI

/// The main icon's editor context: a thin forwarding facade over
/// `SettingsStore`, so writing through the editor keeps persisting and keeps the
/// live menu-bar icon, Dock icon and every other settings surface in sync.
/// Nothing is duplicated here.
@MainActor
final class SettingsIconEditorContext: IconEditorContext {
    private let store: SettingsStore
    private var storeObservation: AnyCancellable?

    /// SwiftUI needs the `objectWillChange` that `ObservableObject` synthesises
    /// from a `@Published` property; under Swift 6 isolation a hand-written
    /// publisher member cannot satisfy the nonisolated conformance requirement.
    /// Every store change bumps this, which is exactly the invalidation the
    /// editor pages need after a write made anywhere else.
    @Published private var storeChangeEpoch = 0

    init(store: SettingsStore) {
        self.store = store
        storeObservation = store.objectWillChange.sink { [weak self] _ in
            self?.storeChangeEpoch &+= 1
        }
    }

    var fields: IconLayerFields { IconLayerFields(settings: store) }
    var showsSharedAppearanceControls: Bool { true }

    // MARK: - Outer ring

    var outerRingContent: OuterRingContent {
        get { store.outerRingContent }
        set { store.outerRingContent = newValue }
    }

    var airPodsRingUsesDualRing: Bool {
        get { store.airPodsRingUsesDualRing }
        set { store.airPodsRingUsesDualRing = newValue }
    }

    var showsAirPodsTopSymbolInRing: Bool {
        get { store.showsAirPodsTopSymbolInRing }
        set { store.showsAirPodsTopSymbolInRing = newValue }
    }

    var airPodsRingFallback: AirPodsRingFallback {
        get { store.airPodsRingFallback }
        set { store.airPodsRingFallback = newValue }
    }

    var airPodsLeftArcColor: BluetoothIconColorSelection {
        get { store.airPodsLeftArcColor }
        set { store.airPodsLeftArcColor = newValue }
    }

    var airPodsRightArcColor: BluetoothIconColorSelection {
        get { store.airPodsRightArcColor }
        set { store.airPodsRightArcColor = newValue }
    }

    var airPodsSingleArcColor: BluetoothIconColorSelection {
        get { store.airPodsSingleArcColor }
        set { store.airPodsSingleArcColor = newValue }
    }

    var hardwareRingConfiguration: HardwareRingConfiguration {
        get { store.hardwareRingConfiguration }
        set { store.hardwareRingConfiguration = newValue }
    }

    // MARK: - Battery arc

    var batteryOnBatteryMarker: BatteryTopMarker {
        get { store.batteryOnBatteryMarker }
        set { store.batteryOnBatteryMarker = newValue }
    }

    var batteryChargingMarker: BatteryTopMarker {
        get { store.batteryChargingMarker }
        set { store.batteryChargingMarker = newValue }
    }

    var batteryConnectedMarker: BatteryTopMarker {
        get { store.batteryConnectedMarker }
        set { store.batteryConnectedMarker = newValue }
    }

    var batteryNoBatteryMarker: BatteryTopMarker {
        get { store.batteryNoBatteryMarker }
        set { store.batteryNoBatteryMarker = newValue }
    }

    var batterySplitGapProgress: Bool {
        get { store.batterySplitGapProgress }
        set { store.batterySplitGapProgress = newValue }
    }

    var usesBatteryStatusColors: Bool {
        get { store.usesBatteryStatusColors }
        set { store.usesBatteryStatusColors = newValue }
    }

    var batteryCriticalThreshold: Double {
        get { store.batteryCriticalThreshold }
        set { store.batteryCriticalThreshold = newValue }
    }

    var batteryFullThreshold: Double {
        get { store.batteryFullThreshold }
        set { store.batteryFullThreshold = newValue }
    }

    var batteryStatusColors: BatteryStatusColors {
        get { store.batteryStatusColors }
        set { store.batteryStatusColors = newValue }
    }

    var monochromeChargingRing: Bool? {
        get { store.monochromeChargingRing }
        set { store.monochromeChargingRing = newValue }
    }

    // MARK: - Appearance

    var iconSize: Double {
        get { store.iconSize }
        set { store.setIconSizeFromSlider(newValue) }
    }

    var ringShape: IconRingShape {
        get { store.ringShape }
        set { store.ringShape = newValue }
    }

    var ringStrokeStyle: RingStrokeStyle {
        get { store.ringStrokeStyle }
        set { store.ringStrokeStyle = newValue }
    }

    var batterySymbolScale: Double {
        get { store.batterySymbolScale }
        set { store.setBatterySymbolScaleFromSlider(newValue) }
    }

    var wifiSymbolScale: Double {
        get { store.wifiSymbolScale }
        set { store.setWiFiSymbolScaleFromSlider(newValue) }
    }

    // MARK: - Middle icon

    var connectionCenterSource: ConnectionCenterSource {
        get { store.connectionCenterSource }
        set { store.connectionCenterSource = newValue }
    }

    var centerMetric: HardwareMonitorMetric {
        get { store.connectionCenterMetric }
        set { store.connectionCenterMetric = newValue }
    }

    var centerCustomIcon: MenuBarIconSpec? {
        get { store.connectionCenterCustomIcon }
        set { store.connectionCenterCustomIcon = newValue }
    }

    var showsWiFiIconForEthernet: Bool {
        get { store.showsWiFiIconForEthernet }
        set { store.showsWiFiIconForEthernet = newValue }
    }

    var showsWiFiIconForHotspot: Bool {
        get { store.showsWiFiIconForHotspot }
        set { store.showsWiFiIconForHotspot = newValue }
    }

    var showsWiFiIconForTemporaryConnection: Bool {
        get { store.showsWiFiIconForTemporaryConnection }
        set { store.showsWiFiIconForTemporaryConnection = newValue }
    }

    var showsWiFiIconForInternetSharing: Bool {
        get { store.showsWiFiIconForInternetSharing }
        set { store.showsWiFiIconForInternetSharing = newValue }
    }

    var prioritizesNetworkErrors: Bool {
        get { store.prioritizesNetworkErrors }
        set { store.prioritizesNetworkErrors = newValue }
    }

    var bluetoothAudioIconChoice: BluetoothAudioIconChoice {
        get { store.bluetoothAudioIconChoice }
        set { store.bluetoothAudioIconChoice = newValue }
    }

    var inputSourceMarkerStyle: InputSourceMarkerStyle {
        get { store.inputSourceMarkerStyle }
        set { store.inputSourceMarkerStyle = newValue }
    }

    var inputSourceCaseDisplay: InputSourceCaseDisplay {
        get { store.inputSourceCaseDisplay }
        set { store.inputSourceCaseDisplay = newValue }
    }

    // MARK: - Bottom indicator

    var bottomIndicatorSource: BottomIndicatorSource {
        get { store.bottomIndicatorSource }
        set { store.bottomIndicatorSource = newValue }
    }

    var bottomIndicatorMetric: BottomIndicatorMetric {
        get { store.bottomIndicatorMetric }
        set { store.bottomIndicatorMetric = newValue }
    }

    var wifiBottomIndicatorStyle: VolumeDisplayStyle {
        get { store.wifiBottomIndicatorStyle }
        set { store.wifiBottomIndicatorStyle = newValue }
    }

    var batteryBottomIndicatorStyle: VolumeDisplayStyle {
        get { store.batteryBottomIndicatorStyle }
        set { store.batteryBottomIndicatorStyle = newValue }
    }

    var metricBottomIndicatorStyle: VolumeDisplayStyle {
        get { store.metricBottomIndicatorStyle }
        set { store.metricBottomIndicatorStyle = newValue }
    }

    var volumeDisplayStyle: VolumeDisplayStyle {
        get { store.volumeDisplayStyle }
        set { store.volumeDisplayStyle = newValue }
    }

    var bluetoothVolumeColor: BluetoothVolumeColorSelection {
        get { store.bluetoothVolumeColor }
        set { store.bluetoothVolumeColor = newValue }
    }
}

