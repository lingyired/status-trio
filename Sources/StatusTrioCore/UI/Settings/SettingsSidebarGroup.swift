import SwiftUI

/// One collapsible folder in the Settings sidebar.
///
/// The sidebar used to be a flat list of `SettingsView.Section` values, with the
/// App Icon leaves nested under the only expandable row. It is now four folders
/// that each own their pages. Keeping the folder order and item mapping here —
/// instead of scattering order arrays through the view and the tests — makes it
/// impossible for a page to be listed twice, and the exhaustive `group(for:)`
/// switch stops a new page from being added without choosing its folder.
enum SettingsSidebarGroup: String, CaseIterable, Identifiable {
    case iconAndMenuBar
    case systemAndDevices
    case monitoringAndData
    case panelAndApp

    var id: String { rawValue }

    /// Folders that scroll above the pinned app-wide group, in sidebar order.
    static let scrollingGroups: [SettingsSidebarGroup] = [
        .iconAndMenuBar,
        .systemAndDevices,
        .monitoringAndData,
    ]

    /// The panel and app-wide pages are a fixed footer list, not a collapsible
    /// folder: they stay at the bottom of the sidebar exactly as they did before
    /// the folder rework, so About never scrolls out of reach.
    static let pinnedGroup: SettingsSidebarGroup = .panelAndApp

    /// The pages shown under this folder, in sidebar order.
    var items: [SettingsSidebarItem] {
        switch self {
        case .iconAndMenuBar:
            return SettingsSubtopic.allCases.map { SettingsSidebarItem.appIcon($0) } + [.page(.menuBarInstances)]
        case .systemAndDevices:
            return [
                .page(.battery),
                .page(.network),
                .page(.bluetooth),
                .page(.audio),
                .page(.brightness),
                .page(.keyDisplay),
                .page(.keepAwake),
            ]
        case .monitoringAndData:
            return [.page(.monitor), .page(.collection)]
        case .panelAndApp:
            return [.page(.popover), .page(.general), .page(.about)]
        }
    }

    /// The folder that owns a page route.
    static func group(for section: SettingsView.Section) -> SettingsSidebarGroup {
        switch section {
        case .appIcon, .menuBarInstances:
            return .iconAndMenuBar
        case .battery, .network, .bluetooth, .audio, .brightness, .keyDisplay, .keepAwake:
            return .systemAndDevices
        case .monitor, .collection:
            return .monitoringAndData
        case .popover, .general, .about:
            return .panelAndApp
        }
    }

    /// Folder title shown in the sidebar row.
    @MainActor
    func title(_ localization: Localization) -> String {
        switch self {
        case .iconAndMenuBar:   return localization.string(.settingsSidebarGroupIconAndMenuBar)
        case .systemAndDevices: return localization.string(.settingsSidebarGroupSystemAndDevices)
        case .monitoringAndData: return localization.string(.settingsSidebarGroupMonitoringAndData)
        case .panelAndApp:      return localization.string(.settingsSidebarGroupPanelAndApp)
        }
    }

    /// The mark the folder's coloured tile carries.
    var glyph: SettingsGlyph {
        switch self {
        case .iconAndMenuBar:   return .symbol("macwindow.on.rectangle")
        case .systemAndDevices: return .symbol("laptopcomputer")
        case .monitoringAndData: return .symbol(SymbolFallback.name("gauge.with.dots.needle.bottom.50percent", "gauge"))
        case .panelAndApp:      return .symbol("rectangle.on.rectangle")
        }
    }

    /// One hue per folder, following the existing System-Settings-style palette.
    var tint: Color {
        switch self {
        case .iconAndMenuBar:   return .indigo
        case .systemAndDevices: return .blue
        case .monitoringAndData: return .teal
        case .panelAndApp:      return .purple
        }
    }
}

/// A selectable page entry inside a sidebar folder.
///
/// App Icon keeps its four leaf pages; every other entry maps to one whole
/// `SettingsView.Section`. The item carries the route so the view can render a
/// folder without knowing which pages are split into leaves.
enum SettingsSidebarItem: Hashable, Identifiable {
    case appIcon(SettingsSubtopic)
    case page(SettingsView.Section)

    var id: String {
        switch self {
        case .appIcon(let subtopic): return "appIcon.\(subtopic)"
        case .page(let section): return "page.\(section.rawValue)"
        }
    }

    /// The page route the item selects.
    var section: SettingsView.Section {
        switch self {
        case .appIcon: return .appIcon
        case .page(let section): return section
        }
    }

    /// The leaf subpage, when the item opens one.
    var subtopic: SettingsSubtopic? {
        switch self {
        case .appIcon(let subtopic): return subtopic
        case .page: return nil
        }
    }

    /// The folder this item belongs to.
    var group: SettingsSidebarGroup {
        SettingsSidebarGroup.group(for: section)
    }

    @MainActor
    func title(_ localization: Localization) -> String {
        switch self {
        case .appIcon(let subtopic): return subtopic.title(localization)
        case .page(let section): return section.title(localization)
        }
    }
}
