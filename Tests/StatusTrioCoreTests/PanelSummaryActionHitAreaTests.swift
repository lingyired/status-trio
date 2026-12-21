import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The trailing summary-row actions paint a 30 pt slot and a hover wash, so the
/// whole slot has to accept the click. An SF Symbol inside a Button otherwise
/// keeps only its ink bounds as the hit shape: the network row's tiny chevron
/// lit up under the pointer but missed almost every click.
@MainActor
final class PanelSummaryActionHitAreaTests: XCTestCase {
    func testNetworkRowTrailingSlotsAndTitleAllAcceptClicksAcrossTheirArea() throws {
        let suite = "PanelSummaryActionHitAreaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])

        var detailOpens = 0
        var powerSets: [Bool] = []
        var settingsOpens = 0
        let view = NetworkStatusView(
            showsWiFiPowerControl: true,
            wifiPowerIsOn: true,
            wifiPowerCanSet: true,
            wifiPowerRequiresConfirmation: false,
            wifiPowerFailed: false,
            onSetWiFiPower: { powerSets.append($0) },
            state: PanelSummaryState(
                title: "Example Network",
                subtitle: "5 GHz · -47 dBm",
                measurements: nil,
                symbol: .symbol(name: "wifi", variableValue: nil, fallback: nil),
                tint: .secondary,
                accessibilityLabel: "Example Network",
                accessibilityValue: "5 GHz · -47 dBm",
                showsSettings: true,
                intent: .wifiDetails
            ),
            onOpenWiFiDetails: { _ in detailOpens += 1 },
            onOpenWiredDetails: {},
            onRequestNameAccess: {},
            onOpenWiFiSettings: { settingsOpens += 1 },
            onOpenNetworkSettings: {},
            onOpenLocationSettings: {}
        )
        .padding(14)
        .frame(width: 330)
        .environmentObject(localization)

        let hosting = NSHostingView(rootView: view)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 330, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        // Offscreen so ordinary test runs never show a window.
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        let slot = PanelSummaryActionMetrics.actionSlot
        let gap = PanelSummaryActionMetrics.actionSpacing
        let rowMaxX = hosting.bounds.width - 14
        let gearMinX = rowMaxX - slot
        let powerMinX = gearMinX - gap - slot
        let chevronMinX = powerMinX - gap - slot

        try click(atX: powerMinX + 4, in: hosting, window: panel)
        XCTAssertEqual(powerSets, [false], "power must accept a click near its slot edge")

        try click(atX: chevronMinX + 4, in: hosting, window: panel)
        XCTAssertEqual(detailOpens, 1, "chevron must accept a click near its slot edge")

        try click(atX: gearMinX + 4, in: hosting, window: panel)
        XCTAssertEqual(settingsOpens, 1, "settings must accept a click near its slot edge")

        try click(atX: 60, in: hosting, window: panel)
        XCTAssertEqual(detailOpens, 2, "the row title still opens the detail page")
    }

    private func click(atX x: CGFloat, in hosting: NSView, window: NSWindow) throws {
        let local = NSPoint(x: x, y: hosting.bounds.height / 2)
        let point = hosting.convert(local, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
            window.sendEvent(event)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}
