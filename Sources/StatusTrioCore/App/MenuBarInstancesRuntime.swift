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
    private var buttonByInstance: [UUID: NSStatusBarButton] = [:]
    private var appearanceObservations: [UUID: NSKeyValueObservation] = [:]
    private var templatePresenters: [UUID: StatusBarTemplateImagePresenter] = [:]
    private var overlayPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]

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
        // Hover for instances shares the controller's global mouse-moved
        // monitor: `NSTrackingArea` never delivers enter/exit on status-bar
        // buttons, so the controller resolves pointer frames against the
        // targets resolved here.
        statusBarController.menuBarInstanceHoverProvider = { [weak self] in
            self?.instanceHoverTargets() ?? []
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

    // MARK: - Hover

    /// Hover targets resolved live for the shared global mouse-moved monitor.
    /// No hover-setting gate here: the consumers decide. The hover machinery
    /// only runs while the setting is on, and the outside-click policy needs
    /// the frames regardless so instance clicks are toggles, not dismissals.
    private func instanceHoverTargets() -> [MenuBarInstanceHoverTarget] {
        var targets: [MenuBarInstanceHoverTarget] = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
            guard case .showPanel(let raw) = MenuBarInstanceActivationResolver.resolve(
                instance.clickAction, forHover: true),
                let button = buttonByInstance[instance.id],
                let window = button.window else { continue }
            let frame = window.convertToScreen(
                button.convert(button.bounds, to: nil))
            guard frame.width > 1, frame.height > 1 else { continue }
            targets.append(MenuBarInstanceHoverTarget(
                instanceID: instance.id,
                routeRaw: raw,
                frame: frame,
                button: button
            ))
        }
        return targets
    }


    func stop() {
        cancelableRemoveAll()
    }

    private func cancelableRemoveAll() {
        statusBarController.menuBarInstanceHoverProvider = nil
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
                if statusBarController.isInstancePanelPresentedByHover {
                    statusBarController.pinInstancePanelFromHover()
                } else {
                    statusBarController.dismissInstancePanel()
                }
            } else {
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
