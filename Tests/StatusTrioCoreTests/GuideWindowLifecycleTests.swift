import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class GuideWindowLifecycleTests: VisibleUITestCase {
    #if DEBUG
    func testBackgroundGuideUsesFirstRunPolicyWithoutActivation() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let settings = SettingsStore(defaults: fixture.defaults)
        let application = LifecycleActivationApplication()
        var presentations: [SettingsWindowPresentation] = []
        let controller = OnboardingWindowController(
            settings: settings,
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(application: application),
            backgroundUITesting: BackgroundUITestingConfiguration(
                arguments: ["--background-ui-testing"]
            ),
            presentWindow: { window, presentation in
                presentations.append(presentation)
                presentation.present(window)
            }
        )

        XCTAssertTrue(controller.showIfNeeded())
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }

        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(presentations, [.background])
        XCTAssertTrue(application.policies.isEmpty)
        XCTAssertTrue(settings.hasCompletedIconGuideOnboarding)
    }

    func testBackgroundGuideDoesNotPresentWhenFirstRunPolicyIsComplete() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let settings = SettingsStore(defaults: fixture.defaults)
        settings.hasCompletedIconGuideOnboarding = true
        settings.completeTelemetryConsent(sharesAnalytics: false)
        var presentations: [SettingsWindowPresentation] = []
        let controller = OnboardingWindowController(
            settings: settings,
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(
                application: LifecycleActivationApplication()
            ),
            backgroundUITesting: BackgroundUITestingConfiguration(
                arguments: ["--background-ui-testing"]
            ),
            presentWindow: { _, presentation in presentations.append(presentation) }
        )

        XCTAssertFalse(controller.showIfNeeded())
        XCTAssertNil(controller.window)
        XCTAssertTrue(presentations.isEmpty)
    }
    #endif

    func testNormalGuideKeepsActivatingPresentationAndRegularPolicy() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let application = LifecycleActivationApplication()
        var presentations: [SettingsWindowPresentation] = []
        let controller = OnboardingWindowController(
            settings: SettingsStore(defaults: fixture.defaults),
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(application: application),
            presentWindow: { window, presentation in
                presentations.append(presentation)
                presentation.present(window)
            }
        )

        XCTAssertTrue(controller.showIfNeeded())
        let window = try XCTUnwrap(controller.window)
        window.close()

        XCTAssertEqual(presentations, [.activating])
        XCTAssertEqual(application.policies.first, .regular)
        XCTAssertEqual(application.policies.last, .accessory)
    }

    func testOnboardingWindowSizesToContentHeight() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let controller = OnboardingWindowController(
            settings: SettingsStore(defaults: fixture.defaults),
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(
                application: LifecycleActivationApplication()
            )
        )

        controller.show()
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        // Let the deferred content-height resize run.
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(window.contentView?.frame.size.width, IconGuideOnboardingView.contentWidth)
        XCTAssertTrue(window.contentView is NSHostingView<LocalizedRootView<IconGuideOnboardingView>>)
        XCTAssertEqual(window.contentView?.intrinsicContentSize, NSSize(width: -1, height: -1))
        XCTAssertEqual(window.contentView?.autoresizingMask, [.width, .height])

        let height = window.contentRect(forFrameRect: window.frame).height
        XCTAssertGreaterThanOrEqual(height, OnboardingWindowController.minimumContentHeight - 0.5)
        XCTAssertLessThan(
            height,
            OnboardingWindowController.contentSize.height,
            "window should hug the content instead of the fixed default height"
        )
    }

    func testOnboardingContentFitsItsFixedWindow() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let settings = SettingsStore(defaults: fixture.defaults)
        XCTAssertEqual(settings.telemetryConsentVersion, 0)

        for language in AppLanguage.allCases {
            let localization = Localization(
                defaults: fixture.defaults,
                preferredLanguages: [language.rawValue]
            )
            var heights: [IconGuidePage: CGFloat] = [:]
            for page in IconGuidePage.allCases {
                let view = IconGuideOnboardingView(
                    settings: settings,
                    initialPage: page,
                    onCustomize: {},
                    onDone: {}
                )
                .environmentObject(localization)
                let hostingController = NSHostingController(rootView: view)
                hostingController.sizingOptions = [.preferredContentSize]
                hostingController.view.layoutSubtreeIfNeeded()

                let preferredSize = hostingController.preferredContentSize
                heights[page] = preferredSize.height
                XCTAssertLessThanOrEqual(
                    preferredSize.height,
                    OnboardingWindowController.contentSize.height,
                    "\(language.rawValue) \(page)"
                )
            }
            // The setup page's lists scroll inside a fixed height, tuned to
            // sit inside the first two pages' height range: it must neither
            // grow the window nor end visibly shorter than the earlier pages.
            let firstTwoMax = max(
                heights[.anatomy] ?? 0,
                heights[.states] ?? 0
            )
            let firstTwoMin = min(
                heights[.anatomy] ?? 0,
                heights[.states] ?? 0
            )
            XCTAssertLessThanOrEqual(
                heights[.setup] ?? .infinity,
                firstTwoMax + 0.5,
                "\(language.rawValue): the setup page must not grow the window"
            )
            XCTAssertGreaterThanOrEqual(
                heights[.setup] ?? 0,
                firstTwoMin - 0.5,
                "\(language.rawValue): the setup page must not be shorter than the earlier pages"
            )
        }
    }

    func testOnboardingCloseReleasesWindowAndHostingContentAfterDrain() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let application = LifecycleActivationApplication()
        let controller = OnboardingWindowController(
            settings: SettingsStore(defaults: fixture.defaults),
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(application: application)
        )

        let probes = try showAndCloseProbedWindow(controller: controller)

        XCTAssertNil(controller.window)
        XCTAssertNil(probes.window.value)
        XCTAssertNil(probes.contentView.value)
        XCTAssertNil(probes.hostingView.value)
        XCTAssertEqual(application.policies.last, .accessory)
    }

    func testRepeatedOnboardingShowCloseDoesNotAccumulateWindows() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.tearDown() }
        let controller = OnboardingWindowController(
            settings: SettingsStore(defaults: fixture.defaults),
            localization: Localization(
                defaults: fixture.defaults,
                preferredLanguages: ["en"]
            ),
            activationPolicy: AppActivationPolicy(
                application: LifecycleActivationApplication()
            )
        )

        for _ in 0..<5 {
            let probes = try showAndCloseProbedWindow(controller: controller)

            XCTAssertNil(controller.window)
            XCTAssertNil(probes.window.value)
            XCTAssertNil(probes.contentView.value)
            XCTAssertNil(probes.hostingView.value)
        }
    }
}

