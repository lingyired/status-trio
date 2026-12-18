import Foundation
import OSLog

private let menuBarGroupBlobLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "menubar-groups"
)

// Menu-bar groups (issue #454): several independent menu-bar items merged into
// one system status item, with a gap the app controls instead of the system.
//
// A group is not a container for configuration; it is a *placement*. Its
// members keep living in `MenuBarInstancesConfiguration` (or, for the main
// icon, in the status-bar controller) and keep their own click, right-click,
// enable and delete behaviour. The group only says which of them share one
// status item, in what order, and with what spacing between them.

/// One member of a menu-bar group.
///
/// `.mainIcon` is the app's primary status item. It is modelled here so the
/// stored format does not have to change when the main icon is merged; the
/// first shipping pass only lets instances join a group.
enum MenuBarGroupMember: Codable, Equatable, Hashable, Sendable {
    case instance(UUID)
    case mainIcon

    var instanceID: UUID? {
        if case .instance(let id) = self { return id }
        return nil
    }

    /// Stable key for cross-group uniqueness checks and list identity.
    var key: String {
        switch self {
        case .instance(let id): return "instance:\(id.uuidString)"
        case .mainIcon: return "mainIcon"
        }
    }
}

extension MenuBarGroupMember {
    private enum CodingKeys: String, CodingKey { case kind, id }
    private enum Kind: String, Codable { case instance, mainIcon }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .instance:
            self = .instance(try container.decode(UUID.self, forKey: .id))
        case .mainIcon:
            self = .mainIcon
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .instance(let id):
            try container.encode(Kind.instance, forKey: .kind)
            try container.encode(id, forKey: .id)
        case .mainIcon:
            try container.encode(Kind.mainIcon, forKey: .kind)
        }
    }
}

/// One merged menu-bar item.
struct MenuBarGroup: Codable, Equatable, Identifiable, Sendable {
    /// The gap between two members, in points. The system's own spacing between
    /// separate status items is what this feature exists to replace; 0 is
    /// allowed and means "members touch".
    static let gapRange: ClosedRange<Double> = 0...20
    static let defaultGap: Double = 4

    static func clampedGap(_ value: Double) -> Double {
        guard value.isFinite else { return defaultGap }
        return min(gapRange.upperBound, max(gapRange.lowerBound, value))
    }

    var id: UUID
    var name: String
    /// Left-to-right order inside the single status item.
    var members: [MenuBarGroupMember]
    var gap: Double
    /// Hides the merged item without dissolving the group or losing its order.
    var isEnabled: Bool
    /// Runs when a click lands on the gap between members or on the group's
    /// own edges. Member clicks always run the member's own action.
    var clickAction: InstanceActivation
    /// Runs for every right-click inside the merged item; members do not keep
    /// their own right-click menu while they are grouped.
    var rightClick: InstanceRightClick

    init(
        id: UUID = UUID(),
        name: String = "",
        members: [MenuBarGroupMember] = [],
        gap: Double = MenuBarGroup.defaultGap,
        isEnabled: Bool = true,
        clickAction: InstanceActivation = .panel("summary"),
        rightClick: InstanceRightClick = .sameAsMainIcon
    ) {
        self.id = id
        self.name = name
        self.members = members
        self.gap = Self.clampedGap(gap)
        self.isEnabled = isEnabled
        self.clickAction = clickAction
        self.rightClick = rightClick
    }

    /// A group with no members never claims a status item, so creating one does
    /// not put an empty slot in the menu bar.
    var hasVisibleContent: Bool { !members.isEmpty }
}

extension MenuBarGroup {
    private enum CodingKeys: String, CodingKey {
        case id, name, members, gap, isEnabled, clickAction, rightClick
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.members = try container.decodeIfPresent([MenuBarGroupMember].self, forKey: .members) ?? []
        self.gap = Self.clampedGap(try container.decodeIfPresent(Double.self, forKey: .gap) ?? Self.defaultGap)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.clickAction = try container.decodeIfPresent(InstanceActivation.self, forKey: .clickAction) ?? .panel("summary")
        self.rightClick = try container.decodeIfPresent(InstanceRightClick.self, forKey: .rightClick) ?? .sameAsMainIcon
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(members, forKey: .members)
        try container.encode(gap, forKey: .gap)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(clickAction, forKey: .clickAction)
        try container.encode(rightClick, forKey: .rightClick)
    }
}

