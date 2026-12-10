import SwiftUI

/// One segment of the App Icon editor.
///
/// The main icon owns the shared appearance segment; a ring instance starts at
/// its outer arc and has no appearance segment. Both kinds end with the
/// interaction segment, which is the only place an instance's click menu lives.
enum IconEditorSegment: String, CaseIterable, Identifiable, Hashable {
    case appearance
    case ring
    case middle
    case bottom
    case interaction

    var id: Self { self }

    static let mainIconSegments: [IconEditorSegment] = [.appearance, .ring, .middle, .bottom]
    static let instanceSegments: [IconEditorSegment] = [
        .appearance, .ring, .middle, .bottom, .interaction
    ]

    static func segments(forMainIcon isMain: Bool) -> [IconEditorSegment] {
        isMain ? mainIconSegments : instanceSegments
    }

    @MainActor
    func title(_ localization: Localization) -> String {
        switch self {
        case .appearance: return localization.string(.settingsAppIconSegmentAppearance)
        case .ring: return localization.string(.settingsAppIconSegmentArc)
        case .middle: return localization.string(.settingsAppIconSegmentMiddle)
        case .bottom: return localization.string(.settingsAppIconSegmentBottom)
        case .interaction: return localization.string(.settingsAppIconSegmentInteraction)
        }
    }
}

/// Builds the box the three editor leaves observe.
///
/// The main icon keeps the store-backed context. One instance gets a fresh
/// in-memory context whose writes are copied back into that instance only, so
/// an instance edit can never touch the main icon's flat settings.
@MainActor
enum IconInstancesEditorContextFactory {
    static func mainIcon(store: SettingsStore) -> IconEditorContextBox {
        IconEditorContextBox(SettingsIconEditorContext(store: store))
    }

    static func instance(
        _ instance: MenuBarInstance,
        store: SettingsStore
    ) -> IconEditorContextBox {
        let id = instance.id
        let fields = instance.content.ring ?? IconLayerFields(settings: store)
        return IconEditorContextBox(
            InstanceIconEditorContext(
                initial: fields,
                fallbackAppearance: .current(store)
            ) { newFields in
                guard var current = store.menuBarInstances.instances.first(where: { $0.id == id }) else {
                    return
                }
                current.content = .ring(newFields)
                store.updateMenuBarInstance(current)
            }
        )
    }
}

/// The placeholder row shown under the main icon while the page has no ring
/// instances. Kept as its own view so the empty state can be rendered and
/// tested without a materialised `List`.
struct IconInstancesEmptyRow: View {
    @EnvironmentObject private var localization: Localization

    var body: some View {
        Text(localization.string(.settingsAppIconEmpty))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsRowAnchor("appIcon.emptyState")
    }
}
