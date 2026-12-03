import Combine
import SwiftUI

struct GeneralSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var localization: Localization
    var globalShortcutController: GlobalShortcutController? = nil
    /// Used only to report which quick actions are available right now. Optional
    /// so previews/tests can render the pane without the full app graph.
    var statusStore: SystemStatusStore? = nil
    var chargeToFullNow: ChargeToFullNowController? = nil
    /// The Settings root supplies its stable session. Standalone panes own a local fallback.
    @StateObject private var transferSession: SettingsTransferSession
    /// Development-only window-size reset, supplied by the Settings window.
    var onResetWindowSize: () -> Void = {}

    init(
        store: SettingsStore,
        localization: Localization,
        globalShortcutController: GlobalShortcutController? = nil,
        statusStore: SystemStatusStore? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil,
        transferSession: SettingsTransferSession? = nil,
        onResetWindowSize: @escaping () -> Void = {}
    ) {
        self.store = store
        self.localization = localization
        self.globalShortcutController = globalShortcutController
        self.statusStore = statusStore
        self.chargeToFullNow = chargeToFullNow
        self.onResetWindowSize = onResetWindowSize
        _transferSession = StateObject(wrappedValue: transferSession ?? SettingsTransferSession(
            store: store, localization: localization
        ))
    }

    @ObservedObject private var launchAtLogin: LaunchAtLoginManager = .shared
    @ObservedObject private var updaterManager: UpdaterManager = .shared
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    /// Quick-action availability only. The page used to inherit these updates
    /// from the Settings root's whole-store observation; now it subscribes to
    /// exactly the two values the picker reads.
    @State private var canMuteSlice: Bool?
    @State private var wifiAvailableSlice: Bool?

    var body: some View {
        SettingsPage {
            systemGroup
            if AppMetadata.isDevelopmentBuild {
                windowResetGroup
            }
            quickActionsGroup
            SettingsTransferView(
                session: transferSession,
                localization: localization
            )
            analyticsGroup
            if updaterManager.canCheckForUpdates {
                updatesGroup
            }
        }
        .onAppear {
            launchAtLogin.refresh()
        }
        .onReceive(canMutePublisher) { canMuteSlice = $0 }
        .onReceive(wifiAvailablePublisher) { wifiAvailableSlice = $0 }
    }

    private var canMute: Bool {
        canMuteSlice ?? statusStore?.liveVolume.canMute ?? false
    }

    private var wifiAvailable: Bool {
        wifiAvailableSlice ?? ((statusStore?.snapshot.wifi.state ?? .unavailable) != .unavailable)
    }

    private var canMutePublisher: AnyPublisher<Bool, Never> {
        guard let statusStore else { return Empty().eraseToAnyPublisher() }
        return statusStore.$liveVolume.map(\.canMute).removeDuplicates().eraseToAnyPublisher()
    }

    private var wifiAvailablePublisher: AnyPublisher<Bool, Never> {
        guard let statusStore else { return Empty().eraseToAnyPublisher() }
        return statusStore.$snapshot
            .map { $0.wifi.state != .unavailable }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// "Follow System" reuses the shipped language option string, so the two
    /// menus read the same in every language (#406).
    private func appearanceLabel(_ appearance: StatusTrioAppearance) -> String {
        switch appearance {
        case .system: return localization.string(.settingsLanguageFollowSystem)
        case .light: return localization.string(.settingsAppearanceLight)
        case .dark: return localization.string(.settingsAppearanceDark)
        }
    }

    private var systemGroup: some View {
        // The pane is already "General", so the first card carries no repeated
        // section title.
        SettingsGroup {
            // Language
            SettingsRow(
                title: localization.string(.settingsLanguage),
                subtitle: localization.string(.settingsLanguageDescription),
                leading: { SettingsIcon(symbol: "globe", tint: .blue) },
                trailing: {
                    Picker(
                        localization.string(.settingsLanguage),
                        selection: Binding(
                            get: { localization.preference },
                            set: { localization.setPreference($0) }
                        )
                    ) {
                        Text(localization.string(.settingsLanguageFollowSystem))
                            .tag(LanguagePreference.system)

                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.nativeName)
                                .tag(LanguagePreference.language(lang))
                        }
                    }
                    .labelsHidden()
                    .settingsMenuPickerWidth()
                }
            )

            SettingsDivider()

            // Appearance (#406). Reuses the shipped "Appearance" title because
            // there is no separate Appearance page; the subtitle spells out
            // that icons keep following the system.
            SettingsMenuRow(
                symbol: "circle.lefthalf.filled",
                tint: .purple,
                title: localization.string(.settingsPageAppearance),
                subtitle: localization.string(.settingsAppearanceDescription),
                selection: $store.statusTrioAppearance,
                options: StatusTrioAppearance.allCases,
                label: { appearanceLabel($0) }
            )

            SettingsDivider()

            // Launch at Login
            VStack(alignment: .leading, spacing: 6) {
                SettingsToggleRow(
                    symbol: "power",
                    tint: .cyan,
                    title: localization.string(.settingsLaunchAtLogin),
                    subtitle: localization.string(.settingsLaunchAtLoginDescription),
                    isOn: launchAtLogin.isEnabledBinding
                )
                .disabled(!launchAtLogin.isAvailable)

                if launchAtLogin.status == .requiresApproval {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(localization.string(.settingsLaunchAtLoginRequiresApproval))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(localization.string(.settingsLaunchAtLoginOpenLoginItems)) {
                            launchAtLogin.openLoginItemsSettings()
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, SettingsMetrics.rowPaddingH)
                    .padding(.bottom, 6)
                }

                if launchAtLogin.didFailLastOperation {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                        Text(localization.string(.settingsLaunchAtLoginFailure))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, SettingsMetrics.rowPaddingH)
                    .padding(.bottom, 6)
                }
            }

        }
    }

    /// Development-only: snap the Settings window back to its default size so
    /// the responsive layouts can be re-checked at a known width.
    private var windowResetGroup: some View {
        SettingsGroup(localization.string(.menuWindow)) {
            SettingsRow(
                "macwindow",
                title: localization.string(.settingsResetWindowSize)
            ) {
                Button(localization.string(.settingsHardwareRingReset)) {
                    onResetWindowSize()
                }
                .controlSize(.small)
            }
        }
    }

    private var quickActionsGroup: some View {
        SettingsGroup(localization.string(.settingsQuickActionsTitle)) {
            if let globalShortcutController {
                ShortcutSettingsRow(
                    store: store,
                    controller: globalShortcutController,
                    localization: localization
                )

                SettingsDivider()
            }

            rightClickActionRow
        }
    }

    private var rightClickActionAvailability: MenuBarQuickActionAvailability {
        MenuBarQuickActionAvailability(
            lowPowerMode: store.controlsLowPowerMode && helper.isReady,
            chargeToFullNow: chargeToFullNow?.isSettingAvailable ?? false,
            mute: canMute,
            wifi: wifiAvailable
        )
    }

    /// Single-select right-click action (#209). The selected action's glyph is
    /// the row's tile; an unavailable selection shows a hint that a right-click
    /// will fall back to the menu rather than doing nothing.
    private var rightClickActionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsRow(
                store.menuBarRightClickAction.settingsSymbol,
                tint: .blue,
                title: localization.string(.menuBarRightClickAction),
                subtitle: localization.string(.menuBarRightClickActionDescription)
            ) {
                Picker(
                    localization.string(.menuBarRightClickAction),
                    selection: $store.menuBarRightClickAction
                ) {
                    ForEach(MenuBarRightClickAction.allCases) { action in
                        Text(localization.string(action.titleKey)).tag(action)
                    }
                }
                .labelsHidden()
                .settingsMenuPickerWidth()
            }

            if !rightClickActionAvailability.isAvailable(store.menuBarRightClickAction) {
                SettingsHintRow(text: localization.string(.menuBarRightClickUnavailableHint))
            }
        }
    }

    private var updatesGroup: some View {
        SettingsGroup(localization.string(.settingsUpdatesTitle)) {
            SettingsToggleRow(
                symbol: "arrow.triangle.2.circlepath",
                tint: .green,
                title: localization.string(.settingsUpdatesAutomatic),
                isOn: updaterManager.automaticallyChecksForUpdatesBinding
            )
        }
    }

    private var analyticsGroup: some View {
        SettingsGroup(localization.string(.settingsAnalyticsTitle)) {
            SettingsToggleRow(
                symbol: "chart.bar.xaxis",
                tint: .purple,
                title: localization.string(.onboardingAnalyticsToggle),
                subtitle: localization.string(.settingsAnalyticsDescription),
                isOn: Binding(
                    get: { store.sharesAnonymousAnalytics },
                    set: { store.setSharesAnonymousAnalytics($0) }
                )
            )

            SettingsDivider()

            Link(
                localization.string(.settingsAnalyticsPrivacyDetails),
                destination: URL(string: "https://github.com/lingyired/status-trio/blob/main/docs/privacy-telemetry.md")!
            )
            .font(.system(size: 11))
            .padding(.horizontal, SettingsMetrics.rowPaddingH)
            .padding(.vertical, 9)
        }
    }
}
