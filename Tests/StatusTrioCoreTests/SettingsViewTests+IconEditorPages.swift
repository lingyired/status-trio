import AppKit
import Combine
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The three icon-editor leaves edit whichever icon their context resolves.
///
/// These tests render the real pages twice — once through the main icon's
/// store-backed context and once through an instance context whose layered
/// fields are the same — and measure what AppKit actually laid out. That makes
/// "an instance editor does not show the shared appearance rows" evidence from
/// the rendered result instead of a claim that a page merely built.
extension SettingsViewTests {
    /// The shared appearance rows are the main icon's: top-marker size, middle
    /// icon size, the charging-effect switches and the effect test toggle. An
    /// instance owns none of those values, so its pages must not render them.
    func testInstanceContextPagesHideSharedAppearanceRows() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeEditorStatusStore()
        let isDark = Binding.constant(true)

        let mainBox = IconEditorContextBox(SettingsIconEditorContext(store: store))
        let instanceBox = instanceEditorBox(store: store)

        // MARK: Ring page

        let ring: (IconEditorContextBox) -> AnyView = { box in
            AnyView(AppIconRingView(
                store: store,
                context: box,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                hasBattery: true,
                showsRingContentTitle: false
            ))
        }
        let ringMain = renderEditorPage(ring(mainBox), localization: localization)
        let ringInstance = renderEditorPage(ring(instanceBox), localization: localization)

        XCTAssertGreaterThan(
            ringMain.height, ringInstance.height,
            "an instance ring page must be shorter: the shared top-marker size row and the charging-effect group are gone"
        )
        // The charging-effect group is bridged to AppKit switches, so the
        // difference is countable: menu-bar effect, Dock effect, bolt heartbeat,
        // plus the development-only test toggle where that is available.
        let hiddenEffectSwitches = 3 + (ChargingEffectTestMode.isAvailable() ? 1 : 0)
        XCTAssertEqual(
            ringMain.switchCount - ringInstance.switchCount, hiddenEffectSwitches,
            "the instance page must drop exactly the charging-effect switches"
        )
        XCTAssertEqual(
            ringMain.colorWellCount, ringInstance.colorWellCount,
            "the layer colour wells must stay editable for an instance"
        )
        XCTAssertGreaterThan(
            ringInstance.switchCount, 0,
            "the per-state battery switches are layered fields and must stay"
        )

        // Isolate the shared size row from everything else: a main icon whose
        // top markers are all hidden drops the same row for the same reason
        // (there is nothing to size), so the difference is that row alone.
        let markersHiddenStore = SettingsStore(defaults: suite.defaults)
        markersHiddenStore.batteryOnBatteryMarker = .hidden
        markersHiddenStore.batteryChargingMarker = .hidden
        markersHiddenStore.batteryConnectedMarker = .hidden
        markersHiddenStore.batteryNoBatteryMarker = .hidden
        let markersHiddenMain = renderEditorPage(
            ring(IconEditorContextBox(SettingsIconEditorContext(store: markersHiddenStore))),
            localization: localization
        )
        XCTAssertGreaterThan(
            ringMain.height, markersHiddenMain.height,
            "the shared top-marker size row is the row that disappears with no visible marker"
        )
        XCTAssertGreaterThan(
            markersHiddenMain.height, ringInstance.height,
            "the instance page must also hide the charging-effect group"
        )

        // MARK: Middle icon page

        let middle: (IconEditorContextBox) -> AnyView = { box in
            AnyView(MiddleIconSettingsGroup(
                store: store,
                context: box,
                statusStore: statusStore,
                showsGroupTitle: false
            ))
        }
        let middleMain = renderEditorPage(middle(mainBox), localization: localization)
        let middleInstance = renderEditorPage(middle(instanceBox), localization: localization)

        XCTAssertGreaterThan(
            middleMain.height, middleInstance.height,
            "the middle-icon size row is shared appearance and must not render for an instance"
        )
        XCTAssertLessThan(
            middleMain.height - middleInstance.height, middleInstance.height,
            "only the size row (and its divider) may disappear; the rest of the page stays"
        )
        XCTAssertEqual(
            middleMain.switchCount, middleInstance.switchCount,
            "no other middle-icon control may disappear for an instance"
        )

        // MARK: Bottom indicator page

