import Foundation

/// A localized, page-aware index behind the Settings search field.
///
/// The Settings sidebar has grown past the point where a user can scan it, so
/// the search field at the top of the sidebar looks options up through this
/// index. Every entry is declared with a `LocalizationKey` (never a raw string),
/// so result titles and matching follow the app's current language. Each entry
/// names the sidebar page it belongs to; choosing a result opens that page.
enum SettingsSearchIndex {

    struct Entry: Identifiable, Equatable {
        let section: SettingsView.Section
        let title: LocalizationKey
        /// Language-neutral tokens (for example "wifi", "gpu") that also match
        /// this setting even when the localized title does not contain them.
        let keywords: [String]

        var id: String { "\(section.rawValue)|\(title.rawValue)" }

        init(_ section: SettingsView.Section, _ title: LocalizationKey, keywords: [String] = []) {
            self.section = section
            self.title = title
            self.keywords = keywords
        }
    }

    /// One row in the search results.
    enum Result: Identifiable, Equatable {
        /// A whole page matched the query through its title or page keywords.
        case page(SettingsView.Section)
        /// A single setting matched the query.
        case setting(Entry)

        var id: String {
            switch self {
            case .page(let section): return "page|\(section.rawValue)"
            case .setting(let entry): return "setting|\(entry.id)"
            }
        }

        var section: SettingsView.Section {
            switch self {
            case .page(let section): return section
            case .setting(let entry): return entry.section
            }
        }

        var entry: Entry? {
            switch self {
            case .page: return nil
            case .setting(let entry): return entry
            }
        }
    }

    /// Pages that can appear as results. About shows no settings, so it is not
    /// part of the searchable set.
    static let pageSections: [SettingsView.Section] =
        SettingsView.Section.allCases.filter { $0 != .about }

    /// Extra, language-neutral keywords for whole pages, so "wifi", "gpu" or
    /// "airpods" find the right page even when its localized title uses other
    /// words.
    static let pageKeywords: [SettingsView.Section: [String]] = [
        .appIcon: ["icon", "ring", "外观", "圆环"],
        .dock: ["dock", "图标"],
        .menuBarInstances: ["instance", "instances", "menubar", "菜单栏", "布局"],
        .battery: ["battery", "charge", "power", "电池", "充电"],
        .network: ["network", "wifi", "ethernet", "vpn", "ssid", "ip"],
        .bluetooth: ["bluetooth", "airpods", "耳机", "设备"],
        .audio: ["audio", "sound", "volume", "声音", "音量"],
        .brightness: ["brightness", "display", "betterdisplay", "亮度"],
        .keepAwake: ["keep awake", "quick actions", "sleep", "唤醒", "快捷操作"],
        .monitor: ["hardware", "monitor", "cpu", "gpu", "memory", "fan", "ssd", "temperature", "硬件", "监控", "温度"],
        .collection: ["collection", "history", "refresh", "采集", "历史", "刷新"],
        .popover: ["panel", "popover", "面板", "状态面板"],
        .general: ["general", "language", "launch", "update", "通用", "语言", "启动", "更新"],
    ]

