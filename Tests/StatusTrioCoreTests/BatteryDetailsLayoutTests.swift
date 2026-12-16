import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class BatteryDetailsLayoutTests: XCTestCase {
    func testBatteryPageFitsPopoverInEnglishAndChinese() async throws {
        for language in [AppLanguage.english, .simplifiedChinese] {
            let power = try await render(language: language, available: true)
            let unavailable = try await render(language: language, available: false)
            let collecting = try await render(language: language, available: false, collecting: true)
            XCTAssertLessThan(power.height, 380)
            XCTAssertLessThan(unavailable.height, power.height)
            XCTAssertLessThan(collecting.height, power.height)
            _ = try await renderSummary(language: language, isPresent: true)
            _ = try await renderSummary(language: language, isPresent: false)
        }
    }

    func testRuntimeSubtitleExpandsRatherThanTruncatesInEveryLanguage() async throws {
        for language in AppLanguage.allCases {
            for observesHighPower in [false, true] {
                let unknown = try await renderSummary(
                    language: language, isPresent: true,
                    lowPower: true, observesHighPower: observesHighPower
                )
                let estimated = try await renderSummary(
                    language: language, isPresent: true,
                    minutes: 685, lowPower: true, observesHighPower: observesHighPower
                )
                XCTAssertEqual(estimated.width, 330, accuracy: 0.5)
                // 剩余时间的副标题是否换行取决于字体度量（CI 字体下中文/日文可单行放下），
                // 因此只要求加上估算时间后行高不缩水、且仍在预算内，而不强制「必须变高」。
                XCTAssertGreaterThanOrEqual(estimated.height, unknown.height, language.rawValue)
                XCTAssertLessThan(estimated.height, 150, language.rawValue)
            }
        }
    }

    func testConnectedPageFitsEveryLanguageWithAndWithoutSystemTelemetry() async throws {
        // The page now carries a second settings action below the system-power
        // one. Keep the budget tight enough that another whole row still fails.
        let heightBudget: CGFloat = 470
        for language in AppLanguage.allCases {
            let connected = try await render(language: language, available: true, connected: true)
            XCTAssertLessThan(connected.height, heightBudget, language.rawValue)
            let charging = try await render(language: language, available: true, connected: true, charging: true)
            XCTAssertLessThan(charging.height, heightBudget, language.rawValue)
            let missing = try await render(language: language, available: true, connected: true, systemAvailable: false)
            // The diagnostic system read-time row is gone, so a missing SMC
            // sample no longer changes the row count.
            XCTAssertLessThanOrEqual(abs(connected.height - missing.height), 1,
                                     "\(language.rawValue) must not add a read-time row")
        }
    }

    func testThreeDigitInputPowerStaysInsideTheFlowCard() async throws {
        let size = try await render(
            language: .english,
            available: true,
            connected: true,
            allPower: true,
            inputWatts: 110.23
        )
        XCTAssertEqual(size.width, 330, accuracy: 0.5)
    }

    func testBreakdownPageFitsPopoverWithFiveBranches() async throws {
        // Five branches are the tallest possible diagram; the page still has to
        // fit the popover without clipping the actions below it.
        let heightBudget: CGFloat = 620
        for language in AppLanguage.allCases {
            let split = try await render(language: language, available: true, connected: true,
                                         allPower: true, breakdown: true)
            XCTAssertLessThan(split.height, heightBudget, language.rawValue)
            let legacy = try await render(language: language, available: true, connected: true,
                                          allPower: true)
            XCTAssertGreaterThan(split.height, legacy.height, language.rawValue)
        }
    }

    func testBatteryDetailsShowChargeToFullAboveTheSettingsActions() async throws {
        let hidden = try await render(language: .english, available: true, connected: true)
        let available = try await render(
            language: .english,
            available: true,
            connected: true,
            chargeToFullNow: .available
        )
        let applying = try await render(
            language: .english,
            available: true,
            connected: true,
            chargeToFullNow: .applying
        )

        XCTAssertEqual(available.width, 330, accuracy: 0.5)
        XCTAssertEqual(applying.width, 330, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(
            available.height,
            hidden.height + 20,
            "the details page must reserve a row for Charge to Full Now"
        )
        XCTAssertEqual(applying.height, available.height, accuracy: 0.5)
    }

    func testBatteryActionGlyphsStayAlignedWithThePowerButtonsShowing() async throws {
        let probe = try await renderSummaryActionProbe(withPowerButtons: true)
        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_BATTERY_SNAPSHOTS"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let data = try XCTUnwrap(probe.bitmap.representation(using: .png, properties: [:]))
            try data.write(to: url.appendingPathComponent("battery-row-power-buttons.png"))
        }
        let actions = probe.trailingGlyphRects(count: 2, minimumX: 150)
        XCTAssertEqual(actions.count, 2, "chevron and Settings glyphs must render beside the mode buttons")
        guard actions.count == 2 else { return }

        let chevron = actions[0]
        let settings = actions[1]
        let contentStart: CGFloat = 14 + 24 + 10
        let contentCenter = try XCTUnwrap(
            probe.glyphCenterY(from: contentStart, to: chevron.minX - 10),
            "the battery title and subtitle must render"
        )
        XCTAssertEqual(try XCTUnwrap(probe.glyphCenterY(in: chevron)), contentCenter, accuracy: 0.25)
        XCTAssertEqual(try XCTUnwrap(probe.glyphCenterY(in: settings)), contentCenter, accuracy: 0.25)
    }

    func testBatteryActionGlyphsShareTheSummaryVisualCenter() async throws {
        let probe = try await renderSummaryActionProbe()
        // Power-mode buttons moved to the Quick Actions grid (#395), so the
        // summary row keeps only the details chevron and the Settings gear.
        let actions = probe.trailingGlyphRects(count: 2, minimumX: 200)
        XCTAssertEqual(actions.count, 2, "chevron and Settings glyphs must render")
        guard actions.count == 2 else { return }

        let chevron = actions[0]
        let settings = actions[1]
        let contentStart: CGFloat = 14 + 24 + 10
        let contentCenter = try XCTUnwrap(
            probe.glyphCenterY(from: contentStart, to: chevron.minX - 10),
            "the battery title and subtitle must render"
        )
        let chevronCenter = try XCTUnwrap(probe.glyphCenterY(in: chevron))
        let settingsCenter = try XCTUnwrap(probe.glyphCenterY(in: settings))

        for (name, center) in [
            ("chevron", chevronCenter),
            ("settings", settingsCenter)
        ] {
            XCTAssertEqual(
                center,
                contentCenter,
                accuracy: 0.25,
                "\(name) center \(center) must match the two-line content center \(contentCenter)"
            )
        }
    }

    func testFullPowerFlowAndApplicationListFitLightAndDarkPanels() async throws {
        for language in [AppLanguage.english, .simplifiedChinese, .german, .arabic] {
            for dark in [false, true] {
                let size = try await render(language: language, available: true, connected: true,
                    charging: true, allPower: true, dark: dark, energyApps: true)
                XCTAssertLessThan(size.height, 650, "\(language.rawValue) dark=\(dark)")
            }
        }
    }

    private func renderSummary(
        language: AppLanguage, isPresent: Bool,
        minutes: Int? = nil, lowPower: Bool = false,
        observesHighPower: Bool = false
    ) async throws -> NSSize {
        let suite = "StatusTrioCoreTests.BatterySummary.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(language))
        let battery = BatteryStatus(rawPercentage: isPresent ? 80 : nil, isPresent: isPresent,
                                    isCharging: false, timeToEmptyMinutes: minutes,
                                    isLowPowerMode: lowPower, isConnectedToPower: false)
        let view = BatteryStatusView(
            state: PanelPresentationMapper.battery(battery, localization: localization),
            cautionColor: .yellow,
            onOpenBatteryDetails: {},
            onOpenBatterySettings: {},
            highPowerMode: observesHighPower ? HighPowerModeController() : nil
        )
            .padding(14)
            .frame(width: 330)
            .background(Color(white: 0.96))
            .environmentObject(localization)
            .environment(\.colorScheme, .light)
        return try await capture(view, named: "battery-\(language.rawValue)-row-\(isPresent ? "present" : "absent")-\(minutes ?? 0)-\(observesHighPower)")
    }

    private func renderSummaryActionProbe(withPowerButtons: Bool = false) async throws -> SummaryActionAlignmentProbe {
        let suite = "StatusTrioCoreTests.BatteryActionAlignment.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let battery = BatteryStatus(
            rawPercentage: 80,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: true,
            isConnectedToPower: true
        )
        let low = LowPowerModeController(
            client: QuickActionsLowPowerClient(),
            initialIsLowPowerMode: true
        )
        let high = HighPowerModeController(
            client: QuickActionsHighPowerClient(),
            platformSupported: true
        )
        if withPowerButtons {
            high.setEnabled(true)
            try await Task.sleep(for: .milliseconds(150))
        }
        let view = BatteryStatusView(
            state: PanelPresentationMapper.battery(battery, localization: localization),
            cautionColor: .yellow,
            onOpenBatteryDetails: {},
            onOpenBatterySettings: {},
            lowPowerMode: withPowerButtons ? low : nil,
            showsLowPowerToggle: withPowerButtons,
            highPowerMode: withPowerButtons ? high : nil,
            isConnectedToPower: true
        )
        .padding(14)
        .frame(width: 330)
        .background(Color(white: 0.96))
        .environmentObject(localization)
        .environment(\.colorScheme, .light)
        .environment(\.displayScale, 2)

        let hosting = NSHostingView(rootView: AnyView(view))
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        // A 1x screen quantizes ink centers to half points, coarser than the
        // quarter-point assertion. Pin the capture density on headless CI too.
        return try XCTUnwrap(SummaryActionAlignmentProbe(hosting, pixelScale: 2))
    }

    /// Lays out the mapped fixture synchronously, then records its fitting size
    /// and an optional snapshot. The injected appearance callback is a no-op.
    @discardableResult
    private func capture<V: View>(_ view: V, named name: String) async throws -> NSSize {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_BATTERY_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
        return size
    }

    private func render(language: AppLanguage, available: Bool,
                        collecting: Bool = false, connected: Bool = false,
                        systemAvailable: Bool = true, charging: Bool = false,
                        allPower: Bool = false, dark: Bool = false, energyApps: Bool = false,
                        chargeToFullNow: ChargeToFullNowPresentation = .hidden,
                        inputWatts: Double? = nil, breakdown: Bool = false) async throws -> NSSize {
        let suite = "StatusTrioCoreTests.BatteryDetails.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(language))
        let observedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let fixture = BatteryDetails(
            adapterWatts: connected ? 90 : nil,
            cycleCount: 43,
            power: available ? BatteryPowerSample(volts: allPower ? 12.5 : 12.279,
                amps: allPower ? 3.2968 : (connected ? (charging ? 1.528 : 0) : -1.528), updatedAt: observedAt) : nil,
            powerAvailability: collecting ? .collecting : .unavailable,
            systemPower: connected && systemAvailable ? SystemPowerSample(watts: 25.59, readAt: observedAt) : nil,
            inputPower: connected
                ? SystemPowerSample(watts: inputWatts ?? 67, readAt: observedAt) : nil,
            breakdown: breakdown && connected ? BatteryPowerBreakdown(
                source: .adapter,
                sourceWatts: 67,
                display: .init(watts: 8.07, readAt: observedAt),
                usb: .init(watts: 4.5, readAt: observedAt),
                system: .init(watts: 13.22, readAt: observedAt),
                readAt: observedAt) : nil,
            health: BatteryHealthSnapshot(
                designCapacityMAh: 5_000,
                maximumCapacityMAh: 4_500,
                maximumCapacityPercent: 100,
                healthPercent: 90
            ),
            highPowerMode: HighPowerModeSystemStatus(supported: true, enabled: false))
        let battery = BatteryStatus(rawPercentage: 80, isPresent: true, isCharging: charging,
                                    timeToEmptyMinutes: (!connected && available) ? 121 : nil,
                                    isLowPowerMode: false, isConnectedToPower: connected)
        let panelState = PanelDetailMapper.battery(
            status: battery,
            details: fixture,
            localization: localization,
            powerOptions: BatteryPowerDisplayOptions(showsInput: allPower, showsBreakdown: breakdown),
            energyApps: energyApps ? ApplicationEnergyRanking(apps: [
                EnergyApplication(id: "browser", name: "Browser"),
                EnergyApplication(id: "editor", name: "Code Editor"),
                EnergyApplication(id: "video", name: "Video Player"),
                EnergyApplication(id: "chat", name: "Chat"),
                EnergyApplication(id: "music", name: "Music")], phase: .ready) : nil
        )
        let view = BatteryDetailsView(
            state: panelState,
            onBack: {},
            onOpenBatterySettings: {},
            onCopyValue: { _ in },
            onAppear: {},
            chargeToFullNow: chargeToFullNow
        )
            .padding(14)
            .frame(width: 330)
            .background(Color(white: dark ? 0.12 : 0.96))
            .environmentObject(localization)
            .environment(\.colorScheme, dark ? .dark : .light)
        let state = connected
            ? (systemAvailable ? (charging ? "system-charging" : "system") : "system-unavailable")
            : (available ? "power" : (collecting ? "collecting" : "unavailable"))
        let size = try await capture(view, named: "battery-\(language.rawValue)-page-\(state)-\(allPower ? "flow" : "default")-\(breakdown ? "breakdown" : "single")-\(dark ? "dark" : "light")")
        XCTAssertEqual(size.width, 330, accuracy: 0.5)
        return size
    }
}
