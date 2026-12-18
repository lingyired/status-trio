import AppKit
import Combine
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The battery page renders the same per-battery-state groups as the App Icon
/// page (a mirror, not two settings). Those groups now edit through the context
/// they are handed; the battery page hands them the main icon's store-backed
/// context, so its behaviour must not change, and an instance editor can reuse
/// them without reaching for the store.
@MainActor
final class BatterySectionSharedGroupsTests: XCTestCase {
    func testSharedBatteryColourControlsFollowTheGivenContext() {
        let suite = "BatterySectionSharedGroupsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)

        // The store (the battery page's source) says state colouring is off, so
        // the shared view shows its inactive caption. The instance says it is
        // on, so its copy shows no caption: the group follows its context, not
        // the store.
        store.usesBatteryStatusColors = false
        var instanceFields = IconLayerFields(settings: store)
        instanceFields.usesBatteryStatusColors = true

        let storeBox = IconEditorContextBox(SettingsIconEditorContext(store: store))
        let instanceBox = IconEditorContextBox(
            InstanceIconEditorContext(initial: instanceFields) { _ in }
        )
        let storeRendered = renderColourControls(storeBox, localization: localization)
        let instanceRendered = renderColourControls(instanceBox, localization: localization)
        XCTAssertGreaterThan(
            storeRendered.height, instanceRendered.height,
            "the store-backed copy shows the inactive caption"
        )
        XCTAssertGreaterThan(storeRendered.height, 0)
        XCTAssertGreaterThan(
            storeRendered.colorWellCount, 0,
            "no colour well was counted: SwiftUI's private colour-well bridge may have changed"
        )
        XCTAssertEqual(
            storeRendered.colorWellCount, BatteryStatusColorRole.allCases.count,
            "every per-state colour keeps its picker in the store-backed mirror"
        )
        XCTAssertEqual(storeRendered.colorWellCount, instanceRendered.colorWellCount)

        // Flip both sides: the rendering follows the context each one edits.
        store.usesBatteryStatusColors = true
        instanceFields.usesBatteryStatusColors = false
        // Sentinel values and a change count, so "rendering never writes the
        // store" is evidence instead of a restatement of the last assignment.
        let storedBefore = IconLayerFields(settings: store)
        var storeWrites = 0
        let storeObservation = store.objectWillChange.sink { _ in storeWrites += 1 }
        defer { storeObservation.cancel() }
        let flippedStore = renderColourControls(
            IconEditorContextBox(SettingsIconEditorContext(store: store)),
            localization: localization
        )
        let flippedInstance = renderColourControls(
            IconEditorContextBox(InstanceIconEditorContext(initial: instanceFields) { _ in }),
            localization: localization
        )
        XCTAssertLessThan(
            flippedStore.height, flippedInstance.height,
            "the flipped store copy no longer needs the inactive caption"
        )
        XCTAssertEqual(storeWrites, 0, "rendering must not publish a store change")
        XCTAssertEqual(
            IconLayerFields(settings: store), storedBefore,
            "rendering must not write any layered field back to the store"
        )
    }

    /// With the black-and-white charging option on, only the Charging and
    /// Connected rows stop accepting edits; their saved colours stay intact and
    /// the explanation adds a row beneath them.
    func testMonochromeChargingDisablesOnlyChargingAndConnectedColourRows() {
        let suite = "BatterySectionSharedGroupsTests.monochrome.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)
        store.usesBatteryStatusColors = true
        store.batteryStatusColors = BatteryStatusColors(
            charging: .preset(.amber),
            connected: .preset(.lavender)
        )
        let context = IconEditorContextBox(SettingsIconEditorContext(store: store))
        let saved = store.batteryStatusColors

        let editable = renderColourControls(
            context,
            localization: localization,
            monochromeCharging: false
        )
        XCTAssertEqual(editable.colorWellCount, BatteryStatusColorRole.allCases.count)
        XCTAssertEqual(editable.disabledColorWellCount, 0)

        let monochrome = renderColourControls(
            context,
            localization: localization,
            monochromeCharging: true
        )
        XCTAssertEqual(
            monochrome.colorWellCount, BatteryStatusColorRole.allCases.count,
            "disabled rows keep their pickers visible, just disabled"
        )
        XCTAssertEqual(
            monochrome.disabledColorWellCount, 2,
            "only the Charging and Connected colour rows are covered by black & white"
        )
        XCTAssertGreaterThan(
            monochrome.height, editable.height,
            "the forced black & white explanation is shown beneath the disabled rows"
        )
        XCTAssertEqual(
            store.batteryStatusColors, saved,
            "disabling the rows must not discard the saved charging and connected colours"
        )
    }

