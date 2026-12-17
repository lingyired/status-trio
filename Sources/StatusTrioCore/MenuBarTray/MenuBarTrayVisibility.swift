import Foundation

@MainActor
protocol MenuBarSwitchStore {
    func read() throws -> Data
    func write(_ data: Data) throws
}

enum MenuBarSwitchError: Error {
    case access, unavailable, incompatible, changed, unverified
}

struct MenuBarSwitchCatalog: Equatable {
    let selectable: Set<String>
    let owners: [String: String]
    let testRunnerHost: String?

    func switchID(for provider: String) -> String { owners[provider] ?? provider }
}

/// macOS 27 stores alternating location and application records. Several
/// providers (e.g. an app and its nested tray agent) can share one switch.
private struct MenuBarSwitchList {
    private var entries: [Any]
    private var indices: [String: Int] = [:]
    private var ambiguous = Set<String>()
    private var providers: [String: String] = [:]
    private var locationKeys: [String: String] = [:]

    init(_ data: Data) throws {
        guard let list = try PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              list.count.isMultiple(of: 2) else { throw MenuBarSwitchError.incompatible }
        entries = list
        var claims = [String: Set<Int>]()
        for i in stride(from: 0, to: list.count, by: 2) {
            guard let row = list[i + 1] as? [String: Any] else { throw MenuBarSwitchError.incompatible }
            let keys = ["menuItemLocations", "statusItemLocations"].filter { row[$0] != nil }
            var members = Set<String>()
            for key in keys {
                guard let locations = row[key] as? [Any] else { throw MenuBarSwitchError.incompatible }
                members.formUnion(locations.compactMap { Self.bundle($0) })
            }
            for member in members { claims[member, default: []].insert(i) }
            guard let id = Self.bundle(list[i]) else { continue }
            claims[id, default: []].insert(i)
            if let key = keys.first { locationKeys[id] = key }
            // Only group providers when the switch itself is a member. An
            // unrelated proxy or a protected member blocks the entire group.
            if keys.count > 1 || (!members.isEmpty && !members.contains(id)) ||
                !members.allSatisfy({ MenuBarTrayVisibility.eligible($0) }) {
                ambiguous.insert(id)
            }
            if indices.updateValue(i + 1, forKey: id) != nil ||
                (row["location"] != nil && Self.bundle(row["location"]) != id) {
                ambiguous.insert(id)
            }
        }
        for (provider, rows) in claims {
            if rows.count == 1, let i = rows.first, let id = Self.bundle(list[i]) {
                providers[provider] = id
            } else {
                ambiguous.formUnion(rows.compactMap { Self.bundle(list[$0]) })
            }
        }
    }

    private static func bundle(_ location: Any?) -> String? {
        guard let key = location as? [String: Any], key.count == 1,
              let payload = key["bundle"] as? [String: Any],
              let id = payload["_0"] as? String, !id.isEmpty else { return nil }
        return id
    }

    func catalog(owned: Set<String>) -> MenuBarSwitchCatalog {
        let selectable = Set(indices.keys.filter { id in
            guard MenuBarTrayVisibility.eligible(id), let on = try? allowed(id) else { return false }
            return on || owned.contains(id)
        })
        return MenuBarSwitchCatalog(selectable: selectable,
                                    owners: providers.filter { selectable.contains($0.value) },
                                    testRunnerHost: testRunnerHost)
    }

    /// A test process can replace its launcher in the system's provider list.
    /// Only recognize the single, unshared XCTest entry, never an arbitrary
    /// helper, a system-owned switch, a mixed list or a switch already off.
    private var testRunnerHost: String? {
        guard let id = providers["com.apple.dt.xctest.tool"],
              MenuBarTrayVisibility.eligible(id), isRestoredProxy(id),
              let index = indices[id], let key = locationKeys[id],
              let row = entries[index] as? [String: Any],
              let locations = row[key] as? [Any], locations.count == 1 else { return nil }
        return id
    }

