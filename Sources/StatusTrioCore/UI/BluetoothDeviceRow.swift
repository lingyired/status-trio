import SwiftUI

enum BluetoothDeviceRowExternalStatusPresentation {
    static func text(
        _ status: NearbyBLEPanelRowStatus,
        unavailable: String,
        notNearby: String
    ) -> String? {
        switch status {
        case let .battery(level): "\(level)%"
        case .unavailable: unavailable
        case .notNearby: notNearby
        case .pending: nil
        }
    }

    static func accessibilityValue(
        _ status: NearbyBLEPanelRowStatus,
        unavailable: String,
        notNearby: String
    ) -> String {
        text(status, unavailable: unavailable, notNearby: notNearby) ?? ""
    }
}

/// One paired-device row. The status panel's list and the detail page share it
/// so the two surfaces cannot drift, and a device the report carries no level
/// for simply draws no battery text.
///
/// The row is a pure function of its inputs: which action is in flight (or which
/// failure is on screen), and whether it is currently asking to confirm a
/// disconnect. The controller owns that confirmation, so the question cannot
/// outlive the panel that asked it.
///
/// A connected device is drawn the way Apple marks the control in use: its glyph
/// on a solid accent tile, its name in semibold. That is what says "connected" —
/// the row does not also spell it out or repeat it with a checkmark, which leaves
/// its trailing space to the battery level and to whatever an action is doing.
struct BluetoothDeviceRow: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization
    let device: BluetoothDevice
    let batteryLevels: [String: BluetoothBatteryLevel]
    var mobileMetadataByDeviceID: [String: MobileBatterySnapshot] = [:]
    var nearbyMetadataByDeviceID: [String: NearbyBLEPanelRow] = [:]
    var appleStatusByDeviceID: [String: NearbyBLEPanelRowStatus] = [:]
    var canonicalStatusByDeviceID: [String: NearbyBLEPanelRowStatus] = [:]
    var listeningMode: BluetoothListeningModePresentation? = nil
    var onSelectListeningMode: (BluetoothListeningMode) -> Void = { _ in }
    /// Drawn for a cached, connected AirPods row whose battery is still being
    /// read: keeps the two-line height so the row does not grow when the level
    /// lands.
    var showsBatteryPlaceholder = false
    let actionState: BluetoothDeviceActionState?
    let isConfirmingDisconnect: Bool
    let onPerformAction: () -> Void
    let onRequestDisconnect: () -> Void
    let onCancelDisconnect: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            deviceRow
            if device.isHuaweiAudio || device.isRedmiAudio || device.isOppoAudio,
               let listeningMode, listeningMode.isControllable {
                BluetoothListeningModeControl(
                    presentation: listeningMode,
                    onSelect: onSelectListeningMode
                )
                .padding(.leading, BluetoothPanelMetrics.iconColumnWidth + BluetoothPanelMetrics.iconTextSpacing)
            }
        }
    }

    @ViewBuilder
    private var deviceRow: some View {
        let status = BluetoothDeviceActionPolicy.status(for: device, actionState: actionState)
        if isConfirmingDisconnect {
            HStack(spacing: BluetoothPanelMetrics.iconTextSpacing) {
                badge
                name
                Spacer(minLength: 8)
                Text(localization.string(.bluetoothActionConfirmDisconnect))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button(localization.string(.bluetoothActionDisconnect), action: onPerformAction)
                    .buttonStyle(.panelHover)
                    .font(.caption.weight(panelBoldText ? .semibold : .regular))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                Button(localization.string(.bluetoothActionCancel), action: onCancelDisconnect)
                    .buttonStyle(.panelHover)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .contain)
        } else if BluetoothDeviceActionPolicy.isActionable(device) {
            Button(action: { handleTap() }) {
                rowContent(status)
            }
            .buttonStyle(.panelHover)
            // The component layout's extra bottom room belongs to the list
            // rhythm, not the row content: kept inside the label it made the
            // hover wash sit low around the text (#432).
            .padding(.bottom, rowContentBottomPadding)
            .disabled(isActionInFlight)
            .help(actionHelp)
            .accessibilityElement(children: .combine)
            .accessibilityValue(rowAccessibilityValue)
            .accessibilityHint(actionHelp)
        } else {
            rowContent(status)
                .padding(.bottom, rowContentBottomPadding)
                .accessibilityElement(children: .combine)
                .accessibilityValue(rowAccessibilityValue)
        }
    }

    /// The extra bottom room only the two-line component layout gets. Applied
    /// outside the row content so a hover wash stays centred on the text.
    private var rowContentBottomPadding: CGFloat {
        switch BluetoothDevicePresentation.batteryLayout(
            for: device,
            batteryLevels: batteryLevels
        ) {
        case .inline:
            return showsBatteryPlaceholder ? BluetoothPanelMetrics.componentRowBottomPadding : 0
        case .components:
            return BluetoothPanelMetrics.componentRowBottomPadding
        }
    }

    /// The row's content, whichever of the two layouts it uses. The interactive
    /// and read-only forms share it so they cannot drift.
    @ViewBuilder
    private func rowContent(_ status: BluetoothDeviceRowStatus) -> some View {
        switch BluetoothDevicePresentation.batteryLayout(
            for: device,
            batteryLevels: batteryLevels
        ) {
        case .inline:
            if showsBatteryPlaceholder {
                componentContent(status)
            } else {
                inlineContent(status)
            }
        case .components:
            componentContent(status)
        }
    }

    /// The ordinary single-line row: the whole-device level, if any, sits at the
    /// trailing end of the name's line. A device with no component channels uses
    /// this unchanged, so ordinary Bluetooth devices cannot regress.
    private func inlineContent(_ status: BluetoothDeviceRowStatus) -> some View {
        HStack(spacing: BluetoothPanelMetrics.iconTextSpacing) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                name
                mobileDetails
            }

            Spacer(minLength: 8)

            if let externalBatteryStatus {
                if let text = externalStatusText(for: externalBatteryStatus) {
                    Text(text)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            } else {
                batteryText
                trailingStatus(status)
            }
        }
        .contentShape(Rectangle())
    }

    /// The two-line row a component-battery device gets. The badge owns the icon
    /// column and the whole height; the name and the component levels stack in the
    /// middle, the levels starting under the name rather than under the badge. The
    /// trailing status sits beside that stack, so — like the badge — it is centred
    /// on the whole row rather than pinned to the name's line. The level never
    /// competes with the name for width.
    private func componentContent(_ status: BluetoothDeviceRowStatus) -> some View {
        HStack(alignment: .center, spacing: BluetoothPanelMetrics.iconTextSpacing) {
            badge

            VStack(alignment: .leading, spacing: BluetoothPanelMetrics.componentBatteryLineSpacing) {
                name
                batteryText
                mobileDetails
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingStatus(status)
        }
        .contentShape(Rectangle())
    }

    /// The row's trailing edge. Only a state the row has to say in words (an action
    /// in flight, a failure) draws here; a plain connected device shows nothing,
    /// because the left badge's solid accent tile already says "connected" and a
    /// checkmark would only repeat it. Both layouts place this text at the trailing
    /// edge, vertically centred on the row: it belongs to the whole device, not to
    /// the name's line alone.
    @ViewBuilder
    private func trailingStatus(_ status: BluetoothDeviceRowStatus) -> some View {
        if status.drawsText {
            statusText(status)
        }
    }

    /// The device's glyph in the section's own icon column. A connected device is
    /// drawn the way Apple marks the control in use — a solid accent fill with a
    /// white glyph — rather than a faint accent tint under an accent glyph, which
    /// read as low-contrast whenever the accent was dark or pale.
    private var badge: some View {
        ZStack {
            Circle()
                .fill(
                    device.isConnected
                        ? Color.accentColor
                        : Color.secondary.opacity(0.14)
                )
            Image(systemName: BluetoothDeviceRowIcon.symbolName(for: device))
                .foregroundStyle(device.isConnected ? Color.white : Color.secondary)
        }
        .frame(
            width: BluetoothPanelMetrics.iconColumnWidth,
            height: BluetoothPanelMetrics.iconColumnWidth
        )
        .accessibilityHidden(true)
    }

    private var name: some View {
        Text(device.name)
            .font(.body.weight(device.isConnected && panelBoldText ? .semibold : .regular))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    @ViewBuilder
    private var mobileDetails: some View {
        if let snapshot = mobileMetadataByDeviceID[device.id] {
            MobileBatteryDeviceRows(snapshot: snapshot)
        }
    }

    private var externalBatteryStatus: NearbyBLEPanelRowStatus? {
        BluetoothDeviceListPresentation.externalBatteryStatus(
            for: device,
            canonicalStatus: canonicalStatusByDeviceID[device.id],
            nearbyStatus: nearbyMetadataByDeviceID[device.id]?.presentationStatus,
            appleStatus: appleStatusByDeviceID[device.id]
        )
    }

    private func externalStatusText(for status: NearbyBLEPanelRowStatus) -> String? {
        BluetoothDeviceRowExternalStatusPresentation.text(
            status,
            unavailable: localization.string(.bluetoothNearbyBLEUnavailable),
            notNearby: localization.string(.bluetoothNearbyBLENotNearby)
        )
    }

    /// The level as the report's pieces. The charging case is drawn as its glyph
    /// rather than spelled out, so the row is not carrying a word no localization
    /// translates.
    @ViewBuilder
    private var batteryText: some View {
        if let segments = BluetoothDevicePresentation.batteryLevelSegments(
            for: device,
            batteryLevels: batteryLevels
        ) {
            BluetoothBatteryLevelText.drawn(segments)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // The glyph is drawn inside the text run and carries no label of
                // its own, so the run is taken out of the combined element and
                // read back from its text form, in `rowAccessibilityValue`.
                .accessibilityHidden(true)
        } else if showsBatteryPlaceholder {
            // Same line height as the real level text so the row does not resize
            // when the fresh battery reading replaces this bar.
            Text(verbatim: "100%")
                .font(.caption.monospacedDigit())
                .hidden()
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 54, height: 9)
                }
                .accessibilityHidden(true)
        }
    }

    /// Only the states `drawsText` accepts reach this: what the row cannot say by
    /// appearance alone.
    @ViewBuilder
    private func statusText(_ status: BluetoothDeviceRowStatus) -> some View {
        switch status {
        case .connecting:
            workingLabel(localization.string(.bluetoothStateConnecting))
        case .disconnecting:
            workingLabel(localization.string(.bluetoothStateDisconnecting))
        case .connectFailed:
            failureLabel(localization.string(.bluetoothStateConnectFailed))
        case .disconnectFailed:
            failureLabel(localization.string(.bluetoothStateDisconnectFailed))
        case .connected, .notConnected:
            EmptyView()
        }
    }

    /// What the row says about itself beyond the text a screen reader can read on
    /// its own: the connection state the glyph and the checkmark carry visually,
    /// and the level.
    ///
    /// The level belongs here because its charging-case glyph is drawn inside a
    /// `Text` run and has no label of its own: a combined element would otherwise
    /// announce the case's percentage with nothing saying what it belongs to.
    private var rowAccessibilityValue: String {
        if let externalBatteryStatus {
            return BluetoothDeviceRowExternalStatusPresentation.accessibilityValue(
                externalBatteryStatus,
                unavailable: localization.string(.bluetoothNearbyBLEUnavailable),
                notNearby: localization.string(.bluetoothNearbyBLENotNearby)
            )
        }
        let state = stateAccessibilityValue
        guard let level = BluetoothDevicePresentation.batteryLevel(for: device, batteryLevels: batteryLevels) else {
            return state
        }
        guard let text = level.segments?.plainText else { return state }
        // The bolt is drawn inside the text run but carries no word of its own, so
        // the charging state is announced here, localized, instead of leaving a
        // silent glyph. Non-charging and unknown levels read exactly as before.
        guard level.hasVisibleCharging else {
            return "\(state), \(text)"
        }
        let charging = localization.string(.settingsBatteryMarkerCharging)
        return "\(state), \(text), \(charging)"
    }

    /// What this row's status says, for the accessibility value that replaced the
    /// visible word.
    private var stateAccessibilityValue: String {
        switch BluetoothDeviceActionPolicy.status(for: device, actionState: actionState) {
        case .connected:
            localization.string(.bluetoothConnected)
        case .notConnected:
            localization.string(.bluetoothNotConnected)
        case .connecting:
            localization.string(.bluetoothStateConnecting)
        case .disconnecting:
            localization.string(.bluetoothStateDisconnecting)
        case .connectFailed:
            localization.string(.bluetoothStateConnectFailed)
        case .disconnectFailed:
            localization.string(.bluetoothStateDisconnectFailed)
        }
    }

    private func workingLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityLabel(text)
    }

    private func failureLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.red)
            .lineLimit(1)
    }

    /// Whether an action is already running for this device. A failure that is
    /// still on screen is not in flight: tapping it retries.
    private var isActionInFlight: Bool {
        switch actionState {
        case .connecting, .disconnecting: true
        case .failed, .none: false
        }
    }

    private var actionHelp: String {
        BluetoothDeviceActionPolicy.action(for: device) == .connect
            ? localization.string(.bluetoothActionConnect)
            : localization.string(.bluetoothActionDisconnect)
    }

    private func handleTap() {
        guard !isActionInFlight else { return }
        if BluetoothDeviceActionPolicy.requiresConfirmation(for: device) {
            onRequestDisconnect()
        } else {
            onPerformAction()
        }
    }
}
