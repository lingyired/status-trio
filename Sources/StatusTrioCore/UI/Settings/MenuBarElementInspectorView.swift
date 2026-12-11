import AppKit
import SwiftUI

/// Focused editor for one element in a menu-bar instance row. The element
/// inspector used to live inline under the row; presenting it from the chip in
/// a popover keeps the row canvas and the surrounding style controls compact.
struct MenuBarElementInspectorView: View {
    @ObservedObject var model: MenuBarInstanceEditorModel
    let elementID: UUID
    let slot: MenuBarLineSlot
    let localization: Localization
    @Binding var selectedElementID: UUID?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingIconPicker = false
    @State private var colorWellActivation = 0

    private var element: MenuBarElement? {
        model.elements(slot: slot).first { $0.id == elementID }
    }

    private var line: MenuBarLine? {
        let lines = model.instance.content.lines
        return slot == .top ? lines?.top : lines?.bottom
    }

    private var elements: [MenuBarElement] { model.elements(slot: slot) }
    private var elementIndex: Int { elements.firstIndex { $0.id == elementID } ?? 0 }

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    var body: some View {
        if let element {
            VStack(spacing: 0) {
                header(element)
                Divider()
                contentRow(element)
                Divider()
                    .opacity(0.4)
                    .padding(.leading, SettingsMetrics.rowPaddingH)
                colorRow(element)
                if !isIcon(element) {
                    Divider()
                        .opacity(0.4)
                        .padding(.leading, SettingsMetrics.rowPaddingH)
                    fontRow(element)
                }
                Divider()
                footer
            }
            .frame(width: 300)
            .sheet(isPresented: $showingIconPicker) {
                if let icon = iconSpec {
                    MenuBarLeadingIconPicker(
                        spec: icon,
                        localization: localization,
                        onChange: { newIcon in
                            if let newIcon {
                                model.updateIcon(newIcon, elementID: elementID, slot: slot)
                            }
                        },
                        titleKey: .menuBarEditorChooseIcon
                    )
                }
            }
        }
    }