@MainActor
private struct GuideWindowProbes {
    let window: DeinitProbeRef<NSWindow>
    let contentView: DeinitProbeRef<NSView>
    let hostingView: DeinitProbeRef<NSView>
}

@MainActor
private func showAndCloseProbedWindow(
    controller: OnboardingWindowController
) throws -> GuideWindowProbes {
    let probes = MainActor.assumeIsolated {
        autoreleasepool { () -> GuideWindowProbes in
            controller.show()
            let window = controller.window!
            let contentView = window.contentView!
            let probes = GuideWindowProbes(
                window: DeinitProbe.track(window),
                contentView: DeinitProbe.track(contentView),
                hostingView: DeinitProbe.track(contentView)
            )

            window.close()
            drainRunLoop()
            return probes
        }
    }
    XCTAssertNil(controller.window)
    return probes
}

@MainActor
private struct DefaultsFixture {
    let defaults: UserDefaults
    private let suiteName: String

    init() throws {
        suiteName = "StatusTrioCoreTests.GuideWindow.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    func tearDown() {
        defaults.removeTestSuite(named: suiteName)
    }
}

@MainActor
private func drainRunLoop() {
    autoreleasepool {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}

@MainActor
private final class LifecycleActivationApplication: ApplicationActivationPolicyApplying {
    private(set) var policies: [NSApplication.ActivationPolicy] = []
    private(set) var currentActivationPolicy: NSApplication.ActivationPolicy = .accessory

    func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool {
        policies.append(activationPolicy)
        guard currentActivationPolicy != activationPolicy else { return false }
        currentActivationPolicy = activationPolicy
        return true
    }
}
