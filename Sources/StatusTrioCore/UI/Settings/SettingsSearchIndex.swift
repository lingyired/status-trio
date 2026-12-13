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
        /// A setting whose visibility depends on another control's value.
        /// Selecting the result reveals the parent selector and shows the hint;
        /// the app never changes the user's setting automatically.
        struct Prerequisite: Equatable {
            /// The parent control's label, e.g. the middle-icon source picker.
            let parent: LocalizationKey
            /// The option the user must choose there, e.g. "蓝牙设备".
            let option: LocalizationKey
        }

        let section: SettingsView.Section
        let title: LocalizationKey
        /// Language-neutral tokens (for example "wifi", "gpu") that also match
        /// this setting even when the localized title does not contain them.
        let keywords: [String]
        /// Anchor the sidebar search scrolls to after this entry is selected
        /// (for example `appIcon.segment.ring`). `nil` entries only open the
        /// page without deep-scrolling.
        let reveal: String?
        /// Set for a group-title entry ("颜色", "圆环指标", …) so the result row
        /// can label it as a section rather than a single setting.
        let isGroup: Bool
        /// Set when the row only appears after a parent selector takes a value.
        let prerequisite: Prerequisite?

        var id: String { "\(section.rawValue)|\(title.rawValue)" }

        init(
            _ section: SettingsView.Section,
            _ title: LocalizationKey,
            keywords: [String] = [],
            reveal: String? = nil,
            isGroup: Bool = false,
            prerequisite: Prerequisite? = nil
        ) {
            self.section = section
            self.title = title
            self.keywords = keywords
            self.reveal = reveal
            self.isGroup = isGroup
            self.prerequisite = prerequisite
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
        .colors: ["color", "colors", "tint", "palette", "颜色", "配色"],
        .popover: ["panel", "popover", "面板", "状态面板"],
        .general: ["general", "language", "launch", "update", "通用", "语言", "启动", "更新"],
    ]

    /// Every searchable setting, grouped by the page that hosts it. Kept next to
    /// the page routing here so a new row is easy to add without touching the
    /// view.
    static let entries: [Entry] = [
        .init(.appIcon, .settingsIconSize, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsMiddleIconSize, reveal: "appIcon.segment.middle"),
        .init(.appIcon, .settingsRingShape, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsRingStrokeStyle, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsTopMarkerScale, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsBottomIndicatorMetric, reveal: "appIcon.segment.bottom", prerequisite: .init(parent: .settingsBottomIndicatorSource, option: .settingsBottomIndicatorSourceMetric)),
        .init(.appIcon, .settingsAudioIndicatorStyle, reveal: "appIcon.segment.bottom", prerequisite: .init(parent: .settingsBottomIndicatorSource, option: .settingsBottomIndicatorSourceVolume)),
        .init(.appIcon, .settingsBluetoothVolumeColor, reveal: "appIcon.segment.bottom", prerequisite: .init(parent: .settingsBottomIndicatorSource, option: .settingsBottomIndicatorSourceVolume)),
        .init(.appIcon, .settingsBluetoothIconChoice, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconBluetooth)),
        .init(.appIcon, .settingsBluetoothIconColor, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconBluetooth)),
        .init(.appIcon, .settingsBluetoothNetworkIconSourceGroup, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconBluetooth)),
        .init(.appIcon, .settingsInputSourceMarker, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconInputSource)),
        .init(.appIcon, .settingsMiddleIconNetworkWarnings, reveal: "appIcon.segment.middle"),
        .init(.appIcon, .settingsNetworkConnectionIcons, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconNetwork)),
        .init(.appIcon, .settingsNetworkWiFiIconForEthernet, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconNetwork)),
        .init(.appIcon, .settingsNetworkWiFiIconForHotspot, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconNetwork)),
        .init(.appIcon, .settingsNetworkWiFiIconForInternetSharing, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconNetwork)),
        .init(.appIcon, .settingsNetworkWiFiIconForTemporaryConnection, reveal: "appIcon.segment.middle", prerequisite: .init(parent: .settingsMiddleIconSource, option: .settingsMiddleIconNetwork)),
        .init(.appIcon, .settingsBatteryChargingBoltHeartbeat, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatteryChargingEffectTest, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatteryDockChargingEffect, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatteryMenuBarChargingEffect, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatteryFullThreshold, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatterySimulateNoBattery, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatterySplitGapProgress, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingPrimaryMetric, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingSecondaryMetric, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingTopContent, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingTopMetric, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingThresholdColors, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingMonochrome, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingLayout, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsDualRing, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsFallback, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsTopSymbol, reveal: "appIcon.segment.ring"),
        .init(.dock, .settingsAppIconPlacement, reveal: "dock.group.placement", isGroup: true),
        .init(.dock, .settingsDockIconBackground, reveal: "dock.group.background"),
        .init(.dock, .settingsAppIconDockGroup, reveal: "dock.group.background", isGroup: true),
        .init(.battery, .settingsPanelShowBattery, reveal: "battery.group.panel"),
        .init(.battery, .lowPowerModeControl, reveal: "battery.group.powerModes"),
        .init(.battery, .lowPowerModeAutoEnable, reveal: "battery.group.powerModes"),
        .init(.battery, .autoLowPowerThreshold, reveal: "battery.group.powerModes"),
        .init(.battery, .settingsBatteryShowChargeToFullNow, reveal: "battery.group.charging"),
        .init(.battery, .settingsBatteryRestoreLimit, reveal: "battery.group.charging"),
        .init(.battery, .settingsBatteryPowerModeButtons, reveal: "battery.group.powerModes"),
        .init(.battery, .settingsBatteryPowerFlowDiagram, reveal: "battery.group.powerFlow"),
        .init(.battery, .settingsBatteryPowerInfoBar, reveal: "battery.group.powerFlow"),
        .init(.battery, .batteryHighEnergyApps, reveal: "battery.group.powerFlow"),
        .init(.battery, .settingsBatteryStatusColors, reveal: "battery.group.colors"),
        .init(.battery, .settingsBatteryCriticalThreshold, reveal: "battery.group.colors"),
        .init(.battery, .settingsBatteryMonochromeCharging, reveal: "battery.group.colors"),
        .init(.battery, .settingsNetworkPanelGroup, reveal: "battery.group.panel", isGroup: true),
        .init(.battery, .settingsBatteryGroupCharging, reveal: "battery.group.charging", isGroup: true),
        .init(.battery, .settingsBatteryGroupPowerModes, reveal: "battery.group.powerModes", isGroup: true),
        .init(.battery, .settingsBatteryGroupPower, reveal: "battery.group.powerFlow", isGroup: true),
        .init(.battery, .settingsBatteryGroupColors, reveal: "battery.group.colors", isGroup: true),
        .init(.battery, .settingsTopMarkerGroup, reveal: "battery.group.topMarkers", isGroup: true),
        .init(.keepAwake, .settingsKeepAwakeShowInPanel, reveal: "keepAwake.group.panel"),
        .init(.keepAwake, .settingsKeepAwakeAutoOff, reveal: "keepAwake.group.lid"),
        .init(.keepAwake, .settingsKeepAwakeAllowBattery, reveal: "keepAwake.group.lid"),
        .init(.keepAwake, .settingsKeepAwakeTurnOffBuiltinDisplay, reveal: "keepAwake.group.lid"),
        .init(.keepAwake, .settingsQuickActionsColumns, reveal: "keepAwake.group.panel"),
        .init(.keepAwake, .settingsQuickActionsHeight, reveal: "keepAwake.group.panel"),
        .init(.keepAwake, .settingsQuickActionsAppearanceKeepsAutomatic, reveal: "keepAwake.group.panel"),
        .init(.keepAwake, .settingsPopupOrderQuickActions, reveal: "keepAwake.group.panel", isGroup: true),
        .init(.keepAwake, .settingsQuickActionsList, reveal: "keepAwake.group.actions", isGroup: true),
        .init(.keepAwake, .quickActionsLidSleep, reveal: "keepAwake.group.lid", isGroup: true),
        .init(.network, .settingsPanelShowNetwork, reveal: "network.group.panel"),
        .init(.network, .settingsNetworkShowLocalIP, reveal: "network.group.panel"),
        .init(.network, .settingsNetworkPowerControl, reveal: "network.group.panel"),
        .init(.network, .settingsNetworkConfirmBeforePowerOff, reveal: "network.group.panel"),
        .init(.network, .settingsNetworkPanelGroup, reveal: "network.group.panel", isGroup: true),
        .init(.bluetooth, .settingsBluetoothShowInStatusPanel, reveal: "bluetooth.group.panel"),
        .init(.bluetooth, .settingsBluetoothShowDeviceList, reveal: "bluetooth.group.devices"),
        .init(.bluetooth, .settingsBluetoothMaximumVisible, reveal: "bluetooth.group.devices"),
        .init(.bluetooth, .settingsBluetoothBatteryLevels, reveal: "bluetooth.group.more"),
        .init(.bluetooth, .settingsBluetoothPowerControl, reveal: "bluetooth.group.more"),
        .init(.bluetooth, .settingsAppleDevicesAndBattery, reveal: "bluetooth.group.more"),
        .init(.bluetooth, .settingsAppleBackgroundRefresh, reveal: "bluetooth.group.more"),
        .init(.bluetooth, .settingsAppleBackgroundRefreshInterval, reveal: "bluetooth.group.more"),
        .init(.bluetooth, .settingsNetworkPanelGroup, reveal: "bluetooth.group.panel", isGroup: true),
        .init(.bluetooth, .settingsBluetoothMoreSettings, reveal: "bluetooth.group.more", isGroup: true),
        .init(.bluetooth, .settingsBluetoothDeviceListGroup, reveal: "bluetooth.group.devices", isGroup: true),
        .init(.bluetooth, .settingsBluetoothOrderTitle, reveal: "bluetooth.group.order", isGroup: true),
        .init(.audio, .settingsPanelShowAudio, reveal: "audio.group.panel"),
        .init(.audio, .settingsAudioShowAll, reveal: "audio.group.displayRules"),
        .init(.audio, .settingsAudioShowAllInput, reveal: "audio.group.displayRules"),
        .init(.audio, .settingsAudioMaximumVisible, reveal: "audio.group.displayRules"),
        .init(.audio, .settingsAudioMaximumVisibleInput, reveal: "audio.group.displayRules"),
        .init(.audio, .settingsAudioVolumeFeedback, reveal: "audio.group.feedback"),
        .init(.audio, .settingsPopupPanelScroll, reveal: "audio.group.scroll"),
        .init(.audio, .settingsAudioExternalVolumeDisplay, reveal: "audio.group.externalVolume"),
        .init(.audio, .settingsAudioExternalVolumeControlMethod, reveal: "audio.group.externalVolume"),
        .init(.audio, .settingsAudioExternalVolumeBetterDisplay, reveal: "audio.group.externalVolume"),
        .init(.audio, .settingsAudioExternalVolumeCurrentOutput, reveal: "audio.group.externalVolume"),
        .init(.audio, .settingsNetworkPanelGroup, reveal: "audio.group.panel", isGroup: true),
        .init(.audio, .settingsAudioVolumeFeedbackTitle, reveal: "audio.group.feedback", isGroup: true),
        .init(.audio, .settingsAudioVolumeScrollGroup, reveal: "audio.group.scroll", isGroup: true),
        .init(.audio, .settingsAudioDisplayRules, reveal: "audio.group.displayRules", isGroup: true),
        .init(.audio, .settingsAudioOrderTitle, reveal: "audio.group.order", isGroup: true),
        .init(.audio, .settingsAudioInputOrderTitle, reveal: "audio.group.inputOrder", isGroup: true),
        .init(.audio, .settingsAudioExternalVolumeTitle, reveal: "audio.group.externalVolume", isGroup: true),
        .init(.audio, .settingsAudioAirPodsInlineControlsTitle, reveal: "audio.group.airPods", isGroup: true),
        .init(.brightness, .settingsPanelShowBrightness, reveal: "brightness.group.panel"),
        .init(.brightness, .settingsBrightnessUseBetterDisplayCombined, reveal: "brightness.group.betterDisplay"),
        .init(.brightness, .settingsBrightnessBetterDisplayDisplay, reveal: "brightness.group.displays"),
        .init(.brightness, .settingsNetworkPanelGroup, reveal: "brightness.group.panel", isGroup: true),
        .init(.brightness, .settingsBrightnessGroupTitle, reveal: "brightness.group.displays", isGroup: true),
        .init(.brightness, .settingsBrightnessGroupBetterDisplay, reveal: "brightness.group.betterDisplay", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsShowInPanel, reveal: "monitor.group.panel"),
        .init(.monitor, .hardwareMonitorSettingsShowRings, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorSettingsShowSummaryRow, reveal: "monitor.group.bottomBar"),
        .init(.monitor, .hardwareMonitorSettingsTemperatureMonitoring, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorSettingsTemperatureUnit, reveal: "monitor.group.temperatureUnit"),
        .init(.monitor, .hardwareMonitorSettingsSpeedUnit, reveal: "monitor.group.speedUnit"),
        .init(.monitor, .hardwareMonitorSettingsSplitGapProgress, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorSettingsTopApps, reveal: "monitor.group.panel"),
        .init(.monitor, .hardwareMonitorIncludeExternalInPercent, reveal: "monitor.group.externalDisk"),
        .init(.monitor, .hardwareMonitorMemory, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingCenterCPU, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingCenterGPU, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingValueSSD, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorExternalDiskGroup, reveal: "monitor.group.externalDisk", isGroup: true),
        .init(.monitor, .settingsTabPanel, reveal: "monitor.group.panel", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsColorTitle, reveal: "monitor.group.color", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsGroupRings, reveal: "monitor.group.rings", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsGroupSpeedUnit, reveal: "monitor.group.speedUnit", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsGroupTemperatureUnit, reveal: "monitor.group.temperatureUnit", isGroup: true),
        .init(.monitor, .hardwareMonitorSettingsGroupBottomBar, reveal: "monitor.group.bottomBar", isGroup: true),
        .init(.collection, .hardwareMonitorSettingsBackground, reveal: "collection.group.history"),
        .init(.collection, .hardwareMonitorSettingsHistoryWindow, reveal: "collection.group.history"),
        .init(.collection, .settingsRefreshIntervalOnPower, reveal: "collection.group.system"),
        .init(.collection, .settingsRefreshIntervalOnBattery, reveal: "collection.group.system"),
        .init(.collection, .collectionRowPreset, reveal: "collection.group.presets"),
        .init(.colors, .settingsBatteryGroupColors, reveal: "battery.group.colors", isGroup: true),
        .init(.colors, .settingsTabBluetooth, reveal: "colors.group.bluetooth", isGroup: true),
        .init(.colors, .settingsColorsGroupAirPods, reveal: "colors.group.airPods", isGroup: true),
        .init(.colors, .settingsTabMonitor, reveal: "colors.group.monitor", isGroup: true),
        .init(.colors, .settingsTabPanel, reveal: "colors.group.panel", isGroup: true),
        .init(.collection, .collectionRowUIRefresh, reveal: "collection.group.interface"),
        .init(.collection, .collectionGroupPresets, reveal: "collection.group.presets", isGroup: true),
        .init(.collection, .collectionGroupApps, reveal: "collection.group.apps", isGroup: true),
        .init(.collection, .collectionGroupInterface, reveal: "collection.group.interface", isGroup: true),
        .init(.collection, .collectionGroupOnDemand, reveal: "collection.group.onDemand", isGroup: true),
        .init(.collection, .collectionGroupHistory, reveal: "collection.group.history", isGroup: true),
        .init(.popover, .settingsPageAppearance, reveal: "popover.group.background"),
        .init(.popover, .settingsPanelBackgroundStyle, reveal: "popover.group.background"),
        .init(.popover, .settingsPanelBoldText, reveal: "popover.group.background"),
        .init(.popover, .settingsPanelShowsPanelOnHover, reveal: "popover.group.openBehavior"),
        .init(.popover, .settingsPanelOpenAnimationTitle, reveal: "popover.group.openAnimation", isGroup: true),
        .init(.popover, .settingsPanelLevelSliderColor, reveal: "popover.group.levelSlider"),
        .init(.popover, .settingsPanelLevelSliderThickness, reveal: "popover.group.levelSlider"),
        .init(.popover, .settingsPanelKeepOpenForComparison, reveal: "popover.group.openBehavior"),
        .init(.popover, .settingsPanelReturnsToSummaryOnOpen, reveal: "popover.group.openBehavior"),
        .init(.popover, .settingsPanelShowsDetailsAlongside, reveal: "popover.group.openBehavior"),
        .init(.popover, .settingsPopupScrollWheelStep, reveal: "popover.group.scroll"),
        .init(.popover, .settingsPopupWheelAdjustsSliders, reveal: "popover.group.scroll"),
        .init(.popover, .settingsPopupVolumeScrollNatural, reveal: "popover.group.scroll"),
        .init(.popover, .settingsPopupVolumeScrollGroup, reveal: "popover.group.scroll", isGroup: true),
        .init(.popover, .settingsPanelOpenBehaviorTitle, reveal: "popover.group.openBehavior", isGroup: true),
        .init(.popover, .settingsPanelBackgroundTitle, reveal: "popover.group.background", isGroup: true),
        .init(.popover, .settingsPanelLevelSliderGroup, reveal: "popover.group.levelSlider", isGroup: true),
        .init(.popover, .settingsPopupOrder, reveal: "popover.group.order", isGroup: true),
        .init(.general, .menuBarRightClickAction, reveal: "general.group.system"),
        .init(.general, .settingsLanguage, reveal: "general.group.system"),
        .init(.general, .settingsLaunchAtLogin, reveal: "general.group.system"),
        .init(.general, .settingsUpdatesAutomatic, reveal: "general.group.updates"),
        .init(.general, .onboardingAnalyticsToggle, reveal: "general.group.analytics"),
        .init(.general, .settingsQuickActionsTitle, reveal: "general.group.quickActions", isGroup: true),
        .init(.general, .settingsUpdatesTitle, reveal: "general.group.updates", isGroup: true),
        .init(.general, .settingsAnalyticsTitle, reveal: "general.group.analytics", isGroup: true),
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
