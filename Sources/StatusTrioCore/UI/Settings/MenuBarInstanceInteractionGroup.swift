import SwiftUI

/// The spacing and activation rows every menu-bar instance can edit.
///
/// The text-instance editor and the ring instance editor share this group so the
/// click menu behaves the same in both places. A text instance lays out its own
/// line and owns the inner padding and minimum width; a ring instance's width
/// comes from its rendered image, so its editor hides those two rows and keeps
/// only the activation row.
///
/// Known limitation: hover still resolves from `clickAction` (the runtime never
/// reads `hoverAction`), so there is no hover row. The right-click row is real:
/// the runtime resolves it per instance and falls back to the instance menu
/// when the chosen action cannot run.
struct MenuBarInstanceInteractionGroup: View {
    let instance: MenuBarInstance
    let localization: Localization
    /// Text instances size and pad a line of text, so they show the spacing
    /// rows. A ring instance is sized by its image and hides them.
    var showsLineSpacingRows: Bool = true
    /// The text page labels the group "Spacing & interaction". The ring editor
    /// already sits inside an "Interaction" segment, so it labels it that.
    var titleKey: LocalizationKey = .menuBarEditorSpacing
    let onChange: (MenuBarInstance) -> Void

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    /// The text-instance view nested this group under the spacing title, so its
    /// own title and rows must stay exactly as they are.
    var body: some View {
        SettingsGroup(L(titleKey)) {
            if showsLineSpacingRows {
                if isDoubleLine {
                    lineSpacingRow
                    SettingsDivider()
                }
                innerPaddingRow
                SettingsDivider()
                minimumWidthRow
                minimumWidthHintRow
                SettingsDivider()
            }
            activationRow
            SettingsDivider()
            rightClickRow
        }
        .settingsRowAnchor("menubar.interaction.group")
    }

    // MARK: - Line spacing

    private var isDoubleLine: Bool {
        instance.content.lines?.layoutMode.isDoubleLine ?? false
    }

    /// Only a two-row instance has a gap to adjust; a single line hides the row
    /// instead of offering a value that would change nothing.
    private var lineSpacingRow: some View {
        spacingSliderRow(
            symbol: "arrow.up.and.down.text.horizontal",
            tint: .indigo,
            title: L(.menuBarEditorLineSpacing),
            value: Binding(
                get: { instance.content.lines?.lineSpacing ?? 0 },
                set: { value in
                    onChange(MenuBarInstanceInteractionEdits.lineSpacing(value, in: instance))
                }
            ),
            range: MenuBarLineContent.lineSpacingRange,
            display: "\(Int((instance.content.lines?.lineSpacing ?? 0).rounded()))"
        )
        .settingsRowAnchor("menubar.interaction.lineSpacing")
    }

    private var innerPaddingRow: some View {
        spacingSliderRow(
            symbol: "rectangle.inset.filled",
            tint: .green,
            title: L(.menuBarEditorInnerPadding),
            value: Binding(
                get: { instance.content.lines?.innerPadding ?? 0 },
                set: { value in
                    onChange(MenuBarInstanceInteractionEdits.innerPadding(value.rounded(), in: instance))
                }
            ),
            range: 0...24,
            display: "\(Int(instance.content.lines?.innerPadding ?? 0))"
        )
        .settingsRowAnchor("menubar.interaction.innerPadding")
    }

    private var minimumWidthRow: some View {
        spacingSliderRow(
            symbol: "arrow.left.and.right",
            tint: .brown,
            title: L(.menuBarEditorMinimumWidth),
            value: Binding(
                get: { instance.content.lines?.minimumWidth ?? 0 },
                set: { value in
                    onChange(
                        MenuBarInstanceInteractionEdits.minimumWidth(
                            (value / 2).rounded() * 2,
                            in: instance
                        )
                    )
                }
            ),
            range: 0...400,
            display: "\(Int(instance.content.lines?.minimumWidth ?? 0))"
        )
        .settingsRowAnchor("menubar.interaction.minimumWidth")
    }

    private var minimumWidthHintRow: some View {
        SettingsHintRow(
            text: L(.menuBarEditorMinimumWidthHint)
        )
        .settingsRowAnchor("menubar.interaction.minimumWidthHint")
    }

    // MARK: - Activation

