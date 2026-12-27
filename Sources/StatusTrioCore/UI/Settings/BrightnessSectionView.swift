import AppKit
import Combine
import SwiftUI

/// The Brightness settings tab (#241/#239).
///
/// One row per connected display: a "show in the status panel" toggle and, for
/// external displays, the brightness backend choice (direct DDC or the optional
/// BetterDisplay backend). Built-in displays are fixed to DisplayServices, so
/// their row carries a read-only note instead of a picker.
///
/// A closing note explains the DDC compatibility limit and points at
/// BetterDisplay, because a display whose vendor DDC dialect Status Trio cannot
/// speak is still adjustable through that app.
struct BrightnessSectionView: View {
    /// The BetterDisplay project site, linked from the compatibility note.
    static let betterDisplayWebsiteURL = URL(string: "https://betterdisplay.pro")

    /// Fixed width shared by the trailing controls so the visibility toggle,
    /// the per-display retry button and the BetterDisplay refresh line up
    /// column-for-column.
    private static let secondaryControlWidth: CGFloat = 40

    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @EnvironmentObject private var localization: Localization
    /// The page only reads brightness displays and the BetterDisplay catalog;
    /// unrelated snapshot publishes must not rebuild its rows.
    @State private var liveBrightnessSlice: BrightnessStatus?
    @State private var betterDisplayCatalogSlice: BetterDisplayCatalogUpdate?

    var body: some View {
        SettingsPage {
            panelVisibilityGroup
            displaysGroup
            scaleGroup
            compatibilityGroup
        }
        .onAppear {
            // Reading brightness is demand-gated: keep it alive only while this
            // tab is on screen, so browsing another tab stops the DDC reads.
            statusStore.setBrightnessSettingsVisible(true)
            // Load the BetterDisplay device list for the optional manual picker.
            statusStore.refreshBetterDisplayDevices()
        }
        .onDisappear {
            statusStore.setBrightnessSettingsVisible(false)
        }
        .onReceive(statusStore.$liveBrightness.removeDuplicates()) {
            liveBrightnessSlice = $0
        }
        .onReceive(statusStore.$betterDisplayState.removeDuplicates()) {
            betterDisplayCatalogSlice = $0
        }
    }

    private var liveBrightness: BrightnessStatus {
        liveBrightnessSlice ?? statusStore.liveBrightness
    }

    private var betterDisplayCatalog: BetterDisplayCatalogUpdate {
        betterDisplayCatalogSlice ?? statusStore.betterDisplayState
    }

    /// Quick show/hide of the whole brightness module in the status panel.
    private var panelVisibilityGroup: some View {
        SettingsGroup(
            localization.string(.settingsNetworkPanelGroup),
            revealID: "brightness.group.panel"
        ) {
            SettingsToggleRow(
                symbol: PopupSection.brightness.systemImage,
                tint: .orange,
                title: localization.string(.settingsPanelShowBrightness),
                subtitle: localization.string(.settingsPanelShowItemDescription),
                isOn: Binding(
                    get: { store.enabledPopupSections.contains(.brightness) },
                    set: { store.setPopupSection(.brightness, enabled: $0) }
                )
            )
        }
    }

    private var displays: [DisplayBrightness] {
        liveBrightness.displays
    }

    private var displaysGroup: some View {
        SettingsGroup(
            localization.string(.settingsBrightnessGroupTitle),
            footnote: localization.string(.settingsBrightnessDescription),
            revealID: "brightness.group.displays"
        ) {
            if displays.isEmpty {
                SettingsHintRow(text: localization.string(.settingsBrightnessEmpty))
            } else {
                ForEach(Array(displays.enumerated()), id: \.element.id) { index, display in
                    if index > 0 {
                        SettingsDivider()
                    }
                    displayRow(for: display)
                }
                if displays.contains(where: { !$0.isBuiltin }) {
                    SettingsDivider()
                    SettingsHintRow(text: localization.string(.settingsBrightnessAutomaticDescription))
                }
            }
        }
    }

