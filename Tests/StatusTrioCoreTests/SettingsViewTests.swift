import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsViewTests: XCTestCase {
    func testKeepAwakeHelperStatusMatchesBatteryWhenHelperUnavailable() {
        XCTAssertEqual(KeepAwakeHelperStatus.textKey(isAvailable: false, isReady: false),
                       .lowPowerModeHelperUnavailable)
        XCTAssertEqual(KeepAwakeHelperStatus.textKey(isAvailable: false, isReady: true),
                       .lowPowerModeHelperUnavailable)
        XCTAssertEqual(KeepAwakeHelperStatus.textKey(isAvailable: true, isReady: true),
                       .settingsKeepAwakeHelperReady)
        XCTAssertEqual(KeepAwakeHelperStatus.textKey(isAvailable: true, isReady: false),
                       .settingsKeepAwakeHelperHint)
        XCTAssertEqual(KeepAwakeHelperStatus.symbolName(isAvailable: false), "exclamationmark.triangle.fill")
        XCTAssertEqual(KeepAwakeHelperStatus.symbolName(isAvailable: true), "lock.shield")
    }

    func testPanelDetailCopyMatchesTheSideBySideBehaviour() throws {
        let suite = "SettingsViewTests.panelDetailCopy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])
        XCTAssertEqual(localization.resolvedLanguage, .simplifiedChinese)

        XCTAssertEqual(localization.string(.settingsPanelShowsDetailsAlongside), "并排显示详情")
        let alongside = localization.string(.settingsPanelShowsDetailsAlongsideDescription)
        XCTAssertTrue(alongside.contains("右侧"))
        XCTAssertTrue(alongside.contains("左侧"))
        XCTAssertEqual(localization.string(.settingsPanelReturnsToSummaryOnOpen), "重新打开时恢复详情页")
        let reopen = localization.string(.settingsPanelReturnsToSummaryOnOpenDescription)
        XCTAssertTrue(reopen.contains("上次收起"))
        XCTAssertTrue(reopen.contains("详情"))
        XCTAssertEqual(localization.string(.commonCloseDetail), "关闭详情")
    }

    func testSettingsViewDimensionsAndSections() {
        XCTAssertEqual(SettingsView.Section.allCases.count, 16)
        XCTAssertEqual(SettingsView.sidebarWidth, 196)
        XCTAssertEqual(SettingsView.width, 1000)
        XCTAssertEqual(SettingsView.height, 650)
        // The window opens at its minimum; a live drag can shrink it down to
        // the 900 pt drag floor, but the next open raises it back to 1000.
        XCTAssertEqual(SettingsView.minimumWidth, 1000)
        XCTAssertEqual(SettingsView.dragMinimumWidth, 900)
        XCTAssertEqual(SettingsView.minimumHeight, 650)
        XCTAssertGreaterThanOrEqual(SettingsView.width, SettingsView.minimumWidth)
        XCTAssertGreaterThanOrEqual(SettingsView.height, SettingsView.minimumHeight)
        XCTAssertGreaterThan(
            SettingsView.minimumWidth - SettingsView.sidebarWidth,
            320,
            "The detail column needs room for its widest 180pt control plus a label."
        )
        XCTAssertGreaterThanOrEqual(
            SettingsView.minimumWidth - SettingsView.sidebarWidth,
            620,
            "The minimum width should leave the two-column instance editor comfortable."
        )
    }

    func testDefaultHeightFitsTheFullSidebarWithoutScrolling() {
        // Worst case: every folder expanded. The panel/app group is pinned below
        // the scrolling folders, with its own divider and padding.
        let scrollingFolders = CGFloat(SettingsSidebarGroup.scrollingGroups.count)
        let scrollingPages = CGFloat(SettingsSidebarGroup.scrollingGroups.flatMap(\.items).count)
        let pinnedPages = CGFloat(SettingsSidebarGroup.pinnedGroup.items.count)
        let contentHeight = SettingsSidebarMetrics.topInset
            + SettingsSidebarMetrics.searchFieldHeight
            + SettingsSidebarMetrics.searchFieldBottomPadding
            + scrollingFolders * SettingsSidebarMetrics.categoryRowHeight
            + scrollingPages * SettingsSidebarMetrics.pageRowHeight
            + (scrollingFolders - 1) * SettingsSidebarMetrics.categoryGroupSpacing
            + 6 // scroll content bottom padding
            + 1 // divider hairline
            + 2 * SettingsSidebarMetrics.pinnedGroupVerticalPadding
            + pinnedPages * SettingsSidebarMetrics.categoryRowHeight
            + 2 // pinned bottom padding
        XCTAssertGreaterThanOrEqual(SettingsView.height, contentHeight)
    }

    func testDefaultContentSizeShowsTheSidebarAndClampsOnShortScreens() {
        let normal = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let short = NSRect(x: 0, y: 0, width: 1440, height: 500)
        XCTAssertEqual(SettingsView.defaultContentSize(for: normal).height, SettingsView.height)
        XCTAssertEqual(SettingsView.defaultContentSize(for: short).height, SettingsView.minimumHeight)
        XCTAssertEqual(SettingsView.defaultContentSize(for: nil).height, SettingsView.height)
    }

    func testEnforceMinimumContentSizeGrowsSmallWindowsAndKeepsLargeOnes() {
        let small = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        SettingsWindowController.enforceMinimumContentSize(on: small)
        let smallContent = small.contentRect(forFrameRect: small.frame).size
        XCTAssertEqual(smallContent.width, SettingsView.minimumWidth, accuracy: 1)
        XCTAssertEqual(smallContent.height, SettingsView.minimumHeight, accuracy: 1)

        let largeFrame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        let large = NSWindow(
            contentRect: largeFrame,
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let before = large.frame
        SettingsWindowController.enforceMinimumContentSize(on: large)
        XCTAssertEqual(large.frame, before)
    }

    func testMenuBarPreviewFollowsSystemAppearanceUntilManuallyOverridden() {
        // #290: the top live preview used to open dark regardless of the real
        // menu bar. With no manual override it must mirror the system appearance.
        XCTAssertFalse(SettingsView.previewIsDark(override: nil, systemColorScheme: .light))
        XCTAssertTrue(SettingsView.previewIsDark(override: nil, systemColorScheme: .dark))
        // A tap on the card's toggle wins over the system appearance.
        XCTAssertTrue(SettingsView.previewIsDark(override: true, systemColorScheme: .light))
        XCTAssertFalse(SettingsView.previewIsDark(override: false, systemColorScheme: .dark))
    }

    func testSidebarFoldersOpenInTheAgreedOrder() {
        XCTAssertEqual(
            SettingsSidebarGroup.allCases,
            [.iconAndMenuBar, .systemAndDevices, .monitoringAndData, .panelAndApp]
        )
        XCTAssertEqual(
            SettingsSidebarGroup.allCases.first?.items.first,
            .page(.appIcon),
            "the App Icon page stays the first thing the window shows"
        )
        XCTAssertEqual(
            SettingsSidebarGroup.panelAndApp.items.last,
            .page(.about),
            "About closes the folder list"
        )
        // Brightness still follows audio inside the device folder.
        let deviceSections = SettingsSidebarGroup.systemAndDevices.items.map(\.section)
        XCTAssertEqual(
            deviceSections.firstIndex(of: .brightness),
            deviceSections.firstIndex(of: .audio).map { $0 + 1 }
        )
    }

    func testStatusElementPanesRenderWithoutCrashing() {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeStatusStore()
        let isDark = Binding.constant(true)

        let panes: [(String, AnyView)] = [
            ("appIcon", AnyView(AppIconSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark,
                onShowIconGuide: {}
            ))),
            ("battery", AnyView(BatterySectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("network", AnyView(NetworkSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("bluetooth", AnyView(BluetoothSectionView(
                store: store,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                appleDeviceDiscovery: statusStore.appleDeviceDiscovery,
                previewIsDark: isDark
            ))),
            ("audio", AnyView(AudioSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("popover", AnyView(PopoverSectionView(
                store: store,
                statusStore: statusStore
            ))),
            ("brightness", AnyView(BrightnessSectionView(
                store: store,
                statusStore: statusStore
            )))
        ]

        for (name, pane) in panes {
            let hostingView = NSHostingView(
                rootView: pane
                    .environmentObject(localization)
                    .environmentObject(ChargingEffectClock())
            )
            hostingView.frame = NSRect(
                x: 0,
                y: 0,
                width: SettingsView.width - SettingsView.sidebarWidth,
                height: SettingsView.height
            )
            hostingView.layoutSubtreeIfNeeded()

            XCTAssertNotNil(hostingView.subviews, "\(name) pane should host")
        }
    }

    /// The network pane surfaces the Wi-Fi location permission only when name
    /// access is missing, matching the Bluetooth permission banner. `.notDetermined`
    /// offers to raise the prompt; `.denied`/`.restricted` send the user to
    /// Privacy & Security; a granted app shows no notice. This pins that the
    /// pane really pays attention to `snapshot.wifi.nameAccess`.
    func testNetworkPermissionNoticeTracksWiFiNameAccess() throws {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)

        @MainActor
        func renderedHeight(nameAccess: WiFiNameAccess) -> CGFloat {
            let statusStore = makeStatusStore(nameAccess: nameAccess)
            let pane = NetworkSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: .constant(true)
            )
            .environmentObject(localization)
            .environmentObject(ChargingEffectClock())

            let hosting = NSHostingView(rootView: pane)
            hosting.frame = NSRect(
                x: 0, y: 0,
                width: SettingsView.width - SettingsView.sidebarWidth,
                height: SettingsView.height
            )
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.height
        }

        // The permission notice row only renders when name access is missing, so
        // each ungranted state grows the pane taller than the granted baseline.
        let grantedHeight = renderedHeight(nameAccess: .authorized)
        for state in [WiFiNameAccess.notDetermined, .denied, .restricted] {
            let height = renderedHeight(nameAccess: state)
            XCTAssertGreaterThan(
                height, grantedHeight,
                "\(state): the permission notice should add height over the granted baseline (\(grantedHeight))"
            )
        }
    }
    /// The order list is only reachable when the pane can read paired devices.
    /// The pane used to read `statusStore.bluetoothDevices.devices` without
    /// observing the controller and without activating it, so a fresh launch
    /// that opened Settings rendered "No paired devices available" while
    /// devices were paired. This renders the order list with a non-empty
    /// controller and pins that its non-empty branch really draws.
    func testBluetoothOrderListRendersPairedDevicesFromTheActivatedController() async {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true),
            BluetoothDevice(id: "D3:6D:6C:40:A3:2E", name: "MX Keys", kind: .peripheral(.keyboard), isConnected: false),
            BluetoothDevice(id: "AA:BB:CC:DD:EE:FF", name: "MX Master 3", kind: .peripheral(.mouse), isConnected: false)
        ]
        let controller = SettingsBluetoothTestFactory.makeController(devices: devices)
        controller.activate()
        await waitForDevices(controller)

        XCTAssertEqual(
            controller.devices.count,
            devices.count,
            "the fixture controller must publish its paired devices before the pane renders"
        )

        let emptyStoreController = SettingsBluetoothTestFactory.makeController(devices: [])
        let populated = renderBluetoothPane(
            store: SettingsStore(defaults: suite.defaults),
            storeController: emptyStoreController,
            observedController: controller,
            localization: Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        )
        let empty = renderBluetoothPane(
            store: SettingsStore(defaults: suite.defaults),
            storeController: emptyStoreController,
            observedController: SettingsBluetoothTestFactory.makeController(devices: []),
            localization: Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        )

        XCTAssertGreaterThan(
            populated.height,
            empty.height + 40,
            "the order list must render three device rows, not the empty-state branch "
                + "(populated \(populated.height), empty \(empty.height))"
        )
        controller.deactivate()
    }

    /// The picker under the replace-network-icon toggle: off hides it, on
    /// draws the audio-device row and every classified paired device, and
    /// picking a device records its address and resolved symbol in the store.
    /// The middle-icon source lives in App Icon; selecting Bluetooth reveals
    /// its device row, and picking a device records address and symbol together.
    func testMiddleIconSourcePickerRendersBluetoothOptionsAndPicksADevice() async {
        let suite = makeSuite()
        defer { clear(suite) }

        let devices = [
            BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true),
            BluetoothDevice(id: "D3:6D:6C:40:A3:2E", name: "MX Keys", kind: .peripheral(.keyboard), isConnected: false),
            BluetoothDevice(
                id: "AA:BB:CC:DD:EE:FF",
                name: "Ghost",
                kind: .unknown,
                isConnected: false,
                isUnpairedGhost: true
            )
        ]
        let controller = SettingsBluetoothTestFactory.makeController(devices: devices)
        controller.activate()
        await waitForDevices(controller)
        defer { controller.deactivate() }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)

        store.connectionCenterSource = .network
        let withoutDeviceOptions = renderMiddleIconPane(
            store: store,
            statusStore: makeStatusStore(bluetoothDevices: controller),
            localization: localization
        )
        store.connectionCenterSource = .bluetoothDevice
        let withDeviceOptions = renderMiddleIconPane(
            store: store,
            statusStore: makeStatusStore(bluetoothDevices: controller),
            localization: localization
        )

        XCTAssertGreaterThan(
            withDeviceOptions.height,
            withoutDeviceOptions.height + 30,
            "selecting Bluetooth must render the device row "
                + "(with \(withDeviceOptions.height), without \(withoutDeviceOptions.height))"
        )

        store.setBluetoothNetworkIconDevice(address: "d36d6c40a32e", symbolName: "keyboard")
        XCTAssertEqual(store.bluetoothNetworkIconDeviceAddress, "d36d6c40a32e")
        XCTAssertEqual(store.bluetoothNetworkIconSymbolName, "keyboard")
        XCTAssertEqual(store.bluetoothAudioIconOptions.networkIconSymbolOverride, "keyboard")
    }

    func testSettingsViewHostingViewRendersWithoutCrashing() {
        let name = "StatusTrioCoreTests.SettingsViewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defer { defaults.removeTestSuite(named: name) }

        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)
        let statusStore = SystemStatusStore(
            batteryMonitor: DummyBatteryMonitor(),
            wifiMonitor: DummyWiFiMonitor(),
            volumeMonitor: DummyVolumeMonitor()
        )

        let view = SettingsView(
            store: store,
            statusStore: statusStore,
            localization: localization,
            onShowIconGuide: {}
        )

        let hostingView = NSHostingView(rootView: view.environmentObject(ChargingEffectClock()))
        hostingView.frame = NSRect(x: 0, y: 0, width: SettingsView.width, height: SettingsView.height)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertNotNil(hostingView.subviews)
    }

    func testGeneralPaneRendersTheShortcutRecorderAndClearAction() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let settings = SettingsStore(defaults: suite.defaults)
        settings.statusPanelShortcut = StatusPanelShortcut(
            keyCode: 36,
            modifiers: UInt32(cmdKey)
        )
        let localization = Localization(
            defaults: suite.defaults,
            preferredLanguages: ["en"]
        )
        let backend = ShortcutSettingsBackend()
        let shortcutController = GlobalShortcutController(
            settings: settings,
            backend: backend,
            action: {}
        )
        shortcutController.start()
        defer { shortcutController.stop() }

        let view = GeneralSectionView(
            store: settings,
            localization: localization,
            globalShortcutController: shortcutController
        )
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsView.width - SettingsView.sidebarWidth,
            height: SettingsView.height
        )
        hostingView.layoutSubtreeIfNeeded()

        let views = hostingView.descendantsForTesting()
        let recorder = try XCTUnwrap(
            views.compactMap { $0 as? ShortcutRecorderButton }.first
        )
        XCTAssertEqual(recorder.title, "⌘↩")

        let clearButton = try XCTUnwrap(
            views
                .compactMap { $0 as? NSButton }
                .first {
                    $0.title == localization.string(.settingsShortcutClear)
                        || $0.accessibilityLabel()
                            == localization.string(.settingsShortcutClear)
                },
            views.compactMap { view -> String? in
                guard let button = view as? NSButton else { return nil }
                return "\(button.title) / \(button.accessibilityLabel() ?? "nil")"
            }.joined(separator: "\n")
        )
        clearButton.performClick(nil)
        XCTAssertNil(settings.statusPanelShortcut)
    }

    func testGeneralPaneOffersTheWindowSizeResetOutsideDevelopmentBuilds() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let settings = SettingsStore(defaults: suite.defaults)
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let view = GeneralSectionView(
            store: settings,
            localization: localization
        )
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsView.width - SettingsView.sidebarWidth,
            height: SettingsView.height
        )
        hostingView.layoutSubtreeIfNeeded()

        let buttons = hostingView.descendantsForTesting().compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 1, "the General page should expose the window-size reset button")
    }

    func testSectionTitlesLocalizedForAllLanguages() {
        let name = "StatusTrioCoreTests.SettingsViewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defer { defaults.removeTestSuite(named: name) }

        for lang in AppLanguage.allCases {
            let localization = Localization(defaults: defaults, preferredLanguages: [lang.rawValue])
            for section in SettingsView.Section.allCases {
                let title = section.title(localization)
                XCTAssertFalse(title.isEmpty, "Section \(section) title should not be empty for \(lang)")
            }
        }
    }

    func testSidebarGroupTitlesLocalizedForAllLanguages() {
        let name = "StatusTrioCoreTests.SettingsViewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defer { defaults.removeTestSuite(named: name) }

        for lang in AppLanguage.allCases {
            let localization = Localization(defaults: defaults, preferredLanguages: [lang.rawValue])
            for group in SettingsSidebarGroup.allCases {
                let title = group.title(localization)
                XCTAssertFalse(title.isEmpty, "Sidebar group \(group) title should not be empty for \(lang)")
                XCTAssertFalse(
                    title.hasPrefix("settings."),
                    "Sidebar group \(group) must not fall back to its key for \(lang)"
                )
            }
        }
    }

    // MARK: - Folder navigation

    /// The App Icon category is a single page now: its four leaves are
    /// segments inside that page, so the sidebar must not grow a disclosure
    /// under it or list the same section more than once.
    func testAppIconIsASinglePageLikeEveryOtherSection() {
        XCTAssertEqual(
            SettingsSidebarGroup.iconAndMenuBar.items.map(\.section),
            [.appIcon, .dock, .menuBarInstances, .menuBarGroups, .colors]
        )
        for section in SettingsView.Section.allCases {
            let rows = SettingsSidebarGroup.allCases
                .flatMap(\.items)
                .filter { $0.section == section }
            XCTAssertEqual(rows.count, 1, "\(section) must appear exactly once in the sidebar")
        }
        XCTAssertEqual(
            IconEditorSegment.segments(forMainIcon: true),
            [.appearance, .ring, .middle, .bottom],
            "the main icon keeps its four editor segments inside the single page"
        )
        XCTAssertEqual(
            IconEditorSegment.segments(forMainIcon: false),
            [.appearance, .ring, .middle, .bottom, .interaction],
            "a ring instance owns its own appearance and keeps the three layer segments plus interaction"
        )
    }

    /// Every sidebar page title must resolve in every shipped language,
    /// mirroring the folder titles. This guards against a page row pointing at
    /// a missing localization key.
    func testSidebarPageTitlesResolveInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let suite = makeSuite()
            defer { clear(suite) }
            let localization = Localization(
                defaults: suite.defaults,
                preferredLanguages: [language.rawValue]
            )
            for item in SettingsSidebarGroup.allCases.flatMap(\.items) {
                let title = item.title(localization)
                XCTAssertFalse(
                    title.isEmpty,
                    "Page \(item.id) title should not be empty for \(language.rawValue)"
                )
                XCTAssertFalse(
                    title.hasPrefix("settings."),
                    "Page \(item.id) must not fall back to its key for \(language.rawValue)"
                )
            }
        }
    }

    /// Every editor segment and every formerly-split page renders on its own
    /// without crashing, so folding the four App Icon leaves into one page
    /// cannot produce an empty or broken segment.
    func testEveryIconEditorSegmentAndSharedPageRendersWithoutCrashing() {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: suite.defaults)
        let statusStore = makeStatusStore()
        let isDark = Binding.constant(true)
        let box = IconEditorContextBox(SettingsIconEditorContext(store: store))

        var panes: [(String, AnyView)] = [
            ("appearance", AnyView(IconAppearanceSettingsGroup(
                store: store,
                context: box,
                statusStore: statusStore,
                isMainIcon: true,
                onShowIconGuide: {},
                previewIsDark: isDark
            ))),
            ("ring", AnyView(AppIconRingView(
                store: store,
                context: box,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                hasBattery: true,
                showsRingContentTitle: false
            ))),
            ("middle", AnyView(MiddleIconSettingsGroup(
                store: store,
                context: box,
                statusStore: statusStore,
                showsGroupTitle: false
            ))),
            ("bottom", AnyView(AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("battery", AnyView(BatterySectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("audio", AnyView(AudioSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark
            ))),
            ("bluetooth", AnyView(BluetoothSectionView(
                store: store,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                appleDeviceDiscovery: statusStore.appleDeviceDiscovery,
                previewIsDark: isDark
            ))),
            ("appIcon", AnyView(AppIconSectionView(
                store: store,
                statusStore: statusStore,
                previewIsDark: isDark,
                onShowIconGuide: {}
            )))
        ]

        for (name, pane) in panes {
            let hostingView = NSHostingView(
                rootView: AnyView(pane
                    .environmentObject(localization)
                    .environmentObject(ChargingEffectClock())
                )
            )
            hostingView.frame = NSRect(
                x: 0,
                y: 0,
                width: SettingsView.width - SettingsView.sidebarWidth,
                height: SettingsView.height
            )
            hostingView.layoutSubtreeIfNeeded()

            XCTAssertNotNil(hostingView.subviews, "\(name) pane should host")
        }
    }

    /// The sidebar stays a folder list of single pages: every folder owns
    /// whole-section rows, the App Icon leaves live inside one page, and the
    /// detail column no longer routes leaf subpages. This guards the navigation
    /// shape against drifting back to a two-level leaf model.
    func testSidebarAndDetailRouteTwoLevelNavigation() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let view = try String(
            contentsOf: base.appendingPathComponent("SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(view.contains("SettingsSidebarGroup.scrollingGroups"))
        XCTAssertTrue(view.contains("navigation.isExpanded(group)"))
        XCTAssertTrue(view.contains("navigation.select(item)"))
        XCTAssertTrue(view.contains("navigation.toggle(group)"))
        XCTAssertTrue(view.contains("itemRow("))
        XCTAssertFalse(view.contains("subtopicIfSelectionMatches"))
        XCTAssertFalse(view.contains("consumePendingSubtopic"))
        XCTAssertFalse(view.contains("subtopic:"), "the detail column no longer routes leaf subpages")
        XCTAssertTrue(view.contains("consumePendingMenuBarInstance"))
        // The refactor must not replace the window's two-column layout with a
        // third column or a nested split view.
        XCTAssertFalse(view.contains("NavigationSplitView"))
    }

    /// Plan B sidebar: every category carries one monochrome glyph, leaves are
    /// text only, expandable parents expose a chevron, and the selection stays
    /// restrained (light accent in the key window, unemphasized when inactive).
    func testSidebarUsesColoredTilesAndTextOnlyLeaves() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let view = try String(
            contentsOf: base.appendingPathComponent("SettingsView.swift"),
            encoding: .utf8
        )
        let chrome = try String(
            contentsOf: base.appendingPathComponent("SettingsChrome.swift"),
            encoding: .utf8
        )

        // A folder renders the coloured System-Settings-style tile; its pages
        // are text only.
        XCTAssertTrue(view.contains("SettingsIcon("))
        XCTAssertTrue(view.contains("tint: group.tint"))
        XCTAssertFalse(view.contains("SettingsSidebarGlyph(glyph: group.glyph)"))

        // Folders carry a state chevron that rotates while expanding.
        XCTAssertTrue(view.contains("chevron.right"))
        XCTAssertTrue(view.contains("rotationEffect(.degrees(isExpanded ? 90 : 0))"))

        // Selection is semantic and weakened when the window is not key.
        XCTAssertTrue(view.contains("controlActiveState"))
        XCTAssertTrue(view.contains("unemphasizedSelectedContentBackgroundColor"))
        XCTAssertTrue(view.contains("activeSelectionOpacity"))

        // The leaf row is text only: no glyph and no image inside it.
        let leafStart = try XCTUnwrap(view.range(of: "private func itemRow"))
        let detailStart = try XCTUnwrap(view.range(of: "// MARK: - Detail"))
        let leafBody = view[leafStart.lowerBound..<detailStart.lowerBound]
        XCTAssertFalse(leafBody.contains("SettingsSidebarGlyph"))
        XCTAssertFalse(leafBody.contains("SettingsIcon"))
        XCTAssertFalse(leafBody.contains("Image(systemName"))

        // The About row shows a short single-line version, not the codename
        // block that used to wrap and truncate.
        XCTAssertTrue(view.contains("versionShortString"))
        // The codename still lives in the About tooltip and identity pane; it
        // must not be rendered as a wrapped sidebar line.
        XCTAssertTrue(view.contains("aboutSidebarDetail("))

        // Visual numbers live in one place, not scattered through the view.
        XCTAssertTrue(chrome.contains("enum SettingsSidebarMetrics"))
        XCTAssertTrue(view.contains("SettingsSidebarMetrics.pageRowIndent"))
        XCTAssertTrue(view.contains("SettingsSidebarMetrics.categoryRowHeight"))
    }

    /// Each feature pane offers a quick "show this module in the status panel"
    /// toggle, like the Bluetooth pane's existing one.
    func testEachFeaturePaneHasQuickStatusPanelToggle() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")
        let expected: [(String, String)] = [
            ("BatterySectionView.swift", "settingsPanelShowBattery"),
            ("NetworkSectionView.swift", "settingsPanelShowNetwork"),
            ("AudioSectionView.swift", "settingsPanelShowAudio"),
            ("BrightnessSectionView.swift", "settingsPanelShowBrightness"),
        ]
        for (file, key) in expected {
            let source = try String(
                contentsOf: base.appendingPathComponent(file),
                encoding: .utf8
            )
            XCTAssertTrue(source.contains(key), "\(file) should offer \(key)")
            XCTAssertTrue(source.contains("setPopupSection"), "\(file) toggle must route through the store")
        }
    }

    /// Every icon-affecting feature pane shows the same live status-icon preview
    /// bar, so the top of the pane is consistent across categories.
    func testIconAffectingPanesShowLivePreviewBar() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")
        // The App Icon page moved its layout into IconInstancesSectionView;
        // AppIconSectionView is now the thin container that hosts it.
        for file in [
            "AppIconSectionView.swift", "IconInstancesSectionView.swift",
            "BatterySectionView.swift",
            "NetworkSectionView.swift", "BluetoothSectionView.swift",
            "AudioSectionView.swift",
        ] {
            let source = try String(
                contentsOf: base.appendingPathComponent(file),
                encoding: .utf8
            )
            let pinsPreview = source.contains("StatusIconPreviewCard")
                || (file == "AppIconSectionView.swift" && source.contains("IconInstancesSectionView"))
            XCTAssertTrue(
                pinsPreview,
                "\(file) should pin the live preview bar"
            )
        }
    }

    /// The visual parameters stay within the Compact Native Sidebar values
    /// requested for this design, and the sidebar width is 196 pt.
    func testSidebarMetricsMatchTheRequestedDesign() {
        XCTAssertEqual(SettingsView.sidebarWidth, 196)
        XCTAssertEqual(SettingsSidebarMetrics.categoryRowHeight, 32)
        XCTAssertEqual(SettingsSidebarMetrics.pageRowHeight, 26)
        XCTAssertTrue((16...18).contains(SettingsSidebarMetrics.iconPointSize))
        XCTAssertTrue((16...18).contains(SettingsSidebarMetrics.iconSlotWidth))
        XCTAssertEqual(SettingsSidebarMetrics.categoryFontSize, 13)
        XCTAssertEqual(SettingsSidebarMetrics.pageRowFontSize, 12)
        XCTAssertTrue((2...4).contains(SettingsSidebarMetrics.categoryGroupSpacing))
        // Leaf text must line up on the same vertical column as the parent text.
        let categoryTextX = SettingsSidebarMetrics.horizontalPadding
            + SettingsSidebarMetrics.rowHorizontalPadding
            + SettingsSidebarMetrics.tileSize
            + SettingsSidebarMetrics.iconTextSpacing
        let leafTextX = SettingsSidebarMetrics.horizontalPadding
            + SettingsSidebarMetrics.pageRowIndent
            + SettingsSidebarMetrics.pageRowHorizontalPadding
        XCTAssertEqual(leafTextX, categoryTextX)
        XCTAssertEqual(SettingsSidebarMetrics.pageRowCornerRadius, 6)
        XCTAssertEqual(SettingsSidebarMetrics.categoryCornerRadius, 6)
        XCTAssertTrue((0.16...0.18).contains(SettingsSidebarMetrics.expandAnimationDuration))
    }

    /// The functional folders scroll above a divider while the panel/app group
    /// stays pinned at the bottom, and the active page is revealed.
    func testSidebarScrollsFoldersAndPinsTheAppWideGroup() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let view = try String(
            contentsOf: base.appendingPathComponent("SettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(view.contains("SettingsSidebarGroup.scrollingGroups"))
        XCTAssertTrue(view.contains("SettingsSidebarGroup.pinnedGroup"))
        XCTAssertTrue(view.contains("ForEach(SettingsSidebarGroup.pinnedGroup.items)"))
        XCTAssertTrue(
            view.contains("pinnedRow("),
            "the fixed footer keeps the old coloured-tile rows"
        )
        XCTAssertFalse(
            view.contains("groupBlock(SettingsSidebarGroup.pinnedGroup)"),
            "the pinned footer must not become a collapsible folder again"
        )
        XCTAssertTrue(view.contains("groupBlock("))
        XCTAssertFalse(view.contains("scrollableSections"))
        XCTAssertFalse(view.contains("pinnedSections"))
        XCTAssertTrue(
            view.contains("separatorColor"),
            "the pinned group keeps its hairline above it"
        )
        XCTAssertTrue(view.contains("ScrollViewReader"))
        XCTAssertTrue(view.contains("revealSelection"))
        XCTAssertTrue(view.contains(".onChange(of: navigation.selectedSection)"), "the single page row scrolls into view")
        XCTAssertFalse(view.contains("navigation.selectedSubtopic"))
    }


    /// The panel pane leads with the two primary controls — background style
    /// and displayed items — and keeps the secondary scroll/open options below.
    func testPanelPaneLeadsWithBackgroundStyleAndDisplayedItems() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let source = try String(
            contentsOf: base.appendingPathComponent("PopoverSectionView.swift"),
            encoding: .utf8
        )
        let bodyStart = try XCTUnwrap(source.range(of: "var body: some View"))
        let body = source[bodyStart.lowerBound...]

        let background = try XCTUnwrap(body.range(of: "backgroundStyleGroup"))
        let items = try XCTUnwrap(body.range(of: "popupOrderGroup"))
        let sliders = try XCTUnwrap(body.range(of: "levelSliderGroup"))
        let scroll = try XCTUnwrap(body.range(of: "scrollDirectionGroup"))
        let behavior = try XCTUnwrap(body.range(of: "openBehaviorGroup"))

        XCTAssertLessThan(background.lowerBound, items.lowerBound)
        XCTAssertLessThan(items.lowerBound, sliders.lowerBound)
        XCTAssertLessThan(sliders.lowerBound, scroll.lowerBound)
        XCTAssertLessThan(scroll.lowerBound, behavior.lowerBound)
    }

    /// The Bluetooth settings-demand token is owned by the category container,
    /// never by the content builder. Bluetooth is a single pane now, so there
    /// is no leaf switch — but the pane body must still not start or stop the
    /// demand itself, so the listener is not rebuilt.
    func testBluetoothSettingsDemandStaysOnTheCategoryContainer() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let bluetooth = try String(
            contentsOf: base.appendingPathComponent("BluetoothSectionView.swift"),
            encoding: .utf8
        )

        func occurrences(of needle: String) -> Int {
            bluetooth.components(separatedBy: needle).count - 1
        }

        XCTAssertEqual(occurrences(of: "beginBluetoothSettingsDemand("), 1)
        // One balanced end in `onAppear` (defensive re-entry) and one in
        // `onDisappear`.
        XCTAssertEqual(occurrences(of: "endBluetoothSettingsDemand("), 2)

        // The container owns the lifecycle; the content builder must not.
        XCTAssertFalse(bluetooth.contains("bluetoothSubpage"))
        let contentRange = try XCTUnwrap(bluetooth.range(of: "private var fullBluetoothContent"))
        let tail = bluetooth[contentRange.lowerBound...]
        let groupRange = try XCTUnwrap(tail.range(of: "private var deviceListGroup"))
        let contentBody = tail[..<groupRange.lowerBound]
        XCTAssertFalse(contentBody.contains("beginBluetoothSettingsDemand("))
        XCTAssertFalse(contentBody.contains("onAppear"))
        XCTAssertFalse(contentBody.contains("onDisappear"))
    }

    /// #245/#256: the volume-scroll switch and its effect scope stay on the
    /// Audio pane, while the shared scroll direction (used by volume, brightness
    /// and input sliders) lives on the status-panel pane. Guard the split at the
    /// source so neither half drifts back into the other page.
    func testScrollSettingsAreSplitBetweenPanelAndAudioPanes() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")

        let audio = try String(
            contentsOf: base.appendingPathComponent("AudioSectionView.swift"),
            encoding: .utf8
        )
        let popover = try String(
            contentsOf: base.appendingPathComponent("PopoverSectionView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(audio.contains("volumeScrollGroup"))
        XCTAssertTrue(audio.contains("settingsAudioVolumeScrollGroup"))
        XCTAssertTrue(audio.contains("popupPanelScrollAdjustsVolume"))
        XCTAssertTrue(audio.contains("settingsPopupPanelScroll"))
        XCTAssertFalse(audio.contains("popupVolumeNaturalScrolling"))
        XCTAssertFalse(audio.contains("settingsPopupVolumeScrollNatural"))

        XCTAssertTrue(popover.contains("scrollDirectionGroup"))
        XCTAssertTrue(popover.contains("settingsPopupVolumeScrollDirection"))
        XCTAssertTrue(popover.contains("settingsPopupVolumeScrollNatural"))
        XCTAssertTrue(popover.contains("popupVolumeNaturalScrolling"))

        // Audio is a single pane now: the volume-scroll group sits on the same
        // page as the device groups, so no leaf switch exists any more.
        XCTAssertFalse(audio.contains("audioSubpage"))
        let audioBodyStart = try XCTUnwrap(audio.range(of: "private var fullAudioContent"))
        let audioBody = audio[audioBodyStart.lowerBound...]
        XCTAssertTrue(audioBody.contains("volumeScrollGroup"))
        XCTAssertTrue(audioBody.contains("displayRulesGroup"))
        XCTAssertTrue(audioBody.contains("deviceOrderGroup"))
        XCTAssertTrue(audioBody.contains("inputDeviceOrderGroup"))
        XCTAssertTrue(audioBody.contains("externalVolumeGroup"))
        XCTAssertFalse(
            popover.contains("popupPanelScrollAdjustsVolume"),
            "the panel pane must not own the volume-scroll switch"
        )
        XCTAssertTrue(
            popover.contains("popupPanelScrollWheelAdjustsSliders"),
            "the shared slider-wheel switch belongs on the panel pane with the scroll direction"
        )
        XCTAssertFalse(audio.contains("popupPanelScrollWheelAdjustsSliders"))
    }

    /// The compatibility note tells users whose display DDC Status Trio cannot
    /// speak to use BetterDisplay, and links to its site. Pin the URL and the
    /// fact that the note actually reaches the page.
    func testBrightnessPaneLinksToTheBetterDisplaySite() throws {
        XCTAssertEqual(
            BrightnessSectionView.betterDisplayWebsiteURL?.absoluteString,
            "https://betterdisplay.pro"
        )

        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings/BrightnessSectionView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        XCTAssertTrue(source.contains("settingsBrightnessCompatibilityDescription"))
        XCTAssertTrue(source.contains("settingsBrightnessCompatibilityLink"))
        XCTAssertTrue(source.contains("compatibilityGroup"))
        XCTAssertTrue(source.contains("NSWorkspace.shared.open"))
    }

    /// Every hidden reason must reach a real translated sentence, not the raw
    /// key, so the settings hint never shows `settings.battery…` to a user.
    func testChargeToFullNowHiddenReasonTextIsLocalizedForEveryReason() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = Localization(
            defaults: suite.defaults,
            preferredLanguages: ["zh-Hans"]
        )

        let reasons: [ChargeToFullNowHiddenReason] = [
            .unsupportedSystem,
            .unsupportedArchitecture,
            .frameworkUnavailable,
            .apiUnavailable,
            .mclUnsupported,
            .noBattery,
            .batterySectionHidden,
            .disconnectedFromPower,
            .fullyCharged,
            .stateReadFailed,
            .noActiveChargeLimit,
            .unrecognizedChargeLimitState
        ]

        for reason in reasons {
            let text = ChargeToFullNowHiddenReasonText.text(
                for: reason,
                localization: localization
            )
            XCTAssertFalse(text.isEmpty, "\(reason) produced empty text")
            XCTAssertFalse(
                text.hasPrefix("settings.battery"),
                "\(reason) fell back to its raw key"
            )
            XCTAssertTrue(
                text.hasPrefix("按钮未显示："),
                "\(reason) lost the Chinese prefix"
            )
        }
    }
}

