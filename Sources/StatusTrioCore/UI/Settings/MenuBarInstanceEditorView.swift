import AppKit
import SwiftUI

/// Edits the selected menu-bar instance.
///
/// The editor is a normal Settings page column: the item's basics, its two
/// rows, and the line-level styling and interaction settings. Element editing
/// opens in a popover from the element's chip, keeping the row itself compact.
/// The live preview stays pinned above the page. Nothing here depends on a
/// separate palette column or an implicit "selected row"; every control says
/// which instance and which row it edits.
struct MenuBarInstanceEditorView: View {
    @ObservedObject var model: MenuBarInstanceEditorModel
    /// Live battery state for the "跟随数据源" preview colour. It is read, not
    /// observed, so ordinary status ticks do not rebuild the whole editor.
    let statusStore: SystemStatusStore
    let localization: Localization

    @State private var selectedSlot: MenuBarLineSlot = .top
    @State private var selectedElementID: UUID?

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    var body: some View {
        Group {
            basicsGroup
            contentGroup
            paletteGroup
            rowStyleGroup
            spacingAndInteractionGroup
        }
        .onAppear { adoptLiveBattery() }
        .onReceive(statusStore.$snapshot) { _ in adoptLiveBattery() }
        .onReceive(statusStore.highPowerMode.$isHighPowerMode) { _ in adoptLiveBattery() }
    }

    /// The inspector's inherited battery colour must match the ring's current
    /// status colour, so the editor adopts the same battery snapshot the
    /// status items render from.
    private func adoptLiveBattery() {
        model.updateLiveBattery(
            statusStore.snapshot.battery,
            isHighPowerMode: statusStore.highPowerMode.isHighPowerMode
        )
    }

    // MARK: - Basics