    /// Closing note for displays Status Trio cannot drive directly: vendor DDC
    /// implementations differ, so the honest answer is to hand those displays to
    /// a dedicated app rather than claim full coverage.
    ///
    /// The link is its own button under the paragraph rather than an inline
    /// `subtitleLink`: that keeps only the link tappable and stops a long label
    /// from breaking mid-word inside the sentence.
    private var compatibilityGroup: some View {
        SettingsGroup {
            SettingsCustomRow(
                title: localization.string(.settingsBrightnessCompatibilityTitle),
                subtitle: localization.string(.settingsBrightnessCompatibilityDescription),
                leading: {
                    SettingsIcon(symbol: "questionmark.circle", tint: .secondary)
                },
                content: {
                    Button(localization.string(.settingsBrightnessCompatibilityLink)) {
                        openBetterDisplayWebsite()
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                }
            )
        }
    }

    private func openBetterDisplayWebsite() {
        guard let url = Self.betterDisplayWebsiteURL else { return }
        NSWorkspace.shared.open(url)
    }

    @ViewBuilder
    private func displayRow(for display: DisplayBrightness) -> some View {
        SettingsRow(
            display.isBuiltin ? "laptopcomputer" : "display",
            tint: display.isBuiltin ? .teal : .orange,
            title: display.name,
            subtitle: display.isBuiltin
                ? localization.string(.settingsBrightnessInternalBackendDescription)
                : localization.string(.settingsBrightnessExternalBackendDescription)
        ) {
            HStack(spacing: 12) {
                if display.isBuiltin {
                    Text(localization.string(.settingsBrightnessBuiltIn))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                } else {
                    Picker(
                        localization.string(.settingsBrightnessBackend),
                        selection: backendBinding(for: display)
                    ) {
                        ForEach(externalBackendOptions, id: \.self) { backend in
                            Text(backendLabel(backend)).tag(backend)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .settingsMenuPickerWidth()
                    .accessibilityIdentifier("settings.brightness.backend.\(display.id)")

                    SpinningRefreshButton {
                        statusStore.retryBrightness(displayID: display.id)
                    } label: { degrees in
                        Image(systemName: "arrow.clockwise")
                            .rotationEffect(.degrees(degrees))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(width: Self.secondaryControlWidth)
                    .help(localization.string(.settingsBrightnessRetry))
                    .accessibilityLabel(localization.string(.settingsBrightnessRetry))
                    .accessibilityIdentifier("settings.brightness.retry.\(display.id)")
                    .disabled(
                        store.externalBrightnessConfiguration(for: display.id).backend == .disabled
                    )
                }

                Toggle(
                    localization.string(.settingsBrightnessGroupTitle),
                    isOn: Binding(
                        get: { !store.hiddenBrightnessDisplayIDs.contains(display.id) },
                        set: { store.setBrightnessDisplayHidden(display.id, hidden: !$0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: Self.secondaryControlWidth)
                .accessibilityIdentifier("settings.brightness.display.\(display.id)")
            }
        }

        if !display.isBuiltin, betterDisplayState(for: display).showsDisplayPicker {
            SettingsDivider()
            betterDisplayDisplayRow(for: display)
        }

        if !display.isBuiltin, shouldShowBetterDisplayHint(for: display) {
            SettingsDivider()
            SettingsHintRow(
                text: localization.string(.settingsBrightnessBackendBetterDisplayNeeded)
            )
        }
    }

    /// Manual BetterDisplay display picker (#313).
    ///
    /// The automatic mapper cannot resolve some panels (serial `0`, duplicate
    /// same-model units). Pinning an explicit UUID here bypasses the heuristic
    /// so those displays can still be driven through BetterDisplay.
    @ViewBuilder
    private func betterDisplayDisplayRow(for display: DisplayBrightness) -> some View {
        let state = betterDisplayState(for: display)
        SettingsRow(
            "display",
            tint: .blue,
            title: localization.string(.settingsBrightnessBetterDisplayDisplay)
        ) {
            HStack(spacing: 12) {
                Picker(
                    localization.string(.settingsBrightnessBetterDisplayDisplay),
                    selection: betterDisplayUUIDBinding(for: display)
                ) {
                    ForEach(state.pickerOptions) { option in
                        Text(displayOptionLabel(option, state: state)).tag(option.uuid)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .settingsMenuPickerWidth()
                .accessibilityIdentifier("settings.brightness.betterDisplay.display.\(display.id)")

                SpinningRefreshButton {
                    statusStore.refreshBetterDisplayDevices()
                } label: { degrees in
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(degrees))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(width: Self.secondaryControlWidth)
                .help(localization.string(.settingsBrightnessBetterDisplayRefresh))
                .accessibilityLabel(localization.string(.settingsBrightnessBetterDisplayRefresh))
                .accessibilityIdentifier("settings.brightness.betterDisplay.refresh.\(display.id)")
            }
        }

        SettingsDivider()
        SettingsHintRow(
            text: localization.string(.settingsBrightnessBetterDisplayManualHint)
        )
    }

    private func betterDisplayState(
        for display: DisplayBrightness
    ) -> BetterDisplayBrightnessSettingsState {
        let availability = betterDisplayCatalog.availability
        let loaded = availability == .available || availability == .deviceUnassociated
        return BetterDisplayBrightnessSettingsState(
            configuration: store.externalBrightnessConfiguration(for: display.id),
            devices: betterDisplayCatalog.devices,
            hasLoadedCatalog: loaded
        )
    }

    private func betterDisplayUUIDBinding(for display: DisplayBrightness) -> Binding<String?> {
        Binding(
            get: { store.externalBrightnessConfiguration(for: display.id).betterDisplayUUID },
            set: { uuid in
                store.setExternalBrightnessConfiguration(
                    ExternalBrightnessConfiguration(
                        backend: .betterDisplay,
                        betterDisplayUUID: uuid
                    ),
                    for: display.id
                )
            }
        )
    }

    private func displayOptionLabel(
        _ option: BetterDisplayDisplayPickerOption,
        state: BetterDisplayBrightnessSettingsState
    ) -> String {
        switch option {
        case .unassociated:
            return localization.string(.settingsBrightnessBetterDisplayAutomatic)
        case .device(let uuid, let name):
            return state.deviceLabel(uuid: uuid, name: name)
                ?? "\(localization.string(.settingsBrightnessBetterDisplayUnnamed)) · \(uuid.prefix(8))"
        case .unavailable(let uuid):
            return "\(localization.string(.settingsBrightnessBetterDisplayUnavailable)) · \(uuid.prefix(8))"
        case .saved(let uuid):
            return "\(localization.string(.settingsBrightnessBetterDisplaySaved)) · \(uuid.prefix(8))"
        }
    }

    /// The backend the row currently stores. External displays use direct DDC,
    /// BetterDisplay, or the explicit "Do Not Control" choice; built-in displays
    /// are excluded from the picker entirely.
    private func backendBinding(for display: DisplayBrightness) -> Binding<BrightnessBackend> {
        Binding(
            get: { store.externalBrightnessConfiguration(for: display.id).backend },
            set: { backend in
                let current = store.externalBrightnessConfiguration(for: display.id)
                let updated = ExternalBrightnessConfiguration(
                    backend: backend,
                    betterDisplayUUID: backend == .betterDisplay
                        ? current.betterDisplayUUID
                        : nil
                )
                store.setExternalBrightnessConfiguration(updated, for: display.id)
                if backend == .betterDisplay {
                    // The manual picker needs a fresh device catalog.
                    statusStore.refreshBetterDisplayDevices()
                }
            }
        )
    }

    private func backendLabel(_ backend: BrightnessBackend) -> String {
        switch backend {
        case .automatic:
            return localization.string(.brightnessBackendAutomatic)
        case .directDDC, .displayServices:
            return localization.string(.brightnessBackendDirectDDC)
        case .betterDisplay:
            return localization.string(.brightnessBackendBetterDisplay)
        case .disabled:
            return localization.string(.externalControlDisabled)
        }
    }

    /// External displays default to automatic. DisplayServices is built-in only.
    /// "Do Not Control" is the per-display escape hatch for a monitor whose DDC
    /// probing disturbs the display.
    private var externalBackendOptions: [BrightnessBackend] {
        [.automatic, .directDDC, .betterDisplay, .disabled]
    }

    /// When BetterDisplay is selected but the app is not running (or its
    /// notification integration is off) the row explains why the panel row
    /// reads "Requires BetterDisplay".
    private func shouldShowBetterDisplayHint(for display: DisplayBrightness) -> Bool {
        guard store.externalBrightnessConfiguration(for: display.id).backend == .betterDisplay
        else { return false }
        return betterDisplayCatalog.availability == .appAbsent
    }

    /// Opt-in: use BetterDisplay's combined-brightness scale (issue #344). Only
    /// meaningful when BetterDisplay is installed; the toggle is disabled
    /// otherwise.
    private var scaleGroup: some View {
        SettingsGroup(
            localization.string(.settingsBrightnessGroupBetterDisplay),
            revealID: "brightness.group.betterDisplay"
        ) {
            SettingsToggleRow(
                symbol: "circle.lefthalf.filled",
                tint: .indigo,
                title: localization.string(.settingsBrightnessUseBetterDisplayCombined),
                subtitle: isBetterDisplayInstalled
                    ? localization.string(.settingsBrightnessUseBetterDisplayCombinedDescription)
                    : localization.string(.settingsBrightnessUseBetterDisplayCombinedNeedsApp),
                isOn: Binding(
                    get: { store.useBetterDisplayCombinedBrightness },
                    set: { store.useBetterDisplayCombinedBrightness = $0 }
                )
            )
            .disabled(!isBetterDisplayInstalled)
        }
    }

    private var isBetterDisplayInstalled: Bool {
        NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "pro.betterdisplay.BetterDisplay"
        ) != nil
    }
}
