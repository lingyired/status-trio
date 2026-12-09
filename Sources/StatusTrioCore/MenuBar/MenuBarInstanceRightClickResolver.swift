import Foundation

/// Resolves what a right-click on one custom menu-bar instance runs.
///
/// The main icon and every instance share one action vocabulary. An instance
/// either names a concrete action or asks to follow the main icon's current
/// right-click setting; an unknown stored raw value (a document from a newer
/// build, say) falls back to the context menu instead of turning the
/// right-click into a no-op.
enum MenuBarInstanceRightClickResolver {
    static func action(
        for rightClick: InstanceRightClick,
        mainAction: MenuBarRightClickAction
    ) -> MenuBarRightClickAction {
        switch rightClick {
        case .sameAsMainIcon:
            return mainAction
        case .quickAction(let raw):
            return MenuBarRightClickAction(rawValue: raw) ?? .contextMenu
        }
    }
}
