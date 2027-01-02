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
    let store: SettingsStore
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
            MenuBarInstanceInteractionGroup(
                instance: model.instance,
                localization: localization,
                onChange: { model.applyInteractionChange($0) }
            )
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

            SettingsDivider()

            MenuBarInstanceGroupPicker(
                store: store,
                instanceID: model.instance.id,
                localization: localization
            )
        }
    }

    private var layoutBinding: Binding<MenuBarLayoutMode> {
        Binding(
            get: { model.lineContent.layoutMode },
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

            if model.lineContent.layoutMode.isDoubleLine {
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
            if model.lineContent.layoutMode.isDoubleLine {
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

            ForEach(model.fontOverrides(slot: selectedSlot)) { element in
                fontOverrideRow(element)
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
                        in: MenuBarElement.fontSizeRange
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

    private func fontOverrideRow(_ element: MenuBarElement) -> some View {
        let name: String
        switch element.content {
        case .metric(let metric): name = L(MenuBarMetricRegistry.titleKey(for: metric))
        case .text(let value):
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            name = text.isEmpty ? L(.menuBarEditorText) : String(text.prefix(32))
        case .icon: name = L(.menuBarEditorCustomIcon)
        }
        let title = localization.format(.menuBarEditorCustomStyleFormat, name)
        return SettingsRow("textformat", tint: .blue, title: title, subtitle: fontOverrideSummary(element)) {
            Button(L(.menuBarEditorUseRowFont)) {
                model.useRowFont(elementID: element.id, slot: selectedSlot)
            }
            .controlSize(.small)
            .accessibilityHint(title)
        }
    }

    private func fontOverrideSummary(_ element: MenuBarElement) -> String {
        var parts: [String] = []
        if let bold = element.isBold {
            parts.append("\(L(.menuBarEditorBold)) (\(L(bold ? .batteryDetailsOn : .batteryDetailsOff)))")
        }
        if let mono = element.usesMonospacedDigits {
            parts.append("\(L(.menuBarEditorMonospaced)) (\(L(mono ? .batteryDetailsOn : .batteryDetailsOff)))")
        }
        if let size = element.fontSize { parts.append("\(L(.menuBarEditorFontSize)) \(size.formatted())") }
        if let family = element.fontFamily, !family.isEmpty {
            switch family {
            case "rounded": parts.append(L(.menuBarEditorRoundedFont))
            case "serif": parts.append(L(.menuBarEditorSerifFont))
            case "monospaced": parts.append(L(.menuBarEditorMonospacedFont))
            default: parts.append(family)
            }
        }
        return parts.joined(separator: " · ")
    }

    private var fontSizeValue: Double {
        currentLine?.fontSize ?? model.lineContent.layoutMode.defaultFontSize(isTopRow: selectedSlot == .top)
    }

    private var currentLine: MenuBarLine? {
        switch selectedSlot {
        case .top: return model.lineContent.top
        case .bottom: return model.lineContent.bottom
        }
    }
}
