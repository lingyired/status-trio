import Combine
import Foundation
import SwiftUI

/// What one icon editor edits: the three layers of the main menu-bar icon, or of
/// one ring instance.
///
/// The members mirror `SettingsStore`'s names so the three editor pages can be
/// migrated from `store.` to `context.` mechanically. It covers the three layers
/// plus the four appearance controls; the Dock appearance, plugin bindings,
/// device identities, hardware monitoring capability switches and the
/// charging-effect switches never live here.
///
/// `fields` is the whole edited object as one snapshot, for row summaries and
/// previews; it is not a second source of truth. Appearance (size, ring stroke
/// and both symbol scales) is per icon as well, so the editor edits those here;
/// only the Dock appearance, plugin bindings, device identities, metric colours
/// and the charging-effect switches stay global.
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
    var ringShape: IconRingShape { get set }
    var ringStrokeStyle: RingStrokeStyle { get set }
    var batterySymbolScale: Double { get set }
    var wifiSymbolScale: Double { get set }

    // MARK: - Middle icon

    var connectionCenterSource: ConnectionCenterSource { get set }
    var centerMetric: HardwareMonitorMetric { get set }
    var centerCustomIcon: MenuBarIconSpec? { get set }
    var showsWiFiIconForEthernet: Bool { get set }
    var showsWiFiIconForHotspot: Bool { get set }
    var showsWiFiIconForTemporaryConnection: Bool { get set }
    var showsWiFiIconForInternetSharing: Bool { get set }
    var prioritizesNetworkErrors: Bool { get set }
    var bluetoothAudioIconChoice: BluetoothAudioIconChoice { get set }
    var inputSourceMarkerStyle: InputSourceMarkerStyle { get set }
    var inputSourceCaseDisplay: InputSourceCaseDisplay { get set }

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

