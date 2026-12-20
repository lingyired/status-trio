import Foundation

/// Shared presentation and editing rules for menu-bar groups.
///
/// The groups page and both instance editors read the same default-group
/// ordering, locked-icon rules, and picker selection rules from here.
enum MenuBarGroupUI {
    static func orderedGroups(_ groups: [MenuBarGroup]) -> [MenuBarGroup] {
        guard let defaultGroup = groups.first(where: { isDefaultGroup($0) }) else {
            return groups
        }
        return [defaultGroup] + groups.filter { $0.id != defaultGroup.id }
    }

    static func customGroups(_ groups: [MenuBarGroup]) -> [MenuBarGroup] {
        groups.filter { $0.id != MenuBarGroup.defaultID }
    }

    static func isDefaultGroup(_ group: MenuBarGroup) -> Bool {
        group.isDefaultGroup
    }

    static func canDisable(_ group: MenuBarGroup) -> Bool {
        !isDefaultGroup(group)
    }

    static func canDelete(_ group: MenuBarGroup) -> Bool {
        !isDefaultGroup(group)
    }

    static func canRemove(_ member: MenuBarGroupMember, from group: MenuBarGroup) -> Bool {
        !(isDefaultGroup(group) && member == .mainIcon)
    }

    /// The compact kind chip shown before a row's name on the groups page.
    /// The main icon already names its own role and has no instance kind.
    static func kindChipKey(for instance: MenuBarInstance?) -> LocalizationKey? {
        guard let instance else { return nil }
        return instance.content.isRing
            ? .menuBarGroupsKindRingChip
            : .menuBarGroupsKindTextChip
    }

    /// The main icon may be reordered inside the default group, but no drop
    /// outside that group can move it away from its bound group.
    static func canDrop(
        _ member: MenuBarGroupMember,
        into groupID: UUID?,
        groups: [MenuBarGroup]
    ) -> Bool {
        guard member == .mainIcon else { return true }
        guard let groupID else { return false }
        return groups.contains { $0.id == groupID && isDefaultGroup($0) }
    }

    static func selectedGroupID(
        for instanceID: UUID,
        in configuration: MenuBarGroupsConfiguration
    ) -> UUID? {
        configuration.group(containingInstance: instanceID)?.id
    }

    /// A stale picker value never writes a dangling group id. It resolves to
    /// standalone, which is also what the picker displays after a group is
    /// deleted while an editor is open.
    static func resolvedGroupID(
        _ requested: UUID?,
        in configuration: MenuBarGroupsConfiguration
    ) -> UUID? {
        guard let requested,
              configuration.groups.contains(where: { $0.id == requested }) else {
            return nil
        }
        return requested
    }

    @MainActor
    static func displayName(
        for group: MenuBarGroup,
        allGroups: [MenuBarGroup],
        localization: Localization
    ) -> String {
        let trimmed = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if isDefaultGroup(group) {
            return localization.string(.menuBarGroupsDefaultGroup)
        }
        let custom = customGroups(allGroups).filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let position = custom.firstIndex(where: { $0.id == group.id }) ?? 0
        return localization.format(.menuBarGroupsDefaultName, position + 1)
    }
}

/// The selection state of one instance's group picker. An absent assignment is
/// an explicit standalone choice, not a hidden third group.
enum MenuBarInstanceGroupAssignment: Hashable {
    case standalone
    case group(UUID)

    init(groupID: UUID?) {
        if let groupID {
            self = .group(groupID)
        } else {
            self = .standalone
        }
    }

    var groupID: UUID? {
        switch self {
        case .standalone: return nil
        case .group(let id): return id
        }
    }
}

enum MenuBarDefaultGroupAutoJoinPrompt: Equatable {
    case enableFirstTime
    case disable
}

struct MenuBarDefaultGroupAutoJoinUpdate: Equatable {
    let enabled: Bool
    let applyToExisting: Bool
}

enum MenuBarDefaultGroupAutoJoinAction: Equatable {
    case none
    case prompt(MenuBarDefaultGroupAutoJoinPrompt)
    case update(MenuBarDefaultGroupAutoJoinUpdate)
}

enum MenuBarDefaultGroupAutoJoinChoice: Equatable {
    case enableNewOnly
    case enableAndAddExisting
    case disableKeepCurrent
    case disableShowIndependently

    func update(
        for prompt: MenuBarDefaultGroupAutoJoinPrompt
    ) -> MenuBarDefaultGroupAutoJoinUpdate? {
        switch (prompt, self) {
        case (.enableFirstTime, .enableNewOnly):
            return .init(enabled: true, applyToExisting: false)
        case (.enableFirstTime, .enableAndAddExisting):
            return .init(enabled: true, applyToExisting: true)
        case (.disable, .disableKeepCurrent):
            return .init(enabled: false, applyToExisting: false)
        case (.disable, .disableShowIndependently):
            return .init(enabled: false, applyToExisting: true)
        default:
            return nil
        }
    }
}

/// Resolves a toggle interaction before touching the store. Prompting is a
/// pure UI state change; only an explicit alert choice produces an update.
enum MenuBarDefaultGroupAutoJoinUI {
    static func action(
        requestedEnabled: Bool,
        currentEnabled: Bool,
        hasPrompted: Bool
    ) -> MenuBarDefaultGroupAutoJoinAction {
        guard requestedEnabled != currentEnabled else { return .none }
        if requestedEnabled {
            // Ask on every off -> on transition. The user may have missed the
            // first prompt, and a later prompt can add newly ungrouped
            // instances without touching explicit standalone choices.
            return .prompt(.enableFirstTime)
        }
        return .prompt(.disable)
    }
}
