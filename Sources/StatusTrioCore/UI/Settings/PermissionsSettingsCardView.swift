import AppKit
import SwiftUI

struct PermissionsSettingsCardView: View {
    @ObservedObject var localization: Localization
    @StateObject private var controller: PermissionsOverviewController
    @State private var refreshRotation: Double = 0
    @State private var isRefreshAnimating: Bool = false
    @State private var refreshFeedbackTask: Task<Void, Never>?
    @State private var showsHelperRemovalConfirmation = false
    @State private var helperRemovalFeatures: [HelperDependentFeature] = []
    @State private var showsHelperRemovalFailure = false

    init(
        localization: Localization,
        store: SettingsStore,
        statusStore: SystemStatusStore? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil,
        helper: PrivilegedHelperManager = .shared
    ) {
        self.localization = localization
        _controller = StateObject(
            wrappedValue: PermissionsOverviewController(
                statusStore: statusStore,
                settings: store,
                legacyChargeLimit: legacyChargeLimit,
                helper: helper
            )
        )
    }

    var body: some View {
        SettingsGroup(
            localization.string(.settingsPermissionsTitle),
            revealID: "general.group.permissions"
        ) {
            summaryRow
            SettingsDivider()
            permissionRow(
                kind: .location,
                symbol: "location.fill",
                tint: .blue,
                titleKey: .settingsPermissionsLocationTitle,
                descriptionKey: .settingsPermissionsLocationDescription
            )
            SettingsDivider()
            permissionRow(
                kind: .bluetooth,
                symbol: "dot.radiowaves.left.and.right",
                tint: .indigo,
                titleKey: .settingsPermissionsBluetoothTitle,
                descriptionKey: .settingsPermissionsBluetoothDescription
            )
            SettingsDivider()
            permissionRow(
                kind: .accessibility,
                symbol: "hand.raised.fill",
                tint: .purple,
                titleKey: .settingsPermissionsAccessibilityTitle,
                descriptionKey: .settingsPermissionsAccessibilityDescription
            )
            SettingsDivider()
            permissionRow(
                kind: .privilegedHelper,
                symbol: "bolt.shield.fill",
                tint: .orange,
                titleKey: .settingsPermissionsPowerHelperTitle,
                descriptionKey: .settingsPermissionsPowerHelperDescription
            )
            if controller.snapshot.privilegedHelper != .unavailable {
                helperUsageRow
            }
        }
        .onAppear {
            controller.refresh()
        }
        .onDisappear {
            refreshFeedbackTask?.cancel()
            refreshFeedbackTask = nil
            isRefreshAnimating = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.handleApplicationDidBecomeActive()
        }
        .alert(
            localization.string(.settingsPermissionsHelperRemovalConfirmTitle),
            isPresented: $showsHelperRemovalConfirmation
        ) {
            Button(
                localization.string(.settingsPermissionsHelperRemovalConfirmAction),
                role: .destructive
            ) {
                Task {
                    let removed = await controller.removePrivilegedHelper()
                    if !removed {
                        try? await Task.sleep(for: .milliseconds(200))
                        showsHelperRemovalFailure = true
                    }
                }
            }
            Button(localization.string(.commonCancel), role: .cancel) {}
        } message: {
            Text(helperRemovalConfirmationMessage)
        }
        .alert(
            localization.string(.settingsPermissionsHelperRemovalFailureTitle),
            isPresented: $showsHelperRemovalFailure
        ) {
            Button(localization.string(.settingsPermissionsHelperRemovalFailureDismiss), role: .cancel) {}
        } message: {
            Text(localization.string(.settingsPermissionsHelperRemovalFailureMessage))
        }
    }

    private var helperRemovalConfirmationMessage: String {
        guard !helperRemovalFeatures.isEmpty else {
            return localization.string(.settingsPermissionsHelperRemovalConfirmNone)
        }
        return localization.format(
            .settingsPermissionsHelperRemovalConfirmMessageFormat,
            joinedFeatureNames(helperRemovalFeatures)
        )
    }

    @ViewBuilder
    private var helperUsageRow: some View {
        let features = controller.helperDependentFeatures
        if features.isEmpty {
            SettingsHintRow(
                text: localization.string(.settingsPermissionsHelperUsageNone)
            )
        } else {
            SettingsHintRow(
                text: localization.format(
                    .settingsPermissionsHelperUsageList,
                    joinedFeatureNames(features)
                )
            )
        }
    }

    private func joinedFeatureNames(_ features: [HelperDependentFeature]) -> String {
        let names = features.map { localization.string($0.titleKey) }
        let formatter = ListFormatter()
        formatter.locale = localization.resolvedLanguage.locale
        return formatter.string(from: names) ?? names.joined(separator: ", ")
    }

