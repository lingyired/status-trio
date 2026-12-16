import AppKit

/// Builds and runs the right-click menu of one custom menu-bar instance.
///
/// The runtime used to carry this menu inline. It is its own type because the
/// menu owns AppKit targets and action selectors, while the runtime owns the
/// status items, scenes and demand wiring.
@MainActor
final class MenuBarInstanceContextMenuController: NSObject {
    private let settings: SettingsStore
    private let statusBarController: any MenuBarInstancePanelHosting
    private let localization: Localization
    private let openSettings: () -> Void
    private let openInstanceSettings: (UUID) -> Void

    init(
        settings: SettingsStore,
        statusBarController: any MenuBarInstancePanelHosting,
        localization: Localization,
        openSettings: @escaping () -> Void,
        openInstanceSettings: @escaping (UUID) -> Void
    ) {
        self.settings = settings
        self.statusBarController = statusBarController
        self.localization = localization
        self.openSettings = openSettings
        self.openInstanceSettings = openInstanceSettings
        super.init()
    }

    func show(for instance: MenuBarInstance, button: NSStatusBarButton) {
        // The instance's own right-click choice: a concrete quick action or the
        // main icon's current setting. Anything that cannot run right now (or
        // that asks for a menu) falls through to the context menu below, so a
        // right-click never silently does nothing.
        let action = MenuBarInstanceRightClickResolver.action(
            for: instance.rightClick,
            mainAction: settings.menuBarRightClickAction
        )
        let outcome = MenuBarRightClickRouter.outcome(
            for: action,
            availability: statusBarController.quickActionAvailability
        )
        if outcome != .showContextMenu, statusBarController.performRightClickOutcome(outcome) {
            return
        }

        let menu = NSMenu()

        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty {
            let versionItem = NSMenuItem(
                title: "Status Trio v\(version)",
                action: nil,
                keyEquivalent: ""
            )
            versionItem.isEnabled = false
            menu.addItem(versionItem)
            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(
            title: localization.string(.menuSettings),
            action: #selector(openAppSettingsFromMenu(_:)),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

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
        // Anchor on the status item's screen rect, like the main icon's menu:
        // popping up inside the button's own bounds clips the menu at the top
        // of the screen.
        let screens = NSScreen.screens.map {
            StatusPanelShortcutScreen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        guard let rect = StatusMenuPresentationPolicy.statusItemScreenRect(for: button),
              let point = StatusMenuPresentationPolicy.anchorPoint(
                  for: rect,
                  screens: screens
              ) else {
            return
        }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    @objc private func openAppSettingsFromMenu(_ sender: NSMenuItem) {
        openSettings()
    }

    @objc private func editInstanceStyle(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString) else { return }
        openInstanceSettings(id)
    }

    @objc private func disableInstance(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              var instance = settings.menuBarInstances.instances.first(where: { $0.id == id })
        else { return }
        instance.isEnabled = false
        settings.updateMenuBarInstance(instance)
    }
}
