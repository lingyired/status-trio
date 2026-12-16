import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarTrayVisibilityTests: XCTestCase {
    private final class Preferences: MenuBarSwitchStore {
        var bytes: Data
        var writes = 0
        var ignoreWrite = false
        var nextRead: Data?
        init(_ data: Data) { bytes = data }
        func read() throws -> Data {
            defer { if let nextRead { bytes = nextRead; self.nextRead = nil } }
            return bytes
        }
        func write(_ data: Data) throws {
            writes += 1
            if !ignoreWrite { bytes = data }
        }
    }

    private func record(_ id: String, allowed: Any = true, other: String? = nil) -> [Any] {
        let key = ["bundle": ["_0": id]]
        return [key, ["location": key, "isAllowed": allowed,
                      "menuItemLocations": [["bundle": ["_0": other ?? id]]],
                      "extra": ["preserve": 8]] as [String: Any]]
    }

    private func encode(_ entries: [Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
    }

    private func mapped(_ id: String, _ locations: [String], allowed: Bool = true,
                        key: String = "menuItemLocations") -> [Any] {
        let location = ["bundle": ["_0": id]]
        let values = locations.map { [$0.hasPrefix("/") ? "path" : "bundle": ["_0": $0]] }
        return [location, ["location": location, "isAllowed": allowed, key: values,
                           "extra": ["preserve": 8]] as [String: Any]]
    }

    func testNestedTrayUsesSingleParentSwitchAndRevealsOnlyThatGroup() throws {
        try withSession { session, store, _ in
            let parent = "com.fortinet.FortiClient"
            let tray = "com.fortinet.forticlient.macos.vpn"
            let group = [parent, tray]
            let original = mapped(parent, group) + record("b")
            store.bytes = try encode(original)
            XCTAssertEqual(try session.availableIDs(), [parent, "b"])
            let catalog = try session.catalog()
            XCTAssertEqual(catalog.switchID(for: tray), parent)
            XCTAssertEqual(catalog.switchID(for: "unrelated"), "unrelated")
            XCTAssertTrue(MenuBarItemScanner.acceptsBundle(
                path: "/Applications/FortiClient.app/Contents/Agent.app/Contents/FortiTray.app", isKnown: true))
            XCTAssertFalse(MenuBarItemScanner.acceptsBundle(
                path: "/Applications/App.app/Contents/Agent.app/Contents/Updater.app", isKnown: false))
            try session.apply([parent, "b"])
            try assertEntries(store.bytes, mapped(parent, group, allowed: false) + record("b", allowed: false))
            try session.reveal(parent)
            try assertEntries(store.bytes, mapped(parent, group) + record("b", allowed: false))
            try session.showAll()
            try assertEntries(store.bytes, original)
        }
    }

    func testVisibilityUsesLiveStatusItemHitInsteadOfDetachedOrStaleAXFrames() {
        func provider(_ pid: pid_t, _ x: CGFloat, _ positioned: Bool) -> MenuBarItemOwner {
            MenuBarItemOwner(pid: pid, elementIndex: 0, appName: "Item", bundleIdentifier: "item.\(pid)",
                             frame: CGRect(x: x, y: 4, width: 24, height: 24), hasPosition: positioned)
        }
        let candidates = [provider(1, 800, true), provider(2, 840, true), provider(3, 900, false)]
        let hits = MenuBarAccessibility.visibleProviders(candidates) { center in
            XCTAssertEqual(center.y, 16)
            XCTAssertLessThan(center.x, 900)
            return center.x == 812 ? 1 : 88
        }
        XCTAssertEqual(hits, ["item.1"])
    }

    func testConflictingOrProtectedGroupCannotBeClaimed() throws {
        try withSession { session, store, _ in
            for entries in [mapped("a", ["a", "h"]) + mapped("b", ["b", "h"]),
                            mapped("a", ["a", "h"]) + record("h"),
                            mapped("a", ["a", "com.apple.controlcenter"]),
                            mapped("a", ["a", "com.lingsmbp.StatusTrio.dev.test"])] {
                store.bytes = try encode(entries)
                XCTAssertThrowsError(try session.apply(["a"]))
                XCTAssertFalse(try session.availableIDs().contains("a"))
            }
            XCTAssertEqual(store.writes, 0)
        }
    }

    func testObservedPathOnlyItemsGetTheirLiveBundleUntilRestorationIncludingRecovery() throws {
        try withSession { session, store, prefs in
            let chat = "com.openai.codex"
            let editor = "com.google.antigravity"
            prefs.set([chat, editor], forKey: "menuBarTray.knownBundleIDs")
            let first = mapped(chat, ["/LocalAgentHub"])
            let second = mapped(editor, ["/Electron"], key: "statusItemLocations")
            let other = mapped("c", ["/C", "c"])
            let original = first + second + other + mapped("d", ["/D"])
            store.bytes = try encode(original)
            try session.apply([chat, editor, "c", "d"])
            let hidden = mapped(chat, ["/LocalAgentHub", chat], allowed: false)
                + mapped(editor, ["/Electron", editor], allowed: false, key: "statusItemLocations")
                + mapped("c", ["/C", "c"], allowed: false) + mapped("d", ["/D"], allowed: false)
            try assertEntries(store.bytes, hidden)
            try session.resume()
            XCTAssertEqual(store.writes, 1)
            try session.reveal(chat)
            try assertEntries(store.bytes, mapped(chat, ["/LocalAgentHub", chat]) + Array(hidden.dropFirst(2)))
            try session.finishRestoration()
            try assertEntries(store.bytes, first + Array(hidden.dropFirst(2)))
            try session.resume()
            let recovered = MenuBarTrayVisibility(defaults: prefs, store: store)
            try recovered.showAll()
            try recovered.finishRestoration()
            try assertEntries(store.bytes, original)
        }
    }

    func testPreviouslyHiddenPathOnlyItemCanBeRepairedWithoutRewritingOthers() throws {
        try withSession { session, store, prefs in
            store.bytes = try encode(mapped("a", ["/A"]) + record("b"))
            try session.apply(["a", "b"])
            prefs.set(["a"], forKey: "menuBarTray.knownBundleIDs")
            try session.resume()
            try assertEntries(store.bytes, mapped("a", ["/A", "a"], allowed: false) + record("b", allowed: false))
            try session.showAll()
            try session.finishRestoration()
            try assertEntries(store.bytes, mapped("a", ["/A"]) + record("b"))
        }
    }

    func testLauncherPathInAdhocBinaryKeepsOriginalURLAndRevertsAfterRestart() throws {
        try withSession { session, store, prefs in
            let chat = "com.openai.codex"
            let editor = "com.google.antigravity"
            func app(_ id: String, linked: Bool = false) -> [Any] {
                let owner = ["bundle": ["_0": id]]
                let launcher = ["adhocBinary": ["_0": ["relative": "file:///Example.app/Contents/MacOS/Launcher"]]]
                let locations: [Any] = linked ? [launcher, owner] : [launcher]
                return [owner, ["isAllowed": !linked, "location": owner,
                                "menuItemLocations": locations] as [String: Any]]
            }
            prefs.set([chat, editor], forKey: "menuBarTray.knownBundleIDs")
            let original = app(chat) + app(editor) + record("unchanged")
            store.bytes = try encode(original)
            try session.apply([chat, editor])
            try assertEntries(store.bytes, app(chat, linked: true) + app(editor, linked: true) + record("unchanged"))
            try session.reveal(chat)
            try session.finishRestoration()
            try assertEntries(store.bytes, app(chat) + app(editor, linked: true) + record("unchanged"))
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            try reopened.showAll()
            try reopened.finishRestoration()
            try assertEntries(store.bytes, original)
        }
    }

    func testQuitEnablesSwitchWithBundleStillAttachedBeforeCleanupAndRechecksOwnership() throws {
        try withSession { session, store, prefs in
            prefs.set(["a"], forKey: "menuBarTray.knownBundleIDs")
            let original = mapped("a", ["/A"])
            store.bytes = try encode(original)
            try session.apply(["a"])
            try session.restoreForQuit()
            try assertEntries(store.bytes, mapped("a", ["/A", "a"]))
            XCTAssertTrue(session.owned.isEmpty)
            let recovered = MenuBarTrayVisibility(defaults: prefs, store: store)
            XCTAssertTrue(recovered.needsLocationCleanup)
            try recovered.resume()
            try recovered.finishRestoration()
            try assertEntries(store.bytes, mapped("a", ["/A", "a"], allowed: false))
            try recovered.restoreForQuit()
            try assertEntries(store.bytes, mapped("a", ["/A", "a"]))
            try recovered.finishRestoration()
            try assertEntries(store.bytes, original)
            XCTAssertFalse(recovered.needsLocationCleanup)
        }
    }

    func testDeferredCleanupDoesNotOverwriteConcurrentChangesOrExternalDisable() throws {
        try withSession { session, store, prefs in
            prefs.set(["a"], forKey: "menuBarTray.knownBundleIDs")
            store.bytes = try encode(mapped("a", ["/A"]))
            try session.apply(["a"])
            try session.showAll()
            let external = mapped("a", ["/A", "a"], allowed: false) + record("new")
            store.nextRead = try encode(external)
            XCTAssertThrowsError(try session.finishRestoration())
            XCTAssertThrowsError(try session.finishRestoration())
            try assertEntries(store.bytes, external)
            XCTAssertEqual(store.writes, 2)
            XCTAssertTrue(session.needsLocationCleanup)
            store.bytes = try encode(mapped("a", ["/A", "a"]) + record("new"))
            try session.finishRestoration()
            try assertEntries(store.bytes, mapped("a", ["/A"]) + record("new"))
        }
    }

    private func assertEntries(_ data: Data, _ entries: [Any], line: UInt = #line) throws {
        let decoded = try PropertyListSerialization.propertyList(from: data, format: nil) as? NSArray
        XCTAssertEqual(decoded, entries as NSArray, line: line)
    }

    private func withSession(_ body: (MenuBarTrayVisibility, Preferences, UserDefaults) throws -> Void) throws {
        let name = "StatusTrioCoreTests.MenuBarTray.\(UUID())"
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        let store = try Preferences(encode(record("a") + record("b") + record("c", allowed: false)))
        let session = MenuBarTrayVisibility(defaults: prefs, store: store)
        try body(session, store, prefs)
    }

    func testOneBatchKeepsOrderAndOnlyRestoresOurChanges() throws {
        try withSession { session, store, prefs in
            XCTAssertTrue(session.selection.isEmpty)
            try session.apply(["b", "a", "b"])
            XCTAssertEqual(session.selection, ["b", "a"])
            XCTAssertEqual(store.writes, 1)
            try assertEntries(store.bytes, record("a", allowed: false) + record("b", allowed: false)
                              + record("c", allowed: false))
            try session.apply(["b", "a"])
            XCTAssertEqual(store.writes, 1)
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            XCTAssertEqual(reopened.selection, ["b", "a"])
            XCTAssertTrue(reopened.wantsCollapse)
            try reopened.showAll()
            try assertEntries(store.bytes, record("a") + record("b") + record("c", allowed: false))
            XCTAssertFalse(reopened.wantsCollapse)
            XCTAssertEqual(reopened.selection, ["b", "a"])
            try reopened.showAll()
            XCTAssertEqual(store.writes, 2)
        }
    }

    func testQuitRestoresWithoutForgettingAndTemporaryRevealOnlyShowsOneApp() throws {
        try withSession { session, store, _ in
            try session.apply(["a", "b"])
            try session.reveal("b")
            try assertEntries(store.bytes, record("a", allowed: false) + record("b") + record("c", allowed: false))
            XCTAssertEqual(session.selection, ["a","b"])
            try session.resume()
            XCTAssertEqual(session.owned, ["a","b"])
            try session.restoreForQuit()
            XCTAssertTrue(session.wantsCollapse)
            XCTAssertTrue(session.owned.isEmpty)
            try assertEntries(store.bytes, record("a") + record("b") + record("c", allowed: false))
        }
    }

    func testRejectsUnknownPreHiddenAndProtectedOrSharedOwnersWithoutWriting() throws {
        try withSession { session, store, _ in
            for id in ["missing", "c", "", "com.apple.controlcenter", "com.lingsmbp.StatusTrio.dev.test",
                       "cn.better365.iBar", "com.better365.365Helper"] {
                XCTAssertThrowsError(try session.apply(["a", id]))
            }
            for invalid in [record("a") + record("a"), record("a", allowed: 1),
                            record("a", other: "other"), record("a") + record("b", other: "a"), ["odd"]] {
                store.bytes = try encode(invalid)
                XCTAssertThrowsError(try session.apply(["a"]))
            }
            XCTAssertTrue(session.owned.isEmpty)
            XCTAssertEqual(store.writes, 0)
        }
    }

    func testConcurrentChangeCancelsWriteAndReadbackFailureKeepsRecovery() throws {
        try withSession { session, store, prefs in
            store.nextRead = try encode(record("a") + record("other"))
            XCTAssertThrowsError(try session.apply(["a"]))
            XCTAssertTrue(session.owned.isEmpty)
            XCTAssertEqual(store.writes, 0)
            try session.apply(["a"])
            store.ignoreWrite = true
            XCTAssertThrowsError(try session.showAll())
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            XCTAssertFalse(reopened.wantsCollapse)
            XCTAssertEqual(reopened.owned, ["a"])
            store.ignoreWrite = false
            try reopened.showAll()
            try assertEntries(store.bytes, record("a") + record("other"))
        }
    }

    func testExternalEditsSurviveRestorationAndUnselectedAppsStayUntouched() throws {
        try withSession { session, store, _ in
            try session.apply(["a"])
            store.bytes = try encode(record("a", allowed: false) + record("b", allowed: false) + record("new"))
            try session.showAll()
            try assertEntries(store.bytes, record("a") + record("b", allowed: false) + record("new"))
        }
    }

    func testSecondRevealReplacesFirstInOneWriteAndQuitStopsTheSession() throws {
        try withSession { session, store, _ in
            try session.apply(["a", "b"])
            try session.reveal("a")
            try session.reveal("b")
            XCTAssertEqual(store.writes, 3)
            XCTAssertEqual(session.owned, ["a"])
            try assertEntries(store.bytes, record("a", allowed: false) + record("b") + record("c", allowed: false))
            try session.showAll()
            try session.reveal("b")
            XCTAssertEqual(store.writes, 4)
            XCTAssertTrue(session.owned.isEmpty)
        }
    }

    func testRecoveryRestoresRemainingSwitchesEvenWhenOneAppHasDisappeared() throws {
        try withSession { session, store, prefs in
            try session.apply(["a", "b"])
            store.bytes = try encode(record("a", allowed: false) + record("c", allowed: false))
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            XCTAssertThrowsError(try reopened.showAll())
            XCTAssertEqual(reopened.owned, ["b"])
            try assertEntries(store.bytes, record("a") + record("c", allowed: false))
            store.bytes = try encode(record("a") + record("b", allowed: false))
            try reopened.showAll()
            XCTAssertTrue(reopened.owned.isEmpty)
            try assertEntries(store.bytes, record("a") + record("b"))
        }
    }

    func testReassignedLauncherDoesNotBlockSavedSelectionOrChangeProtectedProvider() throws {
        try withSession { session, store, prefs in
            let app = "example.editor"
            prefs.set([app], forKey: "menuBarTray.knownBundleIDs")
            store.bytes = try encode(mapped(app, ["/Launcher"]) + record("b"))
            try session.apply([app, "b"])
            try session.restoreForQuit()
            // Older builds left both recovery entries when macOS replaced a
            // launcher path and our temporary association with a test runner.
            prefs.set([app], forKey: "menuBarTray.restore.v1")
            let proxy = mapped(app, ["com.apple.dt.xctest.tool"])
            store.bytes = try encode(proxy + record("b"))
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            try reopened.reconcileForLaunch()
            XCTAssertTrue(reopened.owned.isEmpty)
            XCTAssertTrue(reopened.wantsCollapse)
            XCTAssertEqual(store.writes, 2)
            try reopened.resume()
            XCTAssertEqual(reopened.owned, ["b"])
            XCTAssertEqual(reopened.selection, [app, "b"])
            XCTAssertEqual(try reopened.availableIDs(), ["b"])
            XCTAssertFalse(reopened.needsLocationCleanup)
            try assertEntries(store.bytes, proxy + record("b", allowed: false))
            try reopened.reveal("b")
            try assertEntries(store.bytes, proxy + record("b"))
            try reopened.apply([app, "b"])
            try reopened.restoreForQuit()
            try assertEntries(store.bytes, proxy + record("b"))
            store.bytes = try encode(record(app) + record("b"))
            try reopened.resume()
            XCTAssertEqual(reopened.owned, [app, "b"])
        }
    }

    func testExtraConfirmationRequiresOneMatchingLiveProcessAndItsOwnMenuItem() {
        let app = MenuBarAccessibility.AppCandidate(pid: 15, name: "Example", bundleIdentifier: "host")
        let other = MenuBarAccessibility.AppCandidate(pid: 21, name: "Example", bundleIdentifier: "helper")
        let duplicate = MenuBarAccessibility.AppCandidate(pid: 33, name: "Example", bundleIdentifier: "host")
        let candidates = [app, other]
        XCTAssertNil(MenuBarAccessibility.verifiedExtraOwner(for: "missing", in: candidates) { _ in true })
        XCTAssertNil(MenuBarAccessibility.verifiedExtraOwner(for: "host", in: candidates) { $0 == other.pid })
        XCTAssertNil(MenuBarAccessibility.verifiedExtraOwner(for: "host", in: candidates + [duplicate]) { _ in true })
        XCTAssertEqual(MenuBarAccessibility.verifiedExtraOwner(for: "host", in: candidates) { $0 == 15 }?.pid, 15)
    }

    func testConfirmedExtraReplacesOnlyTheObsoleteTestRunnerAndSupportsRevealAndQuit() throws {
        try withSession { session, store, prefs in
            let app = "com.openai.codex"
            let runner = "com.apple.dt.xctest.tool"
            prefs.set([app], forKey: MenuBarItemScanner.knownBundleIDsDefaultsKey)
            store.bytes = try encode(record(app) + record("b"))
            try session.apply([app, "b"])
            try session.restoreForQuit()
            let other = record("b", allowed: false)
            store.bytes = try encode(mapped(app, [runner]) + record("b"))
            try session.resume()
            let before = store.writes
            XCTAssertEqual(try session.catalog().testRunnerHost, app)
            XCTAssertFalse(try session.availableIDs().contains(app))
            try assertEntries(store.bytes, mapped(app, [runner]) + other)
            XCTAssertFalse(try session.collapseVerifiedTestHost("other"))
            XCTAssertEqual(store.writes, before)
            XCTAssertTrue(try session.collapseVerifiedTestHost(app))
            XCTAssertEqual(store.writes, before + 1)
            XCTAssertEqual(session.owned, [app, "b"])
            XCTAssertNil(try session.catalog().testRunnerHost)
            XCTAssertTrue(try session.availableIDs().contains(app))
            try assertEntries(store.bytes, mapped(app, [app], allowed: false) + other)
            XCTAssertFalse(try session.collapseVerifiedTestHost(app))
            try session.reveal(app)
            try assertEntries(store.bytes, mapped(app, [app]) + other)
            try session.resume()
            try session.restoreForQuit()
            try session.finishRestoration()
            XCTAssertTrue(session.owned.isEmpty)
            XCTAssertFalse(session.needsLocationCleanup)
            try assertEntries(store.bytes, mapped(app, [app]) + record("b"))
        }
    }

    func testNoTestRunnerCorrectionForOtherProxiesMixedClaimsOrStaleReads() throws {
        try withSession { session, store, _ in
            let runner = "com.apple.dt.xctest.tool"
            let proxy = mapped("a", [runner])
            try session.apply(["a"])
            try session.showAll()
            XCTAssertFalse(session.wantsCollapse)
            store.bytes = try encode(proxy)
            XCTAssertFalse(try session.collapseVerifiedTestHost("a"))
            try session.resume()
            XCTAssertTrue(session.wantsCollapse)
            let before = store.writes
            for invalid in [mapped("a", ["com.apple.controlcenter"]), mapped("a", ["other"]),
                            mapped("a", [runner, "/bin/test"]), mapped("a", [runner, "other"]),
                            mapped("a", [runner], allowed: false), proxy + proxy, proxy + record(runner),
                            proxy + mapped("b", ["b", "a"]), mapped("com.apple.system", [runner])] {
                store.bytes = try encode(invalid)
                XCTAssertNil(try session.catalog().testRunnerHost)
                XCTAssertFalse(try session.collapseVerifiedTestHost("a"))
            }
            store.bytes = try encode(proxy)
            store.nextRead = try encode(record("a") + record("changed"))
            XCTAssertThrowsError(try session.collapseVerifiedTestHost("a"))
            XCTAssertTrue(session.owned.isEmpty)
            XCTAssertEqual(store.writes, before)
            try assertEntries(store.bytes, record("a") + record("changed"))
        }
    }

    func testQuitForgetsOnlyReplacedLinksAlreadyEnabledByTheSystem() throws {
        try withSession { session, store, prefs in
            prefs.set(["a", "b"], forKey: "menuBarTray.knownBundleIDs")
            store.bytes = try encode(mapped("a", ["/A"]) + mapped("b", ["/B"]))
            try session.apply(["a", "b"])
            let external = mapped("a", ["com.apple.dt.xctest.tool"]) + mapped("b", ["proxy"], allowed: false)
            store.bytes = try encode(external)
            XCTAssertThrowsError(try session.restoreForQuit())
            XCTAssertEqual(session.owned, ["b"])
            XCTAssertEqual(prefs.stringArray(forKey: "menuBarTray.addedLocations.v1"), ["b"])
            XCTAssertEqual(store.writes, 1)
            try assertEntries(store.bytes, external)
        }
    }

    func testRelaunchCannotForgetARealClaimOrAnAmbiguousOwner() throws {
        try withSession { session, store, prefs in
            prefs.set(["a"], forKey: "menuBarTray.knownBundleIDs")
            store.bytes = try encode(mapped("a", ["/A"]) + record("b"))
            try session.apply(["a", "b"])
            let proxy = mapped("a", ["com.apple.dt.xctest.tool"])
            store.bytes = try encode(proxy + proxy + record("b", allowed: false))
            let reopened = MenuBarTrayVisibility(defaults: prefs, store: store)
            try reopened.reconcileForLaunch()
            XCTAssertEqual(reopened.owned, ["a", "b"])
            store.bytes = try encode(proxy + record("b", allowed: false))
            try reopened.reconcileForLaunch()
            XCTAssertEqual(reopened.owned, ["b"])
            XCTAssertEqual(store.writes, 1)
            try reopened.showAll()
            try assertEntries(store.bytes, proxy + record("b"))
        }
    }

    func testFreshCatalogExcludesDisabledAndProtectedSwitchesAndDoesNotWrite() throws {
        try withSession { session, store, _ in
            store.bytes = try encode(record("com.apple.clock") + record("cn.better365.iBar")
                + record("com.lingsmbp.StatusTrio.dev.test") + record("com.better365.365Helper")
                + record("a") + record("b", allowed: false))
            XCTAssertEqual(try session.availableIDs(), ["a"])
            XCTAssertEqual(store.writes, 0)
        }
    }

    func testAccessIsScopedToExactFolderAndIBarDetectionIsNotAnAppNameSubstring() {
        let folder = MenuBarSwitchAccess.folder
        XCTAssertTrue(MenuBarSwitchAccess.matches(folder))
        XCTAssertFalse(MenuBarSwitchAccess.matches(folder.deletingLastPathComponent()))
        XCTAssertFalse(MenuBarSwitchAccess.matches(folder.appendingPathComponent("Library")))
        XCTAssertTrue(MenuBarTrayController.isIBar("cn.better365.iBar"))
        XCTAssertFalse(MenuBarTrayController.isIBar("com.example.ibar"))
        XCTAssertFalse(MenuBarTrayController.isIBar(nil))
    }

    func testInvalidatedConcurrentEditDoesNotTakeAnExternallyRestoredSwitchBack() throws {
        try withSession { session, store, _ in
            try session.apply(["a","b"])
            store.bytes = try encode(record("a") + record("b", allowed: false))
            XCTAssertThrowsError(try session.reveal("b"))
            XCTAssertEqual(store.writes, 1)
            try session.showAll()
            try assertEntries(store.bytes, record("a") + record("b"))
        }
    }
}
