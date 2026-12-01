import AppKit
import Combine

/// Bridges persisted menu-bar instances to real `NSStatusItem`s: creates/updates
/// items, renders their two lines from live snapshots, registers sampling demand
/// and routes clicks. The dashboard settings UI edits the same store this reads.
@MainActor
final class MenuBarInstancesRuntime: NSObject {
    private let store: SystemStatusStore
    private let settings: SettingsStore
    private let statusBarController: StatusBarController
    private let localization: Localization
    private let diskCapacityCache: DiskCapacityCacheStore
    private let openSettings: () -> Void
    private let openMenuBarInstanceSettings: (UUID) -> Void

    private var items: MenuBarInstancesController!
    private let provider: MenuBarMetricValueProvider
    private var cancellables = Set<AnyCancellable>()
    private var configuration = MenuBarInstancesConfiguration.empty
    private var latestHardware = HardwareMetricsSnapshot()
    private var latestStatus: StatusSnapshot = .placeholder
    /// Avoid re-rendering an item when a status/hardware notification carries
    /// exactly the inputs that produced its current image. Panel opens fire an
    /// immediate status refresh, which often lands on top of a scheduled menu
    /// bar refresh with unchanged readings.
    private var renderedFingerprints: [UUID: RenderFingerprint] = [:]
    private struct RenderFingerprint: Equatable {
        var instance: MenuBarInstance
        /// Only rendered text matters for invalidation. Raw values can change
        /// more often than the formatted text and would otherwise rasterize an
        /// identical image.
        var readingText: [MenuBarMetricID: String]
        var batteryLevel: Double?
        var colors: [HardwareMonitorMetric: IconRGBA]
        var appearance: String
        var scale: CGFloat
    }
    private var renderScheduled = false
    /// Rendering a menu-bar item while every display is asleep only creates
    /// AppKit snapshots nobody can see. Skip those renders but keep a bounded
    /// safety refresh in case a display-wake notification is missed.
    private var isDisplayAsleep = false
    private var lastAsleepRenderAt: Date?
    private static let asleepRenderInterval: TimeInterval = 60
    private var trackedButtons = Set<ObjectIdentifier>()
    private var buttonByInstance: [UUID: NSStatusBarButton] = [:]
    private var appearanceObservations: [UUID: NSKeyValueObservation] = [:]
    private var templatePresenters: [UUID: StatusBarTemplateImagePresenter] = [:]
    private var overlayPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    /// Hover decisions (open/close/pin, stale-work suppression) run through
    /// the tested `MenuBarHoverPanelStateMachine`; this is the single delayed
    /// work item its scheduled decisions may carry. Every new machine event
    /// supersedes the pending one, mirroring the machine's generation guard.
    private var hoverMachine = MenuBarHoverPanelStateMachine()
    private var hoverPending: DispatchWorkItem?

    init(
        store: SystemStatusStore,
        settings: SettingsStore,
        statusBarController: StatusBarController,
        localization: Localization,
        openSettings: @escaping () -> Void,
        openMenuBarInstanceSettings: @escaping (UUID) -> Void,
        diskCapacityCache: DiskCapacityCacheStore = .standard
    ) {
        self.store = store
        self.settings = settings
        self.statusBarController = statusBarController
        self.localization = localization
        self.diskCapacityCache = diskCapacityCache
        self.openSettings = openSettings
        self.openMenuBarInstanceSettings = openMenuBarInstanceSettings
        self.provider = MenuBarMetricValueProvider(
            localize: { localization.string($0) },
            externalVolumePaths: { settings.hardwareSSDExternalVolumePaths },
            cachedDiskCapacity: { diskCapacityCache.isFresh ? diskCapacityCache.cache : nil },
            systemPower: { store.powerSampling.systemPower },
            inputPower: { store.powerSampling.inputPower },
            batteryPower: { store.powerSampling.batteryPower }
        )
        super.init()
    }

