import SwiftUI

/// The guide's last page: the two first-run choices users otherwise have to
/// hunt for in Settings.
///
/// It deliberately writes through the same store setters the Settings panes
/// use (`setPopupSection`, `updateMenuBarInstance`) instead of keeping a draft
/// and applying it on Done. A tick here is a real setting, so leaving the guide
/// with Done and leaving it any other way produce the same result.
struct IconGuideSetupView: View {
    @ObservedObject var settings: SettingsStore
    /// Only used to ask for Bluetooth authorization the same way the panel
    /// page does: ticking Bluetooth with no authorization shows an empty
    /// section.
    var statusStore: SystemStatusStore? = nil
    @EnvironmentObject private var localization: Localization

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localization.string(.guideSetupTitle))
                .font(.title3.weight(.semibold))

            Text(localization.string(.guideSetupDescription))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 14) {
                setupCard(
                    title: .guideSetupPanelTitle,
                    subtitle: .guideSetupPanelDescription,
                    items: panelItems
                )
                setupCard(
                    title: .guideSetupMenuBarTitle,
                    subtitle: .guideSetupMenuBarDescription,
                    items: menuBarItems
                )
            }
        }
    }

    // MARK: - Cards

    /// Tall enough for about seven rows; longer catalogs scroll inside the
    /// card instead of growing the page. 206pt is the measured value that makes
    /// this page's body as tall as the anatomy page in English and Chinese, so
    /// the third page no longer ends about 26pt short of the first two. A
    /// taller value would make this page the tallest one and resize the guide
    /// window when the user reaches it.
    private static let listHeight: CGFloat = 206

    private func setupCard(
        title: LocalizationKey,
        subtitle: LocalizationKey,
        items: [IconGuideSetupItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.string(title))
                    .font(.subheadline.weight(.semibold))
                Text(localization.string(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 2)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(items) { item in
                        setupRow(item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.trailing, 2)
            }
            .scrollIndicators(.visible)
            // A fixed height on both cards keeps the two columns even and the
            // page height stable across languages and item counts.
            .frame(height: Self.listHeight)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        )
    }

    /// The whole row toggles, not just the checkbox: a first-run guide should
    /// be forgiving to click. The checkbox still draws the state, but hit
    /// testing belongs to the row's button so a text or preview click cannot
    /// fight the checkbox.
    private func setupRow(_ item: IconGuideSetupItem) -> some View {
        Button {
            item.isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Toggle("", isOn: item.isOn)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .allowsHitTesting(false)

                HStack(spacing: 6) {
                    if let symbol = item.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, alignment: .center)
                            .accessibilityHidden(true)
                    }
                    Text(item.title)
                        .font(.callout)
                        .lineLimit(1)
                }

                // Menu-bar presets carry the same strip preview the Settings
                // list shows, so the guide can be judged by appearance, not
                // only names.
                if let preview = item.previewInstance {
                    Spacer(minLength: 4)
                    MenuBarInstanceThumbnail(instance: preview, store: settings)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }

    // MARK: - Items

    private var panelItems: [IconGuideSetupItem] {
        IconGuideSetupActions.orderedPanelSections(settings: settings).map { section in
            IconGuideSetupItem(
                id: "panel.\(section.rawValue)",
                title: localization.string(section.titleKey),
                symbol: section.systemImage,
                isOn: Binding(
                    get: { settings.enabledPopupSections.contains(section) },
                    set: { enabled in
                        let needsAuthorization = IconGuideSetupActions.setPopupSection(
                            section,
                            enabled: enabled,
                            settings: settings
                        )
                        guard needsAuthorization else { return }
                        statusStore?.requestBluetoothAuthorization()
                    }
                )
            )
        }
    }

    private var menuBarItems: [IconGuideSetupItem] {
        IconGuideSetupActions.orderedMenuBarPresets(settings: settings).map { preset in
            IconGuideSetupItem(
                id: "menuBar.\(preset.rawValue)",
                title: localization.string(preset.titleKey),
                symbol: nil,
                previewInstance: IconGuideSetupActions.instance(
                    for: preset,
                    settings: settings
                ) ?? preset.makeInstance(),
                isOn: Binding(
                    get: {
                        IconGuideSetupActions.isMenuBarPresetEnabled(
                            preset,
                            settings: settings
                        )
                    },
                    set: { enabled in
                        IconGuideSetupActions.setMenuBarPreset(
                            preset,
                            enabled: enabled,
                            settings: settings,
                            localization: localization
                        )
                    }
                )
            )
        }
    }
}

/// The guide's writes, kept out of the view so they can be tested without
/// driving a checkbox. Both calls go through the same store APIs the Settings
/// panes use.
@MainActor
enum IconGuideSetupActions {
    /// The panel's own order, so the guide lists modules exactly as the
    /// Settings panel page does (including any reordering the user has done).
    static func orderedPanelSections(settings: SettingsStore) -> [PopupSection] {
        settings.popupSectionOrder
    }

    /// The menu-bar instance order, so the guide matches the menu-bar pane.
    /// Presets that a newer build knows but this store has not seeded yet still
    /// get a row, appended after the stored ones.
    static func orderedMenuBarPresets(settings: SettingsStore) -> [MenuBarPreset] {
        var seen = Set<MenuBarPreset>()
        var presets: [MenuBarPreset] = []
        for instance in settings.menuBarInstances.instances {
            guard let preset = MenuBarPreset.preset(for: instance.presetID),
                  seen.insert(preset).inserted else { continue }
            presets.append(preset)
        }
        presets.append(contentsOf: MenuBarPreset.allCases.filter { !seen.contains($0) })
        return presets
    }

    /// Returns whether the caller should ask for Bluetooth access, matching the
    /// panel page: only when the section is being turned on.
    @discardableResult
    static func setPopupSection(
        _ section: PopupSection,
        enabled: Bool,
        settings: SettingsStore
    ) -> Bool {
        let wasEnabled = settings.enabledPopupSections.contains(section)
        settings.setPopupSection(section, enabled: enabled)
        return section == .bluetooth && enabled && !wasEnabled
    }

    static func isMenuBarPresetEnabled(
        _ preset: MenuBarPreset,
        settings: SettingsStore
    ) -> Bool {
        instance(for: preset, settings: settings)?.isEnabled ?? false
    }

    /// Ticking a preset only flips its `isEnabled` flag, so the user's layout
    /// and content for that instance survive. A missing preset (for example
    /// after a settings import) is recreated from its template when ticked.
    static func setMenuBarPreset(
        _ preset: MenuBarPreset,
        enabled: Bool,
        settings: SettingsStore,
        localization: Localization
    ) {
        if var instance = instance(for: preset, settings: settings) {
            guard instance.isEnabled != enabled else { return }
            instance.isEnabled = enabled
            settings.updateMenuBarInstance(instance)
        } else if enabled {
            // Built-ins seed hidden, so a recreated preset starts disabled and
            // this tick has to turn it on, not just insert it.
            var instance = preset.makeBuiltIn(localization: localization)
            instance.isEnabled = true
            settings.updateMenuBarInstance(instance)
        }
    }

    static func instance(
        for preset: MenuBarPreset,
        settings: SettingsStore
    ) -> MenuBarInstance? {
        settings.menuBarInstances.instances.first { $0.presetID == preset.rawValue }
    }
}

private struct IconGuideSetupItem: Identifiable {
    let id: String
    let title: String
    var symbol: String? = nil
    /// A menu-bar preset's strip, drawn with the same renderer and sample
    /// readings as the Settings list.
    var previewInstance: MenuBarInstance? = nil
    let isOn: Binding<Bool>
}
