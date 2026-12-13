import AppKit
import XCTest
@testable import StatusTrioCore

final class MenuBarMetricColorResolverTests: XCTestCase {
    // MARK: - Hardware metrics

    func testRecommendedFallback() {
        let color = MenuBarMetricColorResolver.sourceColor(
            for: .cpuUsage,
            overrides: [:],
            batteryContext: .preview(),
            darkAppearance: false
        )
        XCTAssertEqual(color, HardwareRingColorConfiguration.recommendedBaseColor(for: .cpuUsage))
    }

    func testUserOverride() {
        let override = IconRGBA(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        let color = MenuBarMetricColorResolver.sourceColor(
            for: .cpuUsage,
            overrides: [.cpuUsage: override],
            batteryContext: .preview(),
            darkAppearance: false
        )
        XCTAssertEqual(color, override)
    }

    func testPrimaryAdaptiveOverrideResolvesToSystemInk() {
        XCTAssertNil(MenuBarMetricColorResolver.sourceColor(
            for: .cpuUsage,
            overrides: [.cpuUsage: .primaryAdaptive],
            batteryContext: .preview(),
            darkAppearance: false
        ))
        XCTAssertNil(MenuBarMetricColorResolver.sourceColor(
            for: .outputVolume,
            overrides: [.volume: .primaryAdaptive],
            batteryContext: .preview(),
            darkAppearance: true
        ))
    }

    func testSemiTransparentOverrideKeepsItsAlpha() {
        let override = IconRGBA(red: 0, green: 0, blue: 0, alpha: 0.4)
        XCTAssertEqual(
            MenuBarMetricColorResolver.sourceColor(
                for: .cpuUsage,
                overrides: [.cpuUsage: override],
                batteryContext: .preview(),
                darkAppearance: false
            ),
            override
        )
    }

    func testTextMetricHasNoSourceColor() {
        XCTAssertNil(MenuBarMetricColorResolver.sourceColor(
            for: .wifiConnectionStatus,
            overrides: [:],
            batteryContext: .preview(),
            darkAppearance: false
        ))
        XCTAssertFalse(MenuBarMetricColorResolver.hasSourceColor(for: .wifiConnectionStatus))
    }

    func testMetricsWithoutDataColourHideTheInheritOption() {
        // Disk, power and brightness have no ring colour to inherit.
        XCTAssertFalse(MenuBarMetricColorResolver.hasSourceColor(for: .diskUsagePercent))
        XCTAssertFalse(MenuBarMetricColorResolver.hasSourceColor(for: .systemPower))
        XCTAssertFalse(MenuBarMetricColorResolver.hasSourceColor(for: .screenBrightness))
        XCTAssertTrue(MenuBarMetricColorResolver.hasSourceColor(for: .batteryLevel))
        XCTAssertTrue(MenuBarMetricColorResolver.hasSourceColor(for: .cpuUsage))
        XCTAssertTrue(MenuBarMetricColorResolver.hasSourceColor(for: .outputVolume))
    }

    // MARK: - Battery mirrors the ring's status palette

    private func batteryContext(
        level: Int = 80,
        charging: Bool = false,
        connected: Bool = false,
        lowPower: Bool = false,
        highPower: Bool = false,
        options: BatteryIconOptions = .standard
    ) -> MenuBarBatteryContext {
        MenuBarBatteryContext(
            battery: BatteryStatus(
                rawPercentage: level,
                isPresent: true,
                isCharging: charging,
                isLowPowerMode: lowPower,
                isConnectedToPower: connected
            ),
            isHighPowerMode: highPower,
            options: options
        )
    }

    private func palette(dark: Bool = false, options: BatteryIconOptions = .standard) -> BatteryStatusColorPalette {
        BatteryStatusColorPalette
            .resolved(dark: dark)
            .applying(options.batteryStatusColors, darkAppearance: dark)
    }

    private func batteryColor(
        _ context: MenuBarBatteryContext,
        dark: Bool = false
    ) -> IconRGBA? {
        MenuBarMetricColorResolver.sourceColor(
            for: .batteryLevel,
            overrides: [:],
            batteryContext: context,
            darkAppearance: dark
        )
    }

    private func rgba(_ color: CGColor) -> IconRGBA {
        let converted = NSColor(cgColor: color)!.usingColorSpace(.sRGB)!
        return IconRGBA(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }

    func testDischargingInheritsTheSystemInk() {
        // The ring draws a discharging battery in the system label colour, so
        // the menu bar must stay a template layer instead of a fixed green.
        XCTAssertNil(batteryColor(batteryContext(level: 80)))
        XCTAssertNil(batteryColor(batteryContext(level: 80), dark: true))
    }

    func testCriticalUsesTheRingRed() {
        XCTAssertEqual(
            batteryColor(batteryContext(level: 10)),
            rgba(palette().critical)
        )
    }

    func testLowPowerUsesTheRingYellow() {
        XCTAssertEqual(
            batteryColor(batteryContext(level: 80, lowPower: true)),
            rgba(palette().lowPower)
        )
    }

    func testChargingUsesTheRingGreen() {
        XCTAssertEqual(
            batteryColor(batteryContext(level: 50, charging: true, connected: true)),
            rgba(palette().charging)
        )
    }

    func testConnectedWithoutChargingUsesTheConnectedColour() {
        XCTAssertEqual(
            batteryColor(batteryContext(level: 50, connected: true)),
            rgba(palette().connected)
        )
    }

    func testHighPowerModeUsesTheRingBlue() {
        XCTAssertEqual(
            batteryColor(batteryContext(level: 80, highPower: true)),
            rgba(palette().highPower)
        )
    }

    func testStatusColoursOffStaysSystemInk() {
        let options = BatteryIconOptions(
            showsPercentage: true,
            showsChargingIndicator: true,
            showsChargingEffect: true,
            showsChargingBoltHeartbeat: true,
            splitGapProgress: false,
            usesStatusColors: false,
            criticalThreshold: 20,
            connectedIndicator: .plug,
            fullThreshold: 100,
            textScale: 1,
            ringStrokeScale: 1
        )
        XCTAssertNil(batteryColor(batteryContext(level: 10, options: options)))
        XCTAssertNil(batteryColor(batteryContext(level: 50, charging: true, options: options)))
    }

    func testCustomDischargingColourIsInherited() {
        var colors = BatteryStatusColors.standard
        colors.discharging = .custom(BatteryStatusColorComponents(hue: 0, saturation: 0.8, brightness: 0.9))
        let options = BatteryIconOptions(usesStatusColors: true, batteryStatusColors: colors)
        XCTAssertEqual(
            batteryColor(batteryContext(level: 80, options: options)),
            rgba(palette(options: options).discharging)
        )
    }

    // MARK: - Applied line colour

    func testAppliedColorFixedWins() {
        let fixed = ColorValue(red: 0.2, green: 0.4, blue: 1, alpha: 1)
        let source = IconRGBA(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(
            MenuBarMetricColorResolver.appliedColor(line: .fixed(fixed), source: source),
            IconRGBA(red: 0.2, green: 0.4, blue: 1, alpha: 1)
        )
        XCTAssertEqual(
            MenuBarMetricColorResolver.appliedColor(line: .inheritSource, source: source),
            source
        )
        XCTAssertNil(
            MenuBarMetricColorResolver.appliedColor(line: .systemDefault, source: source)
        )
    }

    func testFixedColourIsNotTreatedAsThePrimarySentinel() {
        let fixed = ColorValue(red: 0, green: 0, blue: 0, alpha: 0.5)
        XCTAssertEqual(
            MenuBarMetricColorResolver.appliedColor(line: .fixed(fixed), source: nil),
            IconRGBA(red: 0, green: 0, blue: 0, alpha: 0.5)
        )
    }
}
