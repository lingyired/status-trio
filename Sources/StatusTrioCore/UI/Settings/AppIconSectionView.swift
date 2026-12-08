import SwiftUI

/// Entry point for the App Icon settings page.
///
/// The page itself is `IconInstancesSectionView`: one list of the main icon and
/// its ring instances next to the selected row's segmented editor. This type
/// stays as the thin container the Settings window instantiates, so the detail
/// routing does not need to know how the icon page is composed.
struct AppIconSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    var inputSourceController: InputSourceController? = nil
    @Binding var previewIsDark: Bool
    let onShowIconGuide: () -> Void
    /// A deep link that targets one ring instance. The page checks ownership
    /// with the peeked id before consuming it.
    var peekPendingMenuBarInstanceID: () -> UUID? = { nil }
    var consumePendingMenuBarInstance: () -> UUID? = { nil }

    @EnvironmentObject private var localization: Localization

    var body: some View {
        IconInstancesSectionView(
            store: store,
            statusStore: statusStore,
            localization: localization,
            previewIsDark: $previewIsDark,
            onShowIconGuide: onShowIconGuide,
            inputSourceController: inputSourceController,
            peekPendingMenuBarInstanceID: peekPendingMenuBarInstanceID,
            consumePendingMenuBarInstance: consumePendingMenuBarInstance
        )
    }
}

/// The shared appearance groups: icon guide, placement, menu-bar size, the
/// shared ring stroke and the Dock background.
///
/// These describe the icon as a whole, so they belong to the main icon only.
/// The page shows this view as its "Appearance" segment; an instance editor
/// never renders it.
struct AppIconSharedAppearanceSettingsGroup: View {
    @ObservedObject var store: SettingsStore
    /// A plain reference: the previews that draw live status observe it
    /// themselves, so a status publish does not rebuild these rows.
    let statusStore: SystemStatusStore
    let onShowIconGuide: () -> Void
    @Binding var previewIsDark: Bool

    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        iconGuideGroup
        placementGroup
        menuBarGroup
        statusIconGroup
        dockGroup
    }

    private var iconGuideGroup: some View {
        SettingsGroup {
            SettingsRow(
                "questionmark.circle",
                tint: .indigo,
                title: localization.string(.guideTitle)
            ) {
                Button(action: onShowIconGuide) {
                    Label(
                        localization.string(.guideOpen),
                        systemImage: "macwindow"
                    )
                }
            }
        }
    }

    // MARK: - Placement Group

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

    // MARK: - Menu Bar

    private var menuBarGroup: some View {
        SettingsGroup(localization.string(.settingsMenuBarTitle)) {
            SettingsRow(
                "menubar.rectangle",
                tint: .indigo,
                title: localization.string(.settingsIconSize),
                subtitle: localization.string(.settingsIconSizeDescription)
            ) {
                HStack(spacing: 8) {
                    // The 26 pt strip is a selector; this is the size feedback.
                    // It draws the current icon size through the real renderer,
                    // so the slider's effect is visible next to its value.
                    IconSizePreview(
                        size: store.iconSize,
                        options: store.batteryIconOptions
                    )

                    Slider(
                        value: Binding(
                            get: { store.iconSize },
                            set: { store.setIconSizeFromSlider($0.rounded()) }
                        ),
                        in: SettingsStore.iconSizeRange
                    )
                    .frame(width: 130)
                    .controlSize(.small)
                    .accessibilityLabel(localization.string(.settingsIconSize))
                    .accessibilityValue(
                        localization.format(
                            .settingsIconSizeAccessibilityValue,
                            Int(store.iconSize)
                        )
                    )

                    Text("\(Int(store.iconSize)) pt")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Shared Status Icon Group

    private var statusIconGroup: some View {
        SettingsGroup(localization.string(.settingsStatusIconTitle)) {
            SettingsPictureRow(
                "circle.circle",
                tint: .indigo,
                title: localization.string(.settingsRingStrokeStyle),
                subtitle: localization.string(.settingsRingStrokeStyleDescription),
                selection: $store.ringStrokeStyle,
                options: [RingStrokeStyle.light, .regular, .bold],
                previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
                caption: { style in
                    switch style {
                    case .light: return localization.string(.settingsRingStrokeStyleLight)
                    case .regular: return localization.string(.settingsRingStrokeStyleRegular)
                    case .bold: return localization.string(.settingsRingStrokeStyleBold)
                    }
                },
                preview: { style in
                    RingStrokeStylePreview(
                        style: style,
                        isDarkBackground: previewIsDark,
                        store: store,
                        statusStore: statusStore
                    )
                }
            )
        }
    }

    // MARK: - Dock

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