    mutating func replaceTestRunner(with id: String) throws -> Bool {
        guard testRunnerHost == id, let index = indices[id], let key = locationKeys[id],
              var row = entries[index] as? [String: Any] else { return false }
        // Copy the existing owner key. Rebuild all claims before any switch
        // can be changed. Do not reinstall the stale test runner on quit.
        row[key] = [entries[index - 1]]
        entries[index] = row
        self = try MenuBarSwitchList(encoded())
        return true
    }

    func containsBundleLocation(_ id: String) -> Bool {
        guard let index = indices[id], let key = locationKeys[id],
              let row = entries[index] as? [String: Any], let locations = row[key] as? [Any] else { return false }
        return locations.contains { Self.bundle($0) == id }
    }

    /// macOS can replace an app's launcher path and our temporary association
    /// with a different bundle (e.g. a test runner) and re-enable the switch.
    /// This is evidence for retiring our journal only, never permission to
    /// write a proxy. Duplicate owners, mixed records and disabled flags fail closed.
    func isRestoredProxy(_ id: String) -> Bool {
        guard providers[id] == id, let index = indices[id], let key = locationKeys[id],
              let row = entries[index] as? [String: Any], Self.bundle(row["location"]) == id,
              (row["menuItemLocations"] == nil) != (row["statusItemLocations"] == nil),
              let locations = row[key] as? [Any], !locations.isEmpty,
              let flag = row["isAllowed"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(),
              flag.boolValue else { return false }
        return locations.allSatisfy { location in
            guard let bundle = Self.bundle(location) else { return false }
            return bundle != id && providers[bundle] == id
        }
    }

    private static func isPathLocation(_ value: Any) -> Bool {
        guard let item = value as? [String: Any], item.count == 1 else { return false }
        if let path = item["path"] as? [String: Any], let raw = path["_0"] as? String {
            return raw.hasPrefix("/")
        }
        // MenuBarAgent describes this as .path in diagnostics, but the
        // persisted enum actually holds a URL under adhocBinary.
        guard let binary = item["adhocBinary"] as? [String: Any],
              let url = binary["_0"] as? [String: Any],
              let relative = url["relative"] as? String else { return false }
        return !relative.isEmpty
    }

    /// Some apps have only a launcher's path on file, but MenuBarAgent matches
    /// the live icon by bundle. Copy the existing owner key, never guess a path.
    /// On restore, remove only our addition from an otherwise path-only list.
    mutating func editBundleLocation(_ id: String, adding: Bool) -> Bool {
        guard let index = indices[id], let key = locationKeys[id],
              var row = entries[index] as? [String: Any], Self.bundle(row["location"]) == id,
              let locations = row[key] as? [Any] else { return false }
        var paths = locations.filter { Self.bundle($0) != id }
        guard !paths.isEmpty, locations.count - paths.count == (adding ? 0 : 1),
              paths.allSatisfy({ Self.isPathLocation($0) }) else { return false }
        if adding { paths.append(entries[index - 1]) }
        row[key] = paths
        entries[index] = row
        return true
    }

    func allowed(_ id: String) throws -> Bool {
        guard !ambiguous.contains(id), let index = indices[id],
              let row = entries[index] as? [String: Any],
              let flag = row["isAllowed"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw MenuBarSwitchError.incompatible }
        return flag.boolValue
    }

    mutating func setAllowed(_ allowed: Bool, for id: String) throws {
        guard let index = indices[id], var row = entries[index] as? [String: Any] else {
            throw MenuBarSwitchError.incompatible
        }
        row["isAllowed"] = allowed
        entries[index] = row
    }

    func encoded() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
    }
}

/// The ordered selection survives Show All. The separate recovery list contains
/// only switches observed ON before we turned them OFF, never the user's own
/// disabled items. No menu bar positions or unrelated preferences are written.
@MainActor
final class MenuBarTrayVisibility {
    private enum Key {
        static let selection = "menuBarTray.selection.v1"
        static let enabled = "menuBarTray.manageVisibility.v1"
        static let recovery = "menuBarTray.restore.v1"
        static let supplemental = "menuBarTray.addedLocations.v1"
    }
    private let defaults: UserDefaults
    private let store: any MenuBarSwitchStore
    private(set) var selection: [String]
    private(set) var owned: Set<String>
    private var supplemental: Set<String>
    private(set) var wantsCollapse: Bool

