import AppKit
import Combine

/// Collects the user's menu bar items into the status panel's tray box and
/// forwards clicks to them, without adding any spacer or extra item to the
/// system menu bar. Only an explicit selection enables per-app visibility management.
@MainActor
final class MenuBarTrayController: ObservableObject {
    static let shared = MenuBarTrayController()

    @Published private(set) var phase: MenuBarTrayPhase = .inactive
    @Published private(set) var items: [MenuBarTrayItem] = []
    @Published private(set) var permissions = MenuBarTrayPermissions(screenRecording: true, accessibility: false)

    @Published private(set) var notice: LocalizationKey?
    @Published private(set) var competitorRunning = false
    @Published private var catalog: MenuBarSwitchCatalog?
    @Published private(set) var stillVisible = Set<String>()
    @Published private(set) var draft: Set<String>?

    private let access: MenuBarSwitchAccess
    private let visibility: MenuBarTrayVisibility
    private var actionTask: Task<Void, Never>?
    private var verificationTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var workspaceObserver: AnyCancellable?
    private var canManage = false
    var supportsHiding: Bool { canManage }
    var selectableIDs: Set<String>? { catalog?.selectable }
    var needsAccess: Bool { catalog == nil }
    var hasSelection: Bool { !visibility.selection.isEmpty }
    var canRestore: Bool { canManage && (visibility.wantsCollapse || !visibility.owned.isEmpty) }

    var displayedItems: [MenuBarTrayItem] {
        guard canRestore, draft == nil else { return items }
        let order = visibility.selection + visibility.owned.subtracting(visibility.selection).sorted()
        return order.flatMap { id in items.filter { switchID(for: $0) == id } }
    }

    func switchID(for item: MenuBarTrayItem) -> String? {
        guard let id = item.owner?.bundleIdentifier else { return nil }
        return catalog?.switchID(for: id) ?? id
    }

    var arrangementIDs: [String] {
        var seen = Set<String>()
        let running = items.compactMap { switchID(for: $0) }
        let positioned = Set(items.filter { $0.owner?.hasPosition == true }.compactMap { switchID(for: $0) })
        return (visibility.selection + running).filter { id in
            MenuBarTrayVisibility.eligible(id) && seen.insert(id).inserted &&
                (visibility.selection.contains(id) || selectableIDs?.contains(id) == true || positioned.contains(id))
        }
    }

    /// Status Trio's own menu bar item window, supplied by `StatusBarController`.
    var ownStatusItemWindow: (() -> NSWindow?)?

