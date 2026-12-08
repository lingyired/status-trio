import Foundation

/// The single source of truth for the Settings sidebar's folder + page state.
///
/// Four folders can be expanded independently, and each one selects the page
/// route underneath it. Keeping the folder expansion and the page route in one
/// small model (instead of several independent `@State` values) makes the
/// routing rules unit-testable without hosting a window, and keeps collapsing
/// a folder from ever changing the detail column.
@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published private(set) var selectedSection: SettingsView.Section
    /// Folder expansion is window-only UI state: it is never persisted.
    @Published private(set) var expandedGroups: Set<SettingsSidebarGroup>

    init(
        selectedSection: SettingsView.Section = .appIcon,
        // Every folder opens by default, so the whole navigation is visible on
        // the first launch and the user collapses what they do not need.
        expandedGroups: Set<SettingsSidebarGroup> = Set(SettingsSidebarGroup.scrollingGroups)
    ) {
        self.selectedSection = selectedSection
        self.expandedGroups = expandedGroups
    }

    /// The page entry that carries the sidebar highlight.
    var selectedItem: SettingsSidebarItem {
        .page(selectedSection)
    }

    /// Only the scrolling folders can expand; the pinned app-wide pages are a
    /// fixed footer list.
    func isExpanded(_ group: SettingsSidebarGroup) -> Bool {
        expandedGroups.contains(group)
    }

    func isSelected(_ item: SettingsSidebarItem) -> Bool {
        item == selectedItem
    }

    // MARK: - Folder expansion

    /// Toggles one scrolling folder without touching the selection. Collapsing
    /// the folder that holds the current page keeps the detail column as it is.
    /// The pinned app-wide pages are not a folder and never expand.
    func toggle(_ group: SettingsSidebarGroup) {
        guard SettingsSidebarGroup.scrollingGroups.contains(group) else { return }
        if expandedGroups.contains(group) {
            expandedGroups.remove(group)
        } else {
            expandedGroups.insert(group)
        }
    }

    /// Opens one scrolling folder. Independent of every other folder's state.
    func expand(_ group: SettingsSidebarGroup) {
        guard SettingsSidebarGroup.scrollingGroups.contains(group) else { return }
        guard !expandedGroups.contains(group) else { return }
        expandedGroups.insert(group)
    }

    // MARK: - Selection

    /// Selects one page entry and opens its folder.
    func select(_ item: SettingsSidebarItem) {
        select(item.section)
    }

    /// Selects a page and opens the folder that owns it.
    func select(_ section: SettingsView.Section) {
        expand(SettingsSidebarGroup.group(for: section))
        applySelection(section: section)
    }

    /// Assigns only the field that actually changes, so re-clicking the current
    /// row does not publish an object change and rebuild the detail page for
    /// nothing.
    private func applySelection(section: SettingsView.Section) {
        guard selectedSection != section else { return }
        selectedSection = section
    }

    // MARK: - Deep links

    /// Applies a section request from a notification or deep link, opening its
    /// folder first so the selected row is visible.
    func apply(section: SettingsView.Section) {
        select(section)
    }
}
