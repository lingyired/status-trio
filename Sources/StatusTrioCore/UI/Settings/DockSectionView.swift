import SwiftUI

/// The Dock surface's own settings.
///
/// They used to live inside the App Icon page's appearance segment, where they
/// described a different surface: the Dock icon has one background choice and
/// its visibility is decided by the placement control. Keeping them on their
/// own sidebar page leaves the App Icon appearance segment about the icons
/// themselves, and every ring instance can have its own.
struct DockSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsPage {
            placementGroup
            dockGroup
        }
    }

    private var placementGroup: some View {
        SettingsGroup(
            localization.string(.settingsAppIconPlacement),
            revealID: "dock.group.placement"
        ) {
            SettingsPictureRow(
                "macwindow.on.rectangle",
                tint: .indigo,
                title: localization.string(.settingsAppIconPlacement),
                subtitle: localization.string(.settingsAppIconPlacementDescription),
                selection: $store.appIconPlacement,
                options: [AppIconPlacement.menuBar, .dock, .dockOnly, .both],
                previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
                caption: { placement in
                    switch placement {
                    case .menuBar: return localization.string(.settingsAppIconPlacementMenuBar)
                    case .dock: return localization.string(.settingsAppIconPlacementDock)
                    case .dockOnly: return localization.string(.settingsAppIconPlacementDockOnly)
                    case .both: return localization.string(.settingsAppIconPlacementBoth)
                    }
                },
                preview: { placement in
                    AppIconPlacementPreview(placement: placement)
                }
            )

            if !store.appIconPlacement.showsDockIcon {
                SettingsDivider()

                SettingsHintRow(
                    text: localization.string(.settingsAppIconDockExitHint)
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

            // A Dock-only main icon does not empty the menu bar: instances are
            // their own status items. Say so, so the choice does not read as a
            // promise to clear the bar.
            if store.appIconPlacement == .dock, visibleMenuBarInstanceCount > 0 {
                SettingsDivider()
                SettingsHintRow(
                    text: localization.format(
                        .settingsAppIconDockOnlyInstancesHint,
                        visibleMenuBarInstanceCount
                    )
                )
                .settingsRowAnchor("dock.dockOnlyInstancesHint")
            }

            // "Dock Only" is the one that empties the bar: it hides the
            // instances too, without deleting them.
            if store.appIconPlacement == .dockOnly, visibleMenuBarInstanceCount > 0 {
                SettingsDivider()
                SettingsHintRow(
                    text: localization.format(
                        .settingsAppIconDockOnlyHiddenHint,
                        visibleMenuBarInstanceCount
                    )
                )
                .settingsRowAnchor("dock.dockOnlyHiddenHint")
            }
        }
    }

    /// Enabled instances that still draw a status item while the main icon is
    /// Dock-only. Both ring instances and Menu Bar Layout instances count.
    private var visibleMenuBarInstanceCount: Int {
        store.menuBarInstances.instances.filter { $0.isEnabled && $0.hasVisibleContent }.count
    }

    private var dockGroup: some View {
        SettingsGroup(
            localization.string(.settingsAppIconDockGroup),
            revealID: "dock.group.background"
        ) {
            SettingsPictureRow(
                "dock.rectangle",
                tint: .indigo,
                title: localization.string(.settingsDockIconBackground),
                optionSymbol: { $0.settingsSymbol },
                selection: $store.dockIconBackgroundPreference,
                options: [DockIconBackgroundPreference.system, .dark, .light],
                previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
                caption: { pref in
                    switch pref {
                    case .system: return localization.string(.settingsDockIconBackgroundSystem)
                    case .dark: return localization.string(.settingsDockIconBackgroundDark)
                    case .light: return localization.string(.settingsDockIconBackgroundLight)
                    }
                },
                preview: { pref in
                    DockBackgroundPreview(
                        preference: pref,
                        store: store,
                        statusStore: statusStore
                    )
                }
            )

            SettingsDivider()
            SettingsHintRow(
                text: localization.string(.settingsDockIconBackgroundDescription)
            )
        }
    }
}
