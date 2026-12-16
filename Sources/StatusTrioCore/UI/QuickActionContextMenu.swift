import AppKit
import SwiftUI

/// One row of a quick-action tile's right-click menu (#430).
///
/// The row carries the full localized title and whether it draws the current
/// choice's checkmark. Resolving both outside AppKit keeps the titles testable
/// without opening a menu.
@MainActor
struct QuickActionMenuCommand {
    let menuTitle: String
    let isSelected: Bool
    let perform: () -> Void
}

/// The native menus behind a quick-action tile's `…` hint (#430).
///
/// The tiles used SwiftUI's `.contextMenu` with `Label`/`Text` rows. On macOS
/// that bridged menu is rebuilt whenever the tile redraws, and a running
/// countdown redraws the grid every 15 seconds. That rebuild is where the open
/// menu could shrink to the tile's narrow width and middle-truncate the
/// duration titles into `3…钟` / `1…时`.
///
/// A plain `NSMenu` built once per right click from `NSMenuItem`s is sized by
/// AppKit from its full titles and is never touched again while it is on
/// screen, which removes the size change entirely.
@MainActor
enum QuickActionContextMenu {
    static func durationCommands(
        current: SleepTimerDuration,
        localization: Localization,
        onSelect: @escaping (SleepTimerDuration) -> Void
    ) -> [QuickActionMenuCommand] {
        SleepTimerDuration.allCases.map { duration in
            QuickActionMenuCommand(
                menuTitle: localization.string(duration.localizationKey),
                isSelected: duration == current,
                perform: { onSelect(duration) }
            )
        }
    }

    static func appearanceCommands(
        current: SystemAppearanceMode,
        localization: Localization,
        onSelect: @escaping (SystemAppearanceMode) -> Void
    ) -> [QuickActionMenuCommand] {
        SystemAppearanceMode.menuOrder.map { mode in
            QuickActionMenuCommand(
                menuTitle: localizedTitle(for: mode, localization: localization),
                isSelected: mode == current,
                perform: { onSelect(mode) }
            )
        }
    }

    static func makeMenu(
        commands: [QuickActionMenuCommand],
        layoutDirection: NSUserInterfaceLayoutDirection
    ) -> NSMenu {
        let menu = NSMenu()
        menu.userInterfaceLayoutDirection = layoutDirection
        // Every row always runs its command; there is nothing to validate.
        menu.autoenablesItems = false
        for command in commands {
            menu.addItem(QuickActionMenuItem(command: command))
        }
        return menu
    }

    private static func localizedTitle(
        for mode: SystemAppearanceMode,
        localization: Localization
    ) -> String {
        switch mode {
        case .light: localization.string(.quickActionsAppearanceLight)
        case .dark: localization.string(.quickActionsAppearanceDark)
        case .automatic: localization.string(.quickActionsAppearanceAutomatic)
        }
    }
}

/// A menu item that runs the command's closure when picked. `NSMenuItem.target`
/// is weak, and the menu retains the item, so pointing the target at the item
/// itself keeps the closure alive for exactly as long as the menu is shown.
@MainActor
private final class QuickActionMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(command: QuickActionMenuCommand) {
        perform = command.perform
        super.init(title: command.menuTitle, action: nil, keyEquivalent: "")
        target = self
        action = #selector(run)
        state = command.isSelected ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        perform()
    }
}

/// A tile-sized AppKit hit region that opens the native menu on right click.
struct QuickActionRightClickMenu: NSViewRepresentable {
    /// Built when the menu is about to open so the checkmark reflects the
    /// duration or appearance chosen at that moment.
    let makeMenu: @MainActor () -> NSMenu

    func makeNSView(context: Context) -> RightClickMenuView {
        let view = RightClickMenuView()
        view.makeMenu = makeMenu
        return view
    }

    func updateNSView(_ view: RightClickMenuView, context: Context) {
        view.makeMenu = makeMenu
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: RightClickMenuView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else {
            return nil
        }
        return CGSize(width: width, height: height)
    }
}

/// The AppKit side of `QuickActionRightClickMenu`.
///
/// It only claims the right-click and Control-click event aliases; every other
/// event falls through its `hitTest` to the SwiftUI tile underneath, so the
/// tile's left-click activation, hover state and tooltip keep working.
@MainActor
final class RightClickMenuView: NSView {
    var makeMenu: (() -> NSMenu)?

    /// The event currently being routed. `NSApp.currentEvent` is the real
    /// source during event dispatch; tests inject an event to exercise the hit
    /// region without generating live input.
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Right click and the Control-click alias open the menu. All other events,
    /// including plain left clicks and hover tracking, belong to the SwiftUI
    /// tile underneath.
    static func shouldHandle(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        switch event.type {
        case .rightMouseDown:
            return true
        case .leftMouseDown:
            return event.modifierFlags.contains(.control)
        default:
            return false
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard Self.shouldHandle(currentEvent()) else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        presentMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else {
            super.mouseDown(with: event)
            return
        }
        presentMenu(with: event)
    }

    private func presentMenu(with event: NSEvent) {
        guard let menu = makeMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
