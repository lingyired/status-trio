import AppKit
import SwiftUI

/// One ring instance the App Icon page wants in the preview strip.
///
/// The card keeps the instance's layers rather than a prebuilt scene: the card
/// is what observes the live status, so it resolves each scene at draw time and
/// the strip stays in step with the same data subscription as the main icon.
struct IconPreviewInstance: Identifiable, Equatable {
    let id: UUID
    let name: String
    let fields: IconLayerFields
    let isEnabled: Bool
}

/// One thumbnail of the App Icon page's menu-bar preview strip.
struct IconPreviewItem: Identifiable {
    /// The synthesized main-icon row is not a `MenuBarInstance`, so it keeps a
    /// fixed identity in the strip. Real instance ids are random UUIDs and can
    /// never collide with it.
    static let mainIconID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    let id: UUID
    let scene: IconSceneState
    let isSelected: Bool
    let isEnabled: Bool
    /// The instance name (or "Main Icon"), shown as the hover tooltip.
    let name: String
}

/// One frame of the charging preview.
///
/// Playing the effect replaces the bar's status with a synthetic charging
/// snapshot, and the strip's main thumbnail has to resolve from that same
/// snapshot: without it the main scene has no charging ring, so the renderer
/// ignores the phase and the preview shows a still icon.
struct ChargingEffectPreviewFrame: Equatable {
    let status: MenuBarStatus
    let phase: ChargingEffectPhase?
    /// The snapshot the strip's main thumbnail resolves from: the bar's live
    /// snapshot, or the synthetic charging one once the effect animates.
    let mainSnapshot: StatusSnapshot
}

/// Everything the preview strip's scenes depend on, except the charging phase.
///
/// Same shape as `MenuBarInstancesRuntime.RingSceneDataKey`: the instance
/// layers, the live inputs and a settings revision. The phase ticks 20 times a
/// second while a charging icon animates; a phase frame must re-rasterise the
/// main icon without re-resolving a scene for every instance.
struct IconPreviewSceneDataKey: Equatable {
    var store: ObjectIdentifier
    var instances: [IconPreviewInstance]
    var liveInputs: IconInstanceLiveInputs
    /// The snapshot the main thumbnail resolves from: the bar's live one, or
    /// the synthetic charging one while the effect plays. It is constant across
    /// the playback's phase frames, so the phase itself never reaches this key.
    var mainSnapshot: StatusSnapshot
    var settingsRevision: Int
    var isHighPowerMode: Bool
    var inputSource: InputSourceDescriptor?
}

/// Resolves the preview strip's scenes once per data key.
///
/// The card owns one cache for its lifetime. A matching key reuses every
/// scene, so repeated body evaluations of the same data — or the charging
/// animation's phase frames — pay for at most one main-icon scene plus one
/// scene per instance.
///
/// Every build uses a fresh `HardwareRingStatusTracker`: this is a one-frame
/// preview, not a rendered surface that escalates over samples, so the tracker
/// is deliberately one-shot and hardware thresholds never leave `.normal` here.
/// The list thumbnails use the same one-frame rule.
@MainActor
final class IconPreviewSceneCache {
    /// Test-visible: how many main/instance scenes this cache has resolved.
    /// Data-key hits and selection changes must not increment it.
    private(set) var sceneBuilds = 0

    private var cachedKey: IconPreviewSceneDataKey?
    private var mainScene: IconSceneState?
    private var ringScenes: [UUID: IconSceneState] = [:]

    func items(
        key: IconPreviewSceneDataKey,
        selectedID: UUID,
        mainName: String,
        buildMainScene: () -> IconSceneState,
        buildRingScene: (IconPreviewInstance) -> IconSceneState
    ) -> [IconPreviewItem] {
        if cachedKey != key {
            mainScene = buildMainScene()
            var scenes: [UUID: IconSceneState] = [:]
            for instance in key.instances {
                scenes[instance.id] = buildRingScene(instance)
            }
            ringScenes = scenes
            cachedKey = key
            sceneBuilds += key.instances.count + 1
        }
        guard let mainScene else { return [] }

        var items: [IconPreviewItem] = [
            IconPreviewItem(
                id: IconPreviewItem.mainIconID,
                scene: mainScene,
                isSelected: selectedID == IconPreviewItem.mainIconID,
                isEnabled: true,
                name: mainName
            )
        ]
        for instance in key.instances {
            guard let scene = ringScenes[instance.id] else { continue }
            items.append(
                IconPreviewItem(
                    id: instance.id,
                    scene: scene,
                    isSelected: instance.id == selectedID,
                    isEnabled: instance.isEnabled,
                    name: instance.name
                )
            )
        }
        return items
    }
}

