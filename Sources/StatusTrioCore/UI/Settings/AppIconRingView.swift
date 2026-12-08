import AppKit
import SwiftUI

/// Top-marker choices exposed in the settings pane: a numeric reading, a
/// charging indicator, or hidden.
/// The icon/symbol mode was removed because the detailed glyphs were unreadable
/// at menu-bar size; legacy `.automatic`/`.symbol` configurations migrate to a
/// value in `HardwareRingConfiguration.migratingLegacyTopIcon()`.
private enum HardwareTopMode: String, CaseIterable, Identifiable {
    case value
    case chargingIndicator
    case hidden
    var id: Self { self }
}

/// A choice inside the top-marker "metric value" menu. Battery level is not a
/// hardware metric, so it rides this top-marker-only reading (and maps to the
/// `batteryPercentage` top content) instead of a hardware metric case.
private enum HardwareTopReading: Hashable, Identifiable {
    case metric(HardwareMonitorMetric)
    case batteryLevel
    /// System memory pressure (#398). It is a status, not a numeric metric, so
    /// it only exists as a top-marker reading — never as a ring arc.
    case memoryPressure

    var id: String {
        switch self {
        case let .metric(metric): return metric.rawValue
        case .batteryLevel: return "batteryLevel"
        case .memoryPressure: return "memoryPressure"
        }
    }

    var systemImage: String {
        switch self {
        case let .metric(metric): return metric.systemImage
        case .batteryLevel: return "battery.100"
        case .memoryPressure: return "memorychip"
        }
    }
}

/// The "Ring" leaf under **App Icon**: how the battery arc / ring is drawn.
///
/// These controls used to sit in the Battery category, but they only describe
/// the icon's appearance, so they now live with the icon. The page is split into
/// top markers, progress, colours and animations. The actual charging controls
/// (temporary full charge, restore limit) stay in Battery → Charging.
struct AppIconRingView: View {
    @ObservedObject var store: SettingsStore
    /// Resolves the icon being edited: the main icon's store context, or one
    /// instance's context. Only the three layers come from here; previews,
    /// status snapshots and shared appearance still read the store.
    @ObservedObject var context: IconEditorContextBox
    let statusStore: SystemStatusStore
    /// Observed directly: `SystemStatusStore` holds the controller as a plain
    /// `let`, so the Bluetooth permission banner would otherwise not react to a
    /// grant made while this pane is open.
    @ObservedObject var bluetoothDevices: BluetoothDeviceController
    /// Whether the Mac actually has a battery. A desktop (e.g. Mac mini) has no
    /// real level, so the ring controls collapse to a decorative top marker.
    var hasBattery: Bool = true
    /// Omitted on the dedicated "Ring" page, where the page title already names
    /// the section (like the middle-icon group); kept when the ring group sits
    /// among the other icon groups.
    var showsRingContentTitle: Bool = true
    @EnvironmentObject private var localization: Localization

    /// The layered fields of the icon this page edits.
    private var editor: any IconEditorContext { context.context }

    /// The battery presence this page draws with. In a development build the
    /// no-battery simulation forces the battery-less look so the UI can be
    /// checked on a Mac that has a battery.
    private var effectiveHasBattery: Bool {
        hasBattery && !store.isNoBatterySimulationActive
    }

    var body: some View {
        if !effectiveHasBattery {
            noBatteryHintGroup
        }
        outerRingContentGroup
        LocalIconPluginSlotPicker(
            slot: .outerRing,
            store: store,
            showsSharedAppearanceControls: editor.showsSharedAppearanceControls
        )
        if editor.showsSharedAppearanceControls {
            LocalIconPluginPackageSettings(store: store)
        }
        if editor.outerRingContent == .airPodsBattery {
            if bluetoothDevices.authorizationStatus != .allowed {
                airPodsPermissionBanner
            }
            airPodsTopMarkerGroup
            airPodsArcGroup
            airPodsFallbackGroup
        } else if editor.outerRingContent == .hardwareMonitor {
            hardwareRingGroups
        } else {
            // #309: every battery ring control stays visible without a battery.
            // The settings are kept; the ring colour still follows connected
            // power and Low/High Power Mode, while the level and charging marker
            // do not apply. The hint above says so.
            // Unified order: top marker → progress → colours → animations.
            batteryTopMarkerGroup
            progressGroup
            colorsGroup
            if editor.showsSharedAppearanceControls {
                effectsGroup
            }
        }
    }

    // MARK: Outer ring content

    /// Chooses what the ring shows: the Mac battery (with all the existing
    /// battery options below it) or the AirPods battery. Uses the same shared
    /// picture-card picker as the middle-icon source chooser so the two rows
    /// share one layout and interaction contract.
    ///
    /// The top-marker options belong to the Mac battery source, so they sit in
    /// the same card as the picker (like the middle-icon source picker owns its
    /// sub-options) and only appear while the Mac battery is selected.
    private var outerRingContentGroup: some View {
        // The segmented editor already names this page, so the ring segment drops
        // the extra group heading (matching the middle-icon page); the full App
        // Icon overview keeps it so the section stays labelled among the others.
        SettingsGroup(
            showsRingContentTitle ? localization.string(.settingsRingContentGroupTitle) : nil,
            footnote: localization.string(.settingsBatterySharedSyncNote)
        ) {
            SettingsVisualChoicePicker(
                descriptionText: localization.string(.settingsRingContentRowDescription),
                choicesAccessibilityLabel: localization.string(.settingsRingContentRowTitle),
                accessibilityIdentifier: "appIcon.outerRingContent",
                selection: context.binding(get: { $0.outerRingContent },
                                           write: { $0.outerRingContent = $1 }),
                options: OuterRingContent.allCases,
                caption: { ringContentLabel($0) },
                preview: { OuterRingContentPreview(content: $0, store: store) }
            )

            if editor.outerRingContent == .systemBattery, store.isDevelopmentBuild {
                // Developer-only helper: force the battery-less look so a Mac
                // with a battery can preview this page without one. It lives in
                // the Mac battery card and a packaged release never shows it.
                SettingsDivider(inset: SettingsMetrics.rowPaddingH)
                SettingsToggleRow(
                    symbol: "eyeglasses",
                    tint: .gray,
                    title: localization.string(.settingsBatterySimulateNoBattery),
                    subtitle: localization.string(.settingsBatterySimulateNoBatteryDescription),
                    isOn: $store.simulatesNoBattery
                )
            }
        }
        .settingsRowAnchor("appIcon.ringContent")
    }