    private let defaults: UserDefaults
    private var cancellables = Set<AnyCancellable>()
    private var windowOwners: [CGWindowID: MenuBarItemOwner] = [:]
    private var knownBundleIDs: Set<String>
    private var refreshTask: Task<Void, Never>?
    private var isActive = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let access = MenuBarSwitchAccess(defaults: defaults)
        self.access = access
        self.visibility = MenuBarTrayVisibility(defaults: defaults, store: access)
        let stored = defaults.stringArray(forKey: MenuBarItemScanner.knownBundleIDsDefaultsKey) ?? []
        self.knownBundleIDs = Set(stored)
    }

    // MARK: - Lifecycle

    func start(
        settings: SettingsStore,
        popoverVisible: AnyPublisher<Bool, Never>,
        localization: Localization,
        allowsManagement: Bool = true
    ) {
        guard cancellables.isEmpty else { return }
        canManage = allowsManagement && MenuBarSwitchAccess.supported
        settings.$enabledPopupSections
            .map { $0.contains(.menuBarTray) }
            .removeDuplicates()
            .sink { [weak self] enabled in
                if enabled {
                    self?.activate()
                } else {
                    self?.deactivate()
                }
            }
            .store(in: &cancellables)
        popoverVisible
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                self?.refresh()
            }
            .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        if isActive { deactivate(quitting: true) }
    }

    /// Start the restore before applicationWillTerminate so the run loop is
    /// still available to deliver the second, association-only transaction.
    func prepareForTermination() -> Task<Void, Never>? {
        guard canManage else { return nil }
        stop()
        return cleanupTask
    }

    private func scheduleCleanup() {
        cleanupTask?.cancel()
        cleanupTask = nil
        guard canManage, visibility.needsLocationCleanup else { return }
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, !Task.isCancelled else { return }
            defer { self.cleanupTask = nil }
            do { try self.visibility.finishRestoration() }
            catch { self.report(error) }
        }
    }

    func trimForMemoryPressure() {
        if !isActive {
            windowOwners.removeAll()
        }
    }

    private func activate() {
        guard !isActive else { return }
        isActive = true
        phase = .expanded
        if canManage {
            competitorRunning = Self.iBarRunning
            // Failure leaves outstanding claims on the normal recovery path.
            do { try visibility.reconcileForLaunch() }
            catch { report(error) }
            if !visibility.owned.isEmpty || (competitorRunning && visibility.wantsCollapse) {
                // Unclean shutdown or a competing manager. Recover before allowing
                // another collapse, without automatically taking control again.
                showAll()
            } else if visibility.wantsCollapse {
                collapseSaved()
            } else if visibility.needsLocationCleanup {
                scheduleCleanup()
            }
            workspaceObserver = NSWorkspace.shared.publisher(for: \.runningApplications, options: [.new])
                .map { apps in apps.contains { Self.isIBar($0.bundleIdentifier) } }
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] running in
                    guard let self, self.isActive else { return }
                    self.competitorRunning = running
                    if running && self.canRestore { self.showAll() }
                }
        }
        refresh()
    }

    private func deactivate(quitting: Bool = false) {
        isActive = false
        workspaceObserver = nil
        refreshTask?.cancel()
        actionTask?.cancel()
        verificationTask?.cancel()
        stillVisible = []
        draft = nil
        catalog = nil
        if canManage && canRestore {
            do {
                if quitting { try visibility.restoreForQuit() }
                else { try visibility.showAll() }
            } catch { report(error) }
        }
        scheduleCleanup()
        items = []
        windowOwners.removeAll()
        phase = .inactive
    }

    nonisolated static func isIBar(_ id: String?) -> Bool {
        guard let id = id?.lowercased() else { return false }
        return id == "cn.better365.ibar" || id == "cn.better365.ibarpro"
    }

    private static var iBarRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { isIBar($0.bundleIdentifier) }
    }

    func arrange() {
        guard canManage && isActive else { return }
        if visibility.wantsCollapse && visibility.owned != Set(visibility.selection) {
            collapseSaved()
        }
        draft = Set(visibility.selection)
        notice = nil
        phase = .arranging
        if access.hasBookmark { loadChoices() }
    }

    func cancelArrangement() {
        draft = nil
        phase = canRestore ? .collapsed : .expanded
    }

    func authorize(_ localization: Localization) {
        guard canManage, isActive, draft != nil else { return }
        do {
            if try access.requestAccess(message: localization.string(.menuBarTrayFolder),
                                        prompt: localization.string(.menuBarTrayGrantPermission)) {
                loadChoices()
            }
        } catch { report(error) }
    }

    private func loadChoices() {
        do {
            catalog = try visibility.catalog()
            notice = nil
            refresh()
        } catch { report(error) }
    }

    func select(_ id: String, hidden: Bool) {
        if hidden {
            guard selectableIDs?.contains(id) == true else { return }
            draft?.insert(id)
        } else {
            draft?.remove(id)
        }
    }

    func applySelection() {
        guard let draft, isActive, canManage, !needsAccess else { return }
        let ids = arrangementIDs.filter { draft.contains($0) }
        guard Set(ids) == draft else { notice = .menuBarTrayFailure; return }
        changeVisibility(hiding: !ids.isEmpty) { try visibility.apply(ids) }
    }

    func refreshFromPanel() {
        if draft != nil && access.hasBookmark { loadChoices() }
        else { refresh() }
    }

    func showAll() {
        changeVisibility(hiding: false) { try visibility.showAll() }
    }

    func collapseSaved() {
        guard hasSelection else { return }
        changeVisibility(hiding: true) { try visibility.resume() }
    }

    private func changeVisibility(hiding: Bool, _ change: () throws -> Void) {
        guard isActive && canManage else { return }
        competitorRunning = Self.iBarRunning
        guard !hiding || !competitorRunning else { return }
        actionTask?.cancel()
        verificationTask?.cancel()
        defer { scheduleCleanup() }
        do {
            try change()
            stillVisible = []
            if hiding { catalog = try visibility.catalog() }
            notice = nil
            cancelArrangement()
            refresh()
            if hiding { verifyAfterLayout() }
        } catch { report(error) }
    }

    /// Allow MenuBarAgent one layout pass after applying the switches. Only
    /// read back the actual items, never repeatedly write or toggle a switch.
    private func verifyAfterLayout() {
        verificationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, !Task.isCancelled, self.isActive, self.visibility.wantsCollapse else { return }
            self.refresh()
        }
    }

    private func report(_ error: Error) {
        if case MenuBarSwitchError.access = error {
            catalog = nil
            notice = .menuBarTrayFolder
        } else {
            notice = .menuBarTrayFailure
        }
    }

    // MARK: - Discovery & Interaction

    func refresh() {
        guard isActive else { return }
        refreshPermissions()
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.isActive else { return }
            let allWindows = MenuBarItemScanner.liveWindows()
            let candidatesIDs = self.knownBundleIDs.union(MenuBarItemScanner.defaultKnownMenuBarBundleIDs)
                .union(self.visibility.selection).union(self.catalog?.owners.keys.map { $0 } ?? [])
            let fallbackOwners = MenuBarItemScanner.fallbackMenuBarOwners(
                in: allWindows,
                knownBundleIDs: candidatesIDs
            )
            var resolvedOwners = fallbackOwners
            var remaining = Set<String>()
            if self.permissions.accessibility {
                let candidates = MenuBarAccessibility.candidates()
                let owned = self.visibility.owned
                let catalog = self.catalog
                let testHost = catalog?.testRunnerHost.flatMap { id in
                    self.visibility.wantsCollapse && self.visibility.selection.contains(id) ? id : nil
                }
                let (axOwners, hits, verified) = await Task.detached(priority: .userInitiated) {
                    let owners = MenuBarAccessibility.resolveOwners(candidates)
                    let managed = owners.filter { item in
                        guard let id = item.bundleIdentifier else { return false }
                        return owned.contains(catalog?.switchID(for: id) ?? id)
                    }
                    return (owners, MenuBarAccessibility.visibleProviders(managed),
                            MenuBarAccessibility.verifiedExtraOwner(for: testHost, in: candidates))
                }.value
                guard !Task.isCancelled else { return }
                if let verified { self.collapseVerifiedTestHost(verified) }
                remaining = Set(hits.map { catalog?.switchID(for: $0) ?? $0 })

                // Persist every bundle ID observed in AXExtrasMenuBar so it
                // stays in the tray even when macOS 27's `«` overflow collapses
                // and detaches overflowed items from AXExtrasMenuBar.
                self.recordObservedBundleIDs(from: axOwners)

                let orderedAX = MenuBarItemScanner.hiddenAXOwners(
                    axOwners,
                    separatorFrame: nil,
                    ownFrame: nil
                )
                if !orderedAX.isEmpty {
                    let coveredPIDs = Set(orderedAX.map(\.pid))
                    let collapsedExtras = fallbackOwners.filter { !coveredPIDs.contains($0.pid) }
                    resolvedOwners = orderedAX + collapsedExtras
                }
            }

            guard !Task.isCancelled, self.isActive else { return }
            if self.stillVisible != remaining { self.stillVisible = remaining }
            self.publish(owners: resolvedOwners)
        }
    }

    private func collapseVerifiedTestHost(_ app: MenuBarAccessibility.AppCandidate) {
        guard isActive, canManage, draft == nil, let id = app.bundleIdentifier,
              catalog?.testRunnerHost == id, !Self.iBarRunning, MenuBarAccessibility.isTrusted(),
              let current = NSRunningApplication(processIdentifier: app.pid),
              !current.isTerminated, current.bundleIdentifier == id else { return }
        do {
            guard try visibility.collapseVerifiedTestHost(id) else { return }
            catalog = try visibility.catalog()
            verifyAfterLayout()
        } catch { report(error) }
    }

    /// Opens an item's menu or app window when clicked in the tray.
    func open(_ item: MenuBarTrayItem, click: MenuBarTrayClick, dismissPanel: () -> Void) {
        refreshPermissions()
        guard permissions.accessibility else {
            requestAccessibility()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        guard isActive, let owner = item.owner, Self.isCurrent(owner) else { return }
        actionTask?.cancel()
        let managed = canManage && visibility.wantsCollapse
        if managed, let id = switchID(for: item) {
            guard !Self.iBarRunning else { showAll(); return }
            verificationTask?.cancel()
            do {
                // Switch directly from the previous reveal to the next in a
                // single write. Never expand the global overflow for a managed click.
                try visibility.reveal(id)
                scheduleCleanup()
            } catch { report(error); return }
        }
        dismissPanel()
        actionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, self.isActive else { return }
            if managed {
                await self.openRevealed(owner, click: click)
                return
            }
            guard Self.isCurrent(owner) else { return }
            var frame = MenuBarAccessibility.liveFrame(for: owner)
            if !self.competitorRunning && !Self.isVisibleInMenuBar(frame ?? .zero)
                && MenuBarAccessibility.expandSystemOverflowIfNeeded() {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, Self.isCurrent(owner) else { return }
                frame = MenuBarAccessibility.liveFrame(for: owner)
            }
            if !self.competitorRunning, let frame, Self.isVisibleInMenuBar(frame) {
                MenuBarClickPoster.post(click, at: CGPoint(x: frame.midX, y: frame.midY))
            } else if !MenuBarAccessibility.performAction(owner: owner, click: click) {
                Self.activateOrReopenApplication(owner: owner)
            }
        }
    }

    private static func isCurrent(_ owner: MenuBarItemOwner) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: owner.pid), !app.isTerminated else { return false }
        return app.bundleIdentifier == owner.bundleIdentifier
    }

    private func openRevealed(_ owner: MenuBarItemOwner, click: MenuBarTrayClick) async {
        // The switch takes a moment to reach MenuBarAgent. Wait for the target
        // itself, never a saved screen coordinate. No input is posted globally.
        for _ in 0..<8 {
            guard !Task.isCancelled else { return }
            if !Self.isCurrent(owner) || MenuBarAccessibility.isLiveMenuItem(owner) { break }
            try? await Task.sleep(for: .milliseconds(160))
        }
        guard !Task.isCancelled else { return }
        if Self.isCurrent(owner), !MenuBarAccessibility.performAction(owner: owner, click: click) {
            Self.activateOrReopenApplication(owner: owner)
        }
        try? await Task.sleep(for: .seconds(8))
        // Give a tracked menu time to close. This bounded task exists only
        // during a click and is cancelled by another click, Show All or stop.
        for _ in 0..<26 {
            guard !Task.isCancelled else { return }
            if !MenuBarItemScanner.isAnyMenuOpen(in: MenuBarItemScanner.liveWindows()) { break }
            try? await Task.sleep(for: .seconds(2))
        }
        guard !Task.isCancelled, isActive, visibility.wantsCollapse else { return }
        collapseSaved()
    }

    func requestAccessibility() {
        MenuBarAccessibility.requestTrust()
    }

    // MARK: - Helpers

    private func recordObservedBundleIDs(from owners: [MenuBarItemOwner]) {
        var added = false
        for owner in owners {
            if let bundleID = owner.bundleIdentifier, !bundleID.isEmpty {
                if knownBundleIDs.insert(bundleID).inserted {
                    added = true
                }
            }
        }
        if added {
            defaults.set(Array(knownBundleIDs).sorted(), forKey: MenuBarItemScanner.knownBundleIDsDefaultsKey)
        }
    }

    private func publish(owners: [MenuBarItemOwner]) {
        windowOwners.removeAll(keepingCapacity: true)
        let next = owners.map { provider in
            var owner = provider
            if let id = provider.bundleIdentifier, let parent = catalog?.owners[id], parent != id,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parent) {
                // Keep the PID and AX index of the real provider for clicks.
                owner = MenuBarItemOwner(pid: provider.pid, elementIndex: provider.elementIndex,
                    appName: url.deletingPathExtension().lastPathComponent, bundleIdentifier: id,
                    frame: provider.frame, hasPosition: provider.hasPosition)
            }
            let id = owner.syntheticID
            windowOwners[id] = owner
            return MenuBarTrayItem(
                windowID: id,
                frame: owner.frame,
                owner: owner,
                snapshot: nil
            )
        }
        if next != items {
            items = next
        }
    }

    private func refreshPermissions() {
        let next = MenuBarTrayPermissions(
            screenRecording: true,
            accessibility: MenuBarAccessibility.isTrusted()
        )
        if next != permissions {
            permissions = next
        }
    }

    private static func isVisibleInMenuBar(_ frame: CGRect) -> Bool {
        guard frame.width > 2, frame.height > 2,
              frame.minY >= 0, frame.maxY <= 55 else { return false }
        for screen in NSScreen.screens {
            let bounds = MenuBarSeparatorController.globalFrame(ofAppKitFrame: screen.frame)
            guard frame.maxX <= bounds.maxX + 1 else { continue }
            if let topRight = screen.auxiliaryTopRightArea {
                if frame.minX >= topRight.minX + 36 {
                    return true
                }
            } else if frame.minX >= bounds.minX + 40 {
                return true
            }
        }
        return false
    }

    private static func activateOrReopenApplication(owner: MenuBarItemOwner) {
        if let app = NSRunningApplication(processIdentifier: owner.pid) {
            app.unhide()
            app.activate(options: [.activateAllWindows])
            if let url = app.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
            }
        }
    }
}
