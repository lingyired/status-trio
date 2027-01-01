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
        /// Broad discovery terms shared by selectors; rank below specific matches.
        let relatedKeywords: [String]
        /// Anchor the sidebar search scrolls to after this entry is selected
        /// (for example `appIcon.segment.ring`). `nil` entries only open the
        /// page without deep-scrolling.
        let reveal: String?
        /// Set when the row is main-icon-only: selecting it must select the
        /// main icon before revealing the segment and its concrete control.
        let mainIcon: SettingsMainIconTarget?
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
            relatedKeywords: [String] = [],
            reveal: String? = nil,
            mainIcon: SettingsMainIconTarget? = nil,
            isGroup: Bool = false,
            prerequisite: Prerequisite? = nil
        ) {
            self.section = section
            self.title = title
            self.keywords = keywords.map { SettingsSearchIndex.normalized($0) }
            self.relatedKeywords = relatedKeywords.map { SettingsSearchIndex.normalized($0) }
            self.reveal = reveal
            self.mainIcon = mainIcon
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
        .dock: ["dock", "menubar", "menu bar", "visibility", "图标", "菜单栏", "显示位置", "程序坞"],
        .menuBarInstances: ["instance", "instances", "menubar", "text", "菜单栏", "文字", "布局"],
        .menuBarGroups: ["group", "groups", "merge", "merged", "gap", "spacing", "分组", "合并", "间隙"],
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

    private static let normalizedPageKeywords = pageKeywords.mapValues { $0.map { normalized($0) } }

    /// Metric vocabulary shared by every metric selector (ring, middle icon,
    /// bottom indicator, monitor, menu-bar editor, …). With the all-tokens-match
    /// rule this makes "cpu 温度" / "cpu temp" surface every place that lets you
    /// choose that metric, not just the page that owns it.
    static let metricVocabulary: [String] = [
        "cpu", "gpu", "memory", "ram", "内存", "压力",
        "temperature", "temp", "温度", "fan", "风扇",
        "download", "upload", "下载", "上传", "network", "网络",
        "volume", "audio", "音量", "声音", "wifi", "wi-fi", "信号", "signal",
        "battery", "电池", "电量", "disk", "ssd", "磁盘", "容量",
        "frequency", "频率", "usage", "使用率", "占用", "power", "功耗",
        "read", "write", "读写",
    ]

    static let menuBarMetricPaletteReveal = "menuBarInstances.group.metrics"

    /// Extra terms for the menu-bar line-chip metric palette, which also offers
    /// system power, disk read/write, memory used/free and Wi-Fi status — not
    /// only the hardware-monitor metrics.
    static let menuBarMetricVocabulary: [String] = metricVocabulary + [
        "系统", "功耗", "功率", "输入", "输出", "读取", "写入", "已用", "可用",
        "空闲", "free", "used", "total", "status", "状态", "连接", "断开",
        "connected", "disconnected", "system", "input", "output",
    ]

    /// The hand-curated searchable settings, grouped by the page that hosts
    /// them. Kept next to the page routing here so a new row is easy to add
    /// without touching the view. Hardware-metric colour rows are generated
    /// separately (see `colorMetricEntries`) so every metric colour is
    /// searchable on both the monitor and colours pages.
    private static let baseEntries: [Entry] = [
        .init(.appIcon, .settingsIconSize, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsMiddleIconSize, reveal: "appIcon.segment.middle"),
        .init(.appIcon, .settingsRingShape, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsRingStrokeStyle, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsTopMarkerScale, reveal: "appIcon.segment.appearance"),
        .init(.appIcon, .settingsBottomIndicatorMetric, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.bottom", prerequisite: .init(parent: .settingsBottomIndicatorSource, option: .settingsBottomIndicatorSourceMetric)),
        .init(.appIcon, .settingsMiddleIconMetric, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.middle"),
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
        .init(
            .appIcon,
            .settingsBatteryChargingBoltHeartbeat,
            reveal: "appIcon.segment.ring",
            mainIcon: SettingsMainIconTarget(
                segment: IconEditorSegment.ring.rawValue,
                anchor: SettingsRevealAnchor.appIconChargingEffectsBoltHeartbeat,
                sourceAnchor: SettingsRevealAnchor.appIconRingContent
            ),
            prerequisite: .init(
                parent: .settingsRingContentRowTitle,
                option: .settingsRingContentSystemBattery
            )
        ),
        .init(
            .appIcon,
            .settingsBatteryDockChargingEffect,
            reveal: "appIcon.segment.ring",
            mainIcon: SettingsMainIconTarget(
                segment: IconEditorSegment.ring.rawValue,
                anchor: SettingsRevealAnchor.appIconChargingEffectsDock,
                sourceAnchor: SettingsRevealAnchor.appIconRingContent
            ),
            prerequisite: .init(
                parent: .settingsRingContentRowTitle,
                option: .settingsRingContentSystemBattery
            )
        ),
        .init(
            .appIcon,
            .settingsBatteryMenuBarChargingEffect,
            reveal: "appIcon.segment.ring",
            mainIcon: SettingsMainIconTarget(
                segment: IconEditorSegment.ring.rawValue,
                anchor: SettingsRevealAnchor.appIconChargingEffectsMenuBar,
                sourceAnchor: SettingsRevealAnchor.appIconRingContent
            ),
            prerequisite: .init(
                parent: .settingsRingContentRowTitle,
                option: .settingsRingContentSystemBattery
            )
        ),
        .init(.appIcon, .settingsBatteryFullThreshold, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsBatterySplitGapProgress, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingPrimaryMetric, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingSecondaryMetric, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingTopContent, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingTopMetric, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingGroupAdvanced, relatedKeywords: metricVocabulary, reveal: "appIcon.segment.ring", isGroup: true),
        .init(.appIcon, .settingsHardwareRingThresholdColors, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingMonochrome, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsHardwareRingLayout, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsDualRing, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsFallback, reveal: "appIcon.segment.ring"),
        .init(.appIcon, .settingsRingAirPodsTopSymbol, reveal: "appIcon.segment.ring"),
        .init(.dock, .settingsAppIconPlacement, reveal: "dock.group.placement", isGroup: true),
        .init(.dock, .settingsAppIconShowInDock, keywords: ["dock"], reveal: "dock.showInDock"),
        .init(.dock, .settingsAppIconShowInMenuBar, keywords: ["menu bar", "icon"], reveal: "dock.showInMenuBar"),
        .init(.dock, .settingsAppIconShowMenuBarTextInstances, keywords: ["menu bar", "text"], reveal: "dock.showMenuBarTextInstances"),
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
        .init(.keepAwake, .settingsQuickActionsAppearanceKeepsAutomatic, keywords: ["深色模式 自动", "深色模式 自動", "暗黑模式", "dark mode auto", "appearance schedule"], reveal: "keepAwake.group.panel"),
        .init(.keepAwake, .settingsPopupOrderQuickActions, reveal: "keepAwake.group.panel", isGroup: true),
        .init(.keepAwake, .settingsQuickActionsList, reveal: "keepAwake.group.actions", isGroup: true),
        .init(.keepAwake, .quickActionsLidSleep, keywords: ["合盖防睡眠", "闔蓋防睡眠", "盒盖不睡眠", "闔蓋不睡眠", "clamshell", "lid sleep"], reveal: "keepAwake.group.lid", isGroup: true),
        .init(.network, .settingsPanelShowNetwork, reveal: "network.group.panel"),
        .init(.network, .settingsNetworkShowLocalIP, keywords: ["本机 IP", "本機 IP", "局域网 IP", "區域網路 IP", "LAN IP", "local IP"], reveal: "network.group.panel"),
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
        .init(.monitor, .hardwareMonitorSettingsSpeedUnit, keywords: ["网速单位", "網速單位", "网速显示格式", "網速顯示格式", "network speed unit", "bandwidth unit", "MB/s"], reveal: "monitor.group.speedUnit"),
        .init(.monitor, .hardwareMonitorSettingsSplitGapProgress, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorSettingsTopApps, reveal: "monitor.group.panel"),
        .init(.monitor, .hardwareMonitorIncludeExternalInPercent, reveal: "monitor.group.externalDisk"),
        .init(.monitor, .hardwareMonitorMemory, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingCenterCPU, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingCenterGPU, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorRingValueSSD, reveal: "monitor.group.rings"),
        .init(.monitor, .hardwareMonitorSettingsMetrics, relatedKeywords: metricVocabulary, reveal: "monitor.group.rings", isGroup: true),
        .init(.monitor, .settingsHardwareRingGroupAdvanced, relatedKeywords: metricVocabulary, reveal: "monitor.group.rings", isGroup: true),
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
        .init(
            .popover,
            .settingsPanelLiquidGlassLayout,
            keywords: ["liquid glass", "layout", "floating", "cards", "control center", "液态玻璃", "布局", "悬浮", "分块", "控制中心"],
            reveal: "popover.group.background",
            prerequisite: .init(
                parent: .settingsPanelBackgroundStyle,
                option: .settingsPanelBackgroundStyleLiquidGlass
            )
        ),
        .init(
            .popover,
            .settingsPanelLiquidGlassPreset,
            keywords: ["liquid glass", "preset", "frosted", "clear", "follow system", "液态玻璃", "预设", "柔雾", "清澈", "跟随系统"],
            reveal: "popover.group.background",
            prerequisite: .init(
                parent: .settingsPanelBackgroundStyle,
                option: .settingsPanelBackgroundStyleLiquidGlass
            )
        ),
        .init(
            .popover,
            .settingsPanelLiquidGlassTranslucency,
            keywords: ["liquid glass", "translucency", "opacity", "transparency", "液态玻璃", "通透度", "透明度"],
            reveal: "popover.group.background",
            prerequisite: .init(
                parent: .settingsPanelBackgroundStyle,
                option: .settingsPanelBackgroundStyleLiquidGlass
            )
        ),
        .init(
            .popover,
            .settingsPanelLiquidGlassAccentTint,
            keywords: ["liquid glass", "tint", "accent", "液态玻璃", "强调色", "色调"],
            reveal: "popover.group.background",
            prerequisite: .init(
                parent: .settingsPanelBackgroundStyle,
                option: .settingsPanelBackgroundStyleLiquidGlass
            )
        ),
        .init(.popover, .settingsPanelBoldText, reveal: "popover.group.background"),
        .init(
            .popover,
            .settingsPanelBoldAllText,
            keywords: ["bold", "all", "font", "weight", "text", "加粗", "全部", "字体", "粗细"],
            reveal: "popover.group.background"
        ),
        .init(
            .popover,
            .settingsPanelAllTextWeight,
            keywords: ["bold", "weight", "font", "medium", "semibold", "heavy", "粗细", "字重", "中等", "偏粗", "粗体", "特粗"],
            reveal: "popover.group.background",
            prerequisite: .init(
                parent: .settingsPanelBoldAllText,
                option: .settingsPanelBoldAllText
            )
        ),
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
        .init(.popover, .settingsPopupSliderScrollTrigger, keywords: ["scroll", "wheel", "slider", "click", "hover", "滚轮", "滑杆", "点击选中", "悬停"], reveal: "popover.group.scroll"),
        .init(.popover, .settingsPopupVolumeScrollGroup, reveal: "popover.group.scroll", isGroup: true),
        .init(.popover, .settingsPanelOpenBehaviorTitle, reveal: "popover.group.openBehavior", isGroup: true),
        .init(.popover, .settingsPanelBackgroundTitle, reveal: "popover.group.background", isGroup: true),
        .init(.popover, .settingsPanelLevelSliderGroup, reveal: "popover.group.levelSlider", isGroup: true),
        .init(.popover, .settingsPopupOrder, reveal: "popover.group.order", isGroup: true),
        .init(.general, .menuBarRightClickAction, reveal: "general.group.system"),
        .init(.general, .settingsLanguage, reveal: "general.group.system"),
        .init(.general, .settingsLaunchAtLogin, keywords: ["开机启动", "開機啟動", "登录自启", "登入自啟", "startup", "autostart"], reveal: "general.group.system"),
        .init(.general, .settingsResetWindowSize, keywords: ["window", "size", "width", "窗口", "尺寸", "宽度"], reveal: "general.group.window"),
        .init(.general, .settingsUpdatesAutomatic, reveal: "general.group.updates"),
        .init(.general, .onboardingAnalyticsToggle, reveal: "general.group.analytics"),
        .init(.general, .settingsQuickActionsTitle, reveal: "general.group.quickActions", isGroup: true),
        .init(.general, .settingsUpdatesTitle, reveal: "general.group.updates", isGroup: true),
        .init(.general, .settingsAnalyticsTitle, reveal: "general.group.analytics", isGroup: true),
        .init(.menuBarGroups, .menuBarGroupsAutoJoin, keywords: ["自动加入", "默认分组", "auto join", "default group"], reveal: "menubar.groups.autoJoinToggle"),
        .init(.menuBarInstances, .menuBarEditorMetrics, relatedKeywords: menuBarMetricVocabulary, reveal: menuBarMetricPaletteReveal, isGroup: true),
    ]

    /// Final searchable set: the curated rows plus generated hardware-metric
    /// colour rows, de-duplicated by id so a row that already exists (for
    /// example 内存占用 on the monitor page) is not listed twice.
    static let entries: [Entry] = {
        var result = baseEntries
        var seen = Set(result.map(\.id))
        for entry in colorMetricEntries where !seen.contains(entry.id) {
            result.append(entry)
            seen.insert(entry.id)
        }
        return result
    }()

    /// One colour-well row per editable hardware metric, on both the System
    /// Monitor page and the unified Colors page. Both use the same
    /// `HardwareMonitorColorGroup` view, so the result scrolls to that group.
    private static let colorMetricEntries: [Entry] = {
        let metrics: [HardwareMonitorMetric] =
            [.cpuUsage, .cpuTemperature, .gpuUsage, .gpuTemperature]
            + HardwareMonitorMetric.colorEditableArcMetrics
        let anchors: [(SettingsView.Section, String)] = [
            (.monitor, "monitor.group.color"),
            (.colors, "colors.group.monitor"),
        ]
        var result: [Entry] = []
        for (section, reveal) in anchors {
            for metric in metrics {
                result.append(
                    Entry(
                        section,
                        metric.titleKey,
                        keywords: colorRowKeywords(for: metric),
                        reveal: reveal
                    )
                )
            }
            result.append(
                Entry(
                    section,
                    .hardwareMonitorSettingsItemDiskCapacity,
                    keywords: ["disk", "ssd", "磁盘", "容量", "color", "颜色"],
                    reveal: reveal
                )
            )
        }
        return result
    }()

    /// Language-neutral keywords for one hardware-metric colour row. The
    /// localized title already carries the metric name, so these add English
    /// terms, synonyms and the "color" word people type.
    private static func colorRowKeywords(for metric: HardwareMonitorMetric) -> [String] {
        let base: [String]
        switch metric {
        case .cpuUsage: base = ["cpu", "usage", "占用", "使用率"]
        case .cpuTemperature: base = ["cpu", "temperature", "temp", "温度"]
        case .gpuUsage: base = ["gpu", "usage", "占用", "使用率"]
        case .gpuTemperature: base = ["gpu", "temperature", "temp", "温度"]
        case .memoryUsage: base = ["memory", "ram", "内存", "占用"]
        case .batteryTemperature: base = ["battery", "电池", "temperature", "温度"]
        case .fan: base = ["fan", "风扇", "温度"]
        case .downloadSpeed: base = ["download", "network", "下载", "网络"]
        case .uploadSpeed: base = ["upload", "network", "上传", "网络"]
        case .volume: base = ["volume", "audio", "音量", "声音"]
        case .wifiSignal: base = ["wifi", "signal", "信号", "网络"]
        default: base = []
        }
        return base + ["color", "colors", "颜色", "配色"]
    }

    // MARK: - Query

    /// Fold case, diacritics and fullwidth input; treat punctuation as a
    /// word separator. Canonicalize common names whose spacing varies.
    static func normalized(_ value: String) -> String {
        let words = value
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: nil
            )
            .split { $0.isWhitespace || $0.isPunctuation }
        var canonical: [Substring] = []
        for word in words {
            switch (canonical.last, word) {
            case ("wi"?, "fi"):
                canonical[canonical.count - 1] = "wifi"
            case ("menu"?, "bar"):
                canonical[canonical.count - 1] = "menubar"
            default:
                canonical.append(word)
            }
        }
        return canonical.joined(separator: " ")
    }

    /// Splits a normalized query into whitespace-separated tokens. A multi-word
    /// query matches when every token matches, so "cpu 温度" finds the hardware
    /// monitor page instead of requiring the literal phrase "cpu 温度".
    static func tokens(in query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace })
            .flatMap { splittingCJKRuns(from: String($0)) }
            .filter { !$0.isEmpty }
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
    }

    /// Further splits one whitespace token at CJK/non-CJK boundaries so
    /// "cpu温度" also yields "cpu" and "温度".
    private static func splittingCJKRuns(from value: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var currentIsCJK: Bool?
        for character in value {
            let isCJK = character.unicodeScalars.allSatisfy { Self.isCJK($0) }
            if let prior = currentIsCJK, prior != isCJK {
                parts.append(current)
                current = ""
            }
            current.append(character)
            currentIsCJK = isCJK
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// True when every token is a substring of at least one haystack. Lets a
    /// single query match across the title and several keywords at once.
    private static func allTokensMatch(_ tokens: [String], in haystacks: [String]) -> Bool {
        guard !tokens.isEmpty else { return false }
        return tokens.allSatisfy { token in
            haystacks.contains { $0.contains(token) }
        }
    }

    private enum MatchRank: Int {
        case exactTitle
        case titlePrefix
        case exactKeyword
        case titleMatch
        case keywordMatch
        case relatedMatch
    }

    private static func matchRank(
        query: String,
        tokens: [String],
        title: String,
        keywords: [String],
        relatedKeywords: [String] = []
    ) -> MatchRank? {
        if title == query { return .exactTitle }
        if title.hasPrefix(query) { return .titlePrefix }
        if keywords.contains(query) { return .exactKeyword }
        if title.contains(query) || allTokensMatch(tokens, in: [title]) { return .titleMatch }
        let direct = [title] + keywords
        if allTokensMatch(tokens, in: direct) { return .keywordMatch }
        if !relatedKeywords.isEmpty,
           allTokensMatch(tokens, in: direct + relatedKeywords) { return .relatedMatch }
        return nil
    }

    private struct Candidate {
        let result: Result
        let title: String
        let keywords: [String]
        let relatedKeywords: [String]
    }

    /// Owned by one Settings window. Reuse folded titles while the language is
    /// unchanged, and skip ranking when an unrelated view update redraws the
    /// same query. No global cache or background work.
    final class Session {
        private var language: AppLanguage?
        private var candidates: [Candidate] = []
        private var lastQuery: String?
        private var lastResults: [Result] = []

        func search(
            _ rawQuery: String,
            language: AppLanguage,
            localize: (LocalizationKey) -> String,
            pageTitle: (SettingsView.Section) -> String
        ) -> [Result] {
            if self.language == language, lastQuery == rawQuery { return lastResults }
            let query = normalized(rawQuery)
            guard !query.isEmpty else { return [] }
            if self.language != language {
                candidates = prepare(localize: localize, pageTitle: pageTitle)
                self.language = language
            }
            lastQuery = rawQuery
            lastResults = rank(query, candidates: candidates)
            return lastResults
        }
    }

    static func search(
        _ rawQuery: String,
        localize: (LocalizationKey) -> String,
        pageTitle: (SettingsView.Section) -> String
    ) -> [Result] {
        let query = normalized(rawQuery)
        guard !query.isEmpty else { return [] }
        return rank(query, candidates: prepare(localize: localize, pageTitle: pageTitle))
    }

    private static func prepare(
        localize: (LocalizationKey) -> String,
        pageTitle: (SettingsView.Section) -> String
    ) -> [Candidate] {
        let pages = pageSections.map { section in
            Candidate(
                result: .page(section),
                title: normalized(pageTitle(section)),
                keywords: normalizedPageKeywords[section] ?? [],
                relatedKeywords: []
            )
        }
        let settings = entries.map { entry in
            Candidate(
                result: .setting(entry),
                title: normalized(localize(entry.title)),
                keywords: entry.keywords,
                relatedKeywords: entry.relatedKeywords
            )
        }
        return pages + settings
    }

    /// Rank pages and rows together so an exact setting can outrank a related
    /// page. Prefer a page on ties, and cap settings only after sorting.
    private static func rank(_ query: String, candidates: [Candidate]) -> [Result] {
        let queryTokens = tokens(in: query)
        typealias Hit = (result: Result, rank: MatchRank, title: String)
        let hits: [Hit] = candidates.compactMap { candidate in
            guard let rank = matchRank(
                query: query, tokens: queryTokens, title: candidate.title,
                keywords: candidate.keywords,
                relatedKeywords: candidate.relatedKeywords
            ) else { return nil }
            return (candidate.result, rank, candidate.title)
        }
        let ranked = hits.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank.rawValue < rhs.rank.rawValue }
            if (lhs.result.entry == nil) != (rhs.result.entry == nil) { return lhs.result.entry == nil }
            if let left = lhs.result.entry, let right = rhs.result.entry, left.isGroup != right.isGroup {
                return !left.isGroup
            }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.result.id < rhs.result.id
        }

        var remainingSettings = 30
        return ranked.compactMap { hit in
            guard hit.result.entry != nil else { return hit.result }
            guard remainingSettings > 0 else { return nil }
            remainingSettings -= 1
            return hit.result
        }
    }
}
