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
    /// The rows carry their own anchors, so this asserts the row itself is gone
    /// instead of inferring it from a shorter page.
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

        XCTAssertTrue(
            ringMain.rowAnchors.contains("appIcon.chargingEffects"),
            "the main icon shows the charging-effect group"
        )
        XCTAssertFalse(
            ringInstance.rowAnchors.contains("appIcon.chargingEffects"),
            "the charging-effect switches are shared appearance and must not render for an instance"
        )
        XCTAssertTrue(
            ringInstance.rowAnchors.contains("appIcon.batteryFullThreshold"),
            "the full-ring threshold is a layered field and must stay editable for an instance"
        )

        // The charging-effect group is bridged to AppKit switches, so the
        // difference is countable: menu-bar effect, Dock effect, bolt heartbeat,
        // plus the development-only test toggle where that is available.
        let hiddenEffectSwitches = 3 + (ChargingEffectTestMode.isAvailable() ? 1 : 0)
        XCTAssertGreaterThan(
            ringMain.switchCount, 0,
            "no switch was counted: SwiftUI's private switch class name may have changed"
        )
        XCTAssertEqual(
            ringMain.switchCount - ringInstance.switchCount, hiddenEffectSwitches,
            "the instance page must drop exactly the charging-effect switches"
        )
        XCTAssertGreaterThan(
            ringMain.colorWellCount, 0,
            "no colour well was counted: SwiftUI's private colour-well bridge may have changed"
        )
        XCTAssertEqual(
            ringMain.colorWellCount, ringInstance.colorWellCount,
            "the layer colour wells must stay editable for an instance"
        )
        XCTAssertGreaterThan(
            ringInstance.switchCount, 0,
            "the per-state battery switches are layered fields and must stay"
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

        XCTAssertTrue(
            middleInstance.rowAnchors.contains("appIcon.middleSource"),
            "the source picker is a layered field and must stay for an instance"
        )

        // MARK: Bottom indicator page

        // The pressure metric does not reach `HardwareMetricAdvancedRow` or the
        // per-metric colour well, so every row here is a layered field or a
        // preview. An instance page must render the same controls as the main
        // one; only their values differ.
        store.bottomIndicatorSource = .metric
        store.bottomIndicatorMetric = .memoryPressure
        let bottomInstanceBox = instanceEditorBox(store: store)
        let bottom: (IconEditorContextBox) -> AnyView = { box in
            AnyView(AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: isDark
            ))
        }
        let bottomMain = renderEditorPage(bottom(mainBox), localization: localization)
        let bottomInstance = renderEditorPage(bottom(bottomInstanceBox), localization: localization)
        XCTAssertTrue(
            bottomMain.rowAnchors.contains("appIcon.memoryPressureColors"),
            "the pressure colours must be editable on the bottom indicator"
        )
        XCTAssertEqual(
            bottomMain.rowAnchors, bottomInstance.rowAnchors,
            "the pressure metric has no main-icon-only rows"
        )
        XCTAssertGreaterThan(
            bottomMain.colorWellCount, 0,
            "no colour well was counted: SwiftUI's private colour-well bridge may have changed"
        )
        XCTAssertEqual(
            bottomMain.colorWellCount, bottomInstance.colorWellCount,
            "the pressure colour wells must stay editable for an instance"
        )
    }

    /// The hardware-metric bottom source mixes layered controls with two that
    /// are shared appearance: the per-metric colour well (writes the store's
    /// palette) and a speed metric's cap. An instance editor must hide both; its
    /// monochrome/threshold switches and threshold/range steppers stay.
    func testInstanceBottomMetricSegmentHidesSharedColorWellAndSpeedCap() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeEditorStatusStore()
        let isDark = Binding.constant(true)
        store.bottomIndicatorSource = .metric

        let mainBox = IconEditorContextBox(SettingsIconEditorContext(store: store))
        let bottom: (IconEditorContextBox) -> AnyView = { box in
            AnyView(AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: isDark
            ))
        }

        // Speed metric: the colour well and the cap are main-icon rows.
        store.bottomIndicatorMetric = .downloadSpeed
        let speedInstanceBox = instanceEditorBox(store: store)
        let speedMain = renderEditorPage(bottom(mainBox), localization: localization)
        let speedInstance = renderEditorPage(bottom(speedInstanceBox), localization: localization)
        XCTAssertTrue(
            speedMain.rowAnchors.contains("appIcon.bottomMetricColor"),
            "the main icon owns the shared per-metric colour well"
        )
        XCTAssertFalse(
            speedInstance.rowAnchors.contains("appIcon.bottomMetricColor"),
            "an instance must not rewrite the shared hardware palette"
        )
        XCTAssertTrue(
            speedMain.rowAnchors.contains("appIcon.bottomAdvanced"),
            "the main icon owns the shared speed cap"
        )
        XCTAssertFalse(
            speedInstance.rowAnchors.contains("appIcon.bottomAdvanced"),
            "a speed cap is shared appearance, not an instance field"
        )
        XCTAssertGreaterThan(
            speedInstance.switchCount, 0,
            "the layered monochrome/threshold switches stay editable for an instance"
        )

        // A non-speed metric still shows its layered thresholds and range.
        store.bottomIndicatorMetric = .memoryUsage
        let usageInstanceBox = instanceEditorBox(store: store)
        let usageMain = renderEditorPage(bottom(mainBox), localization: localization)
        let usageInstance = renderEditorPage(bottom(usageInstanceBox), localization: localization)
        XCTAssertTrue(usageMain.rowAnchors.contains("appIcon.bottomAdvanced"))
        XCTAssertTrue(
            usageInstance.rowAnchors.contains("appIcon.bottomAdvanced"),
            "thresholds and display range belong to the edited instance"
        )
        XCTAssertFalse(usageInstance.rowAnchors.contains("appIcon.bottomMetricColor"))
    }

    /// A pressure colour well on an instance page writes that instance's layered
    /// fields, never the main icon's stored colours, even though the page still
    /// reads status snapshots and previews from the store.
    func testInstancePressureColourWellsWriteTheInstanceNotTheMainIcon() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeEditorStatusStore()

        // The main icon and the instance disagree, so a write is attributable.
        let mainNormal = IconRGBA(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        store.hardwareRingConfiguration.color.memoryPressureNormalColor = mainNormal
        var fields = IconLayerFields(settings: store)
        let instanceNormal = IconRGBA(red: 0.8, green: 0.1, blue: 0.1, alpha: 1)
        fields.hardwareRingConfiguration.color.memoryPressureNormalColor = instanceNormal
        fields.bottomIndicatorSource = .metric
        fields.bottomIndicatorMetric = .memoryPressure
        let instanceBox = IconEditorContextBox(InstanceIconEditorContext(initial: fields) { _ in })

        let storedBefore = store.hardwareRingConfiguration
        let page = AppIconBottomIndicatorView(
            store: store,
            context: instanceBox,
            statusStore: statusStore,
            previewIsDark: .constant(true)
        )
        let rendered = renderEditorPage(AnyView(page), localization: localization)
        let wells = rendered.colorWells
        XCTAssertEqual(
            wells.count, 3,
            "the pressure section renders three colour wells; a different count means the private class name changed"
        )
        guard let normalWell = wells.first else { return XCTFail("no pressure colour well rendered") }

        // The well reads the instance, not the store.
        assertColour(normalWell.color, equals: instanceNormal, accuracy: 0.02)

        let written = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1)
        normalWell.color = written
        XCTAssertTrue(
            normalWell.sendAction(normalWell.action, to: normalWell.target),
            "the colour well must deliver its edit through its binding"
        )

        XCTAssertEqual(
            store.hardwareRingConfiguration, storedBefore,
            "writing an instance pressure colour must not touch the main icon"
        )
        let expected = IconAppearanceColorConversion.iconRGBA(from: Color(nsColor: written))
        assertColour(
            instanceBox.context.fields.hardwareRingConfiguration.color.memoryPressureNormalColor,
            equals: expected,
            accuracy: 0.02
        )
        XCTAssertNotEqual(
            instanceBox.context.fields.hardwareRingConfiguration.color.memoryPressureNormalColor,
            instanceNormal,
            "the instance snapshot must take the write"
        )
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

    /// The instance tests compare two renderings of one page, so a row that is
    /// added or lost on *both* sides still passes. Freeze what the main icon
    /// renders: each page's AppKit switch and colour-well counts plus the key
    /// row anchors it emits. These are exact constants on purpose: changing one
    /// is a deliberate change to the main-icon pages, and the update belongs in
    /// that change.
    func testMainIconPagesMatchTheirStructuralBaseline() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeEditorStatusStore()
        store.bottomIndicatorSource = .metric
        store.bottomIndicatorMetric = .memoryPressure
        let mainBox = IconEditorContextBox(SettingsIconEditorContext(store: store))

        let ring = renderEditorPage(AnyView(AppIconRingView(
            store: store,
            context: mainBox,
            statusStore: statusStore,
            bluetoothDevices: statusStore.bluetoothDevices,
            hasBattery: true,
            showsRingContentTitle: false
        )), localization: localization)
        // The development-only charging-effect test toggle adds a fourth
        // switch where the test host is a development bundle.
        let ringSwitches = 6 + (ChargingEffectTestMode.isAvailable() ? 1 : 0)
        XCTAssertEqual(
            ring.switchCount, ringSwitches,
            "the main ring page's switches changed: a charging-effect or battery-state row was added or lost (a zero count also means SwiftUI's private switch class name changed)"
        )
        XCTAssertEqual(
            ring.colorWellCount, 6,
            "the main ring page's colour wells changed: a colour row was added or lost"
        )
        XCTAssertEqual(
            ring.rowAnchors,
            [
                "appIcon.batteryFullThreshold",
                "appIcon.chargingEffects",
                "appIcon.chargingEffects.boltHeartbeat",
                "appIcon.chargingEffects.dock",
                "appIcon.chargingEffects.menuBar",
                "appIcon.ringContent",
            ],
            "the main ring page's key rows changed"
        )

        let middle = renderEditorPage(AnyView(MiddleIconSettingsGroup(
            store: store,
            context: mainBox,
            statusStore: statusStore,
            showsGroupTitle: false
        )), localization: localization)
        XCTAssertEqual(
            middle.switchCount, 0,
            "the middle-icon page gained a toggle: update this baseline with the row that owns it"
        )
        XCTAssertEqual(
            middle.colorWellCount, 0,
            "the middle-icon page gained a colour well: update this baseline with the row that owns it"
        )
        XCTAssertEqual(
            middle.rowAnchors, ["appIcon.middleIconSize", "appIcon.middleSource"],
            "the main middle-icon page's key rows changed"
        )

        let bottom = renderEditorPage(AnyView(AppIconBottomIndicatorView(
            store: store,
            context: mainBox,
            statusStore: statusStore,
            previewIsDark: .constant(true)
        )), localization: localization)
        XCTAssertEqual(
            bottom.switchCount, 0,
            "the bottom-indicator page gained a toggle: update this baseline with the row that owns it"
        )
        XCTAssertEqual(
            bottom.colorWellCount, 3,
            "the pressure section must keep exactly three colour wells"
        )
        XCTAssertEqual(
            bottom.rowAnchors, ["appIcon.memoryPressureColors"],
            "the main bottom-indicator page's key rows changed"
        )
    }

    /// The bottom battery indicator owns its own copy of the status-colour
    /// controls, so it must also disable Charging and Connected while the
    /// shared black-and-white charging option is effective.
    func testBottomIndicatorBatteryColorsDisableChargingAndConnectedWhileMonochrome() {
        let suite = makeEditorSuite()
        defer { clearEditorSuite(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeEditorStatusStore()
        store.bottomIndicatorSource = .battery
        let box = IconEditorContextBox(SettingsIconEditorContext(store: store))

        func render() -> RenderedEditorPage {
            renderEditorPage(AnyView(AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: .constant(true)
            )), localization: localization)
        }

        store.monochromeChargingRing = false
        let editable = render()
        XCTAssertEqual(editable.colorWellCount, BatteryStatusColorRole.allCases.count)
        XCTAssertEqual(editable.colorWells.filter { !$0.isEnabled }.count, 0)

        store.monochromeChargingRing = true
        let monochrome = render()
        XCTAssertEqual(monochrome.colorWellCount, BatteryStatusColorRole.allCases.count)
        XCTAssertEqual(
            monochrome.colorWells.filter { !$0.isEnabled }.count, 2,
            "only the Charging and Connected colour wells are disabled"
        )

        // The master state-colouring switch dominates the monochrome option:
        // when it is off every per-state colour well is inactive and disabled.
        store.usesBatteryStatusColors = false
        let statusColoursOff = render()
        XCTAssertEqual(statusColoursOff.colorWellCount, BatteryStatusColorRole.allCases.count)
        XCTAssertEqual(
            statusColoursOff.colorWells.filter { !$0.isEnabled }.count,
            BatteryStatusColorRole.allCases.count,
            "turning off state colouring disables every colour well, including charging and connected"
        )
    }
}