    /// Every searchable setting, grouped by the page that hosts it. Kept next to
    /// the page routing here so a new row is easy to add without touching the
    /// view.
    static let entries: [Entry] = [
        .init(.appIcon, .settingsIconSize),
        .init(.appIcon, .settingsMiddleIconSize),
        .init(.appIcon, .settingsRingShape),
        .init(.appIcon, .settingsRingStrokeStyle),
        .init(.appIcon, .settingsTopMarkerScale),
        .init(.appIcon, .settingsBottomIndicatorMetric),
        .init(.appIcon, .settingsAudioIndicatorStyle),
        .init(.appIcon, .settingsBluetoothVolumeColor),
        .init(.appIcon, .settingsBluetoothIconChoice),
        .init(.appIcon, .settingsBluetoothNetworkIconSourceGroup),
        .init(.appIcon, .settingsInputSourceMarker),
        .init(.appIcon, .settingsMiddleIconNetworkWarnings),
        .init(.appIcon, .settingsNetworkConnectionIcons),
        .init(.appIcon, .settingsNetworkWiFiIconForEthernet),
        .init(.appIcon, .settingsNetworkWiFiIconForHotspot),
        .init(.appIcon, .settingsNetworkWiFiIconForInternetSharing),
        .init(.appIcon, .settingsNetworkWiFiIconForTemporaryConnection),
        .init(.appIcon, .settingsBatteryChargingBoltHeartbeat),
        .init(.appIcon, .settingsBatteryChargingEffectTest),
        .init(.appIcon, .settingsBatteryDockChargingEffect),
        .init(.appIcon, .settingsBatteryMenuBarChargingEffect),
        .init(.appIcon, .settingsBatteryFullThreshold),
        .init(.appIcon, .settingsBatterySimulateNoBattery),
        .init(.appIcon, .settingsBatterySplitGapProgress),
        .init(.appIcon, .settingsHardwareRingPrimaryMetric),
        .init(.appIcon, .settingsHardwareRingSecondaryMetric),
        .init(.appIcon, .settingsHardwareRingTopContent),
        .init(.appIcon, .settingsHardwareRingTopMetric),
        .init(.appIcon, .settingsHardwareRingThresholdColors),
        .init(.appIcon, .settingsHardwareRingMonochrome),
        .init(.appIcon, .settingsHardwareRingLayout),
        .init(.appIcon, .settingsRingAirPodsDualRing),
        .init(.appIcon, .settingsRingAirPodsFallback),
        .init(.appIcon, .settingsRingAirPodsTopSymbol),
        // Dock
        .init(.dock, .settingsAppIconPlacement),
        .init(.dock, .settingsDockIconBackground),
        // Battery
        .init(.battery, .settingsPanelShowBattery),
        .init(.battery, .lowPowerModeControl),
        .init(.battery, .lowPowerModeAutoEnable),
        .init(.battery, .autoLowPowerThreshold),
        .init(.battery, .settingsBatteryShowChargeToFullNow),
        .init(.battery, .settingsBatteryRestoreLimit),
        .init(.battery, .settingsBatteryPowerModeButtons),
        .init(.battery, .settingsBatteryPowerFlowDiagram),
        .init(.battery, .settingsBatteryPowerInfoBar),
        .init(.battery, .batteryHighEnergyApps),
        .init(.battery, .settingsBatteryStatusColors),
        .init(.battery, .settingsBatteryCriticalThreshold),
        .init(.battery, .settingsBatteryMonochromeCharging),
        // Keep Awake / Quick Actions
        .init(.keepAwake, .settingsKeepAwakeShowInPanel),
        .init(.keepAwake, .settingsKeepAwakeAutoOff),
        .init(.keepAwake, .settingsKeepAwakeAllowBattery),
        .init(.keepAwake, .settingsKeepAwakeTurnOffBuiltinDisplay),
        .init(.keepAwake, .settingsQuickActionsColumns),
        .init(.keepAwake, .settingsQuickActionsHeight),
        // Network
        .init(.network, .settingsPanelShowNetwork),
        .init(.network, .settingsNetworkShowLocalIP),
        .init(.network, .settingsNetworkPowerControl),
        .init(.network, .settingsNetworkConfirmBeforePowerOff),
        // Bluetooth
        .init(.bluetooth, .settingsBluetoothShowInStatusPanel),
        .init(.bluetooth, .settingsBluetoothShowDeviceList),
        .init(.bluetooth, .settingsBluetoothMaximumVisible),
        .init(.bluetooth, .settingsBluetoothBatteryLevels),
        .init(.bluetooth, .settingsBluetoothPowerControl),
        .init(.bluetooth, .settingsAppleDevicesAndBattery),
        .init(.bluetooth, .settingsAppleBackgroundRefresh),
        .init(.bluetooth, .settingsAppleBackgroundRefreshInterval),
        .init(.bluetooth, .settingsBluetoothIconColor),
        // Audio
        .init(.audio, .settingsPanelShowAudio),
        .init(.audio, .settingsAudioShowAll),
        .init(.audio, .settingsAudioShowAllInput),
        .init(.audio, .settingsAudioMaximumVisible),
        .init(.audio, .settingsAudioMaximumVisibleInput),
        .init(.audio, .settingsAudioVolumeFeedback),
        .init(.audio, .settingsPopupPanelScroll),
        .init(.audio, .settingsAudioExternalVolumeDisplay),
        .init(.audio, .settingsAudioExternalVolumeControlMethod),
        .init(.audio, .settingsAudioExternalVolumeBetterDisplay),
        .init(.audio, .settingsAudioExternalVolumeCurrentOutput),
        // Brightness
        .init(.brightness, .settingsPanelShowBrightness),
        .init(.brightness, .settingsBrightnessUseBetterDisplayCombined),
        .init(.brightness, .settingsBrightnessBetterDisplayDisplay),
        // System Monitor / Hardware
        .init(.monitor, .hardwareMonitorSettingsShowInPanel),
        .init(.monitor, .hardwareMonitorSettingsShowRings),
        .init(.monitor, .hardwareMonitorSettingsShowSummaryRow),
        .init(.monitor, .hardwareMonitorSettingsTemperatureMonitoring),
        .init(.monitor, .hardwareMonitorSettingsTemperatureUnit),
        .init(.monitor, .hardwareMonitorSettingsSpeedUnit),
        .init(.monitor, .hardwareMonitorSettingsSplitGapProgress),
        .init(.monitor, .hardwareMonitorSettingsTopApps),
        .init(.monitor, .hardwareMonitorIncludeExternalInPercent),
        .init(.monitor, .hardwareMonitorMemory),
        .init(.monitor, .hardwareMonitorRingCenterCPU),
        .init(.monitor, .hardwareMonitorRingCenterGPU),
        .init(.monitor, .hardwareMonitorRingValueSSD),
        // Collection
        .init(.collection, .hardwareMonitorSettingsBackground),
        .init(.collection, .hardwareMonitorSettingsHistoryWindow),
        .init(.collection, .settingsRefreshIntervalOnPower),
        .init(.collection, .settingsRefreshIntervalOnBattery),
        .init(.collection, .collectionRowPreset),
        .init(.collection, .collectionRowUIRefresh),
        // Panel / Popover
        .init(.popover, .settingsPageAppearance),
        .init(.popover, .settingsPanelBackgroundStyle),
        .init(.popover, .settingsPanelBoldText),
        .init(.popover, .settingsPanelShowsPanelOnHover),
        .init(.popover, .settingsPanelOpenAnimationTitle),
        .init(.popover, .settingsPanelLevelSliderColor),
        .init(.popover, .settingsPanelLevelSliderThickness),
        .init(.popover, .settingsPanelKeepOpenForComparison),
        .init(.popover, .settingsPanelReturnsToSummaryOnOpen),
        .init(.popover, .settingsPanelShowsDetailsAlongside),
        .init(.popover, .settingsPopupScrollWheelStep),
        .init(.popover, .settingsPopupWheelAdjustsSliders),
        .init(.popover, .settingsPopupVolumeScrollNatural),
        // General
        .init(.general, .menuBarRightClickAction),
        .init(.general, .settingsLanguage),
        .init(.general, .settingsLaunchAtLogin),
        .init(.general, .settingsUpdatesAutomatic),
        .init(.general, .onboardingAnalyticsToggle),
    ]