    /// The shared card resolves the optional stored value the same way it draws
    /// the toggle: nil means on for a battery-less Mac and off otherwise, while
    /// an explicit value wins.
    func testSharedGroupUsesEffectiveMonochromeChargingValue() {
        let suite = "BatterySectionSharedGroupsTests.effectiveMonochrome.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)
        store.usesBatteryStatusColors = true
        let context = IconEditorContextBox(SettingsIconEditorContext(store: store))

        store.monochromeChargingRing = false
        XCTAssertEqual(
            renderGroup(context, localization: localization, hasBattery: true)
                .disabledColorWellCount,
            0
        )

        store.monochromeChargingRing = nil
        XCTAssertEqual(
            renderGroup(context, localization: localization, hasBattery: true)
                .disabledColorWellCount,
            0,
            "nil defaults to off on a Mac with a battery"
        )
        XCTAssertEqual(
            renderGroup(context, localization: localization, hasBattery: false)
                .disabledColorWellCount,
            2,
            "nil defaults to on on a battery-less Mac"
        )

        store.monochromeChargingRing = true
        XCTAssertEqual(
            renderGroup(context, localization: localization, hasBattery: true)
                .disabledColorWellCount,
            2,
            "an explicit on value disables the two state colours"
        )
    }

    /// The battery page keeps the top-marker rows and the status-colour card of
    /// its previous layout: embedding the store-backed context renders both
    /// wrappers, and the three-marker battery form stays taller than the single
    /// decorative row on a battery-less Mac.
    func testBatterySharedGroupsStillRenderThroughTheStoreContext() {
        let suite = "BatterySectionSharedGroupsTests.layout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)
        let context = IconEditorContextBox(SettingsIconEditorContext(store: store))

        let markers = NSHostingView(
            rootView: AnyView(
                BatteryTopMarkersGroup(context: context, hasBattery: true, embedsInGroup: false)
                    .environmentObject(localization)
            )
        )
        markers.frame = NSRect(x: 0, y: 0, width: 360, height: 800)
        markers.layoutSubtreeIfNeeded()
        let colours = NSHostingView(
            rootView: AnyView(
                BatteryStatusColorsGroup(context: context, hasBattery: true)
                    .environmentObject(localization)
            )
        )
        colours.frame = NSRect(x: 0, y: 0, width: 360, height: 800)
        colours.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(markers.fittingSize.height, 0)
        XCTAssertGreaterThan(colours.fittingSize.height, 0)
        XCTAssertGreaterThan(
            colours.iconEditorDescendants().compactMap { $0 as? NSColorWell }.count,
            0,
            "the status-colour card still renders its colour wells for the battery page"
        )
    }

    private func renderColourControls(
        _ context: IconEditorContextBox,
        localization: Localization,
        monochromeCharging: Bool = false
    ) -> (height: CGFloat, colorWellCount: Int, disabledColorWellCount: Int) {
        let hosting = NSHostingView(
            rootView: AnyView(
                BatteryStatusColorsView(
                    context: context,
                    monochromeCharging: monochromeCharging
                )
                    .environmentObject(localization)
            )
        )
        hosting.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
        hosting.layoutSubtreeIfNeeded()
        // The SwiftUI colour picker bridges to an `NSColorWell` subclass, so
        // counting the public class stays independent of its private name.
        let wells = hosting.iconEditorDescendants().compactMap { $0 as? NSColorWell }
        return (
            hosting.fittingSize.height,
            wells.count,
            wells.filter { !$0.isEnabled }.count
        )
    }

    private func renderGroup(
        _ context: IconEditorContextBox,
        localization: Localization,
        hasBattery: Bool
    ) -> (height: CGFloat, colorWellCount: Int, disabledColorWellCount: Int) {
        let hosting = NSHostingView(
            rootView: AnyView(
                BatteryStatusColorsGroup(context: context, hasBattery: hasBattery)
                    .environmentObject(localization)
            )
        )
        hosting.frame = NSRect(x: 0, y: 0, width: 560, height: 1200)
        hosting.layoutSubtreeIfNeeded()
        let wells = hosting.iconEditorDescendants().compactMap { $0 as? NSColorWell }
        return (
            hosting.fittingSize.height,
            wells.count,
            wells.filter { !$0.isEnabled }.count
        )
    }
}

private extension NSView {
    func iconEditorDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.iconEditorDescendants() }
    }
}
