# Module: battery

Generated from `SettingsSemanticCatalog`. Do not edit by hand.

| id | title | type | default | storage key |
|---|---|---|---|---|
| `battery.appleBattery.refreshIntervalMinutes` | Apple 设备电量刷新间隔 | `integer` | — | appleBatteryRefreshIntervalMinutes |
| `battery.appleDevicesAndBattery.enabled` | 显示 Apple 设备与电量 | `boolean` | — | showsAppleDevicesAndBattery |
| `battery.automation.autoLowPower` | 自动开启低电量模式 | `boolean` | — | autoEnablesLowPowerMode |
| `battery.automation.autoLowPowerDisable` | 自动退出低电量模式 | `boolean` | — | autoDisablesLowPowerModeAtThreshold |
| `battery.automation.controlsLowPowerMode` | 允许控制低电量模式 | `boolean` | — | controlsLowPowerMode |
| `battery.automation.lowPowerDisableThreshold` | 自动退出低电量模式阈值 | `number` | 50.0 | lowPowerAutoDisableThreshold |
| `battery.automation.lowPowerThreshold` | 自动低电量模式阈值 | `number` | 20.0 | autoLowPowerThreshold |
| `battery.bluetoothPowerControl.enabled` | 显示蓝牙开关控件 | `boolean` | — | showsBluetoothPowerControl |
| `battery.bottomIndicatorStyle` | 电池底部指示样式 | `enumeration` | — | batteryBottomIndicatorStyle |
| `battery.chargeToFullButton.enabled` | 显示立即充满按钮 | `boolean` | — | showsChargeToFullNowButton |
| `battery.chargeToFullCancel.enabled` | 启用取消立即充满 | `boolean` | — | enablesChargeToFullCancel |
| `battery.chargeToFullRestoreLimit` | 取消后恢复的充电上限 | `number` | — | chargeToFullRestoreLimit |
| `battery.charging.boltHeartbeat` | 充电闪电心跳动画 | `boolean` | — | showsChargingBoltHeartbeat |
| `battery.charging.dockEffect` | Dock 充电效果 | `boolean` | — | showsDockChargingEffect |
| `battery.charging.menuBarEffect` | 菜单栏充电效果 | `boolean` | — | showsMenuBarChargingEffect |
| `battery.confirmWiFiPowerOff` | 关闭 Wi-Fi 前确认 | `boolean` | — | confirmsWiFiPowerOff |
| `battery.highEnergyApps.enabled` | 显示高耗能 App | `boolean` | — | showsHighEnergyApps |
| `battery.highEnergyApps.refreshIntervalSeconds` | 高耗能 App 刷新间隔 | `number` | — | highEnergyAppsRefreshIntervalSeconds |
| `battery.legacyChargeLimit.panelButton` | 面板显示立即充满按钮（13–15） | `boolean` | — | showsLegacyChargeToFullButton |
| `battery.legacyChargeLimit.sleepPolicy` | 睡眠充电策略（13–15） | `enumeration` | — | legacySleepPolicy |
| `battery.marker.charging` | 充电标记 | `enumeration` | — | batteryChargingMarker |
| `battery.marker.connected` | 已连接标记 | `enumeration` | — | batteryConnectedMarker |
| `battery.marker.noBattery` | 无电池标记 | `enumeration` | — | batteryNoBatteryMarker |
| `battery.marker.onBattery` | 使用电池时标记 | `enumeration` | — | batteryOnBatteryMarker |
| `battery.powerFlow.enabled` | 显示电量流向 | `boolean` | — | showsBatteryPowerFlow |
| `battery.powerInfoBar.enabled` | 功率信息条 | `boolean` | — | showsBatteryPowerInfoBar |
| `battery.powerModeButtons.enabled` | 电池行右侧显示两个切换图标 | `boolean` | — | showsBatteryPowerModeButtons |
| `battery.refreshInterval.onBattery` | 电池供电刷新间隔 | `number` | — | statusRefreshIntervalOnBatterySeconds |
| `battery.refreshInterval.onPower` | 接电源刷新间隔 | `number` | — | statusRefreshIntervalOnPowerSeconds |
| `battery.simulateNoBattery` | 模拟无电池 | `boolean` | — | simulatesNoBattery |
| `battery.splitGapProgress` | 电量环断口进度 | `boolean` | — | batterySplitGapProgress |
| `battery.statusColors` | 电池状态颜色 | `object` | — | batteryStatusColors.discharging |
| `battery.statusColors.enabled` | 使用电池状态颜色 | `boolean` | — | usesBatteryStatusColors |
| `battery.symbolScale` | 电池符号缩放 | `number` | — | batterySymbolScale |
| `battery.thresholds.critical` | 低电量颜色阈值 | `number` | — | batteryCriticalThreshold |
| `battery.thresholds.full` | 满电阈值 | `number` | — | batteryFullThreshold |
| `battery.wifiPowerControl.enabled` | 显示 Wi-Fi 开关控件 | `boolean` | — | showsWiFiPowerControl |
| `keepAwake.allowLidSleepOnBattery` | 使用电池时允许盒盖不睡眠 | `boolean` | — | allowLidSleepOnBattery |
| `keepAwake.autoDisableOnLowBattery` | 低电量时自动关闭盒盖不睡眠 | `boolean` | — | autoDisableLidSleepOnLowBattery |
| `keepAwake.displayControl` | 显示“保持屏幕常亮”快捷操作 | `boolean` | — | — |
| `keepAwake.lidControl` | 显示“盒盖不睡眠”快捷操作 | `boolean` | — | — |
| `keepAwake.turnOffBuiltinDisplayOnLidClose` | 合盖时关闭内建显示器 | `boolean` | — | turnsOffBuiltinDisplayOnLidClose |
| `quickActions.appearanceKeepsAutomatic` | 切换深色模式时保留「自动」外观 | `boolean` | false | appearanceToggleKeepsAutomatic |
| `quickActions.cleanKeyboardBlocksPointer` | 清理键盘时同时屏蔽触控板 | `boolean` | false | cleanKeyboardBlocksPointer |
| `quickActions.columns` | 每行快捷操作数量 | `enumeration` | `four` | quickActionColumns |
| `quickActions.enabledIDs` | 显示的快捷操作 | `orderedList` | — | quickActionIDs |
| `quickActions.order` | 快捷操作列表顺序 | `orderedList` | — | quickActionOrder |
| `quickActions.tileHeight` | 快捷操作方块高度 | `enumeration` | `standard` | quickActionTileHeight |
