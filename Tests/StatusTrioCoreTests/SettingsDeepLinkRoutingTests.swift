import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The menu-bar instance deep link, exercised without a Settings window.
///
/// Route assertions that depend on a real Settings window live in
/// `SettingsWindowControllerTests`, which is a `VisibleUITestCase` and skipped by
/// default. These tests run in the default suite instead: `resolvedRoute` is
/// asserted directly, and the two instance pages are hosted together in one
/// `NSHostingView` to prove that the page receiving the notification owns the
/// link while the other page leaves it queued.
@MainActor
final class SettingsDeepLinkRoutingTests: XCTestCase {
    // MARK: - Fixtures

    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.SettingsDeepLinkRouting.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func clear(_ suite: (defaults: UserDefaults, name: String)) {
        suite.defaults.removePersistentDomain(forName: suite.name)
    }

    private func makeLocalization(_ defaults: UserDefaults) -> Localization {
        Localization(defaults: defaults, preferredLanguages: ["en"])
    }

    private func makeStatusStore() -> SystemStatusStore {
        SystemStatusStore(
            batteryMonitor: DeepLinkBatteryMonitorStub(),
            wifiMonitor: DeepLinkWiFiMonitorStub(),
            volumeMonitor: DeepLinkVolumeMonitorStub()
        )
    }

    private func ringInstance(store: SettingsStore) -> MenuBarInstance {
        MenuBarInstance(
            name: "Ring",
            content: .ring(IconLayerFields(settings: store))
        )
    }

    private func textInstance() -> MenuBarInstance {
        MenuBarInstance(name: "Text", content: .lines(MenuBarLineContent()))
    }

    // MARK: - Router

    func testRingInstanceDeepLinkRoutesToTheAppIconPage() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let ring = ringInstance(store: store)

        let route = SettingsWindowController.resolvedRoute(
            section: .menuBarInstances,
            menuBarInstanceID: ring.id,
            instances: [ring]
        )