@MainActor
private func makeSuite() -> (defaults: UserDefaults, name: String) {
    let name = "StatusTrioCoreTests.SettingsViewTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removeTestSuite(named: name)
    return (defaults, name)
}

private func clear(_ suite: (defaults: UserDefaults, name: String)) {
    suite.defaults.removeTestSuite(named: suite.name)
}

private extension NSView {
    func descendantsForTesting() -> [NSView] {
        subviews + subviews.flatMap { $0.descendantsForTesting() }
    }
}

@MainActor
private final class ShortcutSettingsBackend: GlobalShortcutRegistering {
    private var tokens: Set<UUID> = []

    func register(
        _ shortcut: StatusPanelShortcut,
        action: @escaping @MainActor () -> Void
    ) throws -> UUID {
        let token = UUID()
        tokens.insert(token)
        return token
    }

    func unregister(_ token: UUID) {
        tokens.remove(token)
    }

    func stop() {
        tokens.removeAll()
    }
}

@MainActor
private func makeStatusStore() -> SystemStatusStore {
    SystemStatusStore(
        batteryMonitor: DummyBatteryMonitor(),
        wifiMonitor: DummyWiFiMonitor(),
        volumeMonitor: DummyVolumeMonitor()
    )
}

@MainActor
private func makeStatusStore(nameAccess: WiFiNameAccess) -> SystemStatusStore {
    SystemStatusStore(
        batteryMonitor: DummyBatteryMonitor(),
        wifiMonitor: DummyWiFiMonitor(),
        volumeMonitor: DummyVolumeMonitor(),
        initialSnapshot: StatusSnapshot(
            battery: .placeholder,
            wifi: WiFiStatus(state: .connected, rssi: -50, nameAccess: nameAccess),
            volume: .placeholder
        )
    )
}