    private func header(_ element: MenuBarElement) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol(for: element))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(L(.menuBarEditorSelectedElement))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(title(for: element))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L(.commonCloseDetail))
            .help(L(.commonCloseDetail))
        }
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    @ViewBuilder
    private func contentRow(_ element: MenuBarElement) -> some View {
        HStack(spacing: 10) {
            switch element.content {
            case .text:
                Text(L(.menuBarEditorText))
                    .font(.system(size: 13))
                TextField(L(.menuBarEditorText), text: Binding(
                    get: {
                        if case .text(let value) = element.content { return value }
                        return ""
                    },
                    set: { model.updateText($0, elementID: element.id, slot: slot) }
                ))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(L(.menuBarEditorText))
            case .metric(let metric):
                Text(localization.format(
                    .menuBarEditorDataSourceFormat,
                    L(MenuBarMetricRegistry.titleKey(for: metric))
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            case .icon(let icon):
                Image(systemName: "photo")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(iconLabel(icon))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(L(.menuBarEditorChooseIcon)) {
                    showingIconPicker = true
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private func isIcon(_ element: MenuBarElement) -> Bool {
        if case .icon = element.content { return true }
        return false
    }

    private func fontRow(_ element: MenuBarElement) -> some View {
        HStack(spacing: 10) {
            Text(L(.menuBarEditorFontFamily))
                .font(.system(size: 13))
            Spacer(minLength: 8)
            MenuBarFontFamilyPicker(
                localization: localization,
                family: Binding(
                    get: {
                        model.elements(slot: slot)
                            .first { $0.id == elementID }?
                            .fontFamily
                    },
                    set: { model.setElementFontFamily($0, elementID: elementID, slot: slot) }
                ),
                emptyTitleKey: .menuBarEditorUseRowFont
            )
            .frame(width: 150)
        }
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private func colorRow(_ element: MenuBarElement) -> some View {
        HStack(spacing: 10) {
            Text(L(.menuBarEditorColor))
                .font(.system(size: 13))

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Menu {
                    Button(L(.menuBarEditorSystemDefault)) {
                        setColor(.systemDefault, for: element)
                    }
                    if case let .metric(metric) = element.content,
                       MenuBarMetricColorResolver.hasSourceColor(for: metric) {
                        Button(L(.menuBarEditorInherit)) {
                            setColor(.inheritSource, for: element)
                        }
                    }
                    Button(L(.menuBarEditorFixedBlue)) {
                        setColor(.fixed(ColorValue(red: 0.2, green: 0.45, blue: 1)), for: element)
                    }
                    Button(L(.menuBarEditorFixedGreen)) {
                        setColor(.fixed(ColorValue(red: 0.2, green: 0.75, blue: 0.35)), for: element)
                    }
                    Button(L(.menuBarEditorFixedRed)) {
                        setColor(.fixed(ColorValue(red: 0.95, green: 0.25, blue: 0.2)), for: element)
                    }
                    Divider()
                    Button(L(.menuBarEditorCustomColor)) {
                        colorWellActivation &+= 1
                    }
                    // Inheriting the data source disables the well, so the menu
                    // entry that opens it must not stay clickable.
                    .disabled(effectiveColor(for: element) == .inheritSource)
                } label: {
                    Text(colorName(for: element))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel(L(.menuBarEditorColor))

                Spacer(minLength: 0)

                CompactColorPicker(
                    label: L(.menuBarEditorCustomColor),
                    selection: Binding(
                        get: { Color(nsColor: nsColor(for: element)) },
                        set: { color in
                            let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .systemBlue
                            setColor(.fixed(ColorValue(
                                red: Double(resolved.redComponent),
                                green: Double(resolved.greenComponent),
                                blue: Double(resolved.blueComponent),
                                alpha: Double(resolved.alphaComponent)
                            )), for: element)
                        }
                    ),
                    width: 44,
                    height: 24,
                    activation: colorWellActivation
                )
                // The colour comes from the data source, so the well must not
                // silently turn it into a fixed colour.
                .disabled(effectiveColor(for: element) == .inheritSource)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(L(.menuBarEditorMoveLeft)) {
                model.moveElement(id: elementID, to: elementIndex - 1, slot: slot)
            }
            .disabled(elementIndex == 0)

            Button(L(.menuBarEditorMoveRight)) {
                model.moveElement(id: elementID, to: elementIndex + 1, slot: slot)
            }
            .disabled(elementIndex >= elements.count - 1)

            Spacer(minLength: 8)

            Button(L(.menuBarEditorDelete), role: .destructive) {
                model.removeElement(id: elementID, slot: slot)
                if selectedElementID == elementID { selectedElementID = nil }
                dismiss()
            }
        }
        .controlSize(.small)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private var iconSpec: MenuBarIconSpec? {
        guard case .icon(let icon)? = element?.content else { return nil }
        return icon
    }

    private func iconLabel(_ icon: MenuBarIconSpec) -> String {
        switch icon.source {
        case .sfSymbol(let name): return name
        case .character(let value): return String(value.prefix(1))
        case .emoji(let emoji): return emoji
        case .asset(let name): return name
        }
    }

    private func title(for element: MenuBarElement) -> String {
        switch element.content {
        case .metric(let metric):
            return L(MenuBarMetricRegistry.titleKey(for: metric))
        case .text(let value):
            return value.isEmpty ? L(.menuBarEditorText) : value
        case .icon:
            return L(.menuBarEditorCustomIcon)
        }
    }

    private func symbol(for element: MenuBarElement) -> String {
        switch element.content {
        case .metric(let metric): return metric.editorSymbol
        case .text: return "textformat"
        case .icon: return "photo"
        }
    }

    private func metric(for element: MenuBarElement) -> MenuBarMetricID? {
        guard case let .metric(metric) = element.content else { return nil }
        return metric
    }

    private func effectiveColor(for element: MenuBarElement) -> LineColor {
        element.color ?? line?.color ?? .systemDefault
    }

    private func colorName(for element: MenuBarElement) -> String {
        switch effectiveColor(for: element) {
        case .systemDefault:
            return L(.menuBarEditorSystemDefault)
        case .inheritSource:
            return L(.menuBarEditorInherit)
        case .fixed(let value):
            if matches(value, red: 0.2, green: 0.45, blue: 1) { return L(.menuBarEditorFixedBlue) }
            if matches(value, red: 0.2, green: 0.75, blue: 0.35) { return L(.menuBarEditorFixedGreen) }
            if matches(value, red: 0.95, green: 0.25, blue: 0.2) { return L(.menuBarEditorFixedRed) }
            return String(
                format: "#%02X%02X%02X",
                Int((value.red * 255).rounded()),
                Int((value.green * 255).rounded()),
                Int((value.blue * 255).rounded())
            )
        }
    }

    private func nsColor(for element: MenuBarElement) -> NSColor {
        switch effectiveColor(for: element) {
        case .systemDefault:
            return .labelColor
        case .inheritSource:
            if let value = model.dataSourceColor(
                for: element,
                darkAppearance: colorScheme == .dark
            ) {
                return NSColor(red: value.red, green: value.green, blue: value.blue, alpha: value.alpha)
            }
            // A battery that is discharging inherits the system label ink, so
            // the well shows the ring's black/white. A metric that has no
            // data-source colour at all (legacy data) stays neutral.
            if let metric = metric(for: element),
               MenuBarMetricColorResolver.hasSourceColor(for: metric) {
                return .labelColor
            }
            return .tertiaryLabelColor
        case .fixed(let value):
            return NSColor(red: value.red, green: value.green, blue: value.blue, alpha: value.alpha)
        }
    }

    private func setColor(_ color: LineColor, for element: MenuBarElement) {
        model.setElementColor(color, elementID: element.id, slot: slot)
    }

    private func matches(_ value: ColorValue, red: Double, green: Double, blue: Double) -> Bool {
        abs(value.red - red) < 0.01 && abs(value.green - green) < 0.01 && abs(value.blue - blue) < 0.01
    }
}