    /// Mac battery top-marker card. Pulled out of the picker card so every
    /// source starts with the same「顶部标识」group; the shared size row is the
    /// first row, then the per-power-state marker choices.
    private var batteryTopMarkerGroup: some View {
        SettingsGroup(localization.string(.settingsTopMarkerGroup)) {
            if editor.isBatterySymbolSizeEnabled {
                sharedTopMarkerSizeRow
            }
            BatteryTopMarkersGroup(
                context: context,
                hasBattery: effectiveHasBattery,
                embedsInGroup: false
            )
        }
    }

    private func ringContentLabel(_ content: OuterRingContent) -> String {
        switch content {
        case .systemBattery: return localization.string(.settingsRingContentSystemBattery)
        case .airPodsBattery: return localization.string(.settingsRingContentAirPodsBattery)
        case .hardwareMonitor: return localization.string(.settingsRingContentHardwareMonitor)
        }
    }

    /// AirPods-ring options: two-arc layout, the small top glyph, and whether an
    /// unavailable AirPods ring falls back to the Mac battery ring.
    /// AirPods top-marker card: shared size row first, then the AirPods glyph
    /// toggle. Split out of the old single AirPods card so this source also
    /// starts with a「顶部标识」group.
    private var airPodsTopMarkerGroup: some View {
        SettingsGroup(localization.string(.settingsTopMarkerGroup)) {
            if editor.showsAirPodsTopSymbolInRing {
                sharedTopMarkerSizeRow
            }
            SettingsToggleRow(
                symbol: "airpods",
                tint: .blue,
                title: localization.string(.settingsRingAirPodsTopSymbol),
                subtitle: localization.string(.settingsRingAirPodsTopSymbolDescription),
                isOn: context.binding(get: { $0.showsAirPodsTopSymbolInRing },
                                      write: { $0.showsAirPodsTopSymbolInRing = $1 })
            )
        }
    }

    /// AirPods arc layout (single vs left/right dual) and its arc colours.
    private var airPodsArcGroup: some View {
        SettingsGroup(localization.string(.settingsHardwareRingGroupArc)) {
            airPodsPrerequisiteRows
            SettingsToggleRow(
                symbol: "airpods",
                tint: .blue,
                title: localization.string(.settingsRingAirPodsDualRing),
                subtitle: localization.string(.settingsRingAirPodsDualRingDescription),
                isOn: context.binding(get: { $0.airPodsRingUsesDualRing },
                                      write: { $0.airPodsRingUsesDualRing = $1 })
            )
            if editor.airPodsRingUsesDualRing {
                SettingsDivider()
                AirPodsArcColorRow(
                    titleKey: .settingsRingAirPodsLeftArcColor,
                    subtitleKey: .settingsRingAirPodsLeftArcColorDescription,
                    selection: context.binding(get: { $0.airPodsLeftArcColor },
                                               write: { $0.airPodsLeftArcColor = $1 })
                )
                SettingsDivider()
                AirPodsArcColorRow(
                    titleKey: .settingsRingAirPodsRightArcColor,
                    subtitleKey: .settingsRingAirPodsRightArcColorDescription,
                    selection: context.binding(get: { $0.airPodsRightArcColor },
                                               write: { $0.airPodsRightArcColor = $1 })
                )
            }
            SettingsDivider()
            AirPodsArcColorRow(
                titleKey: .settingsRingAirPodsSingleArcColor,
                subtitleKey: .settingsRingAirPodsSingleArcColorDescription,
                selection: context.binding(get: { $0.airPodsSingleArcColor },
                                           write: { $0.airPodsSingleArcColor = $1 })
            )
        }
    }

    /// The Bluetooth permission notice sits at the very top of the page, like the
    /// Bluetooth pane, so a missing grant is the first thing the user sees.
    @ViewBuilder
    private var airPodsPermissionBanner: some View {
        switch bluetoothDevices.authorizationStatus {
        case .allowed:
            EmptyView()
        case .notDetermined:
            SettingsPermissionNotice(
                title: localization.string(.settingsBluetoothPermissionRequired),
                description: .settingsBluetoothPermissionNotDeterminedDescription,
                buttonKey: .bluetoothActionRequestAuthorization,
                action: { statusStore.requestBluetoothAuthorization() }
            )
        case .denied, .restricted:
            SettingsPermissionNotice(
                title: localization.string(.settingsBluetoothPermissionRequired),
                description: .settingsBluetoothPermissionDeniedDescription,
                buttonKey: .bluetoothActionOpenPermissionSettings,
                action: { statusStore.openBluetoothPermissionSettings() }
            )
        }
    }

