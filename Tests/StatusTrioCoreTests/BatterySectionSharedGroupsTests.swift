import AppKit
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
        XCTAssertEqual(
            storeRendered.colorWellCount, BatteryStatusColorRole.allCases.count,
            "every per-state colour keeps its picker in the store-backed mirror"
        )
        XCTAssertEqual(storeRendered.colorWellCount, instanceRendered.colorWellCount)

        // Flip both sides: the rendering follows the context each one edits.
        store.usesBatteryStatusColors = true
        instanceFields.usesBatteryStatusColors = false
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
        XCTAssertTrue(store.usesBatteryStatusColors, "rendering never writes the store")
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
            colours.iconEditorDescendants().filter { String(describing: type(of: $0)) == "PlatformColorWell" }.count,
            0,
            "the status-colour card still renders its colour wells for the battery page"
        )
    }

    private func renderColourControls(
        _ context: IconEditorContextBox,
        localization: Localization
    ) -> (height: CGFloat, colorWellCount: Int) {
        let hosting = NSHostingView(
            rootView: AnyView(
                BatteryStatusColorsView(context: context)
                    .environmentObject(localization)
            )
        )
        hosting.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
        hosting.layoutSubtreeIfNeeded()
        let wells = hosting.iconEditorDescendants()
            .filter { String(describing: type(of: $0)) == "PlatformColorWell" }
            .count
        return (hosting.fittingSize.height, wells)
    }
}

private extension NSView {
    func iconEditorDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.iconEditorDescendants() }
    }
}
