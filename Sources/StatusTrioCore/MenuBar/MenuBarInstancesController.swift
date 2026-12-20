import AppKit

/// Removes AppKit's persisted status-item state for a deleted instance. The
/// autosave entries are keyed by the item's autosave name in undocumented
/// spellings ("NSStatusItem Preferred Position <name>", visible-item variants),
/// so purge every defaults key containing the name instead of guessing the
/// exact format; deleting an instance must not leave stale entries behind
/// forever, and its UUID name is never reused.
enum MenuBarInstanceAutosaveCleaner {
    static func purge(instanceID: UUID, defaults: UserDefaults) {
        let marker = "statusTrio.menuBarInstance.\(instanceID.uuidString)"
        for (key, _) in defaults.dictionaryRepresentation() where key.contains(marker) {
            defaults.removeObject(forKey: key)
        }
    }

    static func purgeGroup(groupID: UUID, defaults: UserDefaults) {
        let marker = "statusTrio.menuBarGroup.\(groupID.uuidString)"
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
///
/// A group (issue #454) is the opposite arrangement: one `NSStatusItem` shared
/// by several instances. Instances listed in a group therefore get no item of
/// their own, and each non-empty group gets one. The two kinds of item are kept
/// in separate maps so the instance limits, purge rules and visibility tracking
/// keep applying only to instances.
@MainActor
final class MenuBarInstancesController {
    private let statusBar: MenuBarStatusBarProviding
    private let onUserRemoved: (UUID) -> Void
    private let purgeAutosaveState: (UUID) -> Void
    private let purgeGroupAutosaveState: (UUID) -> Void
    /// The main icon's existing `NSStatusItem` becomes the default group's
    /// surface. Reusing it preserves the original autosave identity and
    /// position across the upgrade that moved the main icon into the group.
    private let defaultGroupItem: MenuBarStatusItemHandle?
    private let setDefaultGroupVisible: ((Bool) -> Void)?
    private var items: [UUID: MenuBarStatusItemHandle] = [:]
    /// One merged item per non-empty group, keyed by group id.
    private var groupItems: [UUID: MenuBarStatusItemHandle] = [:]
    private var lastVisible: [UUID: Bool] = [:]
    private var groupEnabled: [UUID: Bool] = [:]
    /// Independent menu-bar switches for ring (icon) and text instances.
    /// Hidden kinds keep their items alive and their saved positions while
    /// drawing nothing.
    private var showsIconInstances = true
    private var showsTextInstances = true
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
        purgeGroupAutosaveState: @escaping (UUID) -> Void = { _ in },
        defaultGroupItem: MenuBarStatusItemHandle? = nil,
        setDefaultGroupVisible: ((Bool) -> Void)? = nil
    ) {
        self.statusBar = statusBar
        self.onUserRemoved = onUserRemoved
        self.purgeAutosaveState = purgeAutosaveState
        self.purgeGroupAutosaveState = purgeGroupAutosaveState
        self.defaultGroupItem = defaultGroupItem
        self.setDefaultGroupVisible = setDefaultGroupVisible
    }

    var itemIDs: [UUID] { Array(items.keys) }
    var groupItemIDs: [UUID] { Array(groupItems.keys) }

    func item(for id: UUID) -> MenuBarStatusItemHandle? { items[id] }
    func groupItem(for id: UUID) -> MenuBarStatusItemHandle? { groupItems[id] }

    func sync(
        _ configuration: MenuBarInstancesConfiguration,
        groups: MenuBarGroupsConfiguration = .empty,
        visibility: AppIconVisibility = .default
    ) {
        showsIconInstances = visibility.showsMenuBarIcons
        showsTextInstances = visibility.showsMenuBarTextInstances
        // Grouped instances draw inside their group's item, never their own.
        let groupedIDs = groups.groupedInstanceIDs
        let displayable = configuration.instances.filter {
            $0.hasVisibleContent && !groupedIDs.contains($0.id)
        }
        let keep = Set(displayable.map(\.id))
        // An instance that merely lost its content stays in the configuration;
        // only a truly deleted id may lose its saved menu-bar position.
        let existing = Set(configuration.instances.map(\.id))
        var purged: [UUID] = []
        for id in items.keys where !keep.contains(id) {
            items[id] = nil
            lastVisible[id] = nil
            enabled[id] = nil
            lastImages[id] = nil
            renderedIDs.remove(id)
            awaitingFirstRender.remove(id)
            ringIDs.remove(id)
            if !existing.contains(id) {
                purged.append(id)
            }
        }
        purged.forEach(purgeAutosaveState)
        for instance in displayable {
            let handle: MenuBarStatusItemHandle
            if let existing = items[instance.id] {
                handle = existing
            } else {
                let created = statusBar.makeItem()
                created.autosaveName = "statusTrio.menuBarInstance.\(instance.id.uuidString)"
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
                isInstanceVisibleByKind(instance)
                    && instance.isEnabled
                    && !awaitingFirstRender.contains(instance.id),
                id: instance.id
            )
        }
        syncGroups(groups)
    }

    private func isInstanceVisibleByKind(_ instance: MenuBarInstance) -> Bool {
        instance.content.isRing ? showsIconInstances : showsTextInstances
    }

    /// Creates, refreshes and removes merged items. A group owns its item for
    /// as long as it has a member; emptying it (or deleting it) tears the item
    /// down. The autosave entry is purged only when the group is gone for good,
    /// so re-adding a member restores the group's place in the bar.
    private func syncGroups(_ groups: MenuBarGroupsConfiguration) {
        let live = groups.groups.filter { $0.hasVisibleContent }
        let liveIDs = Set(live.map(\.id))
        var purged: [UUID] = []
        for id in groupItems.keys where !liveIDs.contains(id) {
            if id == MenuBarGroup.defaultID {
                if setDefaultGroupVisible != nil {
                    setDefaultGroupVisibility(false)
                } else {
                    groupItems[id]?.isVisible = false
                }
            }
            groupItems[id] = nil
            lastVisible[id] = nil
            lastImages[id] = nil
            groupEnabled[id] = nil
            if !groups.groups.contains(where: { $0.id == id }) {
                purged.append(id)
            }
        }
        purged.forEach(purgeGroupAutosaveState)
        for group in live {
            let handle: MenuBarStatusItemHandle
            if let existing = groupItems[group.id] {
                handle = existing
            } else if group.id == MenuBarGroup.defaultID, let defaultGroupItem {
                // The main item already has StatusItemPlacement's migration,
                // cache and preferred-position key. Do not assign the default
                // group's old `statusTrio.menuBarGroup.<uuid>` identity here.
                defaultGroupItem.hasRemovalBehavior = false
                groupItems[group.id] = defaultGroupItem
                handle = defaultGroupItem
            } else {
                let created = statusBar.makeItem()
                created.autosaveName = "statusTrio.menuBarGroup.\(group.id.uuidString)"
                // A group is not a single instance, so "remove from menu bar"
                // has nothing to disable; the user removes members instead.
                created.hasRemovalBehavior = false
                groupItems[group.id] = created
                handle = created
            }
            setVisible(handle, group.isEnabled, id: group.id)
            groupEnabled[group.id] = group.isEnabled
        }
    }

    func updateGroup(id: UUID, renderState: MenuBarRenderState) {
        guard let handle = groupItems[id] else { return }
        if renderState.width <= 0 || !renderState.width.isFinite {
            setVisible(handle, false, id: id)
            return
        }
        setVisible(handle, groupEnabled[id] ?? true, id: id)
        if abs(handle.length - renderState.width) > 0.5 {
            handle.length = renderState.width
        }
        if let image = renderState.image, lastImages[id] !== image {
            handle.image = image
            lastImages[id] = image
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
                setVisible(handle, showsIconInstances && (enabled[id] ?? true), id: id)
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
        for (_, handle) in items {
            tracker.setSelfInitiated(true)
            handle.isVisible = false
            tracker.setSelfInitiated(false)
        }
        for (id, handle) in groupItems {
            if id == MenuBarGroup.defaultID, setDefaultGroupVisible != nil {
                setDefaultGroupVisibility(false)
                continue
            }
            tracker.setSelfInitiated(true)
            handle.isVisible = false
            tracker.setSelfInitiated(false)
        }
        items.removeAll()
        groupItems.removeAll()
        groupEnabled.removeAll()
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
        let merged = items.merging(groupItems) { current, _ in current }
        for (id, handle) in merged where lastVisible[id] == true {
            // The default group reuses StatusBarController's original item;
            // its owner runs the delayed wake repair with the placement cache.
            if id == MenuBarGroup.defaultID, setDefaultGroupVisible != nil {
                continue
            }
            guard handle.button?.window == nil else { continue }
            setVisible(handle, false, id: id)
            setVisible(handle, true, id: id)
        }
    }

    private func setVisible(_ handle: MenuBarStatusItemHandle, _ visible: Bool, id: UUID) {
        if id == MenuBarGroup.defaultID, setDefaultGroupVisible != nil {
            setDefaultGroupVisibility(visible)
            lastVisible[id] = visible
            return
        }
        tracker.setSelfInitiated(true)
        handle.isVisible = visible
        tracker.setSelfInitiated(false)
        lastVisible[id] = visible
    }

    private func setDefaultGroupVisibility(_ visible: Bool) {
        guard setDefaultGroupVisible != nil else { return }
        setDefaultGroupVisible?(visible)
    }
}

/// Live implementation backed by `NSStatusBar`.
@MainActor
final class SystemStatusItemHandle: MenuBarStatusItemHandle {
    private let statusItem: NSStatusItem

    init(statusItem: NSStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)) {
        self.statusItem = statusItem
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