    /// The battery-levels prerequisite, shown inside the arc group. The
    /// permission notice above already covers a missing Bluetooth grant.
    @ViewBuilder
    private var airPodsPrerequisiteRows: some View {
        if bluetoothDevices.authorizationStatus == .allowed && !store.showsBluetoothBatteryLevels {
            SettingsHintRow(text: localization.string(.settingsRingAirPodsRequirementsHint))
            SettingsDivider()
        }
    }

    /// Fallback when no AirPods are connected / readable: the Mac battery ring,
    /// the custom system-monitoring ring, or nothing.
    private var airPodsFallbackGroup: some View {
        SettingsGroup {
            SettingsMenuRow(
                symbol: "arrow.uturn.backward",
                tint: .green,
                title: localization.string(.settingsRingAirPodsFallback),
                subtitle: localization.string(.settingsRingAirPodsFallbackDescription),
                selection: context.binding(get: { $0.airPodsRingFallback },
                                           write: { $0.airPodsRingFallback = $1 }),
                options: AirPodsRingFallback.allCases,
                label: { fallbackLabel($0) }
            )
        }
    }

    private func fallbackLabel(_ fallback: AirPodsRingFallback) -> String {
        switch fallback {
        case .battery: return localization.string(.settingsRingAirPodsFallbackBattery)
        case .hardwareMonitor: return localization.string(.settingsRingAirPodsFallbackCustom)
        }
    }

    // MARK: System monitoring (hardware ring)

    /// Internal settings for the `hardwareMonitor` source: arc layout, metrics,
    /// top marker, colour strategy and per-metric thresholds. These are grouped
    /// exactly like the other icon pickers — no bespoke control style is
    /// introduced; they reuse `SettingsGroup` / `SettingsMenuRow` / `SettingsRow`.
    @ViewBuilder
    private var hardwareRingGroups: some View {
        hardwareTopGroup
        hardwareArcGroup
        hardwareColorGroup
        // #398: pressure colours are a shared status palette for the top marker
        // and the bottom indicator, so they sit beside the other ring colours.
        SettingsGroup(localization.string(.hardwareDetailPressure)) {
            MemoryPressureColorRows(store: store, context: context)
        }
        hardwareAdvancedGroup
    }

    private var hardwareSecondaryMetric: HardwareMonitorMetric {
        // Use the same effective configuration as the rendered icon: when a
        // temperature selection is unavailable, replacing it can create a
        // duplicate of the primary metric and normalize to the next distinct
        // metric (GPU usage). Showing the pre-normalization value here made the
        // settings row disagree with the rendered arc.
        let configuration = store.hardwareTemperatureMonitoringEnabled
            ? editor.hardwareRingConfiguration
            : editor.hardwareRingConfiguration.replacingUnavailableTemperatures()
        return configuration.normalizedSecondaryMetric ?? .gpuUsage
    }

    /// When temperature monitoring is off the stored selection is preserved,
    /// but the picker shows the usage metric it currently falls back to so the
    /// filtered option list never leaves a blank control.
    private func effectiveRingMetric(_ metric: HardwareMonitorMetric) -> HardwareMonitorMetric {
        guard !store.hardwareTemperatureMonitoringEnabled else { return metric }
        switch metric {
        case .cpuTemperature: return .cpuUsage
        case .gpuTemperature: return .gpuUsage
        default: return metric
        }
    }

    private var hardwareArcGroup: some View {
        SettingsGroup(
            localization.string(.settingsHardwareRingGroupArc),
            footnote: localization.string(.settingsHardwareRingIconRefreshNote)
        ) {
            SettingsMenuRow(
                symbol: "circle.dashed",
                tint: .blue,
                title: localization.string(.settingsHardwareRingLayout),
                selection: Binding(
                    get: { editor.hardwareRingConfiguration.layout },
                    set: { setHardwareLayout($0) }
                ),
                options: HardwareRingLayout.allCases,
                label: { layoutLabel($0) }
            )
            SettingsDivider()
            SettingsGroupedMenuRow(
                symbol: effectiveRingMetric(editor.hardwareRingConfiguration.primaryMetric).systemImage,
                tint: .green,
                title: localization.string(.settingsHardwareRingPrimaryMetric),
                selection: Binding(
                    get: { effectiveRingMetric(editor.hardwareRingConfiguration.primaryMetric) },
                    set: { setPrimaryMetric($0) }
                ),
                groups: hardwareRingMetricGroups,
                label: { metricLabel($0) }
            )
            if editor.hardwareRingConfiguration.layout == .dual {
                SettingsDivider()
                SettingsGroupedMenuRow(
                    symbol: hardwareSecondaryMetric.systemImage,
                    tint: .blue,
                    title: localization.string(.settingsHardwareRingSecondaryMetric),
                    selection: Binding(
                        get: { hardwareSecondaryMetric },
                        set: { setSecondaryMetric($0) }
                    ),
                    groups: hardwareRingMetricGroups,
                    label: { metricLabel($0) }
                )
            }
        }
    }

    private var hardwareTopGroup: some View {
        SettingsGroup(localization.string(.settingsTopMarkerGroup)) {
            if hardwareTopMode != .hidden {
                sharedTopMarkerSizeRow
            }
            SettingsMenuRow(
                symbol: "textformat",
                tint: .gray,
                title: localization.string(.settingsHardwareRingTopContent),
                selection: Binding(
                    get: { hardwareTopMode },
                    set: { setTopMode($0) }
                ),
                options: HardwareTopMode.allCases,
                label: { topModeLabel($0) }
            )
            if hardwareTopMode == .chargingIndicator {
                // #361: the charging marker is the battery page's per-state top
                // marker, not a separate style — point the user there.
                SettingsDivider()
                SettingsHintRow(
                    text: localization.string(.settingsHardwareRingTopChargingIndicatorHint)
                )
            }
            if hardwareTopMode == .value {
                SettingsDivider()
                SettingsGroupedMenuRow(
                    symbol: hardwareTopReading.systemImage,
                    tint: .gray,
                    title: localization.string(.settingsHardwareRingTopMetric),
                    selection: Binding(
                        get: { hardwareTopReading },
                        set: { setTopReading($0) }
                    ),
                    groups: hardwareTopMetricGroups,
                    label: { topReadingLabel($0) }
                )
            }
        }
    }

