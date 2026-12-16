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