    func start() {
        items = MenuBarInstancesController(
            statusBar: SystemStatusBar(),
            onUserRemoved: { [weak self] id in
                self?.userRemoved(id)
            },
            purgeAutosaveState: { id in
                MenuBarInstanceAutosaveCleaner.purge(
                    instanceID: id,
                    defaults: UserDefaults.standard
                )
            }
        )
        // The shared panel reports pointer enter/exit so a hover-opened
        // instance panel survives while the pointer reads it, and closes once
        // the pointer leaves the whole hover area.
        statusBarController.instancePanelHoverDidChange = { [weak self] inside in
            self?.handleInstancePanelHover(inside)
        }
        MenuBarInstancePresetSeeder.ensureBuiltIns(
            store: settings,
            localization: localization
        )
        latestHardware = store.hardwareMetrics.observable.snapshot
        latestStatus = store.snapshot

        settings.$menuBarInstances
            .removeDuplicates()
            .sink { [weak self] config in self?.apply(config) }
            .store(in: &cancellables)

        store.hardwareMetrics.observable.displayPublisher
            .sink { [weak self] hardware in
                self?.diskCapacityCache.record(hardware)
                self?.latestHardware = hardware
                self?.scheduleRender()
            }
            .store(in: &cancellables)

        store.$snapshot
            .sink { [weak self] status in
                self?.latestStatus = status
                self?.scheduleRender()
            }
            .store(in: &cancellables)

        store.$isDisplayAsleep
            .removeDuplicates()
            .sink { [weak self] isAsleep in
                guard let self else { return }
                isDisplayAsleep = isAsleep
                if isAsleep {
                    lastAsleepRenderAt = Date()
                } else {
                    lastAsleepRenderAt = nil
                    scheduleRender()
                }
            }
            .store(in: &cancellables)

        store.powerSampling.$systemPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        store.powerSampling.$inputPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        store.powerSampling.$batteryPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)