        // Nothing on this page is shared appearance: every control is a layered
        // field or a preview, so an instance page must render identically.
        let bottom: (IconEditorContextBox) -> AnyView = { box in
            AnyView(AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: isDark
            ))
        }
        let bottomMain = renderEditorPage(bottom(mainBox), localization: localization)
        let bottomInstance = renderEditorPage(bottom(instanceBox), localization: localization)
        XCTAssertEqual(
            bottomMain.height, bottomInstance.height,
            "the bottom indicator has no shared appearance rows, so an instance page must match"
        )
        XCTAssertEqual(bottomMain.switchCount, bottomInstance.switchCount)
        XCTAssertEqual(bottomMain.colorWellCount, bottomInstance.colorWellCount)
        XCTAssertGreaterThan(bottomInstance.colorWellCount, 0, "the layer colour wells must stay")
    }

    /// One binding, two destinations: through a store-backed box it persists to
    /// the store, through an instance box it reports to the instance owner and
    /// never touches the store. Every page control uses exactly this helper.
    func testIconEditorContextBoxBindingFollowsItsContext() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var reported: [IconLayerFields] = []

        let storeBox = IconEditorContextBox(SettingsIconEditorContext(store: store))
        storeBox.binding(
            get: { $0.usesBatteryStatusColors },
            write: { $0.usesBatteryStatusColors = $1 }
        ).wrappedValue = true
        XCTAssertTrue(store.usesBatteryStatusColors)
        XCTAssertTrue(reported.isEmpty)

        store.usesBatteryStatusColors = false
        let instanceBox = IconEditorContextBox(
            InstanceIconEditorContext(initial: IconLayerFields(settings: store)) {
                reported.append($0)
            }
        )
        instanceBox.binding(
            get: { $0.usesBatteryStatusColors },
            write: { $0.usesBatteryStatusColors = $1 }
        ).wrappedValue = true
        XCTAssertEqual(reported.count, 1, "the instance owner is told to persist the edit")
        XCTAssertEqual(instanceBox.context.fields.usesBatteryStatusColors, true)
        XCTAssertFalse(store.usesBatteryStatusColors, "an instance edit must not reach the main icon")
    }

    /// External writes, normalization and import undo replace the edited
    /// snapshot. `refresh(_:)` is the owner's entry point: the pages read the
    /// rebuilt context from then on, and the pages re-render because the box
    /// forwards the wrapped context's `objectWillChange`.
    func testIconEditorContextBoxRefreshRebuildsTheEditedInstance() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        var reported: [IconLayerFields] = []
        let original = InstanceIconEditorContext(initial: IconLayerFields(settings: store)) {
            reported.append($0)
        }
        let box = IconEditorContextBox(original)
        var invalidations = 0
        let observation = box.objectWillChange.sink { _ in invalidations += 1 }
        defer { observation.cancel() }

        var externallyWritten = IconLayerFields(settings: store)
        externallyWritten.batteryCriticalThreshold = 42
        let rebuilt = InstanceIconEditorContext(initial: externallyWritten) {
            reported.append($0)
        }
        box.refresh(rebuilt)

        XCTAssertEqual(box.context.fields.batteryCriticalThreshold, 42)
        XCTAssertEqual(reported.count, 0, "a refresh is not an edit, so nothing is written back")
        XCTAssertGreaterThan(invalidations, 0, "the pages reading through the box must re-render")

        // Edits after the refresh go to the rebuilt instance.
        let binding = box.binding(
            get: { $0.batteryCriticalThreshold },
            write: { $0.batteryCriticalThreshold = $1 }
        )
        binding.wrappedValue = 17
        XCTAssertEqual(reported.last?.batteryCriticalThreshold, 17)
        XCTAssertEqual(reported.count, 1)

        // A same-value write is not a second instance update.
        binding.wrappedValue = 17
        XCTAssertEqual(reported.count, 1)

        // The same refresh on the context itself keeps its own copy in sync
        // without reporting an edit either.
        original.refresh(externallyWritten)
        XCTAssertEqual(original.fields, externallyWritten)
        XCTAssertEqual(reported.count, 1)
    }

    /// The pages' derivations forward to the one implementation that owns the
    /// rule, so an instance answer is the store's rule applied to its own
    /// fields — never a third copy.
    func testIconEditorContextDerivationsReuseTheStoreRule() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let store = SettingsStore(defaults: suite.defaults)
        store.bottomIndicatorSource = .volume
        store.volumeDisplayStyle = .dots
        store.wifiBottomIndicatorStyle = .arc
        store.batteryBottomIndicatorStyle = .dots
        store.metricBottomIndicatorStyle = .arc

        let storeContext = SettingsIconEditorContext(store: store)
        for source in BottomIndicatorSource.allCases {
            XCTAssertEqual(
                storeContext.bottomIndicatorStyle(for: source),
                store.bottomIndicatorStyle(for: source),
                "the store context must resolve \(source) exactly like the store"
            )
        }
        XCTAssertEqual(storeContext.effectiveBottomIndicatorStyle, store.effectiveBottomIndicatorStyle)
        XCTAssertEqual(storeContext.isBatterySymbolSizeEnabled, store.isBatterySymbolSizeEnabled)

        var instance = IconLayerFields(settings: store)
        instance.bottomIndicatorSource = .wifi
        instance.wifiBottomIndicatorStyle = .arc
        let instanceContext = InstanceIconEditorContext(initial: instance) { _ in }
        XCTAssertEqual(instanceContext.bottomIndicatorStyle(for: .wifi), .arc)
        XCTAssertEqual(instanceContext.effectiveBottomIndicatorStyle, .arc,
                       "an instance resolves from its own bottom source")
        XCTAssertEqual(store.effectiveBottomIndicatorStyle, .dots,
                       "the main icon keeps the store's own answer")

        var hiddenMarkers = instance
        hiddenMarkers.batteryOnBatteryMarker = .hidden
        hiddenMarkers.batteryChargingMarker = .hidden
        hiddenMarkers.batteryConnectedMarker = .hidden
        hiddenMarkers.batteryNoBatteryMarker = .hidden
        XCTAssertFalse(
            InstanceIconEditorContext(initial: hiddenMarkers) { _ in }.isBatterySymbolSizeEnabled
        )
        XCTAssertTrue(store.isBatterySymbolSizeEnabled, "the store's markers are untouched")
    }
}