/// The stored set of groups.
struct MenuBarGroupsConfiguration: Codable, Equatable, Sendable {
    static let maximumGroups = 10
    static let maximumMembersPerGroup = 12

    var schemaVersion: Int
    var groups: [MenuBarGroup]

    init(schemaVersion: Int = 1, groups: [MenuBarGroup] = []) {
        self.schemaVersion = schemaVersion
        self.groups = groups
    }

    static let empty = MenuBarGroupsConfiguration()

    private enum CodingKeys: String, CodingKey { case schemaVersion, groups }

    /// Drops a single unreadable group instead of losing every group, mirroring
    /// how `MenuBarInstancesConfiguration` tolerates one bad instance.
    private struct FailableGroup: Decodable {
        let group: MenuBarGroup?

        init(from decoder: Decoder) throws {
            group = try? MenuBarGroup(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        let decoded = try container.decodeIfPresent([FailableGroup].self, forKey: .groups) ?? []
        let dropped = decoded.filter { $0.group == nil }.count
        if dropped > 0 {
            menuBarGroupBlobLogger.warning(
                "Dropped \(dropped, privacy: .public) unreadable menu-bar group(s) while decoding the stored blob."
            )
        }
        self.groups = decoded.compactMap(\.group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(groups, forKey: .groups)
    }

    /// Enforces the rules the editor and the runtime both rely on: unique group
    /// ids, at most `maximumGroups`, at most `maximumMembersPerGroup`, clamped
    /// gaps, optional live-instance membership, and **one group per member** —
    /// the first group that lists a member keeps it.
    ///
    /// Empty groups are kept: the user creates a group before dragging members
    /// into it, and an empty group simply never claims a status item.
    func validated(
        limit: Int = MenuBarGroupsConfiguration.maximumGroups,
        liveInstanceIDs: Set<UUID>? = nil
    ) -> (config: MenuBarGroupsConfiguration, warnings: [String]) {
        var warnings: [String] = []
        var seenGroupIDs = Set<UUID>()
        var claimedMembers = Set<String>()
        var kept: [MenuBarGroup] = []
        for var group in groups {
            guard seenGroupIDs.insert(group.id).inserted else {
                warnings.append("Dropped a duplicate menu-bar group id: \(group.id.uuidString)")
                continue
            }
            group.gap = MenuBarGroup.clampedGap(group.gap)
            var members: [MenuBarGroupMember] = []
            for member in group.members {
                if let id = member.instanceID,
                   let liveInstanceIDs,
                   !liveInstanceIDs.contains(id) {
                    warnings.append("Dropped a menu-bar member whose instance no longer exists: \(member.key)")
                    continue
                }
                if claimedMembers.contains(member.key) {
                    warnings.append("A menu-bar member already belongs to another group: \(member.key)")
                    continue
                }
                if members.count >= Self.maximumMembersPerGroup {
                    warnings.append("A menu-bar group exceeded \(Self.maximumMembersPerGroup) members.")
                    break
                }
                claimedMembers.insert(member.key)
                members.append(member)
            }
            group.members = members
            kept.append(group)
        }
        if kept.count > limit {
            warnings.append("Kept the first \(limit) menu-bar groups.")
            kept = Array(kept.prefix(limit))
        }
        return (MenuBarGroupsConfiguration(schemaVersion: schemaVersion, groups: kept), warnings)
    }

    func group(id: UUID) -> MenuBarGroup? {
        groups.first { $0.id == id }
    }

    /// The group that owns an instance, if any. Drives whether an instance gets
    /// its own status item or is drawn inside a group.
    func group(containingInstance id: UUID) -> MenuBarGroup? {
        groups.first { $0.members.contains(.instance(id)) }
    }

    var groupedInstanceIDs: Set<UUID> {
        Set(groups.flatMap { $0.members.compactMap(\.instanceID) })
    }
}