// MARK: - Colour assertions

private func assertColour(
    _ color: NSColor,
    equals expected: IconRGBA,
    accuracy: CGFloat,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    guard let srgb = color.usingColorSpace(.sRGB) else {
        return XCTFail("the colour well did not expose an sRGB colour", file: file, line: line)
    }
    XCTAssertEqual(Double(srgb.redComponent), expected.red, accuracy: Double(accuracy), file: file, line: line)
    XCTAssertEqual(Double(srgb.greenComponent), expected.green, accuracy: Double(accuracy), file: file, line: line)
    XCTAssertEqual(Double(srgb.blueComponent), expected.blue, accuracy: Double(accuracy), file: file, line: line)
    XCTAssertEqual(Double(srgb.alphaComponent), expected.alpha, accuracy: Double(accuracy), file: file, line: line)
}

private func assertColour(
    _ value: IconRGBA,
    equals expected: IconRGBA,
    accuracy: Double,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertEqual(value.red, expected.red, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(value.green, expected.green, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(value.blue, expected.blue, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(value.alpha, expected.alpha, accuracy: accuracy, file: file, line: line)
}

// MARK: - Rendering helpers

@MainActor
private struct RenderedEditorPage {
    let hostingView: NSHostingView<AnyView>

    var height: CGFloat { hostingView.fittingSize.height }

    /// SwiftUI bridges its switches and colour wells to AppKit views, so the
    /// rendered page exposes exactly one of each per control. The switch class
    /// name is private to SwiftUI; a zero count means the name changed, not
    /// that the page has no switches.
    var switchCount: Int {
        hostingView.iconEditorDescendants()
            .filter { String(describing: type(of: $0)) == "PlatformSwitch" }
            .count
    }

    /// A colour well is an `NSColorWell` whichever bridge drew it (SwiftUI's
    /// picker or `IconDesignerColorWell`), so this does not depend on a private
    /// class name.
    var colorWells: [NSColorWell] {
        hostingView.iconEditorDescendants().compactMap { $0 as? NSColorWell }
    }

    var colorWellCount: Int { colorWells.count }

    /// The stable row anchors the page rendered. SwiftUI's own accessibility
    /// identifiers are not readable from a headless hosting view, so the rows
    /// under test carry zero-size AppKit anchors with these identifiers.
    var rowAnchors: Set<String> {
        Set(
            hostingView.iconEditorDescendants()
                .map { $0.accessibilityIdentifier() }
                .filter { !$0.isEmpty }
        )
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
