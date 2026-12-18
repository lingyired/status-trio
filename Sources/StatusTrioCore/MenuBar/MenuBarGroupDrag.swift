import CoreTransferable
import Foundation

/// Both columns transfer the same explicit identity. Other JSON drags must
/// never decode as the main icon just because they lack an instance ID.
struct MenuBarGroupMemberDragPayload: Codable, Transferable, Equatable {
    let member: MenuBarGroupMember

    static let mainIcon = Self(member: .mainIcon)

    static func instance(_ id: UUID) -> Self {
        Self(member: .instance(id))
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }

    /// Resolve against live state on release. A nil group is the instance column.
    @MainActor
    func drop(in store: SettingsStore, groupID: UUID?, row: Int? = nil) -> Bool {
        if let id = member.instanceID,
           !store.menuBarInstances.instances.contains(where: { $0.id == id }) {
            return false
        }
        guard let groupID else {
            guard store.menuBarGroups.groups.contains(where: { $0.members.contains(member) }) else {
                return false
            }
            store.removeMenuBarGroupMember(member)
            return true
        }
        guard let group = store.menuBarGroups.group(id: groupID) else { return false }
        guard let source = group.members.firstIndex(of: member) else {
            return store.addMenuBarGroupMember(member, to: groupID)
        }
        guard let row, group.members.indices.contains(row), row != source else { return false }
        store.moveMenuBarGroupMember(in: groupID, from: source, to: row)
        return true
    }
}
