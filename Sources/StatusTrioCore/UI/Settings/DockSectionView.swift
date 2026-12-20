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
            SettingsToggleRow(
                symbol: "dock.rectangle",
                tint: .indigo,
                title: localization.string(.settingsAppIconShowInDock),
                isOn: visibilityBinding(\.showsDockIcon)
            )
            .settingsRowAnchor("dock.showInDock")

            if !store.appIconVisibility.showsDockIcon {
                SettingsDivider()

                SettingsHintRow(
                    text: localization.string(.settingsAppIconDockExitHint)
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

            SettingsDivider()
            SettingsToggleRow(
                symbol: "menubar.rectangle",
                tint: .indigo,
                title: localization.string(.settingsAppIconShowInMenuBar),
                subtitle: localization.string(.settingsAppIconShowInMenuBarHint),
                isOn: visibilityBinding(\.showsMenuBarIcons)
            )
            .settingsRowAnchor("dock.showInMenuBar")

            SettingsDivider()
            SettingsToggleRow(
                symbol: "textformat",
                tint: .indigo,
                title: localization.string(.settingsAppIconShowMenuBarTextInstances),
                isOn: visibilityBinding(\.showsMenuBarTextInstances)
            )
            .settingsRowAnchor("dock.showMenuBarTextInstances")
        }
    }

    private func visibilityBinding(
        _ keyPath: WritableKeyPath<AppIconVisibility, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { store.appIconVisibility[keyPath: keyPath] },
            set: { store.appIconVisibility[keyPath: keyPath] = $0 }
        )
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