/// The row of menu-bar icons at the top of the App Icon page.
///
/// Every thumbnail is the real renderer's raster of that icon's scene. The
/// selected row owns an accent outline, a disabled instance fades without
/// leaving the row, and a raster that cannot be produced keeps a placeholder in
/// place instead of dropping the item and shifting every later icon.
struct IconPreviewStrip: View {
    /// Thumbnail edge in points, inside the plan's 24–28 pt band.
    static let defaultItemSize: CGFloat = 26
    /// Gap between thumbnails.
    static let spacing: CGFloat = 8
    /// A disabled instance stays visible, faded.
    static let disabledOpacity: Double = 0.4
    static let cornerRadius: CGFloat = 6

    let items: [IconPreviewItem]
    let isDarkBackground: Bool
    /// The live charging frame for the main icon. Ring instances draw their
    /// static scene, exactly like the list thumbnails.
    var phase: ChargingEffectPhase? = nil
    /// The layout test injects `0` to force a failed raster; production keeps
    /// `defaultItemSize`.
    var itemSize: CGFloat = IconPreviewStrip.defaultItemSize
    let onSelect: (UUID) -> Void

    /// The alpha a thumbnail draws with. A disabled instance fades but keeps
    /// its slot in the row.
    static func opacity(for item: IconPreviewItem) -> Double {
        item.isEnabled ? 1 : disabledOpacity
    }

    /// The item's one state anchor, or `nil` for a plain, enabled, unselected
    /// row. A failed raster wins over selection so each item keeps exactly one
    /// state anchor and the tests can classify them by prefix; the identity
    /// anchor (`appIcon.preview.item.<id>`) is always present.
    static func stateAnchor(for item: IconPreviewItem, hasRaster: Bool) -> String? {
        if !hasRaster {
            return "appIcon.preview.placeholder.\(item.id.uuidString)"
        }
        if item.isSelected {
            return "appIcon.preview.selected.\(item.id.uuidString)"
        }
        if !item.isEnabled {
            return "appIcon.preview.disabled.\(item.id.uuidString)"
        }
        return nil
    }

    /// A thumbnail's edge plus the 3 pt selection inset on both sides.
    private var rowHeight: CGFloat { itemSize + 6 }

    /// The height the overflow path reserves for a classic, always-visible
    /// scroller.
    ///
    /// A classic scroller takes real space out of a `ScrollView`'s content area,
    /// so a 32 pt row inside a 32 pt strip would clip the 26 pt thumbnails.
    /// Overlay scrollers float above the content and need no room, which is why
    /// only the non-overlay style reserves anything.
    static func scrollBarAllowance(for style: NSScroller.Style) -> CGFloat {
        style == .overlay ? 0 : NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }

    /// Total height of the overflow path: the thumbnail row plus whatever the
    /// scroller takes out of the scroll view's content area. The row keeps its
    /// full height either way, so the thumbnails are never squeezed.
    static func overflowHeight(itemSize: CGFloat, style: NSScroller.Style) -> CGFloat {
        itemSize + 6 + scrollBarAllowance(for: style)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
                .frame(height: rowHeight)
            scrollingRow
                .frame(
                    height: Self.overflowHeight(
                        itemSize: itemSize,
                        style: NSScroller.preferredScrollerStyle
                    )
                )
        }
    }

    @MainActor
    private var row: some View {
        let resolved = items.map { item in
            IconPreviewResolvedItem(
                item: item,
                image: renderedImage(for: item),
                itemSize: itemSize,
                onSelect: onSelect
            )
        }
        // SwiftUI measures ViewThatFits candidates on its DisplayLink layout
        // thread. A closure formed in a View body inherits that body's
        // MainActor isolation and traps when SwiftUI calls it there, so keep
        // this content closure nonisolated: all main-actor work (rasterising
        // through the shared cache) has already happened above.
        let content: @Sendable (IconPreviewResolvedItem) -> IconPreviewThumbnail = { item in
            IconPreviewStrip.thumbnail(for: item)
        }
        return HStack(spacing: Self.spacing) {
            ForEach(resolved, content: content)
        }
    }

    /// Builds the view for one already-resolved item without touching the
    /// cache or any main-actor state. SwiftUI may call the `ForEach` content
    /// closure while measuring `ViewThatFits` on its DisplayLink layout thread,
    /// so this step must stay nonisolated.
    nonisolated static func thumbnail(for resolved: IconPreviewResolvedItem) -> IconPreviewThumbnail {
        IconPreviewThumbnail(resolved: resolved)
    }

    /// The overflow path: a visible horizontal scroller and a scroll position
    /// that follows the selected thumbnail, so a 20-instance strip cannot hide
    /// the row the editor is showing.
    @MainActor
    private var scrollingRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                row
            }
            .scrollIndicators(.visible)
            .onAppear { scrollSelectedIntoView(proxy) }
            .onChange(of: selectedItemID) { _ in
                scrollSelectedIntoView(proxy)
            }
        }
    }

    private var selectedItemID: UUID? {
        items.first(where: \.isSelected)?.id
    }

    @MainActor
    private func scrollSelectedIntoView(_ proxy: ScrollViewProxy) {
        guard let selectedItemID else { return }
        proxy.scrollTo(selectedItemID, anchor: .center)
    }

    /// Resolves one thumbnail through the same bounded preview cache the single
    /// icon bar uses, so every item is one `StatusIconRenderer` raster.
    @MainActor
    private func renderedImage(for item: IconPreviewItem) -> NSImage? {
        guard itemSize.isFinite, itemSize > 0 else { return nil }
        return StatusIconPreviewCache.shared.image(
            scene: item.scene,
            size: itemSize,
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            appearance: NSAppearance(named: isDarkBackground ? .darkAqua : .aqua),
            phase: item.id == IconPreviewItem.mainIconID ? phase : nil
        )
    }
}

/// One strip item after its main-actor-only raster has been resolved.
///
/// `ForEach` builds `IconPreviewThumbnail` from this value on whatever thread
/// SwiftUI uses for layout, so it must not carry work that needs the cache or
/// the view's main-actor state. Its identity is a plain UUID; the raster and
/// callback stay inside the value, produced on the main actor and only read
/// back inside the thumbnail's `body`, which SwiftUI runs on the main actor.
struct IconPreviewResolvedItem: Identifiable, @unchecked Sendable {
    let item: IconPreviewItem
    let image: NSImage?
    let itemSize: CGFloat
    let onSelect: (UUID) -> Void

    var id: UUID { item.id }
}

struct IconPreviewThumbnail: View {
    let resolved: IconPreviewResolvedItem

    private var item: IconPreviewItem { resolved.item }