    /// The shared size row and the divider that follows it. It appears wherever
    /// a top marker can be configured, but the value is shared appearance: the
    /// main icon owns it, an instance does not, so an instance editor shows
    /// neither the row nor the divider.
    @ViewBuilder
    private var sharedTopMarkerSizeRow: some View {
        if editor.showsSharedAppearanceControls {
            topMarkerSizeRow
                .settingsRowAnchor("appIcon.topMarkerScale")
            SettingsDivider()
        }
    }

    /// One shared "top marker size" standard: the same value drives the Mac
    /// battery percentage/bolt, the AirPods top symbol and the hardware top
    /// marker, editing any of them writes this single setting.
    private var topMarkerSizeRow: some View {
        SettingsRow(
            title: localization.string(.settingsTopMarkerScale),
            subtitle: localization.string(.settingsTopMarkerScaleDescription),
            leading: { SettingsIcon(symbol: "arrow.up.left.and.arrow.down.right", tint: .gray) },
            trailing: {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { store.batterySymbolScale },
                            set: { store.setBatterySymbolScaleFromSlider(($0 * 20).rounded() / 20) }
                        ),
                        in: SettingsStore.batterySymbolScaleRange
                    )
                    .frame(width: 130)
                    .controlSize(.small)
                    .accessibilityLabel(localization.string(.settingsTopMarkerScale))
                    .accessibilityValue("\(Int(store.batterySymbolScale * 100))%")
                    Text("\(Int(store.batterySymbolScale * 100))%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        )
    }

    private var hardwareColorGroup: some View {
        SettingsGroup(localization.string(.settingsHardwareRingGroupColor)) {
            SettingsToggleRow(
                symbol: "circle.lefthalf.filled",
                tint: .purple,
                title: localization.string(.settingsHardwareRingMonochrome),
                subtitle: localization.string(.settingsHardwareRingMonochromeDescription),
                isOn: Binding(
                    get: { editor.hardwareRingConfiguration.color.monochrome },
                    set: { setColorMonochrome($0) }
                )
            )
            SettingsDivider()
            SettingsToggleRow(
                symbol: "exclamationmark.triangle",
                tint: .orange,
                title: localization.string(.settingsHardwareRingThresholdColors),
                subtitle: localization.string(.settingsHardwareRingThresholdColorsDescription),
                isOn: Binding(
                    get: { editor.hardwareRingConfiguration.color.thresholdColors },
                    set: { setColorThresholdColors($0) }
                )
            )
            .disabled(editor.hardwareRingConfiguration.color.monochrome)
            // The per-metric colour wells write the shared metric palette, so
            // an instance editor omits them instead of quietly changing the
            // main icon's colours. The page's shared-appearance notice says
            // where they live.
            if editor.showsSharedAppearanceControls,
               !editor.hardwareRingConfiguration.color.monochrome {
                // Memory pressure has its own three-colour group; it has no
                // per-metric colour well, so skip the row instead of showing an
                // inert one.
                if editor.hardwareRingConfiguration.primaryMetric != .memoryPressure {
                    SettingsDivider()
                    hardwareColorRowOrHint(
                        title: .settingsHardwareRingLeftColor,
                        metric: editor.hardwareRingConfiguration.primaryMetric
                    )
                    .settingsRowAnchor("appIcon.metricColor")
                }
                if editor.hardwareRingConfiguration.layout == .dual,
                   hardwareSecondaryMetric != .memoryPressure {
                    SettingsDivider()
                    hardwareColorRowOrHint(
                        title: .settingsHardwareRingRightColor,
                        metric: hardwareSecondaryMetric
                    )
                    .settingsRowAnchor("appIcon.metricColorSecondary")
                }
            }
        }
    }

    private var hardwareAdvancedGroup: some View {
        SettingsGroup(localization.string(.settingsHardwareRingGroupAdvanced)) {
            ForEach(Array(editor.hardwareRingConfiguration.referencedMetrics.filter {
                !$0.usesStatusSnapshot && $0 != .memoryPressure
            }.enumerated()), id: \.element) { index, metric in
                if index > 0 { SettingsDivider() }
                hardwareAdvancedRow(for: metric)
            }
            SettingsDivider()
            SettingsRow(
                title: localization.string(.settingsHardwareRingReset),
                subtitle: nil,
                leading: { SettingsIcon(symbol: "arrow.counterclockwise", tint: .gray) },
                trailing: {
                    Button(localization.string(.settingsHardwareRingReset)) {
                        resetHardwareMetricOptions()
                    }
                    .controlSize(.small)
                }
            )
        }
    }

    @ViewBuilder
    private func hardwareAdvancedRow(for metric: HardwareMonitorMetric) -> some View {
        if metric.isSpeedMetric {
            // The speed cap is one stored value shared by every icon, not an
            // instance field; the main icon's editor owns it.
            if editor.showsSharedAppearanceControls {
                SettingsRow(
                    title: metricLabel(metric),
                    subtitle: localization.string(.hardwareMonitorSpeedCapDescription),
                    leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
                    trailing: {
                        HardwareCapField(value: speedCapBinding(metric),
                                         range: SettingsStore.hardwareSpeedCapRange)
                    }
                )
                .settingsRowAnchor("appIcon.speedCap")
            }
        } else {
        let options = editor.hardwareRingConfiguration.options(for: metric)
        // Threshold colours are only used when the ring is coloured and the
        // "threshold colours" switch is on; otherwise the steppers are inert.
        let thresholdsEnabled = !editor.hardwareRingConfiguration.color.monochrome
            && editor.hardwareRingConfiguration.color.thresholdColors
        SettingsRow(
            title: metricLabel(metric),
            subtitle: hardwareRangeSubtitle(metric: metric, options: options),
            leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
            trailing: {
                VStack(alignment: .trailing, spacing: 6) {
                    hardwareStepper(
                        label: localization.string(.settingsHardwareRingWarning),
                        value: hardwareOptionBinding(metric, \HardwareMetricRingOptions.warningThreshold),
                        range: hardwareStepperRange(metric),
                        step: metric == .fan ? 100 : 1
                    )
                    .disabled(!thresholdsEnabled)
                    hardwareStepper(
                        label: localization.string(.settingsHardwareRingCritical),
                        value: hardwareOptionBinding(metric, \HardwareMetricRingOptions.criticalThreshold),
                        range: hardwareStepperRange(metric),
                        step: metric == .fan ? 100 : 1
                    )
                    .disabled(!thresholdsEnabled)
                    if !metric.isPercentageMetric && metric != .fan {
                        hardwareStepper(
                            label: "\(localization.string(.settingsHardwareRingRange)) ↓",
                            value: hardwareOptionBinding(metric, \HardwareMetricRingOptions.displayMinimum),
                            range: -50...150,
                            step: 1
                        )
                        hardwareStepper(
                            label: "\(localization.string(.settingsHardwareRingRange)) ↑",
                            value: hardwareOptionBinding(metric, \HardwareMetricRingOptions.displayMaximum),
                            range: -50...150,
                            step: 1
                        )
                    }
                }
            }
        )
        }
    }

    private func speedCapBinding(_ metric: HardwareMonitorMetric) -> Binding<Double> {
        metric == .downloadSpeed
            ? Binding(get: { store.hardwareDownloadCapMbps },
                      set: { store.hardwareDownloadCapMbps = ($0).rounded() })
            : Binding(get: { store.hardwareUploadCapMbps },
                      set: { store.hardwareUploadCapMbps = ($0).rounded() })
    }

    private func hardwareStepper(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Stepper(value: value, in: range, step: step) {
                Text("\(Int(value.wrappedValue.rounded()))")
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 44, alignment: .trailing)
            }
            .controlSize(.small)
        }
    }

    /// Battery arcs follow the system-battery ring's status colour, so their
    /// colour is edited there; show a hint instead of a (now inert) colour well.
    @ViewBuilder
    private func hardwareColorRowOrHint(
        title: LocalizationKey,
        metric: HardwareMonitorMetric
    ) -> some View {
        if metric == .batteryLevel {
            SettingsRow(
                title: localization.string(title),
                subtitle: localization.string(.settingsHardwareRingBatteryColorHint),
                leading: { SettingsIcon(symbol: metric.systemImage, tint: .green) },
                trailing: { EmptyView() }
            )
        } else {
            hardwareColorRow(title: title, metric: metric)
        }
    }

    private func hardwareColorRow(
        title: LocalizationKey,
        metric: HardwareMonitorMetric
    ) -> some View {
        SettingsRow(
            title: localization.string(title),
            subtitle: metricLabel(metric),
            leading: { SettingsIcon(symbol: metric.systemImage, tint: .purple) },
            trailing: {
                IconDesignerColorWell(
                    selection: hardwareColorBinding(metric: metric),
                    onEditingChanged: { _ in }
                )
                .frame(width: 44, height: 22)
            }
        )
    }

    // MARK: Hardware ring bindings & labels

    private var hardwareTopMode: HardwareTopMode {
        switch editor.hardwareRingConfiguration.topContent {
        case .hidden: return .hidden
        case .chargingIndicator: return .chargingIndicator
        case .memoryPressure, .value, .batteryPercentage, .automatic, .symbol: return .value
        }
    }

    /// The current top-marker reading shown in the "metric value" menu. Battery
    /// level is presented alongside the hardware metrics, so an existing
    /// `.batteryPercentage` content surfaces as `.batteryLevel`.
    private var hardwareTopReading: HardwareTopReading {
        switch editor.hardwareRingConfiguration.topContent {
        case .batteryPercentage: return .batteryLevel
        case .memoryPressure: return .memoryPressure
        case let .value(metric), let .symbol(metric): return .metric(effectiveRingMetric(metric))
        case .automatic, .hidden, .chargingIndicator:
            return .metric(effectiveRingMetric(editor.hardwareRingConfiguration.primaryMetric))
        }
    }

    /// The concrete hardware metric a top-marker value currently uses, defaulting
    /// to the primary metric (also used when switching back into value mode).
    private var hardwareTopMetric: HardwareMonitorMetric {
        if case let .metric(metric) = hardwareTopReading { return metric }
        return editor.hardwareRingConfiguration.primaryMetric
    }

    private func setHardwareLayout(_ layout: HardwareRingLayout) {
        var configuration = editor.hardwareRingConfiguration
        configuration.layout = layout
        if layout == .dual, configuration.secondaryMetric == nil {
            configuration.secondaryMetric = HardwareRingConfiguration.default.secondaryMetric
        }
        editor.hardwareRingConfiguration = configuration
    }

    private func setPrimaryMetric(_ metric: HardwareMonitorMetric) {
        var configuration = editor.hardwareRingConfiguration
        if configuration.secondaryMetric == metric {
            configuration.secondaryMetric = configuration.primaryMetric
        }
        configuration.primaryMetric = metric
        if configuration.layout == .single { configuration.secondaryMetric = nil }
        editor.hardwareRingConfiguration = configuration
    }

    private func setSecondaryMetric(_ metric: HardwareMonitorMetric) {
        var configuration = editor.hardwareRingConfiguration
        if metric == configuration.primaryMetric {
            configuration.primaryMetric = configuration.normalizedSecondaryMetric ?? .gpuUsage
        }
        configuration.secondaryMetric = metric
        editor.hardwareRingConfiguration = configuration
    }

    private func setTopMode(_ mode: HardwareTopMode) {
        var configuration = editor.hardwareRingConfiguration
        switch mode {
        case .hidden: configuration.topContent = .hidden
        case .value: configuration.topContent = .value(hardwareTopMetric)
        case .chargingIndicator: configuration.topContent = .chargingIndicator
        }
        editor.hardwareRingConfiguration = configuration
    }

    private func setTopReading(_ reading: HardwareTopReading) {
        var configuration = editor.hardwareRingConfiguration
        switch reading {
        case .batteryLevel: configuration.topContent = .batteryPercentage
        case .memoryPressure: configuration.topContent = .memoryPressure
        case let .metric(metric): configuration.topContent = .value(metric)
        }
        editor.hardwareRingConfiguration = configuration
    }

    private func setColorMonochrome(_ on: Bool) {
        var configuration = editor.hardwareRingConfiguration
        configuration.color.monochrome = on
        editor.hardwareRingConfiguration = configuration
    }

    private func setColorThresholdColors(_ on: Bool) {
        var configuration = editor.hardwareRingConfiguration
        configuration.color.thresholdColors = on
        editor.hardwareRingConfiguration = configuration
    }

    /// Shared per-metric colour: the same field the status-panel bar uses and the
    /// monitor tab edits. Switching the side's metric switches which colour this
    /// well shows and writes.
    private func hardwareColorBinding(metric: HardwareMonitorMetric) -> Binding<Color> {
        Binding(
            get: { IconAppearanceColorConversion.color(from: store.hardwareColor(for: metric)) },
            set: { color in
                store.setHardwareColor(IconAppearanceColorConversion.iconRGBA(from: color), for: metric)
            }
        )
    }

    private func hardwareOptionBinding(
        _ metric: HardwareMonitorMetric,
        _ keyPath: WritableKeyPath<HardwareMetricRingOptions, Double>
    ) -> Binding<Double> {
        Binding(
            get: { editor.hardwareRingConfiguration.options(for: metric)[keyPath: keyPath] },
            set: { newValue in
                var configuration = editor.hardwareRingConfiguration
                var options = configuration.options(for: metric)
                options[keyPath: keyPath] = newValue
                configuration.overrides[metric] = options.normalized(for: metric)
                editor.hardwareRingConfiguration = configuration
            }
        )
    }

    private func resetHardwareMetricOptions() {
        var configuration = editor.hardwareRingConfiguration
        for metric in configuration.referencedMetrics {
            configuration.overrides[metric] = nil
        }
        editor.hardwareRingConfiguration = configuration
    }

    private func hardwareStepperRange(_ metric: HardwareMonitorMetric) -> ClosedRange<Double> {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryUsage: return 0...100
        case .cpuTemperature, .gpuTemperature: return 30...120
        case .batteryTemperature: return 20...80
        case .fan: return 0...10_000
        case .downloadSpeed, .uploadSpeed: return SettingsStore.hardwareSpeedCapRange
        case .volume, .wifiSignal, .batteryLevel, .memoryPressure: return 0...100
        }
    }

    private func hardwareRangeSubtitle(metric: HardwareMonitorMetric, options: HardwareMetricRingOptions) -> String? {
        guard !metric.isPercentageMetric, !metric.isSpeedMetric, metric != .fan else { return nil }
        return "\(localization.string(.settingsHardwareRingRange)): \(Int(options.displayMinimum))–\(Int(options.displayMaximum))°C"
    }

    private func layoutLabel(_ layout: HardwareRingLayout) -> String {
        switch layout {
        case .single: return localization.string(.settingsHardwareRingLayoutSingle)
        case .dual: return localization.string(.settingsHardwareRingLayoutDual)
        }
    }

    /// Metrics selectable as the ring arcs (left/right) and as the top marker.
    /// Volume and Wi-Fi signal strength are included so they can fill either an
    /// arc or the top reading.
    private var hardwareRingMetricGroups: [(title: String, options: [HardwareMonitorMetric])] {
        let cpuOptions: [HardwareMonitorMetric] = store.hardwareTemperatureMonitoringEnabled
            ? [.cpuUsage, .cpuTemperature] : [.cpuUsage]
        let gpuOptions: [HardwareMonitorMetric] = store.hardwareTemperatureMonitoringEnabled
            ? [.gpuUsage, .gpuTemperature] : [.gpuUsage]
        return [
            ("CPU", cpuOptions),
            ("GPU", gpuOptions),
            (localization.string(.settingsHardwareRingGroupOther),
             HardwareMonitorMetric.otherArcMetrics)
        ]
    }

    /// Grouped choices for the top-marker "metric value" menu: the same metrics
    /// as the arcs plus battery level (电量), presented inside the Other group.
    private var hardwareTopMetricGroups: [(title: String, options: [HardwareTopReading])] {
        hardwareRingMetricGroups.map { group in
            // Battery level already has its own dedicated top reading, so the
            // arc-only entry is dropped from the top-marker menu.
            let options = group.options
                .filter { $0 != .batteryLevel && $0 != .memoryPressure }
                .map { HardwareTopReading.metric($0) }
            // Put battery level at the top of the Other group.
            if group.options.contains(.memoryUsage) {
                // Battery level and memory pressure are top-marker-only readings,
                // so they sit with the memory metrics in the Other group.
                return (group.title, [.batteryLevel, .memoryPressure] + options)
            }
            return (group.title, options)
        }
    }

    private func metricLabel(_ metric: HardwareMonitorMetric) -> String {
        localization.string(metric.titleKey)
    }

    private func topReadingLabel(_ reading: HardwareTopReading) -> String {
        switch reading {
        case let .metric(metric): return metricLabel(metric)
        case .batteryLevel: return localization.string(.settingsHardwareRingTopBatteryPercentage)
        case .memoryPressure: return localization.string(.hardwareDetailPressure)
        }
    }

    private func topModeLabel(_ mode: HardwareTopMode) -> String {
        switch mode {
        case .value: return localization.string(.settingsHardwareRingTopValue)
        case .chargingIndicator: return localization.string(.settingsHardwareRingTopChargingIndicator)
        case .hidden: return localization.string(.settingsHardwareRingTopHidden)
        }
    }

    /// Explains what still applies on a battery-less Mac (ring colour follows
    /// connected power and Low/High Power Mode) and what does not (percentage,
    /// charging marker), so the kept controls are not misleading.
    private var noBatteryHintGroup: some View {        SettingsGroup {
            SettingsHintRow(text: localization.string(.settingsBatteryNoBatteryHiddenOptions))
        }
    }

    // MARK: Progress

    private var progressGroup: some View {
        SettingsGroup(localization.string(.settingsBatteryGroupProgress)) {
            SettingsToggleRow(
                symbol: "circle.lefthalf.filled",
                tint: .blue,
                title: localization.string(.settingsBatterySplitGapProgress),
                subtitle: localization.string(.settingsBatterySplitGapProgressDescription),
                isOn: context.binding(get: { $0.batterySplitGapProgress },
                                      write: { $0.batterySplitGapProgress = $1 })
            )

            SettingsDivider()

            fullThresholdRow

            systemChargeLimitUnavailableNote
        }
    }

    /// Full-ring visual threshold (how complete the ring reads), not a charging
    /// limit. Kept apart from the real charge management controls.
    private var fullThresholdRow: some View {
        SettingsRow(
            "battery100.bolt",
            tint: .green,
            title: localization.string(.settingsBatteryFullThreshold),
            subtitle: localization.string(.settingsBatteryFullThresholdDescription),
            // The shortcut copies the system charge limit into the main icon's
            // threshold. An instance keeps its own copy of that field, so the
            // shortcut would write the wrong icon and is offered only for the
            // main icon.
            subtitleLink: editor.showsSharedAppearanceControls
                ? Text(localization.string(.settingsBatteryFullThresholdUseChargeLimit))
                    .foregroundColor(Color.accentColor)
                : nil,
            subtitleLinkAction: {
                store.applySystemChargeLimit()
            },
            trailing: {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { editor.batteryFullThreshold },
                            set: { editor.batteryFullThreshold = $0.rounded() }
                        ),
                        in: SettingsStore.batteryFullThresholdRange
                    )
                    .frame(width: 130)
                    .controlSize(.small)
                    .accessibilityLabel(
                        localization.string(.settingsBatteryFullThreshold)
                    )
                    .accessibilityValue("\(Int(editor.batteryFullThreshold))%")

                    Text("\(Int(editor.batteryFullThreshold))%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        )
        .settingsRowAnchor("appIcon.batteryFullThreshold")
    }

    @ViewBuilder
    private var systemChargeLimitUnavailableNote: some View {
        // Shown only after the user pressed “使用充电上限” and the private plist
        // could not be read. Not proactive: an idle page stays quiet. The
        // shortcut is main-icon-only, so the failure note is too: an instance
        // page never offers the action that produces this state.
        if editor.showsSharedAppearanceControls, store.batteryFullThresholdReadFailed {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.secondary)
                (
                    Text(localization.string(
                        .settingsBatteryFullThresholdSystemUnavailable
                    ))
                    + Text(" ")
                    + Text(localization.string(
                        .settingsBatteryFullThresholdOpenSystemSettings
                    ))
                    .foregroundColor(Color.accentColor)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture { openBatteryChargeSettings() }
                .accessibilityAddTraits(.isLink)
            }
            .padding(.horizontal, SettingsMetrics.rowPaddingH)
            .padding(.bottom, 6)
        }
    }

    /// Opens System Settings at Battery → Charging, where the user can read the
    /// real charge limit that this machine does not expose through a public API.
    private func openBatteryChargeSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Battery-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.battery"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: Colours

    private var colorsGroup: some View {
        BatteryStatusColorsGroup(context: context, hasBattery: effectiveHasBattery)
    }

    // MARK: Animations

    private var effectsGroup: some View {
        SettingsGroup(localization.string(.settingsBatteryGroupChargingEffects)) {
            SettingsToggleRow(
                symbol: "menubar.rectangle",
                tint: .green,
                title: localization.string(.settingsBatteryMenuBarChargingEffect),
                subtitle: localization.string(
                    .settingsBatteryMenuBarChargingEffectDescription
                ),
                isOn: $store.showsMenuBarChargingEffect
            )

            SettingsDivider()

            SettingsToggleRow(
                symbol: "dock.rectangle",
                tint: .green,
                title: localization.string(.settingsBatteryDockChargingEffect),
                subtitle: localization.string(
                    .settingsBatteryDockChargingEffectDescription
                ),
                isOn: $store.showsDockChargingEffect
            )

            SettingsDivider()

            SettingsToggleRow(
                symbol: "bolt.fill",
                tint: .yellow,
                title: localization.string(.settingsBatteryChargingBoltHeartbeat),
                subtitle: localization.string(.settingsBatteryChargingBoltHeartbeatDescription),
                isOn: $store.showsChargingBoltHeartbeat
            )
            .disabled(!store.showsChargingEffect || editor.batteryChargingMarker != .bolt)

            if ChargingEffectTestMode.isAvailable() {
                SettingsDivider()

                SettingsToggleRow(
                    symbol: SymbolFallback.name("flask.fill", "testtube.2"),
                    tint: .orange,
                    title: localization.string(.settingsBatteryChargingEffectTest),
                    subtitle: localization.string(.settingsBatteryChargingEffectTestDescription),
                    isOn: Binding(
                        get: { store.testsChargingEffect },
                        set: { store.setChargingEffectTestEnabled($0) }
                    )
                )
                .disabled(!store.showsChargingEffect)
            }
        }
        .settingsRowAnchor("appIcon.chargingEffects")
    }
}