    init(defaults: UserDefaults, store: any MenuBarSwitchStore) {
        self.defaults = defaults
        self.store = store
        selection = defaults.stringArray(forKey: Key.selection) ?? []
        owned = Set(defaults.stringArray(forKey: Key.recovery) ?? [])
        supplemental = Set(defaults.stringArray(forKey: Key.supplemental) ?? [])
        wantsCollapse = defaults.bool(forKey: Key.enabled) && !selection.isEmpty
    }

    nonisolated static func eligible(_ id: String) -> Bool {
        let lower = id.lowercased()
        return !id.isEmpty && id != Bundle.main.bundleIdentifier &&
            !lower.hasPrefix("com.apple.") && !lower.hasPrefix("com.lingsmbp.statustrio") &&
            !lower.hasPrefix("cn.better365.ibar") && lower != "com.better365.365helper"
    }

    func catalog() throws -> MenuBarSwitchCatalog {
        try MenuBarSwitchList(store.read()).catalog(owned: owned)
    }

    func availableIDs() throws -> Set<String> {
        try catalog().selectable
    }

    func apply(_ ids: [String]) throws {
        var unique = Set<String>()
        let ordered = ids.filter { unique.insert($0).inserted }
        try update(to: unique)
        selection = ordered
        defaults.set(ordered, forKey: Key.selection)
        setEnabled(!ordered.isEmpty)
    }

    func resume() throws {
        try update(to: Set(selection))
        setEnabled(!selection.isEmpty)
    }

    /// Called only after a fresh AXExtrasMenuBar check of the running app.
    /// Keep any temporary reveal intact and recheck the record at write time.
    func collapseVerifiedTestHost(_ id: String) throws -> Bool {
        guard wantsCollapse, selection.contains(id), !owned.contains(id) else { return false }
        return try update(to: owned.union([id]), correctingTestHost: id)
    }

    func reveal(_ id: String) throws {
        guard wantsCollapse, selection.contains(id) else { return }
        try update(to: Set(selection).subtracting([id]))
    }

    func showAll() throws {
        setEnabled(false)
        try restoreForQuit()
    }

    func restoreForQuit() throws {
        try update(to: [])
    }

    /// An older build may have left just an already-restored proxy behind.
    /// A real outstanding switch must still take the recovery-only startup path.
    func reconcileForLaunch() throws {
        guard !owned.isDisjoint(with: supplemental) else { return }
        try retireReplacedLinks(in: MenuBarSwitchList(store.read()))
    }

    private func retireReplacedLinks(in list: MenuBarSwitchList) throws {
        let retired = supplemental.filter { list.isRestoredProxy($0) }
        guard !retired.isEmpty else { return }
        try saveRecovery(owned.subtracting(retired), additions: supplemental.subtracting(retired))
    }

    var needsLocationCleanup: Bool { !supplemental.isSubset(of: owned) }

    /// MenuBarAgent needs the bundle association *while* processing the ON
    /// switch. Removing it in that same transaction leaves the live icon hidden.
    /// Re-read after propagation, preserving any items already collapsed again.
    func finishRestoration() throws {
        let pending = supplemental.subtracting(owned)
        guard !pending.isEmpty else { return }
        let original = try store.read()
        var list = try MenuBarSwitchList(original)
        var removed = Set<String>()
        var resolved = Set<String>()
        for id in pending where Self.eligible(id) {
            if list.isRestoredProxy(id) {
                resolved.insert(id)
                continue
            }
            guard (try? list.allowed(id)) == true else { continue }
            if list.containsBundleLocation(id) {
                guard list.editBundleLocation(id, adding: false) else { continue }
                removed.insert(id)
            }
            resolved.insert(id)
        }
        if !removed.isEmpty {
            let bytes = try list.encoded()
            guard try store.read() == original else { throw MenuBarSwitchError.changed }
            try store.write(bytes)
            let result = try MenuBarSwitchList(store.read())
            for id in removed {
                guard try result.allowed(id), !result.containsBundleLocation(id) else {
                    throw MenuBarSwitchError.unverified
                }
            }
        }
        if !resolved.isEmpty { try saveRecovery(owned, additions: supplemental.subtracting(resolved)) }
        if resolved != pending { throw MenuBarSwitchError.changed }
    }