    var body: some View {
        Button {
            resolved.onSelect(item.id)
        } label: {
            ZStack {
                if let image = resolved.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: resolved.itemSize, height: resolved.itemSize)
                } else {
                    placeholder
                }
            }
            .frame(width: resolved.itemSize, height: resolved.itemSize)
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: IconPreviewStrip.cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .opacity(item.isSelected ? 1 : 0)
            )
            .contentShape(Rectangle())
            .opacity(IconPreviewStrip.opacity(for: item))
        }
        .buttonStyle(.plain)
        .help(item.name)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .settingsRowAnchor("appIcon.preview.item.\(item.id.uuidString)")
        .settingsRowAnchor(
            IconPreviewStrip.stateAnchor(for: item, hasRaster: resolved.image != nil)
        )
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(0.1))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
            Image(systemName: "questionmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

/// Live status icon preview shown at the top of the icon-related settings panes.
///
/// The card renders the real menu bar artwork through `StatusIconRenderer`, so
/// every option that feeds the icon — battery, connection, volume — updates it
/// immediately.
struct StatusIconPreviewCard: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var statusStore: SystemStatusStore
    /// The live source the centre slot draws. The card re-renders when
    /// the controller publishes; `nil` in previews with no live controller.
    var inputSourceController: InputSourceController? = nil
    /// Optional content placed immediately before the live status icon, e.g.
    /// the selected text instance on the Menu Bar Text Layout page. The App Icon
    /// page now draws the whole strip through `previewRingInstances` instead.
    var leadingAccessory: (() -> AnyView)? = nil
    @Binding var isDarkBackground: Bool
    /// The App Icon page's ring instances in list order. When non-nil the card
    /// replaces the single live status icon with the multi-icon preview strip;
    /// the other panes leave it nil and keep today's single-icon bar.
    var previewRingInstances: [IconPreviewInstance]? = nil
    /// The thumbnail selected in the page's list, by the id the strip reports
    /// (`IconPreviewItem.mainIconID` for the synthesized main row).
    var selectedPreviewIconID: UUID = IconPreviewItem.mainIconID
    /// Reports a strip click so the page can move the list selection.
    var onSelectPreviewIcon: ((UUID) -> Void)? = nil
    /// Test seam: the charging preview's playback. Production leaves it `nil`
    /// and uses the card's own playback state; a test starts one to reach the
    /// playing state without waiting out the 2×cycle animation.
    var previewPlaybackOverride: ChargingEffectPreviewPlayback? = nil
    /// Test seam: share one strip scene cache with the caller so a test can
    /// count how often the card re-resolved a scene. Production leaves it `nil`.
    var previewSceneCacheOverride: IconPreviewSceneCache? = nil
    @EnvironmentObject private var localization: Localization
    @EnvironmentObject private var chargingEffectClock: ChargingEffectClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previewPlayback = ChargingEffectPreviewPlayback()
    /// Identifies this card's claim on the shared clock, so a Dock-only menu bar
    /// still animates the preview while it is visible.
    @State private var clockConsumerToken = UUID()
    /// Mirrors the live High Power Mode state so the preview shows its ring colour.
    @State private var isHighPowerMode = false
    /// Bumped by the hardware display stream. The strip's ring scenes read the
    /// live sample when the body rebuilds, so a new sample has to invalidate it
    /// even though the card itself draws no hardware value.
    @State private var hardwareRevision = 0
    /// Bumped by any settings write. The strip's cached scenes are keyed by this
    /// revision, so one settings edit rebuilds every thumbnail while the 20 Hz
    /// phase frames reuse the previous result.
    @State private var previewSettingsRevision = 0
    /// The strip's scene cache, kept for the card's lifetime. Mutating its
    /// internals does not invalidate SwiftUI; the data key does.
    @State private var previewSceneCache = IconPreviewSceneCache()

    /// The playback the preview bar draws. The override only exists so a test
    /// can enter the playing state deterministically; production is the state.
    private var activePreviewPlayback: ChargingEffectPreviewPlayback {
        previewPlaybackOverride ?? previewPlayback
    }

    private var activePreviewSceneCache: IconPreviewSceneCache {
        previewSceneCacheOverride ?? previewSceneCache
    }

    var body: some View {
        InputSourceLivePreview(controller: inputSourceController) {
            card
        }
    }

    private var card: some View {
        VStack(spacing: 8) {
            menuBarPreview

            Text(localization.string(.settingsPreviewHint))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .onAppear {
            isHighPowerMode = statusStore.highPowerMode.isHighPowerMode
            setClockClaim(enabled: store.showsMenuBarChargingEffect)
        }
        .onReceive(statusStore.highPowerMode.$isHighPowerMode) { isHighPowerMode = $0 }
        .onReceive(store.objectWillChange) { _ in
            // `@Published` emits before the new value is readable; SwiftUI
            // evaluates the next body after the write, so the bump and the new
            // value land together. This mirrors the runtime's own settings
            // revision for `RingSceneDataKey`.
            previewSettingsRevision &+= 1
        }
        .onReceive(statusStore.hardwareMetrics.observable.displayPublisher) { _ in
            // Only the strip resolves hardware data; the other panes keep their
            // existing body cadence.
            guard previewRingInstances != nil else { return }
            hardwareRevision &+= 1
        }
        .onChange(of: store.showsMenuBarChargingEffect) { isEnabled in
            setClockClaim(enabled: isEnabled)
            if isEnabled {
                startPreviewIfAllowed()
            } else {
                previewPlayback.stop()
            }
        }
        .onChange(of: isLiveChargingActive) { isActive in
            if isActive { previewPlayback.stop() }
        }
        .onChange(of: reduceMotion) { isEnabled in
            if isEnabled {
                previewPlayback.stop()
            }
        }
        .onDisappear {
            chargingEffectClock.endAnimationPreview(clockConsumerToken)
            previewPlayback.stop()
        }
        .task(id: previewPlayback.startedAt) {
            guard let startedAt = previewPlayback.startedAt else { return }
            let elapsed = Date().timeIntervalSince(startedAt)
            let remaining = max(0, ChargingEffectPreviewPlayback.duration - elapsed)
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
            }
            guard !Task.isCancelled else { return }
            previewPlayback.stop()
        }
    }

    @ViewBuilder
    private var menuBarPreview: some View {
        let playback = activePreviewPlayback
        if let phase = liveChargingPhase {
            // The live phase (including the development charging test) draws the
            // bar's own snapshot; the strip's main thumbnail resolves from that
            // same snapshot so the effect has a charging ring there too.
            previewBar(status: currentStatus, phase: phase, mainSnapshot: barSnapshot)
        } else if playback.isPlaying && !store.isNoBatterySimulationActive {
            TimelineView(.animation(
                minimumInterval: 1 / Double(ChargingEffectTimeline.framesPerSecond),
                paused: false
            )) { timeline in
                let frame = chargingPreviewFrame(playback: playback, at: timeline.date)
                previewBar(
                    status: frame.status,
                    phase: frame.phase,
                    mainSnapshot: frame.mainSnapshot
                )
            }
        } else {
            previewBar(status: currentStatus, phase: nil, mainSnapshot: barSnapshot)
        }
    }

    /// The bar's status and the strip's main-thumbnail snapshot for one
    /// playback frame.
    ///
    /// Until the effect's first frame the bar keeps the live status. Once a
    /// phase exists the synthetic charging snapshot drives both surfaces, so the
    /// single-icon bar and the strip's main thumbnail cannot disagree — that
    /// shared snapshot is what gives the thumbnail a charging ring for the phase
    /// to animate.
    @MainActor
    func chargingPreviewFrame(
        playback: ChargingEffectPreviewPlayback,
        at date: Date
    ) -> ChargingEffectPreviewFrame {
        let phase = playback.phase(at: date)
        guard phase != nil else {
            return ChargingEffectPreviewFrame(
                status: currentStatus,
                phase: nil,
                mainSnapshot: barSnapshot
            )
        }
        return ChargingEffectPreviewFrame(
            status: chargingPreviewStatus,
            phase: phase,
            mainSnapshot: chargingPreviewSnapshot
        )
    }

    /// The App Icon page's strip is a design surface, so its bar and thumbnails
    /// resolve against the fixed preview sample. The other panes keep the
    /// single-icon live preview that reflects collected status.
    private var usesSamplePreviewData: Bool {
        previewRingInstances != nil
    }

    /// The snapshot the preview draws. A development build's no-battery
    /// simulation swaps the battery out so the menu-bar preview shows the
    /// battery-less layout (a full closed ring plus the decorative marker).
    /// The App Icon page uses the deterministic sample instead of collected
    /// status, so its preview never turns into "--" while monitoring is off.
    private var displaySnapshot: StatusSnapshot {
        if usesSamplePreviewData {
            let sample = IconInstancePreviewSample.liveInputs(for: store).snapshot
            return store.isNoBatterySimulationActive
                ? sample.replacingBattery(
                    .absent(lowPowerMode: sample.battery.isLowPowerMode))
                : sample
        }
        return store.isNoBatterySimulationActive
            ? statusStore.snapshot.replacingBattery(
                .absent(lowPowerMode: statusStore.snapshot.battery.isLowPowerMode))
            : statusStore.snapshot
    }

    /// The snapshot the preview bar draws: the display snapshot plus the
    /// development charging test. The strip's main thumbnail resolves from this
    /// same value, so the bar and its thumbnail cannot disagree.
    var barSnapshot: StatusSnapshot {
        ChargingEffectTestMode.snapshot(displaySnapshot, enabled: store.testsChargingEffect)
    }

    private var currentStatus: MenuBarStatus {
        MenuBarStatus(snapshot: barSnapshot)
    }

    private var liveChargingPhase: ChargingEffectPhase? {
        Self.livePhase(
            battery: ChargingEffectTestMode.battery(
                displaySnapshot.battery,
                enabled: store.testsChargingEffect
            ),
            enabled: store.showsMenuBarChargingEffect,
            reduceMotion: reduceMotion,
            phase: chargingEffectClock.phase
        )
    }

    private var isLiveChargingActive: Bool {
        liveChargingPhase != nil
    }

    static func livePhase(
        battery: BatteryStatus,
        enabled: Bool,
        reduceMotion: Bool,
        phase: ChargingEffectPhase?
    ) -> ChargingEffectPhase? {
        guard battery.isCharging, enabled, !reduceMotion else { return nil }
        return phase
    }

    /// The synthetic charging snapshot the playback draws. The same value feeds
    /// the single-icon bar's status and the strip's main thumbnail, so the effect
    /// has a charging ring to animate on both surfaces.
    private var chargingPreviewSnapshot: StatusSnapshot {
        let current = usesSamplePreviewData
            ? IconInstancePreviewSample.liveInputs(for: store).snapshot
            : statusStore.snapshot
        let battery = BatteryStatus(
            rawPercentage: 62,
            isPresent: true,
            isCharging: true,
            isLowPowerMode: current.battery.isLowPowerMode,
            isConnectedToPower: true
        )
        return StatusSnapshot(
            battery: battery,
            wifi: current.wifi,
            connection: current.connection,
            volume: current.volume
        )
    }

    private var chargingPreviewStatus: MenuBarStatus {
        MenuBarStatus(snapshot: chargingPreviewSnapshot)
    }

    /// The input source the bar draws. The App Icon page's sample preview keeps
    /// its sample keyboard layout even when the live controller has no source;
    /// every other pane still follows the live selection.
    private var previewInputSource: InputSourceDescriptor? {
        let state = usesSamplePreviewData
            ? IconInstancePreviewSample.inputSource
            : inputSourceController?.state
        return state?.iconDescriptor(
            markerStyle: store.inputSourceMarkerStyle,
            caseDisplay: store.inputSourceCaseDisplay
        )
    }

    private func previewBar(
        status: MenuBarStatus,
        phase: ChargingEffectPhase?,
        mainSnapshot: StatusSnapshot
    ) -> some View {
        MenuBarPreviewBar(
            status: status,
            iconSize: store.iconSize,
            batteryOptions: store.batteryIconOptions,
            connectionOptions: store.connectionIconOptions,
            volumeOptions: store.volumeIconOptions,
            bluetoothAudioOptions: store.bluetoothAudioIconOptions,
            iconShape: store.ringShape,
            isDarkBackground: isDarkBackground,
            phase: phase,
            showsChargingEffect: store.showsMenuBarChargingEffect,
            inputSource: previewInputSource,
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: store.bottomIndicatorSource,
            bottomIndicatorMetric: store.bottomIndicatorMetric,
            bottomIndicatorMetricColor: store.bottomIndicatorMetric.hardwareMetric.map { store.hardwareColor(for: $0) },
            bottomIndicatorPressureColors: store.hardwareRingConfiguration.color,
            bottomIndicatorStyle: store.effectiveBottomIndicatorStyle,
            leadingAccessory: previewRingInstances == nil ? leadingAccessory : nil,
            statusIconContent: previewStripContent(phase: phase, mainSnapshot: mainSnapshot)
        ) {
            PreviewAppearanceToggle(
                isDarkBackground: $isDarkBackground,
                localization: localization
            )
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.iconSize)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.batteryIconOptions)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.connectionIconOptions)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.volumeIconOptions)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.bluetoothAudioIconOptions)
    }

    /// The strip that replaces the single status icon, when the page supplies
    /// ring instances.
    ///
    /// The bar still resolves its own scene for every single-icon page. On this
    /// page the strip draws both kinds of thumbnail itself. The two kinds share
    /// one live half — the installed inputs — so the main icon's
    /// hardware-metric footer shows the real metric instead of the single-icon
    /// test bar's representative 60% sample. The main thumbnail's status is
    /// `mainSnapshot`, the snapshot the bar itself draws, so the single-icon bar
    /// and the strip cannot disagree — and a charging phase always has an effect
    /// ring to animate.
    @MainActor
    private func previewStripContent(
        phase: ChargingEffectPhase?,
        mainSnapshot: StatusSnapshot
    ) -> (() -> AnyView)? {
        guard previewRingInstances != nil, let onSelectPreviewIcon else { return nil }
        // Reading the hardware revision keeps this body in step with the strip's
        // live inputs; the cache key re-resolves only when they actually change.
        _ = hardwareRevision
        let instances = previewRingInstances ?? []
        return {
            AnyView(
                IconPreviewStrip(
                    items: previewStripItems(
                        instances: instances,
                        mainSnapshot: mainSnapshot,
                        mainName: localization.string(.settingsAppIconMainIcon)
                    ),
                    isDarkBackground: isDarkBackground,
                    phase: phase,
                    onSelect: onSelectPreviewIcon
                )
            )
        }
    }

    /// The main icon first, then every ring instance in list order.
    ///
    /// One cache lookup per body evaluation: the strip's 20 Hz charging phase
    /// re-rasterises the main icon but never re-resolves the instance scenes —
    /// the phase is not part of the data key, only the snapshot it animates.
    /// The strip is a design preview, not a live readout: it resolves every
    /// thumbnail — including the main icon — from `IconInstancePreviewSample`
    /// and ignores the collected live inputs, so instances designed while
    /// monitoring is off still show filled slots. `mainSnapshot` stays an
    /// argument so the charging playback can substitute its synthetic snapshot.
    @MainActor
    func previewStripItems(
        instances: [IconPreviewInstance],
        mainSnapshot: StatusSnapshot,
        mainName: String
    ) -> [IconPreviewItem] {
        let now = IconInstancePreviewSample.referenceDate
        let environment = IconInstanceSceneBuilder.installedEnvironment.withLiveInputs(
            IconInstancePreviewSample.liveInputs(for: store, now: now)
        )
        let liveInputs = environment.liveInputs()
        let inputSource = liveInputs.inputSourceState?.iconDescriptor(
            markerStyle: store.inputSourceMarkerStyle,
            caseDisplay: store.inputSourceCaseDisplay
        )
        let key = IconPreviewSceneDataKey(
            store: ObjectIdentifier(store),
            instances: instances,
            liveInputs: liveInputs,
            mainSnapshot: mainSnapshot,
            settingsRevision: previewSettingsRevision,
            isHighPowerMode: isHighPowerMode,
            inputSource: inputSource
        )
        return activePreviewSceneCache.items(
            key: key,
            selectedID: selectedPreviewIconID,
            mainName: mainName,
            buildMainScene: { [self] in
                mainPreviewScene(
                    liveInputs: liveInputs,
                    mainSnapshot: mainSnapshot,
                    inputSource: inputSource,
                    now: now,
                    environment: environment
                )
            },
            buildRingScene: { instance in
                IconInstanceSceneBuilder.scene(
                    fields: instance.fields,
                    store: store,
                    now: now,
                    environment: environment,
                    // One-shot tracker: this is a one-frame preview, so the
                    // hardware thresholds never escalate over samples.
                    tracker: HardwareRingStatusTracker()
                )
            }
        )
    }

    /// Resolves the main thumbnail through the production menu-bar input path,
    /// not `IconPreviewScene.make`.
    ///
    /// The App Icon strip sits next to real ring instances; the preview mapper's
    /// footer would show its fixed 60% sample beside their live hardware values.
    /// This resolves through `IconPresentationResourceResolver.menuBarLiveInputs`
    /// — the same function `AppEnvironment` hands the live menu-bar icon — then
    /// applies the menu-bar-only charging preference on top.
    ///
    /// `mainSnapshot` is the snapshot the bar draws — the live one, or the
    /// synthetic charging one while the effect plays. The live half (devices,
    /// batteries, hardware) always comes from `liveInputs`, so the footer stays a
    /// real sample.
    @MainActor
    private func mainPreviewScene(
        liveInputs: IconInstanceLiveInputs,
        mainSnapshot: StatusSnapshot,
        inputSource: InputSourceDescriptor?,
        now: Date,
        environment: IconInstanceSceneEnvironment
    ) -> IconSceneState {
        // Match the card's existing development previews: the no-battery
        // simulation and the charging test switch replace the live battery
        // before resolution, exactly like the single-icon bar's status.
        let snapshot = ChargingEffectTestMode.snapshot(
            store.isNoBatterySimulationActive
                ? mainSnapshot.replacingBattery(
                    .absent(lowPowerMode: mainSnapshot.battery.isLowPowerMode)
                )
                : mainSnapshot,
            enabled: store.testsChargingEffect
        )
        let appearance = StatusIconAppearance(settings: store)
        let runtimeOptions = store.iconRuntimePresentationOptions
        let presentation = SettingsStore.iconPresentationSettings(
            appearance: appearance,
            testsChargingEffect: store.testsChargingEffect,
            inputSourceMarkerStyle: store.inputSourceMarkerStyle,
            inputSourceCaseDisplay: store.inputSourceCaseDisplay,
            bottomIndicatorSource: store.bottomIndicatorSource,
            bottomIndicatorMetric: store.bottomIndicatorMetric,
            bottomIndicatorStyle: store.effectiveBottomIndicatorStyle,
            bluetoothVolumeColor: store.bluetoothVolumeColor,
            slotBindings: store.effectiveIconSlotBindings(
                appearance: appearance,
                inputSourceMarkerStyle: store.inputSourceMarkerStyle,
                bottomIndicatorSource: store.bottomIndicatorSource,
                bottomIndicatorMetric: store.bottomIndicatorMetric
            )
        )
        let inputs = IconPresentationViewModel.resolvedInputs(
            snapshot: snapshot,
            inputSource: inputSource,
            systemPower: liveInputs.systemPower,
            isHighPowerMode: isHighPowerMode,
            settingsRuntimeOptions: runtimeOptions,
            hardwareMetricColors: store.hardwareMonitorMetricColors,
            hardwareDownloadCapMbps: store.hardwareDownloadCapMbps,
            hardwareUploadCapMbps: store.hardwareUploadCapMbps,
            resolveInputs: { [self] snapshot in
                // The live menu-bar icon resolves through this same function;
                // the preview only swaps the tracker (one-shot here).
                IconPresentationResourceResolver.menuBarLiveInputs(
                    snapshot: snapshot,
                    settings: store,
                    liveInputs: liveInputs,
                    hardwareRingTracker: HardwareRingStatusTracker(),
                    now: now
                )
            }
        )
        let resolution = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(system: inputs, sources: inputs.sources),
            configuration: presentation.iconConfiguration,
            now: now,
            bindings: presentation.slotBindings,
            registry: environment.registry()
        )
        return resolution.scene.withChargingEffectEnabled(store.showsMenuBarChargingEffect)
    }

    private func startPreviewIfAllowed() {
        guard store.showsMenuBarChargingEffect,
              !reduceMotion,
              !isLiveChargingActive
        else { return }
        previewPlayback.start(at: Date())
    }

    private func setClockClaim(enabled: Bool) {
        if enabled {
            chargingEffectClock.beginAnimationPreview(clockConsumerToken)
        } else {
            chargingEffectClock.endAnimationPreview(clockConsumerToken)
        }
    }
}