/// A small picture tile for the ring-content picker. It renders the real Status
/// Trio icon scene for a fixed sample status through `IconCompositionResolver` —
/// the same path the menu bar and Dock draw — with only the outer-ring source
/// swapped between the two options. Everything else (the sample status, the
/// current appearance: stroke width, colours, centre and scale, and the
/// rendering environment) is identical for both tiles, so they differ only in
/// the ring.
private struct OuterRingContentPreview: View {
    let content: OuterRingContent
    @ObservedObject var store: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            MenuBarPreviewBackdrop(isDarkBackground: dark, cornerRadius: 6)
            if let image = RingContentPreviewScene.image(
                for: content,
                store: store,
                isDarkBackground: dark
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Builds the still preview for one ring-content option from the runtime
/// composition resolver — the same path the menu bar and Dock render — using a
/// fixed sample status so the tile never depends on a live AirPods connection
/// and switching options triggers no device query or sampling.
@MainActor
enum RingContentPreviewScene {
    static let sampleDate = Date(timeIntervalSince1970: 1_789_555_974)

    /// The configuration a ring-content tile renders. Starts from the live
    /// appearance so the preview matches the real menu-bar/Dock rendering, then
    /// swaps only the outer-ring source plus the AirPods ring behaviour the tile
    /// is meant to preview. Exposed for tests.
    static func configuration(
        for content: OuterRingContent,
        store: SettingsStore
    ) -> IconConfigurationV1 {
        var configuration = store.derivedIconConfigurationFromSettings()
        switch content {
        case .systemBattery:
            configuration.composition.outerRing = SlotSelection(primary: .systemBattery)
        case .airPodsBattery:
            configuration.composition.outerRing = SlotSelection(primary: .airPodsBattery)
        case .hardwareMonitor:
            configuration.composition.outerRing = SlotSelection(primary: .hardwareMonitor)
        }
        // The derived configuration only carries the AirPods ring behaviour when
        // the stored selection is already AirPods; the tile must preview the real
        // design regardless of which option is currently selected.
        configuration.behaviors.airPodsRing = store.airPodsRingUsesDualRing ? .dual : .single
        configuration.behaviors.showsAirPodsTopSymbol = store.showsAirPodsTopSymbolInRing
        return configuration
    }

    static func image(
        for content: OuterRingContent,
        store: SettingsStore,
        isDarkBackground: Bool
    ) -> NSImage? {
        let configuration = configuration(for: content, store: store)
        let inputs = IconPreviewInputBuilder.simulated(
            samples: IconPreviewSampleValues(),
            configuration: configuration,
            target: .currentAudioOutput,
            now: sampleDate,
            hardwareMetricColors: store.hardwareMonitorMetricColors,
            hardwareSpeedCapsMbps: [
                .downloadSpeed: store.hardwareDownloadCapMbps,
                .uploadSpeed: store.hardwareUploadCapMbps
            ]
        )
        let scene = IconCompositionResolver.resolve(
            inputs: inputs,
            configuration: configuration,
            now: sampleDate
        ).scene
        return StatusIconPreviewCache.shared.image(
            scene: scene,
            size: 28,
            scale: 2,
            appearance: MenuBarPreviewBackdrop.appearance(isDarkBackground: isDarkBackground)
        )
    }


}

/// Numeric broadband-cap field: type a value directly (no stepper). Values are
/// clamped to the allowed range and rounded on commit; intermediate typing is
/// preserved so the user can clear/enter freely.
struct HardwareCapField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @EnvironmentObject private var localization: Localization
    @State private var text: String = ""

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                TextField("", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 68)
                    .labelsHidden()
                    .onAppear { text = formatted(value) }
                    .onChange(of: text) { newText in
                        if let parsed = parse(newText) {
                            let clamped = min(range.upperBound, max(range.lowerBound, parsed.rounded()))
                            if clamped != value { value = clamped }
                        }
                    }
                    .onChange(of: value) { newValue in
                        if parse(text) != newValue { text = formatted(newValue) }
                    }
                    .onSubmit { text = formatted(value) }
                Text("Mbps")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Text("≈ \(String(format: "%.1f", value / 8)) MB/s")
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .fixedSize()
    }

    private func parse(_ string: String) -> Double? {
        let cleaned = string.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    private func formatted(_ value: Double) -> String {
        "\(Int(value.rounded()))"
    }
}
