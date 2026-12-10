import SwiftUI

/// The icon's appearance, per icon.
///
/// Size, ring stroke and both symbol scales are stored with the icon that owns
/// them: the main icon reads and writes `SettingsStore`, and a ring instance
/// keeps its own copy in `IconLayerFields`. That is why this group takes an
/// editor context instead of the store: the same four rows edit whichever row
/// the page selected.
///
/// The icon guide stays main-icon-only chrome; every other row is shared by the
/// main icon and every ring instance.
struct IconAppearanceSettingsGroup: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var context: IconEditorContextBox
    let statusStore: SystemStatusStore
    let isMainIcon: Bool
    let onShowIconGuide: () -> Void
    @Binding var previewIsDark: Bool

    @EnvironmentObject private var localization: Localization

    private var editor: any IconEditorContext { context.context }

    var body: some View {
        if isMainIcon {
            guideGroup
        }
        appearanceGroup
    }

    private var guideGroup: some View {
        SettingsGroup {
            SettingsRow(
                "questionmark.circle",
                tint: .indigo,
                title: localization.string(.guideTitle)
            ) {
                Button(action: onShowIconGuide) {
                    Label(
                        localization.string(.guideOpen),
                        systemImage: "macwindow"
                    )
                }
            }
        }
    }

    private var appearanceGroup: some View {
        SettingsGroup {
            sizeRow
            SettingsDivider()
            shapeRow
            SettingsDivider()
            strokeRow
            SettingsDivider()
            topMarkerScaleRow
            SettingsDivider()
            middleIconScaleRow
        }
        .settingsRowAnchor("appIcon.appearanceGroup")
    }

    private var sizeRow: some View {
        SettingsRow(
            "menubar.rectangle",
            tint: .indigo,
            title: localization.string(.settingsIconSize),
            subtitle: localization.string(.settingsIconSizeDescription)
        ) {
            HStack(spacing: 8) {
                // A real render of the current size, so the slider's effect is
                // visible next to its value.
                IconSizePreview(
                    size: editor.iconSize,
                    options: store.batteryIconOptions
                )

                Slider(
                    value: Binding(
                        get: { editor.iconSize },
                        set: { editor.iconSize = $0.rounded() }
                    ),
                    in: SettingsStore.iconSizeRange
                )
                .frame(width: 130)
                .controlSize(.small)
                .accessibilityLabel(localization.string(.settingsIconSize))
                .accessibilityValue(
                    localization.format(
                        .settingsIconSizeAccessibilityValue,
                        Int(editor.iconSize)
                    )
                )

                Text("\(Int(editor.iconSize)) pt")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .settingsRowAnchor("appIcon.iconSize")
    }

    private var shapeRow: some View {
        SettingsPictureRow(
            "square.on.circle",
            tint: .indigo,
            title: localization.string(.settingsRingShape),
            subtitle: localization.string(.settingsRingShapeDescription),
            selection: context.binding(
                get: { $0.ringShape },
                write: { $0.ringShape = $1 }
            ),
            options: [IconRingShape.circle, .roundedSquare, .square],
            previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
            caption: { shape in
                switch shape {
                case .circle: return localization.string(.settingsRingShapeCircle)
                case .roundedSquare: return localization.string(.settingsRingShapeRoundedSquare)
                case .square: return localization.string(.settingsRingShapeSquare)
                }
            },
            preview: { shape in
                RingShapePreview(
                    shape: shape,
                    isDarkBackground: previewIsDark,
                    store: store,
                    statusStore: statusStore
                )
            }
        )
    }

    private var strokeRow: some View {
        SettingsPictureRow(
            "circle.circle",
            tint: .indigo,
            title: localization.string(.settingsRingStrokeStyle),
            subtitle: localization.string(.settingsRingStrokeStyleDescription),
            selection: context.binding(
                get: { $0.ringStrokeStyle },
                write: { $0.ringStrokeStyle = $1 }
            ),
            options: [RingStrokeStyle.light, .regular, .bold],
            previewSize: SettingsMetrics.appIconPictureOptionPreviewSize,
            caption: { style in
                switch style {
                case .light: return localization.string(.settingsRingStrokeStyleLight)
                case .regular: return localization.string(.settingsRingStrokeStyleRegular)
                case .bold: return localization.string(.settingsRingStrokeStyleBold)
                }
            },
            preview: { style in
                RingStrokeStylePreview(
                    style: style,
                    isDarkBackground: previewIsDark,
                    store: store,
                    statusStore: statusStore
                )
            }
        )
    }

    private var topMarkerScaleRow: some View {
        SettingsRow(
            "arrow.up.to.line.compact",
            tint: .teal,
            title: localization.string(.settingsTopMarkerScale),
            subtitle: localization.string(.settingsTopMarkerScaleDescription)
        ) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { editor.batterySymbolScale },
                        set: { editor.batterySymbolScale = ($0 * 20).rounded() / 20 }
                    ),
                    in: SettingsStore.batterySymbolScaleRange
                )
                .frame(width: 130)
                .controlSize(.small)
                .accessibilityLabel(localization.string(.settingsTopMarkerScale))
                .accessibilityValue("\(Int(editor.batterySymbolScale * 100))%")

                Text("\(Int(editor.batterySymbolScale * 100))%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .settingsRowAnchor("appIcon.topMarkerScale")
    }

    private var middleIconScaleRow: some View {
        SettingsRow(
            "circle.circle",
            tint: .teal,
            title: localization.string(.settingsMiddleIconSize),
            subtitle: localization.string(.settingsMiddleIconSizeDescription)
        ) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { editor.wifiSymbolScale },
                        set: { editor.wifiSymbolScale = ($0 * 20).rounded() / 20 }
                    ),
                    in: SettingsStore.wifiSymbolScaleRange
                )
                .frame(width: 130)
                .controlSize(.small)
                .accessibilityLabel(localization.string(.settingsMiddleIconSize))
                .accessibilityValue("\(Int(editor.wifiSymbolScale * 100))%")

                Text("\(Int(editor.wifiSymbolScale * 100))%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .settingsRowAnchor("appIcon.middleIconScale")
    }
}