@MainActor
private func makeStatusStore(bluetoothDevices: BluetoothDeviceController) -> SystemStatusStore {
    SystemStatusStore(
        batteryMonitor: DummyBatteryMonitor(),
        wifiMonitor: DummyWiFiMonitor(),
        volumeMonitor: DummyVolumeMonitor(),
        bluetoothDevices: bluetoothDevices
    )
}

/// A `BluetoothDeviceController` whose paired-device read answers with the
/// fixture and whose monitor already holds the grant, so `activate()` starts
/// the monitor without a permission prompt, exactly as the granted app does.
@MainActor
private enum SettingsBluetoothTestFactory {
    static func makeController(devices: [BluetoothDevice]) -> BluetoothDeviceController {
        BluetoothDeviceController(
            worker: SettingsBluetoothDeviceReaderStub(result: .success(devices)),
            stateMonitor: SettingsBluetoothStateMonitorStub(),
            batteryReader: SettingsBluetoothBatteryReaderStub(),
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
    }
}

/// Renders the Bluetooth settings pane into a hosting view and returns the size
/// its own content needs at the pane's real width.
///
/// `storeController` and `observedController` are deliberately two different
/// controllers: the pane renders the one it observes, while the store keeps an
/// empty one, so a pane that fell back to `statusStore.bluetoothDevices` would
/// still draw the empty branch.
@MainActor
private func renderAppIconPane(
    store: SettingsStore,
    statusStore: SystemStatusStore,
    localization: Localization
) -> NSSize {
    let pane = AppIconSectionView(
        store: store,
        statusStore: statusStore,
        previewIsDark: .constant(true),
        onShowIconGuide: {}
    )
    .environmentObject(localization)
    .environmentObject(ChargingEffectClock())

    let hosting = NSHostingView(rootView: pane)
    hosting.frame = NSRect(
        x: 0,
        y: 0,
        width: SettingsView.width - SettingsView.sidebarWidth,
        height: SettingsView.height
    )
    hosting.layoutSubtreeIfNeeded()
    return hosting.fittingSize
}

@MainActor
private func renderMiddleIconPane(
    store: SettingsStore,
    statusStore: SystemStatusStore,
    localization: Localization
) -> NSSize {
    let box = IconEditorContextBox(SettingsIconEditorContext(store: store))
    let pane = MiddleIconSettingsGroup(
        store: store,
        context: box,
        statusStore: statusStore,
        showsGroupTitle: false
    )
    .environmentObject(localization)
    .environmentObject(ChargingEffectClock())

    let hosting = NSHostingView(rootView: pane)
    hosting.frame = NSRect(
        x: 0,
        y: 0,
        width: SettingsView.width - SettingsView.sidebarWidth,
        height: SettingsView.height
    )
    hosting.layoutSubtreeIfNeeded()
    return hosting.fittingSize
}

@MainActor
private func renderBluetoothPane(
    store: SettingsStore,
    storeController: BluetoothDeviceController,
    observedController: BluetoothDeviceController,
    localization: Localization
) -> NSSize {
    let statusStore = SystemStatusStore(
        batteryMonitor: DummyBatteryMonitor(),
        wifiMonitor: DummyWiFiMonitor(),
        volumeMonitor: DummyVolumeMonitor(),
        bluetoothDevices: storeController
    )
    let pane = BluetoothSectionView(
        store: store,
        statusStore: statusStore,
        bluetoothDevices: observedController,
        appleDeviceDiscovery: statusStore.appleDeviceDiscovery,
        previewIsDark: .constant(true)
    )
    .environmentObject(localization)
    .environmentObject(ChargingEffectClock())

    let hosting = NSHostingView(rootView: pane)
    hosting.frame = NSRect(
        x: 0,
        y: 0,
        width: SettingsView.width - SettingsView.sidebarWidth,
        height: SettingsView.height
    )
    hosting.layoutSubtreeIfNeeded()
    return hosting.fittingSize
}

@MainActor
private func waitForDevices(_ controller: BluetoothDeviceController) async {
    for _ in 0..<1_000 {
        if !controller.devices.isEmpty { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

private final class SettingsBluetoothDeviceReaderStub: BluetoothPairedDeviceReading {
    private let result: BluetoothWorkerResult

    init(result: BluetoothWorkerResult) {
        self.result = result
    }

    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void) {
        completion(result)
    }
}

private final class SettingsBluetoothBatteryReaderStub: BluetoothBatteryReading {
    func read(completion: @escaping @Sendable ([String: BluetoothBatteryLevel]?) -> Void) {
        completion([:])
    }
}

@MainActor
private final class SettingsBluetoothStateMonitorStub: BluetoothStateMonitoring {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)?
    let authorization: BluetoothAuthorizationStatus = .allowed

    func start() {
        onStateChange?(authorization, .poweredOn)
    }

    func stop() {}
}

@MainActor
private final class DummyBatteryMonitor: BatteryMonitoring {
    let updates: AsyncStream<BatteryStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class DummyWiFiMonitor: WiFiMonitoring {
    let updates: AsyncStream<WiFiStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class DummyVolumeMonitor: VolumeMonitoring {
    let updates: AsyncStream<VolumeStatus>
    init() { (updates, _) = AsyncStream.makeStream() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}
