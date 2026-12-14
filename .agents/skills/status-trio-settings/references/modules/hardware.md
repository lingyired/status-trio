# Module: hardware

Generated from `SettingsSemanticCatalog`. Do not edit by hand.

| id | title | type | default | storage key |
|---|---|---|---|---|
| `hardware.history.backgroundEnabled` | 后台历史采集 | `boolean` | — | hardwareBackgroundHistoryEnabled |
| `hardware.history.windowMinutes` | 历史记录长度（分钟） | `integer` | — | hardwareHistoryWindowMinutes |
| `hardware.memory.includePurgeable` | 已用内存包含可清除内存 | `boolean` | false | includesPurgeableInMemoryUsed |
| `hardware.metricBottomIndicatorStyle` | 硬件指标底部样式 | `enumeration` | — | metricBottomIndicatorStyle |
| `hardware.metricColors` | 硬件指标颜色 | `map` | — | hardwareMonitorMetricColorsV1 |
| `hardware.network.downloadCapMbps` | 下载速度上限（Mbps） | `number` | — | hardwareDownloadCapMbps |
| `hardware.network.uploadCapMbps` | 上传速度上限（Mbps） | `number` | — | hardwareUploadCapMbps |
| `hardware.refresh.cpuFrequency` | CPU 频率采集频率（秒） | `integer` | — | hardwareCPUFrequencyRefreshSeconds |
| `hardware.refresh.cpuFrequency.background` | CPU 频率后台频率（秒） | `integer` | — | hardwareCPUFrequencyBackgroundRefreshSeconds |
| `hardware.refresh.cpuFrequency.foreground` | CPU 频率前台频率（秒） | `integer` | — | hardwareCPUFrequencyForegroundRefreshSeconds |
| `hardware.refresh.cpuUsage` | CPU 占用采集频率（秒） | `integer` | — | hardwareCPUUsageRefreshSeconds |
| `hardware.refresh.cpuUsage.background` | CPU 占用后台频率（秒） | `integer` | — | hardwareCPUUsageBackgroundRefreshSeconds |
| `hardware.refresh.cpuUsage.foreground` | CPU 占用前台频率（秒） | `integer` | — | hardwareCPUUsageForegroundRefreshSeconds |
| `hardware.refresh.disk` | 磁盘读写采集频率（秒） | `integer` | — | hardwareDiskRefreshSeconds |
| `hardware.refresh.diskCapacity` | 磁盘容量采集频率（秒） | `integer` | — | hardwareDiskCapacityRefreshSeconds |
| `hardware.refresh.diskCapacity.background` | 磁盘容量后台频率（秒） | `integer` | — | hardwareDiskCapacityBackgroundRefreshSeconds |
| `hardware.refresh.diskCapacity.foreground` | 磁盘容量前台频率（秒） | `integer` | — | hardwareDiskCapacityForegroundRefreshSeconds |
| `hardware.refresh.diskThroughput.background` | 磁盘读写后台频率（秒） | `integer` | — | hardwareDiskBackgroundRefreshSeconds |
| `hardware.refresh.diskThroughput.foreground` | 磁盘读写前台频率（秒） | `integer` | — | hardwareDiskForegroundRefreshSeconds |
| `hardware.refresh.fan.background` | 风扇后台频率（秒） | `integer` | — | hardwareFanBackgroundRefreshSeconds |
| `hardware.refresh.fan.foreground` | 风扇前台频率（秒） | `integer` | — | hardwareFanForegroundRefreshSeconds |
| `hardware.refresh.gpuUsage` | GPU 占用采集频率（秒） | `integer` | — | hardwareGPUUsageRefreshSeconds |
| `hardware.refresh.gpuUsage.background` | GPU 占用后台频率（秒） | `integer` | — | hardwareGPUUsageBackgroundRefreshSeconds |
| `hardware.refresh.gpuUsage.foreground` | GPU 占用前台频率（秒） | `integer` | — | hardwareGPUUsageForegroundRefreshSeconds |
| `hardware.refresh.memory` | 内存采集频率（秒） | `integer` | — | hardwareMemoryRefreshSeconds |
| `hardware.refresh.memory.background` | 内存后台频率（秒） | `integer` | — | hardwareMemoryBackgroundRefreshSeconds |
| `hardware.refresh.memory.foreground` | 内存前台频率（秒） | `integer` | — | hardwareMemoryForegroundRefreshSeconds |
| `hardware.refresh.network` | 网络采集频率（秒） | `integer` | — | hardwareNetworkRefreshSeconds |
| `hardware.refresh.network.background` | 网络后台频率（秒） | `integer` | — | hardwareNetworkBackgroundRefreshSeconds |
| `hardware.refresh.network.foreground` | 网络前台频率（秒） | `integer` | — | hardwareNetworkForegroundRefreshSeconds |
| `hardware.refresh.temperature` | CPU/GPU 温度采集频率（秒） | `integer` | — | hardwareTemperatureRefreshSeconds |
| `hardware.refresh.temperature.background` | 温度后台频率（秒） | `integer` | — | hardwareTemperatureBackgroundRefreshSeconds |
| `hardware.refresh.temperature.foreground` | 温度前台频率（秒） | `integer` | — | hardwareTemperatureForegroundRefreshSeconds |
| `hardware.refresh.ui` | 界面刷新间隔（秒） | `integer` | — | hardwareUIRefreshIntervalSeconds |
| `hardware.ring.memoryDisplayMode` | 内存环显示模式 | `enumeration` | — | memoryRingDisplayModeV1 |
| `hardware.ring.ssdDisplayMode` | SSD 环显示模式 | `enumeration` | — | ssdRingDisplayModeV1 |
| `hardware.rings.enabled` | 显示硬件圆环 | `boolean` | true | showsHardwareRings |
| `hardware.speedUnitStyle` | 速率单位显示 | `enumeration` | `standard` | hardwareSpeedUnitStyleV1 |
| `hardware.ssd.externalVolumePaths` | 外置磁盘卷路径 | `set` | — | hardwareSSDExternalVolumePathsV1 |
| `hardware.ssd.includeExternalInPercent` | 外置磁盘计入百分比 | `boolean` | — | hardwareSSDIncludeExternalInPercentV1 |
| `hardware.summary.enabled` | 显示硬件摘要行 | `boolean` | true | showsHardwareSummaryRow |
| `hardware.summaryMetrics` | 启用的硬件摘要指标 | `set` | — | enabledHardwareSummaryMetricsV1 |
| `hardware.temperature.enabled` | 温度监控 | `boolean` | true | hardwareTemperatureMonitoringEnabledV1 |
| `hardware.temperatureUnitStyle` | 温度单位 | `enumeration` | `compact` | hardwareRingConfigurationV1 |
| `hardware.topApps.enabled` | 显示占用最高的 App | `boolean` | true | showsHardwareTopApps |
| `hardware.topApps.refreshSeconds` | 高占用应用刷新频率（秒） | `integer` | — | hardwareTopAppsRefreshSeconds |
