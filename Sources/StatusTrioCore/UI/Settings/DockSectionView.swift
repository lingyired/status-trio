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
        SettingsGroup(localization.string(.settingsAppIconPlacement)) {
            SettingsPictureRow(
                "macwindow.on.rectangle",
                tint: .indigo,
                title: localization.string(.settingsAppIconPlacement),
                subtitle: localization.string(.settingsAppIconPlacementDescription),
                selection: $store.appIconPlacement,
                options: [AppIconPlacement.menuBar, .dock, .both],
                previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
                caption: { placement in
                    switch placement {
                    case .menuBar: return localization.string(.settingsAppIconPlacementMenuBar)
                    case .dock: return localization.string(.settingsAppIconPlacementDock)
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
        }
    }

    private var dockGroup: some View {
        SettingsGroup(localization.string(.settingsAppIconDockGroup)) {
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