    private var basicsGroup: some View {
        SettingsGroup {
            SettingsRow("tag", tint: .blue, title: L(.menuBarEditorName)) {
                TextField(L(.menuBarEditorUntitled), text: Binding(
                    get: {
                        MenuBarInstanceNaming.editingName(
                            for: model.instance,
                            localization: localization
                        )
                    },
                    set: {
                        model.setName(
                            $0,
                            defaultPresetName: MenuBarInstanceNaming.defaultName(
                                for: model.instance,
                                localization: localization
                            )
                        )
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100, maxWidth: 180)
                .accessibilityLabel(L(.menuBarEditorName))
            }

            SettingsDivider()

            SettingsRow("rectangle.split.2x1", tint: .indigo, title: L(.menuBarEditorLayout)) {
                ViewThatFits(in: .horizontal) {
                    layoutSegmentedPicker
                    layoutMenuPicker
                }
            }
        }
    }

    private var layoutBinding: Binding<MenuBarLayoutMode> {
        Binding(
            get: { model.instance.layoutMode },
            set: { mode in
                model.setLayoutMode(mode)
                if mode == .singleLine {
                    selectedSlot = .top
                    selectedElementID = nil
                }
            }
        )
    }

    @ViewBuilder
    private var layoutOptions: some View {
        Text(L(.menuBarEditorSingleLine)).tag(MenuBarLayoutMode.singleLine)
        Text(L(.menuBarEditorDoubleLine)).tag(MenuBarLayoutMode.doubleLine)
        Text(L(.menuBarEditorDoubleLineLargeTop)).tag(MenuBarLayoutMode.doubleLineLargeTop)
        Text(L(.menuBarEditorDoubleLineLargeBottom)).tag(MenuBarLayoutMode.doubleLineLargeBottom)
    }

    private var layoutSegmentedPicker: some View {
        Picker("", selection: layoutBinding) {
            layoutOptions
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(minWidth: 250, maxWidth: 340, alignment: .trailing)
    }

    private var layoutMenuPicker: some View {
        Picker("", selection: layoutBinding) {
            layoutOptions
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 150, alignment: .trailing)
    }

    // MARK: - Content

    private var contentGroup: some View {
        SettingsGroup(
            L(.menuBarEditorStrip),
            footnote: L(.menuBarEditorSelectHint)
        ) {
            MenuBarRowCanvasView(
                model: model,
                slot: .top,
                title: L(.menuBarEditorTopRow),
                localization: localization,
                selectedSlot: $selectedSlot,
                selectedElementID: $selectedElementID
            )

            if model.instance.layoutMode.isDoubleLine {
                SettingsDivider()
                MenuBarRowCanvasView(
                    model: model,
                    slot: .bottom,
                    title: L(.menuBarEditorBottomRow),
                    localization: localization,
                    selectedSlot: $selectedSlot,
                    selectedElementID: $selectedElementID
                )

            }

            if !refreshFrequencyText.isEmpty {
                SettingsDivider()
                SettingsHintRow(text: refreshFrequencyText)
            }
        }
    }

    private var refreshFrequencyText: String {
        var seen = Set<String>()
        var parts: [String] = []
        for metric in model.instance.allMetrics.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let seconds = model.refreshSeconds(for: metric) else { continue }
            let title = L(MenuBarMetricRegistry.titleKey(for: metric))
            let entry = localization.format(.menuBarEditorRefreshSecondsFormat, title, seconds)
            if seen.insert(entry).inserted {
                parts.append(entry)
            }
        }
        guard !parts.isEmpty else { return "" }
        return localization.format(.menuBarEditorRefreshSummary, parts.joined(separator: " · "))
    }

    private var paletteGroup: some View {
        MenuBarElementPalette(
            model: model,
            localization: localization,
            selectedSlot: $selectedSlot,
            selectedElementID: $selectedElementID
        )
    }

    // MARK: - Row style

    /// Product exception: this editor keeps a distinct functional tint per row
    /// so its long control list can be scanned by color. This exception is
    /// documented in docs/design/STATUS-TRIO-DESIGN-SYSTEM.md; ordinary
    /// settings rows still use the system accent.
    private var rowStyleGroup: some View {
        SettingsGroup(L(.menuBarEditorRowStyle)) {
            if model.instance.layoutMode.isDoubleLine {
                SettingsRow("rectangle.split.2x1", tint: .indigo, title: L(.menuBarEditorApplyTo)) {
                    Picker("", selection: Binding(
                        get: { selectedSlot },
                        set: { slot in
                            selectedSlot = slot
                            selectedElementID = nil
                        }
                    )) {
                        Text(L(.menuBarEditorTopRow)).tag(MenuBarLineSlot.top)
                        Text(L(.menuBarEditorBottomRow)).tag(MenuBarLineSlot.bottom)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160, alignment: .trailing)
                    .accessibilityLabel(L(.menuBarEditorApplyTo))
                }

                SettingsDivider()
            }

            SettingsToggleRow(symbol: "bold", tint: .orange, title: L(.menuBarEditorBold), isOn: Binding(
                get: { currentLine?.isBold ?? false },
                set: { model.setBold($0, slot: selectedSlot) }
            ))

            SettingsDivider()

            SettingsToggleRow(symbol: "textformat.123", tint: .teal, title: L(.menuBarEditorMonospaced), isOn: Binding(
                get: { currentLine?.usesMonospacedDigits ?? true },
                set: { model.setMonospacedDigits($0, slot: selectedSlot) }
            ))

            SettingsDivider()

            SettingsRow("textformat.size", tint: .purple, title: L(.menuBarEditorFontSize)) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { fontSizeValue },
                            set: { model.setFontSize($0.rounded(), slot: selectedSlot) }
                        ),
                        in: 8...18
                    )
                    .frame(minWidth: 90, maxWidth: 160)
                    .accessibilityLabel(L(.menuBarEditorFontSize))

                    Text("\(Int(fontSizeValue))")
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)

                    Button(L(.iconDesignerControlAutomatic)) {
                        model.setFontSize(nil, slot: selectedSlot)
                    }
                    .buttonStyle(.borderless)
                    .disabled(currentLine?.fontSize == nil)
                }
            }

            SettingsDivider()

            SettingsRow("textformat", tint: .blue, title: L(.menuBarEditorFontFamily)) {
                MenuBarFontFamilyPicker(
                    localization: localization,
                    family: Binding(
                        get: { currentLine?.fontFamily },
                        set: { model.setFontFamily($0, slot: selectedSlot) }
                    )
                )
            }

            SettingsDivider()

            SettingsRow("text.alignleft", tint: .cyan, title: L(.menuBarEditorAlignment)) {
                Picker("", selection: Binding(
                    get: { currentLine?.alignment ?? .leading },
                    set: { model.setAlignment($0, slot: selectedSlot) }
                )) {
                    Text(L(.menuBarEditorLeading)).tag(LineAlignment.leading)
                    Text(L(.menuBarEditorCenter)).tag(LineAlignment.center)
                    Text(L(.menuBarEditorTrailing)).tag(LineAlignment.trailing)
                }
                .labelsHidden()
                .frame(width: 120, alignment: .trailing)
                .accessibilityLabel(L(.menuBarEditorAlignment))
            }
        }
    }

    private var fontSizeValue: Double {
        currentLine?.fontSize ?? model.instance.layoutMode.defaultFontSize(isTopRow: selectedSlot == .top)
    }

    private var currentLine: MenuBarLine? {
        switch selectedSlot {
        case .top: return model.instance.top
        case .bottom: return model.instance.bottom
        }
    }

    // MARK: - Spacing and interaction

    private var spacingAndInteractionGroup: some View {
        SettingsGroup(L(.menuBarEditorSpacing)) {
            spacingSliderRow(
                symbol: "rectangle.inset.filled",
                tint: .green,
                title: L(.menuBarEditorInnerPadding),
                value: Binding(
                    get: { model.instance.innerPadding },
                    set: { model.setPadding(inner: $0.rounded(), outer: model.instance.outerMargin) }
                ),
                range: 0...24,
                display: "\(Int(model.instance.innerPadding))"
            )

            SettingsDivider()

            spacingSliderRow(
                symbol: "arrow.left.and.right",
                tint: .brown,
                title: L(.menuBarEditorMinimumWidth),
                value: Binding(
                    get: { model.instance.minimumWidth ?? 0 },
                    set: { model.setMinimumWidth(($0 / 2).rounded() * 2) }
                ),
                range: 0...400,
                display: "\(Int(model.instance.minimumWidth ?? 0))"
            )

            SettingsHintRow(
                text: L(.menuBarEditorMinimumWidthHint)
            )

            SettingsDivider()

            SettingsRow("cursorarrow.click", tint: .pink, title: L(.menuBarEditorClick)) {
                activationMenu(current: model.instance.clickAction, allowExternal: true) {
                    model.setActivation(
                        click: $0,
                        hover: model.instance.hoverAction,
                        rightClick: model.instance.rightClick
                    )
                }
            }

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

    private func activationMenu(
        current: InstanceActivation,
        allowExternal: Bool,
        onSelect: @escaping (InstanceActivation) -> Void
    ) -> some View {
        Menu(activationLabel(current)) {
            Button(L(.menuBarEditorNone)) { onSelect(.none) }
            Button(L(.menuBarEditorSummaryPanel)) { onSelect(.panel("summary")) }
            Button(detailLabel("cpu")) { onSelect(.panel("cpu")) }
            Button(detailLabel("gpu")) { onSelect(.panel("gpu")) }
            Button(detailLabel("memory")) { onSelect(.panel("memory")) }
            Button(detailLabel("battery")) { onSelect(.panel("battery")) }
            Button(detailLabel("network")) { onSelect(.panel("network")) }
            Button(detailLabel("disk")) { onSelect(.panel("disk")) }
            Button(detailLabel("fan")) { onSelect(.panel("fan")) }
            if allowExternal {
                Divider()
                Button(L(.menuBarEditorAppSettings)) { onSelect(.openAppSettings) }
                Button(L(.menuBarEditorActivityMonitor)) { onSelect(.openActivityMonitor) }
                Button(L(.menuBarEditorWifiSettings)) { onSelect(.openSystemSettings(.wifi)) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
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

    private func activationLabel(_ activation: InstanceActivation) -> String {
        switch activation {
        case .none: return L(.menuBarEditorNone)
        case .sameAsMainIcon: return L(.menuBarEditorSameAsMain)
        case .panel(let raw):
            if raw == "summary" {
                return localization.format(.menuBarEditorPanelFormat, L(.menuBarEditorSummaryPanel))
            }
            return detailLabel(raw)
        case .openAppSettings: return L(.menuBarEditorAppSettings)
        case .openActivityMonitor: return L(.menuBarEditorActivityMonitor)
        case .openSystemSettings(let pane):
            return localization.format(.menuBarEditorSystemSettingsFormat, pane.rawValue)
        }
    }
}