    private var summaryRow: some View {
        let snapshot = controller.snapshot
        let subtitle: String
        if snapshot.allGranted {
            subtitle = localization.string(.settingsPermissionsAllReadyDescription)
        } else if snapshot.hasActionableUngranted {
            subtitle = String(
                format: localization.string(.settingsPermissionsSummaryFormat),
                snapshot.grantedCount,
                snapshot.totalCount
            )
        } else {
            subtitle = String(
                format: localization.string(.settingsPermissionsUnavailableRemainingFormat),
                snapshot.grantedCount,
                snapshot.totalCount
            )
        }
        return SettingsRow(
            "checkmark.shield.fill",
            tint: snapshot.allGranted ? .green : (snapshot.hasActionableUngranted ? .blue : .orange),
            title: localization.string(.settingsPermissionsOverviewTitle),
            subtitle: subtitle
        ) {
            HStack(spacing: 8) {
                Button {
                    triggerAnimatedRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(refreshRotation))
                }
                .buttonStyle(.borderless)
                .disabled(isRefreshAnimating)
                .help(localization.string(.settingsPermissionsRefresh))
                .accessibilityLabel(localization.string(.settingsPermissionsRefresh))

                Button(
                    controller.isGuiding
                        ? localization.string(.settingsPermissionsGuiding)
                        : (snapshot.allGranted
                            ? localization.string(.settingsPermissionsAllReadyAction)
                            : localization.string(.settingsPermissionsGuideAll))
                ) {
                    if controller.isGuiding {
                        controller.cancelGuidedAuthorization()
                    } else {
                        controller.startGuidedAuthorization()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!controller.isGuiding && !snapshot.hasActionableUngranted)
                .help(controller.isGuiding ? localization.string(.commonCancel) : "")
            }
        }
    }

    private func triggerAnimatedRefresh() {
        guard !isRefreshAnimating else { return }
        isRefreshAnimating = true
        withAnimation(.easeInOut(duration: 0.5)) {
            refreshRotation += 360
        }
        let start = ContinuousClock.now
        controller.refresh {
            refreshFeedbackTask?.cancel()
            refreshFeedbackTask = Task { @MainActor in
                let elapsed = start.duration(to: .now)
                let minimumFeedback: Duration = .milliseconds(500)
                if elapsed < minimumFeedback {
                    try? await Task.sleep(for: minimumFeedback - elapsed)
                }
                guard !Task.isCancelled else { return }
                isRefreshAnimating = false
            }
        }
    }

    private func permissionRow(
        kind: PermissionItemKind,
        symbol: String,
        tint: Color,
        titleKey: LocalizationKey,
        descriptionKey: LocalizationKey
    ) -> some View {
        let state = controller.snapshot.state(for: kind)
        return SettingsRow(
            symbol,
            tint: tint,
            title: localization.string(titleKey),
            subtitle: localization.string(descriptionKey)
        ) {
            HStack(spacing: 8) {
                statusBadge(for: state, kind: kind)
                if kind == .privilegedHelper,
                   controller.snapshot.privilegedHelperRegistered {
                    Button(localization.string(.settingsPermissionsActionRemoveHelper)) {
                        helperRemovalFeatures = controller.enabledHelperDependentFeatures()
                        showsHelperRemovalConfirmation = true
                    }
                    .controlSize(.small)
                }
                if let actionTitle = actionTitle(for: state, kind: kind) {
                    Button(actionTitle) {
                        controller.performAction(for: kind)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(for state: PermissionItemState, kind: PermissionItemKind) -> some View {
        let (text, color): (String, Color) = switch state {
        case .granted:
            (localization.string(.settingsPermissionsStatusGranted), .green)
        case .notDetermined:
            (
                kind == .privilegedHelper
                    ? localization.string(.settingsPermissionsStatusOptionalOff)
                    : localization.string(.settingsPermissionsStatusNotGranted),
                .secondary
            )
        case .deniedOrManual:
            (localization.string(.settingsPermissionsStatusNeedsSettings), .orange)
        case .requiresApproval:
            (localization.string(.settingsPermissionsStatusRequiresApproval), .orange)
        case .unavailable:
            (
                kind == .privilegedHelper
                    ? localization.string(.settingsPermissionsStatusUnsignedUnavailable)
                    : localization.string(.settingsPermissionsStatusUnavailable),
                .secondary
            )
        }

        HStack(spacing: 4) {
            if state == .granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
            } else if state == .deniedOrManual || state == .requiresApproval {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
            }
            Text(text)
                .font(.caption)
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(state == .notDetermined || state == .unavailable ? 0.10 : 0.14))
        )
    }

    private func actionTitle(for state: PermissionItemState, kind: PermissionItemKind) -> String? {
        switch state {
        case .granted:
            return kind == .privilegedHelper
                ? nil
                : localization.string(.settingsPermissionsActionDisableInSettings)
        case .unavailable:
            return nil
        case .notDetermined:
            return kind == .privilegedHelper
                ? localization.string(.settingsPermissionsActionEnable)
                : localization.string(.settingsPermissionsActionAuthorize)
        case .deniedOrManual, .requiresApproval:
            return localization.string(.settingsPermissionsActionOpenSettings)
        }
    }
}