        // Combined disk metrics only demand external-volume reads when the
        // user has selected external volumes. Re-evaluate that demand when
        // the selection changes instead of waiting for an instance edit.
        settings.$hardwareSSDExternalVolumePaths
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateDemand(self.configuration)
                self.scheduleRender()
            }
            .store(in: &cancellables)
    }

    // MARK: - Configuration

    private func apply(_ config: MenuBarInstancesConfiguration) {
        configuration = config
        items.sync(config)
        renderedFingerprints.removeAll()
        let currentIDs = Set(items.itemIDs)
        // Buttons of removed instances are not reused (ids are UUIDs); drop
        // them so long editing sessions cannot accumulate stale references.
        buttonByInstance = buttonByInstance.filter { currentIDs.contains($0.key) }
        trackedButtons = trackedButtons.filter { oid in
            buttonByInstance.values.contains { ObjectIdentifier($0) == oid }
        }
        appearanceObservations = appearanceObservations.filter { currentIDs.contains($0.key) }
        for id in templatePresenters.keys where !currentIDs.contains(id) {
            templatePresenters[id]?.clear()
        }
        templatePresenters = templatePresenters.filter { currentIDs.contains($0.key) }
        for id in overlayPresenters.keys where !currentIDs.contains(id) {
            overlayPresenters[id]?.clear()
        }
        overlayPresenters = overlayPresenters.filter { currentIDs.contains($0.key) }
        for id in items.itemIDs {
            guard let button = items.item(for: id)?.button else { continue }
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            buttonByInstance[id] = button
            installHoverTracking(button: button, id: id)
            appearanceObservations[id]?.invalidate()
            appearanceObservations[id] = button.observe(\.effectiveAppearance, options: [.new]) {
                [weak self] _, _ in
                Task { @MainActor in self?.scheduleRender() }
            }
        }
        updateDemand(config)
        renderAll()
    }

    private func updateDemand(_ config: MenuBarInstancesConfiguration) {
        let metrics = config.instances
            .filter { $0.isEnabled && $0.hasVisibleContent }
            .flatMap { $0.demandedMetrics }
        let externalPaths = settings.hardwareSSDExternalVolumePaths
        let ids = Set(metrics.flatMap {
            MenuBarMetricRegistry.hardwareMetricIDs(
                for: $0,
                externalVolumePaths: externalPaths
            )
        })
        if ids.isEmpty {
            store.hardwareMetrics.end(.menuBarCenter)
        } else {
            store.hardwareMetrics.begin(.menuBarCenter, metrics: ids)
        }

        let wantsPower = metrics.contains { $0 == .systemPower || $0 == .inputPower || $0 == .batteryPower }
        if wantsPower {
            store.powerSampling.begin(.menuBarInstance)
        } else {
            store.powerSampling.end(.menuBarInstance)
        }
    }

    // MARK: - Rendering

    /// Coalesce bursts from the hardware, status and power publishers into one
    /// render pass per run loop.
    private func scheduleRender() {
        if isDisplayAsleep {
            let now = Date()
            if let lastAsleepRenderAt,
               now.timeIntervalSince(lastAsleepRenderAt) < Self.asleepRenderInterval {
                return
            }
            lastAsleepRenderAt = now
        }
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.renderAll()
        }
    }

    private func renderAll() {
        guard items != nil else { return }
        for instance in configuration.instances where instance.hasVisibleContent && instance.isEnabled {
            guard let item = items.item(for: instance.id) else { continue }
            // The menu bar's own appearance can differ from the app's (a
            // transparent dark bar in light mode). Resolve label colours with
            // the status-item button so system-default text contrasts with the
            // bar instead of the app window.
            let appearance = item.button?.effectiveAppearance ?? NSApp.effectiveAppearance
            let readings = provider.readings(
                for: instance.allMetrics,
                hardware: latestHardware,
                status: latestStatus
            )
            let fingerprint = RenderFingerprint(
                instance: instance,
                readingText: readings.mapValues(\.text),
                batteryLevel: readings[.batteryLevel]?.value,
                colors: settings.hardwareMonitorMetricColors,
                appearance: appearance.name.rawValue,
                scale: 2
            )
            if renderedFingerprints[instance.id] == fingerprint { continue }
            let input = MenuBarRenderInput(
                instance: instance,
                readings: readings,
                colorOverrides: settings.hardwareMonitorMetricColors
            )
            let measurement = MenuBarInstanceRenderer.measure(input, appearance: appearance)
            let layers = MenuBarInstanceRenderer.renderLayers(
                input,
                appearance: appearance,
                scale: 2,
                measurement: measurement
            )
            let footprint: NSImage?
            if layers.system != nil, layers.custom != nil {
                footprint = Self.transparentImage(size: layers.size)
            } else {
                footprint = layers.system ?? layers.custom
            }
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(image: footprint, width: CGFloat(measurement.totalWidth))
            )
            presentLayerImages(layers, in: item.button, id: instance.id)
            renderedFingerprints[instance.id] = fingerprint
        }
    }

    // MARK: - Clicks

    private func installHoverTracking(button: NSStatusBarButton, id: UUID) {
        let oid = ObjectIdentifier(button)
        guard !trackedButtons.contains(oid) else { return }
        trackedButtons.insert(oid)
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: ["id": id.uuidString]
        )
        button.addTrackingArea(area)
    }

    /// Hover-opens the configured panel (never external actions). Hover-opened
    /// panels are mutually exclusive: hovering another instance while one is
    /// open switches the panel instead of leaving nothing open.
    @objc func mouseEntered(with event: NSEvent) {
        guard settings.showsPanelOnHover, let id = instanceID(from: event) else { return }
        guard let instance = configuration.instances.first(where: { $0.id == id }),
              case .showPanel(let raw) = MenuBarInstanceActivationResolver.resolve(instance.clickAction, forHover: true),
              let button = buttonByInstance[id] else { return }
        hoverPending?.cancel()
        guard case .scheduleOpen(let openID, let generation) = hoverMachine.handle(.hoverEnter(id)) else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.presentHoverPanel(
                instanceID: openID,
                routeRaw: raw,
                button: button,
                generation: generation
            )
        }
        hoverPending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// Leaving an instance button only closes the panel it hover-opened, and
    /// only after the grace delay; entering the panel itself cancels the close
    /// through `handleInstancePanelHover`.
    @objc func mouseExited(with event: NSEvent) {
        guard let id = instanceID(from: event) else { return }
        scheduleHoverClose(for: id)
    }

    /// Applies a scheduled hover open. A click-owned (pinned) panel is never
    /// hijacked; a hover-opened panel from another source switches content.
    private func presentHoverPanel(
        instanceID: UUID,
        routeRaw: String,
        button: NSStatusBarButton,
        generation: Int
    ) {
        if statusBarController.isStatusPanelShown,
           !statusBarController.isInstancePanelPresentedByHover {
            // A clicked panel owns the screen until it is closed; abandon this
            // hover attempt entirely.
            hoverPending?.cancel()
            hoverMachine.handle(.closeAll)
            return
        }
        guard case .present = hoverMachine.fire(
            generation: generation,
            .scheduleOpen(instanceID, generation: generation)
        ) else { return }
        if statusBarController.isStatusPanelShown,
           statusBarController.presentedInstanceID != instanceID {
            statusBarController.dismissInstancePanel()
        }
        guard !(statusBarController.isStatusPanelShown
            && statusBarController.presentedInstanceID == instanceID) else { return }
        statusBarController.presentInstancePanel(
            instanceID: instanceID,
            routeRaw: routeRaw,
            anchorButton: button,
            presentedByHover: true
        )
    }

    /// Schedules the dismiss of the hover-opened panel owned by `id`, unless a
    /// newer hover event supersedes it first. Non-owners only cancel pending
    /// work through the machine's generation bump.
    private func scheduleHoverClose(for id: UUID) {
        hoverPending?.cancel()
        guard case .scheduleClose(let closeID, let generation) = hoverMachine.handle(.hoverExit(id)) else { return }
        guard hoverMachine.hoverCloseEligible(closeID) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  case .close = self.hoverMachine.fire(
                      generation: generation,
                      .scheduleClose(closeID, generation: generation)
                  ) else { return }
            self.statusBarController.dismissInstancePanel()
        }
        hoverPending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    /// Pointer entered/left the panel of a hover-opened instance panel. Entering
    /// cancels the pending close so the panel can be read; leaving schedules a
    /// new close with the same grace delay.
    private func handleInstancePanelHover(_ inside: Bool) {
        guard inside else {
            guard let source = hoverMachine.state.sourceInstanceID else { return }
            scheduleHoverClose(for: source)
            return
        }
        hoverPending?.cancel()
    }

    private func instanceID(from event: NSEvent) -> UUID? {
        guard let raw = event.trackingArea?.userInfo?["id"] as? String else { return nil }
        return UUID(uuidString: raw)
    }

    func stop() {
        cancelableRemoveAll()
    }

    private func cancelableRemoveAll() {
        hoverPending?.cancel()
        hoverPending = nil
        hoverMachine.handle(.closeAll)
        statusBarController.instancePanelHoverDidChange = nil
        trackedButtons.removeAll()
        buttonByInstance.removeAll()
        appearanceObservations.values.forEach { $0.invalidate() }
        appearanceObservations.removeAll()
        cancellables.removeAll()
        items?.removeAll()
        store.hardwareMetrics.end(.menuBarCenter)
        // Mirror `updateDemand`: a stopped runtime must not keep power sampling
        // alive after its last instance showed a power metric.
        store.powerSampling.end(.menuBarInstance)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let idString = sender.identifier?.rawValue,
              let id = UUID(uuidString: idString),
              let instance = configuration.instances.first(where: { $0.id == id }) else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showRightClickMenu(instance: instance, button: sender)
            return
        }
        switch MenuBarInstanceActivationResolver.resolve(instance.clickAction, forHover: false) {
        case .noop:
            break
        case .followMainIcon:
            statusBarController.togglePopover()
        case .showPanel(let raw):
            if statusBarController.isStatusPanelShown,
               statusBarController.presentedInstanceID == id {
                // Keep the machine's pin/close state aligned with the real
                // presentation so later hover exits cannot close a pinned
                // panel or resurrect a closed one.
                _ = hoverMachine.handle(.click(id))
                if statusBarController.isInstancePanelPresentedByHover {
                    statusBarController.pinInstancePanelFromHover()
                } else {
                    statusBarController.dismissInstancePanel()
                }
            } else {
                hoverMachine.handle(.closeAll)
                statusBarController.presentInstancePanel(
                    instanceID: id,
                    routeRaw: raw,
                    anchorButton: sender,
                    presentedByHover: false
                )
            }
        case .openAppSettings:
            openSettings()
        case .openActivityMonitor:
            openActivityMonitor()
        case .openSystemSettings(let pane):
            openSystemSettings(pane)
        }
    }

    private func showRightClickMenu(instance: MenuBarInstance, button: NSStatusBarButton) {
        let menu = NSMenu()

        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty {
            let versionItem = NSMenuItem(title: "Status Trio v\(version)", action: nil, keyEquivalent: "")
            versionItem.isEnabled = false
            menu.addItem(versionItem)
            menu.addItem(.separator())
        }

        let settings = NSMenuItem(
            title: localization.string(.menuSettings),
            action: #selector(openAppSettingsFromMenu(_:)),
            keyEquivalent: ""
        )
        settings.target = self
        menu.addItem(settings)

        let editStyle = NSMenuItem(
            title: localization.string(.menuBarInstanceEditStyle),
            action: #selector(editInstanceStyle(_:)),
            keyEquivalent: ""
        )
        editStyle.target = self
        editStyle.representedObject = instance.id.uuidString
        menu.addItem(editStyle)
        menu.addItem(.separator())

        let disable = NSMenuItem(
            title: localization.string(.menuBarInstanceDisable),
            action: #selector(disableInstance(_:)),
            keyEquivalent: ""
        )
        disable.target = self
        disable.representedObject = instance.id.uuidString
        menu.addItem(disable)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openAppSettingsFromMenu(_ sender: NSMenuItem) {
        openSettings()
    }

    @objc private func editInstanceStyle(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString) else { return }
        openMenuBarInstanceSettings(id)
    }

    @objc private func disableInstance(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String, let id = UUID(uuidString: idString),
              var instance = settings.menuBarInstances.instances.first(where: { $0.id == id }) else { return }
        instance.isEnabled = false
        settings.updateMenuBarInstance(instance)
    }

    private func userRemoved(_ id: UUID) {
        guard var instance = settings.menuBarInstances.instances.first(where: { $0.id == id }) else { return }
        instance.isEnabled = false
        settings.updateMenuBarInstance(instance)
    }

    private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func openSystemSettings(_ pane: SystemSettingsPane) {
        let identifier: String
        switch pane {
        case .wifi: identifier = "x-apple.systempreferences:com.apple.wifi-settings-extension"
        case .bluetooth: identifier = "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension"
        case .battery: identifier = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
        case .sound: identifier = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
        case .network: identifier = "x-apple.systempreferences:com.apple.Network-Settings.extension"
        }
        if let url = URL(string: identifier) {
            NSWorkspace.shared.open(url)
        }
    }
    private func presentLayerImages(
        _ layers: MenuBarRenderedLayers,
        in button: NSStatusBarButton?,
        id: UUID
    ) {
        guard let button else { return }
        if let system = layers.system, let custom = layers.custom {
            let template = templatePresenters[id] ?? StatusBarTemplateImagePresenter()
            templatePresenters[id] = template
            let overlay = overlayPresenters[id] ?? StatusBarAnimationLayerPresenter()
            overlayPresenters[id] = overlay
            template.display(system, in: button, contentSize: system.size)
            if let cgImage = custom.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
            ) {
                _ = overlay.display(
                    cgImage,
                    in: button,
                    contentSize: custom.size,
                    backingScale: 2
                )
            }
        } else {
            templatePresenters[id]?.clear()
            overlayPresenters[id]?.clear()
        }
    }

    private static func transparentImage(size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

}
