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
    /// The status button keeps a stable transparent footprint; all visible ink
    /// lives in subviews. Reassigning `NSStatusItem.image` on every tick makes
    /// AppKit redraw its menu-bar replicant snapshot, which costs far more than
    /// drawing the two small text layers. Cached per size so an unchanged
    /// width never touches the status item image again.
    private struct FootprintKey: Hashable {
        var width: CGFloat
        var height: CGFloat
    }
    private var footprintCache: [FootprintKey: NSImage] = [:]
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
    /// System ink for text-only instances is written to a CALayer instead of an
    /// NSImageView. A layer content update does not make AppKit rebuild the
    /// status item's menu-bar replicant snapshot, which is the dominant idle
    /// cost when several instances refresh every couple of seconds.
    private var systemLayerPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    private var hoverWorkItems: [UUID: DispatchWorkItem] = [:]
    private var hoverOpenID: UUID?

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
        items = MenuBarInstancesController(statusBar: SystemStatusBar(), onUserRemoved: { [weak self] id in
            self?.userRemoved(id)
        })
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
        appearanceObservations = appearanceObservations.filter { currentIDs.contains($0.key) }
        for id in templatePresenters.keys where !currentIDs.contains(id) {
            templatePresenters[id]?.clear()
        }
        templatePresenters = templatePresenters.filter { currentIDs.contains($0.key) }
        for id in overlayPresenters.keys where !currentIDs.contains(id) {
            overlayPresenters[id]?.clear()
        }
        overlayPresenters = overlayPresenters.filter { currentIDs.contains($0.key) }
        for id in systemLayerPresenters.keys where !currentIDs.contains(id) {
            systemLayerPresenters[id]?.clear()
        }
        systemLayerPresenters = systemLayerPresenters.filter { currentIDs.contains($0.key) }
        for id in items.itemIDs {
            guard let button = items.item(for: id)?.button else { continue }
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            if let instance = config.instances.first(where: { $0.id == id }) {
                // The button image is only a clear footprint now; keep a stable
                // spoken name for the status item.
                button.setAccessibilityLabel(
                    MenuBarInstanceNaming.displayName(for: instance, localization: localization)
                )
            }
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
            if layers.system != nil || layers.custom != nil {
                footprint = footprintImage(size: layers.size)
            } else {
                footprint = nil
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

    /// Hover-opens the configured panel (never external actions). The panel stays
    /// open until the user clicks elsewhere; exiting the item does not auto-close,
    /// so the pointer can travel into the panel.
    @objc func mouseEntered(with event: NSEvent) {
        guard settings.showsPanelOnHover, let id = instanceID(from: event) else { return }
        hoverWorkItems[id]?.cancel()
        guard let instance = configuration.instances.first(where: { $0.id == id }),
              case .showPanel(let raw) = MenuBarInstanceActivationResolver.resolve(instance.clickAction, forHover: true),
              let button = buttonByInstance[id] else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.statusBarController.isStatusPanelShown else { return }
            self.statusBarController.presentInstancePanel(
                instanceID: id,
                routeRaw: raw,
                anchorButton: button,
                presentedByHover: true
            )
            self.hoverOpenID = id
        }
        hoverWorkItems[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc func mouseExited(with event: NSEvent) {
        guard let id = instanceID(from: event) else { return }
        hoverWorkItems[id]?.cancel()
        hoverWorkItems[id] = nil
        guard hoverOpenID == id else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hoverOpenID == id else { return }
            self.statusBarController.dismissInstancePanel()
            self.hoverOpenID = nil
        }
        hoverWorkItems[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func instanceID(from event: NSEvent) -> UUID? {
        guard let raw = event.trackingArea?.userInfo?["id"] as? String else { return nil }
        return UUID(uuidString: raw)
    }

    func stop() {
        cancelableRemoveAll()
        footprintCache.removeAll(keepingCapacity: false)
        for presenter in systemLayerPresenters.values { presenter.clear() }
        systemLayerPresenters.removeAll()
    }

    private func cancelableRemoveAll() {
        hoverWorkItems.values.forEach { $0.cancel() }
        hoverWorkItems.removeAll()
        trackedButtons.removeAll()
        buttonByInstance.removeAll()
        cancellables.removeAll()
        items?.removeAll()
        store.hardwareMetrics.end(.menuBarCenter)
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
        if let system = layers.system, layers.custom == nil {
            // Text-only instances: write the already-coloured system ink to a
            // layer. Updating an NSImageView (or the status item image) makes
            // AppKit rebuild its replicant snapshot every tick; a layer content
            // update does not.
            templatePresenters[id]?.clear()
            overlayPresenters[id]?.clear()
            if let cgImage = system.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
            ) {
                let presenter = systemLayerPresenters[id] ?? StatusBarAnimationLayerPresenter()
                systemLayerPresenters[id] = presenter
                _ = presenter.display(
                    cgImage,
                    in: button,
                    contentSize: system.size,
                    backingScale: 2
                )
            }
        } else {
            systemLayerPresenters[id]?.clear()
            if let system = layers.system {
                let template = templatePresenters[id] ?? StatusBarTemplateImagePresenter()
                templatePresenters[id] = template
                template.display(system, in: button, contentSize: system.size)
            } else {
                templatePresenters[id]?.clear()
            }
            if let custom = layers.custom,
               let cgImage = custom.cgImage(
                   forProposedRect: nil,
                   context: nil,
                   hints: nil
               ) {
                let overlay = overlayPresenters[id] ?? StatusBarAnimationLayerPresenter()
                overlayPresenters[id] = overlay
                _ = overlay.display(
                    cgImage,
                    in: button,
                    contentSize: custom.size,
                    backingScale: 2
                )
            } else {
                overlayPresenters[id]?.clear()
            }
        }
    }

    /// A clear image that only reserves the status item's footprint. The actual
    /// ink is drawn by the template image view and the overlay layer, so this
    /// image never needs to change when a reading does.
    private func footprintImage(size: NSSize) -> NSImage {
        let key = FootprintKey(width: size.width, height: size.height)
        if let cached = footprintCache[key] { return cached }
        if footprintCache.count >= 32 { footprintCache.removeAll(keepingCapacity: true) }
        let image = Self.transparentImage(size: size)
        footprintCache[key] = image
        return image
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
