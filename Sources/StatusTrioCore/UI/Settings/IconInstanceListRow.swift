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
                    Text(name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(name)

                    if row.isMain {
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
        .padding(.vertical, 5)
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
        return instance.name.isEmpty ? L(.menuBarEditorUntitled) : instance.name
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
            IconInstanceMainRowThumbnail()
        case .instance(let instance):
            IconInstanceRingThumbnail(
                fields: instance.content.ring ?? IconLayerFields(settings: store),
                store: store
            )
        }
    }
}

/// A quiet glyph plate for the main row.
///
/// The main icon itself is drawn by the live preview bar above the list; using
/// a symbol here keeps the row from duplicating that renderer state while
/// still marking the row as the icon's own entry.
private struct IconInstanceMainRowThumbnail: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(width: 64, height: 22)
        .accessibilityHidden(true)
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

/// The selected ring drawn beside the app's own icon in the page preview.
struct IconInstancePreviewImage: View {
    let fields: IconLayerFields
    @ObservedObject var store: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image, image.size.width > 1 {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: CGFloat(store.iconSize))
            }
        }
        .fixedSize()
        .onAppear { render() }
        .onChange(of: fields) { _ in render() }
        .onChange(of: store.iconSize) { _ in render() }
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

/// Shared one-frame rendering for the list thumbnail and the page preview.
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
        let scene = IconInstanceSceneBuilder.previewScene(
            fields: fields,
            store: store,
            now: Date()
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