    private var activationRow: some View {
        SettingsRow("cursorarrow.click", tint: .pink, title: L(.menuBarEditorClick)) {
            activationMenu(current: instance.clickAction, allowExternal: true) { action, presentation in
                onChange(
                    MenuBarInstanceInteractionEdits.click(
                        action,
                        presentation: presentation,
                        in: instance
                    )
                )
            }
        }
        .settingsRowAnchor("menubar.interaction.click")
    }

    private var rightClickRow: some View {
        SettingsRow(
            "cursorarrow.click.2",
            tint: .purple,
            title: L(.menuBarEditorRightClick),
            subtitle: L(.menuBarEditorRightClickDescription)
        ) {
            Menu(rightClickLabel(instance.rightClick)) {
                Button(L(.menuBarEditorSameAsMain)) {
                    setRightClick(.sameAsMainIcon)
                }
                Divider()
                ForEach(MenuBarRightClickAction.allCases) { action in
                    Button(localization.string(action.titleKey)) {
                        setRightClick(.quickAction(action.rawValue))
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .settingsRowAnchor("menubar.interaction.rightClick")
    }

    private func setRightClick(_ value: InstanceRightClick) {
        onChange(MenuBarInstanceInteractionEdits.rightClick(value, in: instance))
    }

    private func rightClickLabel(_ value: InstanceRightClick) -> String {
        switch value {
        case .sameAsMainIcon:
            return L(.menuBarEditorSameAsMain)
        case .quickAction(let raw):
            let action = MenuBarRightClickAction(rawValue: raw) ?? .contextMenu
            return localization.string(action.titleKey)
        }
    }

    private func spacingSliderRow(
        symbol: String,
        tint: Color = .accentColor,
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: String
    ) -> some View {
        SettingsRow(symbol, tint: tint, title: title) {
            HStack(spacing: 8) {
                // No `step:` here: the default macOS slider draws a dotted
                // tick track when it has discrete steps. Round in the setter
                // instead, so the three rows share one flexible slider layout.
                Slider(value: value, in: range)
                    .frame(minWidth: 80, maxWidth: 160)
                    .accessibilityLabel(title)

                Text(display)
                    .monospacedDigit()
                    .frame(width: 32, alignment: .trailing)
            }
        }
    }

    /// The detail kinds the click menu offers, in menu order.
    static let detailRouteRaws = ["cpu", "gpu", "memory", "battery", "network", "disk", "fan"]

    private func activationMenu(
        current: InstanceActivation,
        allowExternal: Bool,
        onSelect: @escaping (InstanceActivation, InstanceDetailPresentation) -> Void
    ) -> some View {
        Menu(activationLabel(current)) {
            Button(L(.menuBarEditorNone)) { onSelect(.none, .detailOnly) }
            Button(L(.menuBarEditorSummaryPanel)) { onSelect(.panel("summary"), .detailOnly) }
            Divider()
            // A detail page on its own: the page owns the panel.
            ForEach(Self.detailRouteRaws, id: \.self) { raw in
                Button(detailLabel(raw)) {
                    onSelect(.panel(raw), .detailOnly)
                }
            }
            Divider()
            // The summary stays in the panel and the detail opens beside it.
            ForEach(Self.detailRouteRaws, id: \.self) { raw in
                Button(summaryAndDetailLabel(raw)) {
                    onSelect(.panel(raw), .withSummary)
                }
            }
            if allowExternal {
                Divider()
                Button(L(.menuBarEditorAppSettings)) { onSelect(.openAppSettings, .detailOnly) }
                Button(L(.menuBarEditorActivityMonitor)) { onSelect(.openActivityMonitor, .detailOnly) }
                Button(L(.menuBarEditorWifiSettings)) { onSelect(.openSystemSettings(.wifi), .detailOnly) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    /// The label of the side-by-side variant in the click menu.
    private func summaryAndDetailLabel(_ raw: String) -> String {
        localization.format(.menuBarEditorSummaryAndDetailFormat, detailLabel(raw))
    }

    private func activationLabel(_ activation: InstanceActivation) -> String {
        switch activation {
        case .none: return L(.menuBarEditorNone)
        case .sameAsMainIcon: return L(.menuBarEditorSameAsMain)
        case .panel(let raw):
            if raw == "summary" {
                return localization.format(.menuBarEditorPanelFormat, L(.menuBarEditorSummaryPanel))
            }
            if instance.detailPresentation == .withSummary {
                return summaryAndDetailLabel(raw)
            }
            return detailLabel(raw)
        case .openAppSettings: return L(.menuBarEditorAppSettings)
        case .openActivityMonitor: return L(.menuBarEditorActivityMonitor)
        case .openSystemSettings(let pane):
            return localization.format(.menuBarEditorSystemSettingsFormat, pane.rawValue)
        }
    }

    private func detailName(_ raw: String) -> String {
        switch raw {
        case "cpu": return L(.hardwareDetailTitleCPU)
        case "gpu": return L(.hardwareDetailTitleGPU)
        case "memory": return L(.hardwareDetailTitleMemory)
        case "battery": return L(.batteryDetailsTitle)
        case "network": return L(.hardwareDetailTitleNetwork)
        case "disk": return L(.hardwareDetailTitleDisk)
        case "fan": return L(.hardwareMonitorFan)
        default: return raw
        }
    }

    private func detailLabel(_ raw: String) -> String {
        if raw == "battery" { return detailName(raw) }
        return localization.format(.menuBarEditorDetailFormat, detailName(raw))
    }
}

extension MenuBarInstanceInteractionGroup {
    /// The ring editor's interaction segment: the activation row only, wired
    /// straight into the store.
    ///
    /// The ring page builds its segment through this initializer and the
    /// rendered tests invoke the resulting `onChange`, so both keep exercising
    /// the same write-back instead of the test repeating
    /// `store.updateMenuBarInstance` on its own.
    @MainActor
    init(ringInstance: MenuBarInstance, localization: Localization, store: SettingsStore) {
        self.init(
            instance: ringInstance,
            localization: localization,
            showsLineSpacingRows: false,
            titleKey: .settingsAppIconSegmentInteraction,
            onChange: { store.updateMenuBarInstance($0) }
        )
    }
}

/// Pure edits behind the interaction group.
///
/// Keeping the clamps and rounding here lets both editors write the same values
/// without either one owning the other's model, and it gives the ring editor a
/// testable transformation that leaves the ring fields untouched.
enum MenuBarInstanceInteractionEdits {
    static func click(
        _ action: InstanceActivation,
        presentation: InstanceDetailPresentation = .detailOnly,
        in instance: MenuBarInstance
    ) -> MenuBarInstance {
        var updated = instance
        updated.clickAction = action
        updated.detailPresentation = Self.normalizedPresentation(presentation, for: action)
        return updated
    }

    /// Only a detail route can be shown beside the summary; the summary and
    /// external-app actions always reset to the plain detail mode so a stale
    /// value cannot survive a change of click action.
    static func normalizedPresentation(
        _ presentation: InstanceDetailPresentation,
        for action: InstanceActivation
    ) -> InstanceDetailPresentation {
        guard case let .panel(raw) = action, raw != "summary" else { return .detailOnly }
        return presentation
    }

    static func rightClick(_ value: InstanceRightClick, in instance: MenuBarInstance) -> MenuBarInstance {
        var updated = instance
        updated.rightClick = value
        return updated
    }

    static func innerPadding(_ value: Double, in instance: MenuBarInstance) -> MenuBarInstance {
        guard var lines = instance.content.lines else { return instance }
        lines.innerPadding = min(24, max(0, value))
        var updated = instance
        updated.content = .lines(lines)
        return updated
    }

    /// Rounds the gap to whole points: a half-point gap on a 2x display shifts
    /// the second row off the pixel grid and undoes the crisp rows it separates.
    static func lineSpacing(_ value: Double, in instance: MenuBarInstance) -> MenuBarInstance {
        guard var lines = instance.content.lines else { return instance }
        lines.lineSpacing = MenuBarLineContent.clampedLineSpacing(value.rounded())
        var updated = instance
        updated.content = .lines(lines)
        return updated
    }

    static func minimumWidth(_ width: Double, in instance: MenuBarInstance) -> MenuBarInstance {
        guard var lines = instance.content.lines else { return instance }
        lines.minimumWidth = width <= 0 ? nil : min(400, max(20, width))
        var updated = instance
        updated.content = .lines(lines)
        return updated
    }
}
