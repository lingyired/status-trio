import AppKit
import XCTest
@testable import StatusTrioCore

/// Issue #406: the app-wide appearance choice must reach the app's own windows
/// without ever touching `NSApp.appearance`, which the menu bar status item and
/// the Dock icon read for their template rendering.
@MainActor
final class StatusTrioAppearanceTests: XCTestCase {
    func testEachChoiceMapsToTheExpectedWindowAppearance() {
        XCTAssertNil(StatusTrioAppearance.system.nsAppearance)
        XCTAssertEqual(
            StatusTrioAppearance.light.nsAppearance?.name,
            NSAppearance.Name.aqua
        )
        XCTAssertEqual(
            StatusTrioAppearance.dark.nsAppearance?.name,
            NSAppearance.Name.darkAqua
        )
    }

    func testStoreDefaultsToSystemAndPersistsEveryChoice() {
        withDefaults { defaults in
            let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            XCTAssertEqual(store.statusTrioAppearance, .system)

            for choice in [StatusTrioAppearance.dark, .light, .system] {
                store.statusTrioAppearance = choice
                XCTAssertEqual(defaults.string(forKey: "statusTrioAppearance"), choice.rawValue)
                XCTAssertEqual(
                    SettingsStore(defaults: defaults, systemChargeLimit: { nil }).statusTrioAppearance,
                    choice
                )
            }
        }
    }

    func testUnknownStoredValueFallsBackToSystem() {
        withDefaults { defaults in
            defaults.set("midnight", forKey: "statusTrioAppearance")
            XCTAssertEqual(
                SettingsStore(defaults: defaults, systemChargeLimit: { nil }).statusTrioAppearance,
                .system
            )
            XCTAssertEqual(StatusTrioAppearance.persisted(in: defaults), .system)
        }
    }

    func testChoosingAnAppearanceUpdatesRegisteredWindowsOnly() {
        withDefaults { defaults in
            let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            let registered = [
                NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true),
                NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true),
            ]
            // Stands in for the status item / Dock surface: never registered, so
            // it must keep following the system appearance.
            let unregistered = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                styleMask: .borderless,
                backing: .buffered,
                defer: true
            )

            let originalAppAppearance = NSApplication.shared.appearance
            defer { NSApplication.shared.appearance = originalAppAppearance }
            let appAppearanceNameBefore = NSApplication.shared.appearance?.name

            let binding = AppWindowAppearance(settings: store) { registered }
            XCTAssertTrue(registered.allSatisfy { $0.appearance == nil })

            store.statusTrioAppearance = .dark
            XCTAssertTrue(
                registered.allSatisfy {
                    ($0.appearance?.name) == NSAppearance.Name.darkAqua
                }
            )
            XCTAssertNil(unregistered.appearance)
            XCTAssertEqual(NSApplication.shared.appearance?.name, appAppearanceNameBefore)

            store.statusTrioAppearance = .light
            XCTAssertTrue(
                registered.allSatisfy {
                    ($0.appearance?.name) == NSAppearance.Name.aqua
                }
            )
            XCTAssertNil(unregistered.appearance)

            store.statusTrioAppearance = .system
            XCTAssertTrue(registered.allSatisfy { $0.appearance == nil })
            XCTAssertEqual(NSApplication.shared.appearance?.name, appAppearanceNameBefore)
            withExtendedLifetime(binding) {}
        }
    }

    func testLateCreatedWindowPicksUpTheCurrentChoice() {
        withDefaults { defaults in
            let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
            store.statusTrioAppearance = .dark
            var window: NSWindow? = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                styleMask: .borderless,
                backing: .buffered,
                defer: true
            )
            let binding = AppWindowAppearance(settings: store) {
                window.map { [$0] } ?? []
            }
            window?.appearance = nil
            binding.applyCurrent()
            XCTAssertEqual(window?.appearance?.name, NSAppearance.Name.darkAqua)
            withExtendedLifetime(binding) {}
        }
    }

    func testAlertCarriesTheChosenAppearance() {
        let alert = NSAlert()
        alert.applyingStatusTrioAppearance(.dark)
        XCTAssertEqual(alert.window.appearance?.name, NSAppearance.Name.darkAqua)
        alert.applyingStatusTrioAppearance(.system)
        XCTAssertNil(alert.window.appearance)
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "StatusTrioAppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }
}