        XCTAssertEqual(route.section, .appIcon, "ring rows live on the App Icon page")
        XCTAssertEqual(route.menuBarInstanceID, ring.id, "the page still needs the ring id")
    }

    func testTextInstanceDeepLinkKeepsTheMenuBarInstancesPage() {
        let suite = makeSuite()
        defer { clear(suite) }
        let text = textInstance()

        let route = SettingsWindowController.resolvedRoute(
            section: .menuBarInstances,
            menuBarInstanceID: text.id,
            instances: [text]
        )

        XCTAssertEqual(route.section, .menuBarInstances)
        XCTAssertEqual(route.menuBarInstanceID, text.id)
    }

    func testOtherSectionsDropTheStrayInstanceID() {
        let suite = makeSuite()
        defer { clear(suite) }
        let text = textInstance()

        for section in [SettingsView.Section.battery, .general, .about] {
            let route = SettingsWindowController.resolvedRoute(
                section: section,
                menuBarInstanceID: text.id,
                instances: [text]
            )
            XCTAssertEqual(route.section, section)
            XCTAssertNil(route.menuBarInstanceID, "a non-instance page must not queue an instance")
        }
    }

    // MARK: - Page consumption

    func testAppIconPageTakesItsRingLinkAndLeavesTheTextLink() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = makeLocalization(suite.defaults)
        let firstRing = ringInstance(store: store)
        let secondRing = ringInstance(store: store)
        let firstText = textInstance()
        let secondText = MenuBarInstance(name: "Second Text", content: .lines(MenuBarLineContent()))
        for instance in [firstRing, secondRing, firstText, secondText] {
            store.updateMenuBarInstance(instance)
        }
        let link = PendingMenuBarInstanceLink()

        let hostingView = hostBothPages(
            store: store,
            localization: localization,
            link: link
        )
        defer { hostingView.removeFromSuperview() }

        // The pages start on their own default rows; a link must move the
        // owning page to the linked row, not merely leave an already-correct
        // selection in place.
        XCTAssertTrue(anchors(of: hostingView).contains("appIcon.editor.main"))
        XCTAssertTrue(
            anchors(of: hostingView).contains("menuBarInstances.editor.\(firstText.id.uuidString)")
        )

        link.id = secondRing.id
        NotificationCenter.default.post(name: .settingsSelectSection, object: nil)
        settling(hostingView)

        XCTAssertNil(link.id, "the App Icon page consumes the ring link it owns")
        XCTAssertTrue(
            anchors(of: hostingView).contains("appIcon.editor.instance.\(secondRing.id.uuidString)"),
            "the App Icon page selects the linked ring"
        )
        XCTAssertTrue(
            anchors(of: hostingView).contains("menuBarInstances.editor.\(firstText.id.uuidString)"),
            "a ring link must not move the Menu Bar Layout page"
        )

        link.id = secondText.id
        NotificationCenter.default.post(name: .settingsSelectSection, object: nil)
        settling(hostingView)

        XCTAssertNil(link.id, "the Menu Bar Layout page consumes its text link")
        XCTAssertTrue(
            anchors(of: hostingView).contains("menuBarInstances.editor.\(secondText.id.uuidString)"),
            "the Menu Bar Layout page selects the linked text row"
        )
        XCTAssertTrue(
            anchors(of: hostingView).contains("appIcon.editor.instance.\(secondRing.id.uuidString)"),
            "a text link must not move the App Icon page off its ring"
        )
    }

    func testAppIconPageLeavesATextLinkQueued() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = makeLocalization(suite.defaults)
        let ring = ringInstance(store: store)
        let text = textInstance()
        store.updateMenuBarInstance(ring)
        store.updateMenuBarInstance(text)
        let link = PendingMenuBarInstanceLink()

        let hostingView = hostAppIconPage(
            store: store,
            localization: localization,
            link: link
        )
        defer { hostingView.removeFromSuperview() }

        link.id = text.id
        NotificationCenter.default.post(name: .settingsSelectSection, object: nil)
        settling(hostingView)

        XCTAssertEqual(link.id, text.id, "the App Icon page must leave a text link for the other page")
        XCTAssertTrue(
            anchors(of: hostingView).contains("appIcon.editor.main"),
            "the App Icon page stays on the main icon"
        )
    }

    func testMenuBarLayoutPageLeavesARingLinkQueued() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = makeLocalization(suite.defaults)
        let ring = ringInstance(store: store)
        let text = textInstance()
        store.updateMenuBarInstance(ring)
        store.updateMenuBarInstance(text)
        let link = PendingMenuBarInstanceLink()

        let hostingView = hostMenuBarLayoutPage(
            store: store,
            localization: localization,
            link: link
        )
        defer { hostingView.removeFromSuperview() }

        link.id = ring.id
        NotificationCenter.default.post(name: .settingsSelectSection, object: nil)
        settling(hostingView)

        XCTAssertEqual(link.id, ring.id, "the Menu Bar Layout page must leave a ring link for the other page")
        XCTAssertTrue(
            anchors(of: hostingView).contains("menuBarInstances.editor.\(text.id.uuidString)"),
            "the Menu Bar Layout page keeps its own text selection"
        )
    }

    // MARK: - Hosting

    private func hostBothPages(
        store: SettingsStore,
        localization: Localization,
        link: PendingMenuBarInstanceLink
    ) -> NSHostingView<AnyView> {
        let statusStore = makeStatusStore()
        let isDark = Binding.constant(true)
        let pages = HStack(spacing: 0) {
            IconInstancesSectionView(
                store: store,
                statusStore: statusStore,
                localization: localization,
                previewIsDark: isDark,
                onShowIconGuide: {},
                peekPendingMenuBarInstanceID: { link.peek() },
                consumePendingMenuBarInstance: { link.take() }
            )
            .frame(width: 720)

            Divider()

            MenuBarInstancesSectionView(
                store: store,
                statusStore: statusStore,
                localization: localization,
                previewIsDark: isDark,
                peekPendingMenuBarInstanceID: { link.peek() },
                consumePendingMenuBarInstance: { link.take() }
            )
            .frame(width: 680)
        }
        .environmentObject(localization)
        .environmentObject(ChargingEffectClock())

        let hostingView = NSHostingView(rootView: AnyView(pages))
        hostingView.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
        settling(hostingView)
        return hostingView
    }

    private func hostAppIconPage(
        store: SettingsStore,
        localization: Localization,
        link: PendingMenuBarInstanceLink
    ) -> NSHostingView<AnyView> {
        let page = IconInstancesSectionView(
            store: store,
            statusStore: makeStatusStore(),
            localization: localization,
            previewIsDark: .constant(true),
            onShowIconGuide: {},
            peekPendingMenuBarInstanceID: { link.peek() },
            consumePendingMenuBarInstance: { link.take() }
        )
        .environmentObject(localization)
        .environmentObject(ChargingEffectClock())
        return host(AnyView(page))
    }

    private func hostMenuBarLayoutPage(
        store: SettingsStore,
        localization: Localization,
        link: PendingMenuBarInstanceLink
    ) -> NSHostingView<AnyView> {
        let page = MenuBarInstancesSectionView(
            store: store,
            statusStore: makeStatusStore(),
            localization: localization,
            previewIsDark: .constant(true),
            peekPendingMenuBarInstanceID: { link.peek() },
            consumePendingMenuBarInstance: { link.take() }
        )
        .environmentObject(localization)
        .environmentObject(ChargingEffectClock())
        return host(AnyView(page))
    }

    private func host(_ page: AnyView) -> NSHostingView<AnyView> {
        let hostingView = NSHostingView(rootView: page)
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsView.width - SettingsView.sidebarWidth,
            height: SettingsView.height
        )
        settling(hostingView)
        return hostingView
    }

    /// A hosted SwiftUI view applies a state change on the next layout pass,
    /// including the anchors that pass reports.
    private func settling(_ hostingView: NSHostingView<AnyView>) {
        hostingView.layoutSubtreeIfNeeded()
        hostingView.layoutSubtreeIfNeeded()
    }

    private func anchors(of hostingView: NSView) -> Set<String> {
        Set(
            hostingView.settingsDescendants()
                .map { $0.accessibilityIdentifier() }
                .filter { !$0.isEmpty }
        )
    }
}

/// The window controller's take-once queue, reduced to what the two pages use.
@MainActor
private final class PendingMenuBarInstanceLink {
    var id: UUID?

    func peek() -> UUID? { id }

    func take() -> UUID? {
        defer { id = nil }
        return id
    }
}

@MainActor
private extension NSView {
    func settingsDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.settingsDescendants() }
    }
}

// MARK: - Monitor stubs

@MainActor
private final class DeepLinkBatteryMonitorStub: BatteryMonitoring {
    let updates: AsyncStream<BatteryStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class DeepLinkWiFiMonitorStub: WiFiMonitoring {
    let updates: AsyncStream<WiFiStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class DeepLinkVolumeMonitorStub: VolumeMonitoring {
    let updates: AsyncStream<VolumeStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func setDetailsVisible(_ visible: Bool) {}
}
