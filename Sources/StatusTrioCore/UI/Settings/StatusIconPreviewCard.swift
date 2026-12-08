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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) {
                row
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: itemSize + 6)
    }

    @MainActor
    private var row: some View {
        HStack(spacing: Self.spacing) {
            ForEach(items) { item in
                thumbnail(for: item)
            }
        }
    }

    @MainActor
    @ViewBuilder
    private func thumbnail(for item: IconPreviewItem) -> some View {
        let image = renderedImage(for: item)
        Button {
            onSelect(item.id)
        } label: {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: itemSize, height: itemSize)
                } else {
                    placeholder
                }
            }
            .frame(width: itemSize, height: itemSize)
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .opacity(item.isSelected ? 1 : 0)
            )
            .contentShape(Rectangle())
            .opacity(Self.opacity(for: item))
        }
        .buttonStyle(.plain)
        .help(item.name)
        .accessibilityLabel(item.name)
        .settingsRowAnchor("appIcon.preview.item.\(item.id.uuidString)")
        .settingsRowAnchor(item.isSelected ? "appIcon.preview.selected.\(item.id.uuidString)" : "")
        .settingsRowAnchor(item.isEnabled ? "" : "appIcon.preview.disabled.\(item.id.uuidString)")
        .settingsRowAnchor(
            image == nil ? "appIcon.preview.placeholder.\(item.id.uuidString)" : ""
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
    /// the selected text instance on the Menu Bar Layout page. The App Icon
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
        if let phase = liveChargingPhase {
            previewBar(status: currentStatus, phase: phase)
        } else if previewPlayback.isPlaying && !store.isNoBatterySimulationActive {
            TimelineView(.animation(
                minimumInterval: 1 / Double(ChargingEffectTimeline.framesPerSecond),
                paused: false
            )) { timeline in
                let phase = previewPlayback.phase(at: timeline.date)
                previewBar(
                    status: phase == nil ? currentStatus : chargingPreviewStatus,
                    phase: phase
                )
            }
        } else {
            previewBar(status: currentStatus, phase: nil)
        }
    }

    /// The snapshot the preview draws. A development build's no-battery
    /// simulation swaps the battery out so the menu-bar preview shows the
    /// battery-less layout (a full closed ring plus the decorative marker).
    private var displaySnapshot: StatusSnapshot {
        store.isNoBatterySimulationActive
            ? statusStore.snapshot.replacingBattery(
                .absent(lowPowerMode: statusStore.snapshot.battery.isLowPowerMode))
            : statusStore.snapshot
    }

    private var currentStatus: MenuBarStatus {
        ChargingEffectTestMode.status(
            MenuBarStatus(snapshot: displaySnapshot),
            enabled: store.testsChargingEffect
        )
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

    private var chargingPreviewStatus: MenuBarStatus {
        let current = statusStore.snapshot
        let battery = BatteryStatus(
            rawPercentage: 62,
            isPresent: true,
            isCharging: true,
            isLowPowerMode: current.battery.isLowPowerMode,
            isConnectedToPower: true
        )
        return MenuBarStatus(snapshot: StatusSnapshot(
            battery: battery,
            wifi: current.wifi,
            connection: current.connection,
            volume: current.volume
        ))
    }

    private func previewBar(
        status: MenuBarStatus,
        phase: ChargingEffectPhase?
    ) -> some View {
        MenuBarPreviewBar(
            status: status,
            iconSize: store.iconSize,
            batteryOptions: store.batteryIconOptions,
            connectionOptions: store.connectionIconOptions,
            volumeOptions: store.volumeIconOptions,
            bluetoothAudioOptions: store.bluetoothAudioIconOptions,
            isDarkBackground: isDarkBackground,
            phase: phase,
            showsChargingEffect: store.showsMenuBarChargingEffect,
            inputSource: inputSourceController?.state.iconDescriptor(
                markerStyle: store.inputSourceMarkerStyle
            ),
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: store.bottomIndicatorSource,
            bottomIndicatorMetric: store.bottomIndicatorMetric,
            bottomIndicatorMetricColor: store.bottomIndicatorMetric.hardwareMetric.map { store.hardwareColor(for: $0) },
            bottomIndicatorPressureColors: store.hardwareRingConfiguration.color,
            bottomIndicatorStyle: store.effectiveBottomIndicatorStyle,
            leadingAccessory: previewRingInstances == nil ? leadingAccessory : nil,
            statusIconContent: previewStripContent(phase: phase)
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
    /// ring instances. The closure receives the bar's resolved scene, so the
    /// main thumbnail is exactly the icon the single-icon bar would draw.
    @MainActor
    private func previewStripContent(
        phase: ChargingEffectPhase?
    ) -> ((IconSceneState) -> AnyView)? {
        guard previewRingInstances != nil, let onSelectPreviewIcon else { return nil }
        // Reading the hardware revision keeps this body in step with the ring
        // scenes' live inputs; the scene builder reads the installed
        // environment when the body rebuilds.
        _ = hardwareRevision
        return { mainScene in
            AnyView(
                IconPreviewStrip(
                    items: previewStripItems(mainScene: mainScene),
                    isDarkBackground: isDarkBackground,
                    phase: phase,
                    onSelect: onSelectPreviewIcon
                )
            )
        }
    }

    /// The main icon first, then every ring instance in list order. Ring scenes
    /// use the tracker entry point with a fresh per-frame tracker: this is a
    /// one-frame preview, not a rendered surface that escalates over samples.
    @MainActor
    private func previewStripItems(mainScene: IconSceneState) -> [IconPreviewItem] {
        let now = Date()
        let rings = (previewRingInstances ?? []).map { instance in
            IconPreviewItem(
                id: instance.id,
                scene: IconInstanceSceneBuilder.scene(
                    fields: instance.fields,
                    store: store,
                    now: now,
                    environment: IconInstanceSceneBuilder.installedEnvironment,
                    tracker: HardwareRingStatusTracker(),
                    chargingEffectEnabled: store.showsMenuBarChargingEffect
                ),
                isSelected: instance.id == selectedPreviewIconID,
                isEnabled: instance.isEnabled,
                name: instance.name
            )
        }
        let main = IconPreviewItem(
            id: IconPreviewItem.mainIconID,
            scene: mainScene,
            isSelected: selectedPreviewIconID == IconPreviewItem.mainIconID,
            isEnabled: true,
            name: localization.string(.settingsAppIconMainIcon)
        )
        return [main] + rings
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
                markerStyle: store.inputSourceMarkerStyle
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
