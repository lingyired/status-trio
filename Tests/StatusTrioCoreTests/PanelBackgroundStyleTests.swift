import Combine
import Foundation
import XCTest
@testable import StatusTrioCore

/// Pins the settings plumbing for the user-selectable panel background
/// (issue #233): default derivation, persistence, and the Reduce Transparency
/// override.
@MainActor
final class PanelBackgroundStyleTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "PanelBackgroundStyleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        return defaults
    }

    func testDefaultFollowsSystemAvailability() throws {
        let settings = SettingsStore(defaults: try makeDefaults())

        XCTAssertEqual(settings.panelBackgroundStyle, PanelBackgroundStyle.systemDefault)
        XCTAssertEqual(
            PanelBackgroundStyle.systemDefault,
            PanelBackgroundStyle.isLiquidGlassAvailable ? .liquidGlass : .classicMaterial
        )
    }

    func testPersistedValueRoundTrips() throws {
        let defaults = try makeDefaults()
        let settings = SettingsStore(defaults: defaults)

        settings.panelBackgroundStyle = .solid

        XCTAssertEqual(
            defaults.string(forKey: SettingsStore.panelBackgroundStyleDefaultsKey),
            PanelBackgroundStyle.solid.rawValue
        )
        XCTAssertEqual(SettingsStore(defaults: defaults).panelBackgroundStyle, .solid)
    }

    func testReduceTransparencyForcesSolid() {
        XCTAssertEqual(
            PanelBackgroundStyle.renderStyle(for: .liquidGlass, reduceTransparency: true),
            .solid
        )
        XCTAssertEqual(
            PanelBackgroundStyle.renderStyle(for: .classicMaterial, reduceTransparency: true),
            .solid
        )
        XCTAssertEqual(
            PanelBackgroundStyle.renderStyle(for: .solid, reduceTransparency: true),
            .solid
        )
    }

    func testRenderStyleResolvesUnavailableLiquidGlass() {
        let expected: PanelBackgroundStyle = PanelBackgroundStyle.isLiquidGlassAvailable
            ? .liquidGlass
            : .classicMaterial
        XCTAssertEqual(
            PanelBackgroundStyle.renderStyle(for: .liquidGlass, reduceTransparency: false),
            expected
        )
        XCTAssertEqual(PanelBackgroundStyle.resolved(.liquidGlass), expected)
    }

    func testAvailableStylesHideLiquidGlassWhenUnsupported() {
        let styles = PanelBackgroundStyle.availableStyles
        if PanelBackgroundStyle.isLiquidGlassAvailable {
            XCTAssertEqual(styles, [.liquidGlass, .classicMaterial, .solid])
        } else {
            XCTAssertEqual(styles, [.classicMaterial, .solid])
        }
    }

    func testLiquidGlassDefaultsAndPersistenceRoundTrip() throws {
        let defaults = try makeDefaults()
        let settings = SettingsStore(defaults: defaults)

        XCTAssertEqual(settings.panelLiquidGlassTranslucency, LiquidGlassAppearance.defaultTranslucency)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .standard)
        XCTAssertFalse(settings.panelLiquidGlassUsesAccentTint)
        XCTAssertEqual(settings.panelLiquidGlassLayout, .unified)

        settings.setLiquidGlassTranslucencyFromSlider(72.4)
        settings.panelLiquidGlassUsesAccentTint = true
        settings.panelLiquidGlassLayout = .floatingCards

        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 72)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .custom)
        XCTAssertEqual(
            defaults.double(forKey: SettingsStore.panelLiquidGlassTranslucencyDefaultsKey),
            72
        )
        XCTAssertTrue(defaults.bool(forKey: SettingsStore.panelLiquidGlassUsesAccentTintDefaultsKey))
        XCTAssertEqual(
            defaults.string(forKey: SettingsStore.panelLiquidGlassLayoutDefaultsKey),
            LiquidGlassLayout.floatingCards.rawValue
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.panelLiquidGlassTranslucency, 72)
        XCTAssertEqual(reloaded.panelLiquidGlassPreset, .custom)
        XCTAssertTrue(reloaded.panelLiquidGlassUsesAccentTint)
        XCTAssertEqual(reloaded.panelLiquidGlassLayout, .floatingCards)
    }

    func testLiquidGlassPresetSwitchingRemembersCustomTranslucency() throws {
        let settings = SettingsStore(defaults: try makeDefaults())

        settings.applyLiquidGlassPreset(.clear)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 85)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .clear)

        settings.setLiquidGlassTranslucencyFromSlider(64)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .custom)

        settings.applyLiquidGlassPreset(.frosted)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 25)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .frosted)

        settings.applyLiquidGlassPreset(.custom)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 64)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .custom)
    }

    func testSystemLiquidGlassPresetPreservesCustomValueAndRoundTrips() throws {
        let defaults = try makeDefaults()
        var systemValue = 25.0
        let settings = SettingsStore(
            defaults: defaults,
            systemLiquidGlassTranslucencyReader: { systemValue }
        )
        var publishedTranslucency: [Double] = []
        let cancellable = settings.panelLiquidGlassAppearancePublisher
            .sink { publishedTranslucency.append($0.translucency) }
        defer { cancellable.cancel() }
        settings.setLiquidGlassTranslucencyFromSlider(64)

        settings.applyLiquidGlassPreset(.system)

        XCTAssertTrue(settings.panelLiquidGlassUsesSystemTranslucency)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .system)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 64)
        XCTAssertEqual(settings.panelLiquidGlassAppearance.translucency, 25)
        XCTAssertEqual(publishedTranslucency.last, 25)
        XCTAssertTrue(
            defaults.bool(forKey: SettingsStore.panelLiquidGlassUsesSystemTranslucencyDefaultsKey)
        )

        systemValue = 80
        settings.refreshSystemLiquidGlassTranslucency()
        XCTAssertEqual(settings.systemLiquidGlassTranslucency, 80)
        XCTAssertEqual(settings.panelLiquidGlassAppearance.translucency, 80)
        XCTAssertEqual(publishedTranslucency.last, 80)

        let reloaded = SettingsStore(
            defaults: defaults,
            systemLiquidGlassTranslucencyReader: { systemValue }
        )
        XCTAssertTrue(reloaded.panelLiquidGlassUsesSystemTranslucency)
        XCTAssertEqual(reloaded.panelLiquidGlassPreset, .system)
        XCTAssertEqual(reloaded.panelLiquidGlassTranslucency, 64)
        XCTAssertEqual(reloaded.panelLiquidGlassAppearance.translucency, 80)

        settings.applyLiquidGlassPreset(.custom)
        XCTAssertFalse(settings.panelLiquidGlassUsesSystemTranslucency)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 64)
        XCTAssertEqual(publishedTranslucency.last, 64)

        settings.applyLiquidGlassPreset(.system)
        settings.setLiquidGlassTranslucencyFromSlider(72)
        XCTAssertFalse(settings.panelLiquidGlassUsesSystemTranslucency)
        XCTAssertEqual(settings.panelLiquidGlassPreset, .custom)
        XCTAssertEqual(settings.panelLiquidGlassTranslucency, 72)
        XCTAssertEqual(publishedTranslucency.last, 72)
    }

    func testSystemLiquidGlassTintAmountMapsToTranslucency() throws {
        let defaults = try makeDefaults()
        defaults.set(0.25, forKey: LiquidGlassAppearance.systemTintAmountDefaultsKey)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(defaults: defaults), 75)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: nil), 50)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: 0), 100)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: 0.5), 50)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: 1), 0)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: -1), 100)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: 2), 0)
        XCTAssertEqual(LiquidGlassAppearance.systemTranslucency(tintAmount: .nan), 50)
    }

    func testLiquidGlassRenderSpecCoversFrostedStandardClearAndAccentTint() throws {
        let standard = LiquidGlassAppearance(translucency: 50, usesAccentTint: false)
        XCTAssertEqual(standard.resolvedRenderSpec().glassStyle, .regular)
        XCTAssertEqual(standard.resolvedRenderSpec().neutralTintAlpha, 0, accuracy: 0.0001)
        XCTAssertEqual(standard.resolvedRenderSpec().accentTintAlpha, 0, accuracy: 0.0001)
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let standardLight = try XCTUnwrap(standard.resolvedTintColor(for: light)?.usingColorSpace(.sRGB))
        XCTAssertEqual(standardLight.alphaComponent, 0.055, accuracy: 0.0001)
        XCTAssertNil(standard.resolvedTintColor(for: dark))

        let frosted = LiquidGlassAppearance(translucency: 25, usesAccentTint: false)
        XCTAssertEqual(frosted.resolvedRenderSpec().glassStyle, .regular)
        XCTAssertGreaterThan(frosted.resolvedRenderSpec().neutralTintAlpha, 0.3)
        let frostedLight = try XCTUnwrap(frosted.resolvedTintColor(for: light)?.usingColorSpace(.sRGB))
        let frostedDark = try XCTUnwrap(frosted.resolvedTintColor(for: dark)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(frostedLight.redComponent, frostedDark.redComponent + 0.5)

        let clear = LiquidGlassAppearance(translucency: 85, usesAccentTint: false)
        XCTAssertEqual(clear.resolvedRenderSpec().glassStyle, .clear)
        XCTAssertGreaterThan(clear.resolvedRenderSpec().neutralTintAlpha, 0)
        XCTAssertLessThan(clear.resolvedRenderSpec().neutralTintAlpha, frosted.resolvedRenderSpec().neutralTintAlpha)

        let pureClear = LiquidGlassAppearance(translucency: 100, usesAccentTint: false)
        XCTAssertEqual(pureClear.resolvedRenderSpec().glassStyle, .clear)
        let pureClearLight = try XCTUnwrap(pureClear.resolvedTintColor(for: light)?.usingColorSpace(.sRGB))
        XCTAssertEqual(pureClearLight.alphaComponent, 0.055, accuracy: 0.0001)
        XCTAssertNil(pureClear.resolvedTintColor(for: dark))

        let accentedStandard = LiquidGlassAppearance(translucency: 50, usesAccentTint: true)
        XCTAssertGreaterThan(accentedStandard.resolvedRenderSpec().accentTintAlpha, 0)
        XCTAssertNotNil(accentedStandard.resolvedTintColor(for: light))
    }
}
