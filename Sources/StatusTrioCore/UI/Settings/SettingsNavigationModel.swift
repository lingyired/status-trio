import Foundation

/// The single source of truth for the Settings sidebar's folder + page state.
///
/// Four folders can be expanded independently, and each one selects the page
/// route underneath it. Keeping the folder expansion, the page route and the
/// remembered App Icon leaf in one small model (instead of several independent
/// `@State` values) makes the routing rules unit-testable without hosting a
/// window, and keeps collapsing a folder from ever changing the detail column.
@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published private(set) var selectedSection: SettingsView.Section
    @Published private(set) var selectedSubtopic: SettingsSubtopic?
    /// Folder expansion is window-only UI state: it is never persisted.
    @Published private(set) var expandedGroups: Set<SettingsSidebarGroup>

    /// Remembers the leaf the user last looked at per category, so re-entering a
    /// category returns to that page instead of always jumping to the default.
    private var lastSubtopicBySection: [SettingsView.Section: SettingsSubtopic]

    init(
        selectedSection: SettingsView.Section = .appIcon,
        selectedSubtopic: SettingsSubtopic? = .appIconAppearance,
        // Every folder opens by default, so the whole navigation is visible on
        // the first launch and the user collapses what they do not need.
        expandedGroups: Set<SettingsSidebarGroup> = Set(SettingsSidebarGroup.scrollingGroups)
    ) {
        self.selectedSection = selectedSection
        self.selectedSubtopic = selectedSubtopic
        self.expandedGroups = expandedGroups
        var remembered: [SettingsView.Section: SettingsSubtopic] = [:]
        if let selectedSubtopic {
            remembered[selectedSection] = selectedSubtopic
        }
        self.lastSubtopicBySection = remembered
    }

    // MARK: - Reading

    /// The page entry that carries the sidebar highlight.
    var selectedItem: SettingsSidebarItem {
        if let selectedSubtopic, selectedSubtopic.section == selectedSection {
            return .appIcon(selectedSubtopic)
        }
        return .page(selectedSection)
    }

    /// Only the scrolling folders can expand; the pinned app-wide pages are a
    /// fixed footer list.
    func isExpanded(_ group: SettingsSidebarGroup) -> Bool {
        expandedGroups.contains(group)
    }

    func isSelected(_ item: SettingsSidebarItem) -> Bool {
        item == selectedItem
    }

    func defaultSubtopic(for section: SettingsView.Section) -> SettingsSubtopic? {
        section.subtopics.first { $0.isDefault } ?? section.subtopics.first
    }

    func subtopics(for section: SettingsView.Section) -> [SettingsSubtopic] {
        section.subtopics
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
        select(section: item.section, subtopic: item.subtopic)
    }

    /// Selects a page when the caller only knows the category. App Icon opens its
    /// remembered or default leaf; every other category has no leaf.
    func select(_ section: SettingsView.Section) {
        let subtopic: SettingsSubtopic?
        if section.hasSubtopics {
            subtopic = lastSubtopicBySection[section] ?? defaultSubtopic(for: section)
        } else {
            subtopic = nil
        }
        select(section: section, subtopic: subtopic)
    }

    /// Selects a leaf inside its parent category.
    func selectSubtopic(_ subtopic: SettingsSubtopic) {
        select(section: subtopic.section, subtopic: subtopic)
    }

    private func select(section: SettingsView.Section, subtopic: SettingsSubtopic?) {
        expand(SettingsSidebarGroup.group(for: section))
        applySelection(section: section, subtopic: subtopic)
        if let subtopic {
            lastSubtopicBySection[section] = subtopic
        }
    }

    /// Assigns only the fields that actually change, so re-clicking the current
    /// row does not publish an object change and rebuild the detail page for
    /// nothing.
    private func applySelection(
        section: SettingsView.Section,
        subtopic: SettingsSubtopic?
    ) {
        if selectedSection != section {
            selectedSection = section
        }
        if selectedSubtopic != subtopic {
            selectedSubtopic = subtopic
        }
    }

    /// Applies a deep link from the status panel or another window action.
    /// A leaf that does not belong to the requested category is ignored, so a
    /// stale request can never render the wrong page.
    func apply(section: SettingsView.Section, subtopic: SettingsSubtopic?) {
        if let subtopic, subtopic.section == section, section.hasSubtopics {
            selectSubtopic(subtopic)
        } else {
            select(section)
        }
    }
}

extension SettingsView.Section {
    /// The leaves beneath this category; empty for the single-pane pages.
    var subtopics: [SettingsSubtopic] {
        SettingsSubtopic.allCases.filter { $0.section == self }
    }

    /// True only for the categories that open a second sidebar level.
    var hasSubtopics: Bool {
        !subtopics.isEmpty
    }
}
