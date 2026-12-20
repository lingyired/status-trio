import AppKit
import SwiftUI

/// One row of the App Icon list.
///
/// A row is either the synthesized main-icon row or one ring instance. The main
/// row has no enable switch and no menu: its icon is the app's own status icon
/// and every appearance control lives in its editor. A ring row owns a switch,
/// a rendered thumbnail and the rename/duplicate/delete menu.
struct IconInstanceListRow<Actions: View>: View {
    let row: IconInstanceRow
    @ObservedObject var store: SettingsStore
    let localization: Localization
    /// `nil` on the main row, which has no persisted enable state of its own.
    var isEnabled: Binding<Bool>? = nil
    var nameLineLimit: Int? = 1
    /// Set only by the menu-bar groups page, where ring and text instances
    /// share one list and need a kind chip.
    var kindLabel: String? = nil
    var showsDockBadge = true
    @ViewBuilder var actions: () -> Actions

    private func L(_ key: LocalizationKey) -> String {
        localization.string(key)
    }

    var body: some View {
        HStack(spacing: 7) {
            if let isEnabled {
                Toggle("", isOn: isEnabled)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .labelsHidden()
                    .help(L(.menuBarEditorShowInMenuBar))
                    .accessibilityLabel(L(.menuBarEditorShowInMenuBar))
            } else {
                // Keeps the main row's text aligned with every instance row
                // without pretending the main icon has a switch.
                Color.clear.frame(width: 14, height: 14)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let kindLabel {
                        Text(kindLabel)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                            .accessibilityLabel(kindLabel)
                            .settingsRowAnchor("menubar.groups.kindChip")
                    }

                    Text(name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(nameLineLimit)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: nameLineLimit == nil)
                        .help(name)

                    if row.isMain && showsDockBadge {
                        Text(L(.settingsAppIconDockBadge))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                            .accessibilityLabel(L(.settingsAppIconDockBadge))
                    }
                }

                Text(summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            thumbnail

            actions()
        }
        .padding(.vertical, SettingsMetrics.listRowPaddingV)
        .settingsRowAnchor(anchorID)
    }

    private var anchorID: String {
        switch row {
        case .main: return "appIcon.row.main"
        case .instance(let instance): return "appIcon.row.instance.\(instance.id.uuidString)"
        }
    }

    private var name: String {
        guard let instance = row.instance else {
            return L(.settingsAppIconMainIcon)
        }
        return MenuBarInstanceNaming.displayName(
            for: instance, localization: localization
        )
    }

    private var summary: String {
        guard let instance = row.instance else {
            return IconInstanceRowSummary.text(
                isEnabled: true,
                outerRingContent: store.outerRingContent,
                localization: localization
            )
        }
        return IconInstanceRowSummary.text(for: instance, localization: localization)
    }

    @ViewBuilder
    private var thumbnail: some View {
        switch row {
        case .main:
            // The main row is the icon's own entry: render the real artwork from
            // the same fields the editor edits, so the list never shows a blank
            // plate where every instance row shows its icon.
            IconInstanceRingThumbnail(
                fields: IconLayerFields(settings: store),
                store: store
            )
            .settingsRowAnchor("appIcon.row.main.thumbnail")
        case .instance(let instance):
            IconInstanceRingThumbnail(
                fields: instance.content.ring ?? IconLayerFields(settings: store),
                store: store
            )
            .settingsRowAnchor("appIcon.row.instance.\(instance.id.uuidString).thumbnail")
        }
    }
}

/// The rendered ring for one instance row.
struct IconInstanceRingThumbnail: View {
    let fields: IconLayerFields
    @ObservedObject var store: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)

            if let image, image.size.width > 1 {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
        }
        .frame(width: 64, height: 22)
        .onAppear { render() }
        .onChange(of: fields) { _ in render() }
        .onChange(of: store.iconSize) { _ in render() }
        .onChange(of: store.ringShape) { _ in render() }
        .onChange(of: store.ringStrokeStyle) { _ in render() }
        .onChange(of: colorScheme) { _ in render() }
        .accessibilityHidden(true)
    }

    private func render() {
        image = IconInstanceThumbnailRenderer.image(
            fields: fields,
            store: store,
            colorScheme: colorScheme,
            size: CGFloat(store.iconSize)
        )
    }
}

/// One-frame rendering for the list thumbnail.
///
/// The list is a design surface, not a live surface: it always resolves against
/// the deterministic preview sample, so an instance designed while monitoring
/// is off still shows filled slots instead of `--`.
///
/// The environment check keeps a view hosted outside the app (Xcode previews,
/// a layout test that did not install a scene fixture) from tripping the scene
/// builder's debug assertion; the row simply shows its empty plate instead.
@MainActor
private enum IconInstanceThumbnailRenderer {
    static func image(
        fields: IconLayerFields,
        store: SettingsStore,
        colorScheme: ColorScheme,
        size: CGFloat
    ) -> NSImage? {
        guard IconInstanceSceneBuilder.installedEnvironment.isInstalled else { return nil }
        let theme = SystemIconAppearanceTheme(
            style: .defaultStyle,
            appearance: colorScheme == .dark ? .dark : .light
        )
        let scene = IconInstanceSceneBuilder.samplePreviewScene(
            fields: fields,
            store: store
        )
        return RingIconInstanceRenderer.render(
            scene: scene,
            size: size,
            scale: 2,
            appearance: theme,
            phase: nil
        )?.image
    }
}