    // MARK: - Query

    /// Case-, diacritic- and width-insensitive normalization so search behaves
    /// the same for "Wi-Fi", "wifi" and fullwidth input.
    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: nil
            )
    }

    /// Returns matching pages first, then matching settings, each ordered so a
    /// prefix match outranks a mid-string match. An empty or whitespace-only
    /// query returns no results (the sidebar shows its normal folders instead).
    static func search(
        _ rawQuery: String,
        localize: (LocalizationKey) -> String,
        pageTitle: (SettingsView.Section) -> String
    ) -> [Result] {
        let query = normalized(rawQuery)
        guard !query.isEmpty else { return [] }

        let pageHits: [(result: Result, rank: Int, index: Int)] = pageSections.enumerated().compactMap {
            index, section in
            let title = normalized(pageTitle(section))
            if title.contains(query) {
                return (.page(section), title.hasPrefix(query) ? 0 : 1, index)
            }
            let keywordHit = (pageKeywords[section] ?? []).contains { normalized($0).contains(query) }
            return keywordHit ? (.page(section), 2, index) : nil
        }
        let pages = pageHits
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.index < rhs.index
            }
            .map(\.result)

        let settingHits: [(result: Result, rank: Int, title: String)] = entries.compactMap { entry in
            let title = normalized(localize(entry.title))
            if title.contains(query) {
                return (.setting(entry), title.hasPrefix(query) ? 0 : 1, title)
            }
            let keywordHit = entry.keywords.contains { normalized($0).contains(query) }
            return keywordHit ? (.setting(entry), 2, title) : nil
        }
        let settings = settingHits
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.title < rhs.title
            }
            .prefix(30)
            .map(\.result)

        return pages + settings
    }
}