// MARK: - Rendering helpers

private struct RenderedEditorPage {
    let hostingView: NSHostingView<AnyView>

    var height: CGFloat { hostingView.fittingSize.height }

    /// SwiftUI bridges its switches and colour wells to AppKit views, so the
    /// rendered page exposes exactly one of each per control.
    var switchCount: Int {
        hostingView.iconEditorDescendants()
            .filter { String(describing: type(of: $0)) == "PlatformSwitch" }
            .count
    }

    var colorWellCount: Int {
        hostingView.iconEditorDescendants().filter { String(describing: type(of: $0)) == "PlatformColorWell" }.count
    }
}

private extension NSView {
    func iconEditorDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.iconEditorDescendants() }
    }
}

@MainActor
private func renderEditorPage(_ page: AnyView, localization: Localization) -> RenderedEditorPage {
    let hostingView = NSHostingView(rootView: AnyView(page.environmentObject(localization)))
    hostingView.frame = NSRect(
        x: 0,
        y: 0,
        width: SettingsView.width - SettingsView.sidebarWidth,
        height: SettingsView.height
    )
    hostingView.layoutSubtreeIfNeeded()
    return RenderedEditorPage(hostingView: hostingView)
}

@MainActor
private func instanceEditorBox(store: SettingsStore) -> IconEditorContextBox {
    IconEditorContextBox(
        InstanceIconEditorContext(initial: IconLayerFields(settings: store)) { _ in }
    )
}

// MARK: - Fixtures

@MainActor
private func makeEditorSuite() -> (defaults: UserDefaults, name: String) {
    let name = "StatusTrioCoreTests.SettingsViewTests.IconEditor.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removePersistentDomain(forName: name)
    return (defaults, name)
}

private func clearEditorSuite(_ suite: (defaults: UserDefaults, name: String)) {
    suite.defaults.removePersistentDomain(forName: suite.name)
}

@MainActor
private func makeEditorStatusStore() -> SystemStatusStore {
    SystemStatusStore(
        batteryMonitor: IconEditorBatteryMonitorStub(),
        wifiMonitor: IconEditorWiFiMonitorStub(),
        volumeMonitor: IconEditorVolumeMonitorStub()
    )
}

@MainActor
private final class IconEditorBatteryMonitorStub: BatteryMonitoring {
    let updates: AsyncStream<BatteryStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class IconEditorWiFiMonitorStub: WiFiMonitoring {
    let updates: AsyncStream<WiFiStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class IconEditorVolumeMonitorStub: VolumeMonitoring {
    let updates: AsyncStream<VolumeStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}
