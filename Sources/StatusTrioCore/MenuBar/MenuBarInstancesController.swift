import AppKit

/// Removes AppKit's persisted status-item state for a deleted instance. The
/// autosave entries are keyed by the item's autosave name in undocumented
/// spellings ("NSStatusItem Preferred Position <name>", visible-item variants),
/// so purge every defaults key containing the name instead of guessing the
/// exact format; deleting an instance must not leave stale entries behind
/// forever, and its UUID name is never reused.
enum MenuBarInstanceAutosaveCleaner {
    static func purge(instanceID: UUID, defaults: UserDefaults) {
        let marker = MenuBarInstancePlacement.autosaveName(for: instanceID)
        for (key, _) in defaults.dictionaryRepresentation() where key.contains(marker) {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Abstraction over a single status item so the controller can be unit-tested
/// without a live menu bar.
@MainActor
protocol MenuBarStatusItemHandle: AnyObject {
    var length: CGFloat { get set }
    var isVisible: Bool { get set }
    var autosaveName: String? { get set }
    var hasRemovalBehavior: Bool { get set }
    var image: NSImage? { get set }
    var button: NSStatusBarButton? { get }
    var onVisibilityChange: ((Bool) -> Void)? { get set }
}

@MainActor
protocol MenuBarStatusBarProviding {
    func makeItem() -> MenuBarStatusItemHandle
}

struct MenuBarRenderState {
    var image: NSImage?
    var width: CGFloat
}

/// Owns one `NSStatusItem` per enabled instance. Creation and visibility are
/// separate concerns: disabling only hides (keeps the slot / position), while
/// deleting removes the item. A user drag-out is detected via the visibility
/// tracker and reported once.
@MainActor
final class MenuBarInstancesController {
    private let statusBar: MenuBarStatusBarProviding
    private let onUserRemoved: (UUID) -> Void
    private let purgeAutosaveState: (UUID) -> Void
    private let placement: MenuBarInstancePlacement?
    private var configuredIDs: Set<UUID> = []
    private var items: [UUID: MenuBarStatusItemHandle] = [:]
    private var lastVisible: [UUID: Bool] = [:]
    /// Whether the menu bar may show the instances at all. `false` while the
    /// App Icon placement is "Dock Only": items stay alive (and keep their
    /// saved positions) but draw nothing.
    private var isSurfaceVisible = true
    private var enabled: [UUID: Bool] = [:]
    /// Last image object handed to each status item. AppKit may copy the image
    /// when assigning it, so reading `button.image` back cannot prove the
    /// content is unchanged. Holding the object also prevents an address reuse
    /// from looking like the same image. Repeated renders of a cached footprint
    /// skip the status-item image write and the menu-bar replicant redraw it
    /// triggers.
    private var lastImages: [UUID: NSImage] = [:]
    /// Ring instances hold their slot until a raster actually exists. A ring is
    /// always "displayable" as configuration, but its image depends on the
    /// shared icon pipeline; creating a visible item before the first frame
    /// would leave a zero-width, image-less status item nobody can see or click.
    private var renderedIDs: Set<UUID> = []
    private var awaitingFirstRender: Set<UUID> = []
    /// Content kind is tracked separately from `lastImages` so the text path
    /// keeps accepting an image-less render state (its ink lives in subviews)
    /// while a ring without a raster stays hidden.
    private var ringIDs: Set<UUID> = []
    private var tracker = MenuBarInstanceVisibilityTracker()

    init(
        statusBar: MenuBarStatusBarProviding,
        onUserRemoved: @escaping (UUID) -> Void,
        purgeAutosaveState: @escaping (UUID) -> Void = { _ in },
        placement: MenuBarInstancePlacement? = nil
    ) {
        self.statusBar = statusBar
        self.onUserRemoved = onUserRemoved
        self.purgeAutosaveState = purgeAutosaveState
        self.placement = placement
    }

    var itemIDs: [UUID] { Array(items.keys) }

    func item(for id: UUID) -> MenuBarStatusItemHandle? { items[id] }

    func sync(_ configuration: MenuBarInstancesConfiguration, menuBarVisible: Bool = true) {
        isSurfaceVisible = menuBarVisible
        let displayable = configuration.instances.filter { $0.hasVisibleContent }
        let keep = Set(displayable.map(\.id))
        // An instance that merely lost its content stays in the configuration;
        // only a truly deleted id may lose its saved menu-bar position.
        let existing = Set(configuration.instances.map(\.id))
        let purged = configuredIDs.subtracting(existing)
        configuredIDs = existing
        for id in items.keys where !keep.contains(id) {
            if existing.contains(id), let handle = items[id] {
                // Removing a handle after its content is cleared is a hide,
                // not a reset of the user's saved placement.
                handle.onVisibilityChange = nil
                setVisible(handle, false, id: id)
            }
            items[id] = nil
            lastVisible[id] = nil
            enabled[id] = nil
            lastImages[id] = nil
            renderedIDs.remove(id)
            awaitingFirstRender.remove(id)
            ringIDs.remove(id)
        }
        purged.forEach(purgeAutosaveState)
        for instance in displayable {
            let handle: MenuBarStatusItemHandle
            if let existing = items[instance.id] {
                handle = existing
            } else {
                let shouldStartHidden = placement?.needsInitialPlacement(instance.id) ?? false
                let created = statusBar.makeItem()
                if shouldStartHidden {
                    // Don't register a named visible item before its one-shot hint.
                    created.isVisible = false
                }
                created.autosaveName = MenuBarInstancePlacement.autosaveName(for: instance.id)
                created.hasRemovalBehavior = true
                items[instance.id] = created
                handle = created
            }
            enabled[instance.id] = instance.isEnabled
            // Ring instances wait for their first successful raster; text
            // instances keep the historical immediate slot.
            if instance.content.isRing {
                ringIDs.insert(instance.id)
                if !renderedIDs.contains(instance.id) {
                    awaitingFirstRender.insert(instance.id)
                }
            } else {
                ringIDs.remove(instance.id)
                renderedIDs.remove(instance.id)
                awaitingFirstRender.remove(instance.id)
            }
            handle.onVisibilityChange = { [weak self] newVisible in
                self?.notifyExternalVisibilityChange(id: instance.id, newVisible: newVisible)
            }
            setVisible(
                handle,
                isSurfaceVisible && instance.isEnabled && !awaitingFirstRender.contains(instance.id),
                id: instance.id
            )
        }
    }

    func update(id: UUID, renderState: MenuBarRenderState) {
        guard let handle = items[id] else { return }
        if ringIDs.contains(id) {
            // No raster means no visible slot: a failed ring render must not
            // leave a silent zero-width item behind. The next successful
            // render re-shows the item through `renderedIDs`.
            guard let image = renderState.image, renderState.width > 0 else {
                renderedIDs.remove(id)
                if enabled[id] == true {
                    awaitingFirstRender.insert(id)
                }
                setVisible(handle, false, id: id)
                return
            }
            renderedIDs.insert(id)
            if awaitingFirstRender.remove(id) != nil {
                setVisible(handle, isSurfaceVisible && (enabled[id] ?? true), id: id)
            }
            if abs(handle.length - renderState.width) > 0.5 {
                handle.length = renderState.width
            }
            if lastImages[id] !== image {
                handle.image = image
                lastImages[id] = image
            }
            return
        }
        // Text instances keep their historical update shape: the status-item
        // image is only a transparent footprint (nil is valid) and all ink is
        // written by the layer presenters.
        if abs(handle.length - renderState.width) > 0.5 {
            handle.length = renderState.width
        }
        if let image = renderState.image, lastImages[id] !== image {
            handle.image = image
            lastImages[id] = image
        }
    }

    /// Test/integration hook: feed a KVO-reported visibility change.
    ///
    /// The live handle's KVO bridge hops to the main actor before reporting, so
    /// a report can land after a later programmatic write already settled the
    /// item. Ring instances do exactly that on their first raster: `sync` hides
    /// the item, the same pass shows it again once the image exists, and the
    /// delayed `false` arrives when the item is already visible. Comparing the
    /// reported value with the handle's current value discards that stale echo;
    /// without it the tracker would read our own hide-then-show as a user
    /// drag-out and disable the instance.
    func notifyExternalVisibilityChange(id: UUID, newVisible: Bool) {
        guard let handle = items[id] else { return }
        guard handle.isVisible == newVisible else { return }
        let previous = lastVisible[id] ?? true
        let decision = tracker.evaluate(
            previousVisible: previous,
            newVisible: newVisible,
            isEnabled: enabled[id] ?? true
        )
        lastVisible[id] = newVisible
        if decision == .userRemoved {
            onUserRemoved(id)
        }
    }

    /// Stops showing every item without purging autosave state: the instances
    /// still exist and must keep their saved positions across restarts.
    func removeAll() {
        for (id, handle) in items {
            handle.onVisibilityChange = nil
            setVisible(handle, false, id: id)
        }
        items.removeAll()
        lastVisible.removeAll()
        enabled.removeAll()
        lastImages.removeAll()
        renderedIDs.removeAll()
        awaitingFirstRender.removeAll()
        ringIDs.removeAll()
    }

    /// Re-adds any visible item whose backing window disappeared while the
    /// display slept. AppKit keeps the item's saved position, so toggling
    /// visibility is enough to let the status bar materialize a fresh button.
    func repairDetachedItems() {
        for (id, handle) in items where lastVisible[id] == true {
            guard handle.button?.window == nil else { continue }
            setVisible(handle, false, id: id)
            setVisible(handle, true, id: id)
        }
    }

    private func setVisible(_ handle: MenuBarStatusItemHandle, _ visible: Bool, id: UUID) {
        if visible, lastVisible[id] != true {
            placement?.prepareToShow(id)
        } else if !visible, handle.isVisible {
            placement?.rememberBeforeHiding(id)
        }
        tracker.setSelfInitiated(true)
        handle.isVisible = visible
        tracker.setSelfInitiated(false)
        lastVisible[id] = visible
    }
}

/// Live implementation backed by `NSStatusBar`.
@MainActor
final class SystemStatusItemHandle: MenuBarStatusItemHandle {
    private let statusItem: NSStatusItem

    init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    }

    var length: CGFloat {
        get { statusItem.length }
        set { statusItem.length = newValue }
    }

    var isVisible: Bool {
        get { statusItem.isVisible }
        set { statusItem.isVisible = newValue }
    }

    var autosaveName: String? {
        get { statusItem.autosaveName }
        set { statusItem.autosaveName = newValue }
    }

    var hasRemovalBehavior: Bool {
        get { statusItem.behavior.contains(.removalAllowed) }
        set { statusItem.behavior = newValue ? [.removalAllowed] : [] }
    }

    var image: NSImage? {
        get { statusItem.button?.image }
        set { statusItem.button?.image = newValue }
    }

    var button: NSStatusBarButton? { statusItem.button }

    private var visibilityObservation: NSKeyValueObservation?
    var onVisibilityChange: ((Bool) -> Void)? {
        didSet {
            guard onVisibilityChange != nil else { visibilityObservation = nil; return }
            visibilityObservation = statusItem.observe(\.isVisible, options: [.new]) { [weak self] _, change in
                guard let newValue = change.newValue else { return }
                Task { @MainActor in self?.onVisibilityChange?(newValue) }
            }
        }
    }
}

@MainActor
struct SystemStatusBar: MenuBarStatusBarProviding {
    func makeItem() -> MenuBarStatusItemHandle { SystemStatusItemHandle() }
}