    private func setEnabled(_ enabled: Bool) {
        wantsCollapse = enabled
        defaults.set(enabled, forKey: Key.enabled)
    }

    private func saveRecovery(_ ids: Set<String>, additions: Set<String>) throws {
        owned = ids
        supplemental = additions
        defaults.set(ids.sorted(), forKey: Key.recovery)
        defaults.set(additions.sorted(), forKey: Key.supplemental)
        guard defaults.synchronize() else { throw MenuBarSwitchError.unverified }
    }

    @discardableResult
    private func update(to requested: Set<String>, correctingTestHost: String? = nil) throws -> Bool {
        guard !requested.isEmpty || !owned.isEmpty else { return false }
        guard requested.union(owned).allSatisfy({ Self.eligible($0) }) else { throw MenuBarSwitchError.incompatible }
        let original = try store.read()
        var list = try MenuBarSwitchList(original)
        if let id = correctingTestHost, try !list.replaceTestRunner(with: id) { return false }
        try retireReplacedLinks(in: list)
        // Preserve the user's order and selection so the app can participate
        // again when its own switch returns. Never accept a new proxy selection.
        let target = requested.filter { id in
            !selection.contains(id) || owned.contains(id) || !list.isRestoredProxy(id)
        }
        let affected = target.union(owned)
        var changes = [String: Bool]()
        let observed = Set(defaults.stringArray(forKey: MenuBarItemScanner.knownBundleIDsDefaultsKey) ?? [])
        var linked = Set<String>()
        if let id = correctingTestHost { linked.insert(id) }
        var additions = supplemental
        var unresolved = Set<String>()
        for id in affected {
            // A removed app must not prevent restoration of the other switches.
            if !target.contains(id), (try? list.allowed(id)) == nil {
                unresolved.insert(id)
                continue
            }
            let current = try list.allowed(id)
            // If another manager (or the user) changed a switch since our
            // last verified write, never fight it on a click or delayed re-hide.
            if target.contains(id), current == owned.contains(id) { throw MenuBarSwitchError.changed }
            let desired = !target.contains(id)
            if !desired, observed.contains(id), list.editBundleLocation(id, adding: true) {
                additions.insert(id)
                linked.insert(id)
            }
            if current != desired || linked.contains(id) {
                changes[id] = desired
                try list.setAllowed(desired, for: id)
            }
        }
        if !changes.isEmpty {
            let bytes = try list.encoded()
            guard try store.read() == original else { throw MenuBarSwitchError.changed }
            if affected != owned || additions != supplemental {
                let previous = owned
                let previousAdditions = supplemental
                try saveRecovery(affected, additions: additions)
                // Flushing the journal can take time. Check again at the write
                // boundary and drop the new claims if no write was attempted.
                do {
                    guard try store.read() == original else { throw MenuBarSwitchError.changed }
                } catch {
                    try saveRecovery(previous, additions: previousAdditions)
                    throw error
                }
            }
            try store.write(bytes)
            let result = try MenuBarSwitchList(store.read())
            for (id, expected) in changes where try result.allowed(id) != expected {
                throw MenuBarSwitchError.unverified
            }
            for id in linked where !result.containsBundleLocation(id) {
                throw MenuBarSwitchError.unverified
            }
        }
        let remaining = target.union(unresolved)
        if remaining != owned { try saveRecovery(remaining, additions: additions) }
        if !unresolved.isEmpty { throw MenuBarSwitchError.incompatible }
        return true
    }
}
