import Combine
import Foundation
import SwiftUI

/// What one icon editor edits: the three layers of the main menu-bar icon, or of
/// one ring instance.
///
/// The members mirror `SettingsStore`'s names so the three editor pages can be
/// migrated from `store.` to `context.` mechanically. Only the three layers are
/// in scope here. Appearance shared by every icon surface stays on the store
/// (`iconSize`, `ringStrokeStyle`, `batterySymbolScale` / `wifiSymbolScale`),
/// as do the Dock appearance, plugin bindings, device identities, hardware
/// monitoring capability switches and the charging-effect switches: an instance
/// carries no copy of them.
///
/// `fields` is the whole edited object as one snapshot, for row summaries and
/// previews; it is not a second source of truth.
@MainActor
protocol IconEditorContext: ObservableObject {
    /// The edited icon as one immutable snapshot (list summaries and previews).
    var fields: IconLayerFields { get }

    /// Whether the pages should render the appearance controls that every icon
    /// surface shares (symbol size, stroke scale, charging effect). The main
    /// icon shows them; an instance does not own those values.
    var showsSharedAppearanceControls: Bool { get }

    // MARK: - Outer ring

    var outerRingContent: OuterRingContent { get set }
    var airPodsRingUsesDualRing: Bool { get set }
    var showsAirPodsTopSymbolInRing: Bool { get set }
    var airPodsRingFallback: AirPodsRingFallback { get set }
    var airPodsLeftArcColor: BluetoothIconColorSelection { get set }
    var airPodsRightArcColor: BluetoothIconColorSelection { get set }
    var airPodsSingleArcColor: BluetoothIconColorSelection { get set }
    var hardwareRingConfiguration: HardwareRingConfiguration { get set }

    // MARK: - Battery arc

    var batteryOnBatteryMarker: BatteryTopMarker { get set }
    var batteryChargingMarker: BatteryTopMarker { get set }
    var batteryConnectedMarker: BatteryTopMarker { get set }
    var batteryNoBatteryMarker: BatteryTopMarker { get set }
    var batterySplitGapProgress: Bool { get set }
    var usesBatteryStatusColors: Bool { get set }
    var batteryCriticalThreshold: Double { get set }
    var batteryFullThreshold: Double { get set }
    var batteryStatusColors: BatteryStatusColors { get set }
    var monochromeChargingRing: Bool? { get set }

    // MARK: - Appearance

    var iconSize: Double { get set }
    var ringStrokeStyle: RingStrokeStyle { get set }
    var batterySymbolScale: Double { get set }
    var wifiSymbolScale: Double { get set }

    // MARK: - Middle icon

    var connectionCenterSource: ConnectionCenterSource { get set }
    var showsWiFiIconForEthernet: Bool { get set }
    var showsWiFiIconForHotspot: Bool { get set }
    var showsWiFiIconForTemporaryConnection: Bool { get set }
    var showsWiFiIconForInternetSharing: Bool { get set }
    var prioritizesNetworkErrors: Bool { get set }
    var bluetoothAudioIconChoice: BluetoothAudioIconChoice { get set }
    var inputSourceMarkerStyle: InputSourceMarkerStyle { get set }

    // MARK: - Bottom indicator

    var bottomIndicatorSource: BottomIndicatorSource { get set }
    var bottomIndicatorMetric: BottomIndicatorMetric { get set }
    var wifiBottomIndicatorStyle: VolumeDisplayStyle { get set }
    var batteryBottomIndicatorStyle: VolumeDisplayStyle { get set }
    var metricBottomIndicatorStyle: VolumeDisplayStyle { get set }
    var volumeDisplayStyle: VolumeDisplayStyle { get set }
    var bluetoothVolumeColor: BluetoothVolumeColorSelection { get set }
}

/// Derivations the editor pages read: they depend only on layered fields, so
/// they resolve against whatever the page edits instead of the store.
///
/// Each one forwards to the single implementation that already owns the rule —
/// the store's or a static shared by the store — so an instance editor and the
/// main icon cannot drift into two answers.
extension IconEditorContext {
    /// The dot/arc style one bottom source draws with.
    func bottomIndicatorStyle(for source: BottomIndicatorSource) -> VolumeDisplayStyle {
        SettingsStore.iconBottomIndicatorStyle(
            for: source,
            volume: volumeDisplayStyle,
            wifi: wifiBottomIndicatorStyle,
            battery: batteryBottomIndicatorStyle,
            metric: metricBottomIndicatorStyle
        )
    }

    /// The dot/arc style the selected bottom source draws with.
    var effectiveBottomIndicatorStyle: VolumeDisplayStyle {
        bottomIndicatorStyle(for: bottomIndicatorSource)
    }

    /// Whether any per-power-state top marker is visible, so the shared
    /// top-marker size row has something to size.
    var isBatterySymbolSizeEnabled: Bool {
        SettingsStore.batterySymbolSizeIsEnabled(
            onBattery: batteryOnBatteryMarker,
            charging: batteryChargingMarker,
            connected: batteryConnectedMarker,
            noBattery: batteryNoBatteryMarker
        )
    }
}

/// The concrete type the editor pages take instead of `any IconEditorContext`.
///
/// SwiftUI cannot observe a protocol existential (`@ObservedObject` needs a
/// concrete `ObservableObject`), and genericising every page over the context
/// type would spread that cost through the whole page tree. The box holds the
/// existential and republishes the wrapped context's `objectWillChange`, so a
/// page re-reads the snapshot after an edit made through any of its bindings.
///
/// It also carries the one entry point the owner uses when the edited instance
/// changed underneath the page — an external write, a normalization after a
/// settings import, or an import undo — see `refresh(_:)`.
@MainActor
final class IconEditorContextBox: ObservableObject {
    private(set) var context: any IconEditorContext
    private var contextObservation: AnyCancellable?

    /// See `SettingsIconEditorContext.storeChangeEpoch`: a hand-written
    /// `objectWillChange` cannot satisfy the nonisolated conformance under
    /// Swift 6 isolation, so a `@Published` counter does the invalidating.
    @Published private var changeEpoch = 0

    init(_ context: any IconEditorContext) {
        self.context = context
        observeContext(context)
    }

    /// Replaces the edited context with a freshly built one — the instance
    /// owner calls this after an external write, a normalization or an import
    /// undo re-synced the instance. Nothing is written back through the old
    /// context: the page simply reads the new snapshot from now on.
    func refresh(_ context: any IconEditorContext) {
        self.context = context
        observeContext(context)
        changeEpoch &+= 1
    }

    /// Forces the pages reading through this box to re-read the snapshot even
    /// when the wrapped context object itself did not change.
    func invalidate() {
        changeEpoch &+= 1
    }

    /// Opened into a concrete type: an existential's `objectWillChange` cannot
    /// name the concrete publisher the box subscribes to.
    private func observeContext<Context: IconEditorContext>(_ context: Context) {
        contextObservation = context.objectWillChange.sink { [weak self] _ in
            self?.changeEpoch &+= 1
        }
    }
}

/// A SwiftUI binding to one layered field of the icon this box edits.
///
/// The members are protocol requirements rather than stored properties, so a
/// key-path helper cannot express them; the read and write closures are the
/// mechanical replacement for `$store.field`.
extension IconEditorContextBox {
    /// Reads the box's current context on each access, so a binding kept across
    /// a `refresh(_:)` follows the rebuilt context instead of the stale one.
    func binding<Value>(
        get read: @escaping (any IconEditorContext) -> Value,
        write: @escaping (any IconEditorContext, Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { [self] in read(context) },
            set: { [self] in write(context, $0) }
        )
    }
}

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