/// Small Dock tile preview that mirrors the live Dock icon.
struct DockIconPreviewTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: SettingsStore
    @ObservedObject var statusStore: SystemStatusStore
    var inputSourceController: InputSourceController? = nil
    var size: CGFloat = 44
    var overrideStyle: DockIconBackgroundStyle? = nil
    var previewCache: DockIconPreviewCache? = nil

    var body: some View {
        InputSourceLivePreview(controller: inputSourceController) {
            tile
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.batteryIconOptions)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.connectionIconOptions)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.volumeIconOptions)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.bluetoothAudioIconOptions)
                .accessibilityHidden(true)
        }
    }

    @MainActor
    var renderKey: DockIconRenderKey { tile.renderKey }

    @MainActor
    var previewImage: NSImage? { tile.previewImage }

    /// The tile the body renders, so a test reads exactly the key the body uses.
    private var tile: DockIconTile {
        DockIconTile(
            status: MenuBarStatus(snapshot: statusStore.snapshot),
            batteryOptions: store.batteryIconOptions,
            connectionOptions: store.connectionIconOptions,
            volumeOptions: store.volumeIconOptions,
            bluetoothAudioOptions: store.bluetoothAudioIconOptions,
            backgroundStyle: resolvedBackgroundStyle,
            size: size,
            inputSource: inputSourceController?.state.iconDescriptor(
                markerStyle: store.inputSourceMarkerStyle,
                caseDisplay: store.inputSourceCaseDisplay
            ),
            previewCache: previewCache
        )
    }

    private var resolvedBackgroundStyle: DockIconBackgroundStyle {
        if let overrideStyle {
            return overrideStyle
        }
        return DockIconBackgroundResolver.style(
            for: store.dockIconBackgroundPreference,
            theme: SystemIconAppearanceReader.current(),
            isDarkAppearance: NSApplication.shared.effectiveAppearance
                .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        )
    }
}
