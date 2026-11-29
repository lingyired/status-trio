# 数据采集频率与设置页 — 实施计划

> **已被取代**：2026-11-30 起硬件采集器改为前台/后台双频率，见
> `2026-11-30-foreground-background-cadence.md`。本文保留为初版单频率实施记录。

2026-11-29
设计稿：`docs/superpowers/specs/2026-11-29-data-collection-settings-design.md`
分支：`feat/data-collection-settings`（基于 `dsh-22af0bcb-5a55`）

## 目标与边界

把“多久采一次”收进新设置页；硬件采集器一个频率、所有使用方共享；没有使用方时暂停；渲染不设频率。第一批实现覆盖设计稿 §4.1 的 12 个采集器、§7 的页面、§8 的迁移/导出/目录，以及 §5.7 的必要阈值修正。

不在本计划：
- 功率（瓦）行、BLE/iPhone 电池等协议级间隔。
- 使用方明细展开、实例计数、档位前置 diff 弹窗（状态 chip + 档位帮助先做简版）。
- 把系统状态/应用能耗并入中央调度器（保留各自 owner）。

## 关键决定

- 用 `CollectionCollector` 注册表替换 `HardwareRefreshGroup`；硬件 8 个采集器 + `topApps`/`systemStatus`/`appEnergy`/`batteryDetails`。
- 硬件 cadence 通过 `HardwareMetricsService.cadenceProvider` 注入；`interval(for:) = max(metric floor, collector cadence)`。
- 删除 `panelCadenceProvider`/`backgroundCadenceProvider`/`panelDisplayCadence`/`panelStored` 的面板节流；面板直接读实时快照。
- 采样策略差异用 `CollectionCollector.policy` 表达；页面按 policy 渲染，不在页面里散落 `if collector == .systemStatus`。
- 设置键复用六个旧键，新增 CPU 频率、磁盘容量两个键；档位批量写入并提供一次重排。
- 新页面 `SettingsView.Section.collection`；旧位置（监控采样组、通用状态检查、电池高耗能 App 滑杆）删除。
- 慢频率阈值：样本 `freshnessWindow` 随 cadence 放大；网络/磁盘速率读取上限 15→45；调度不再固定 30 秒唤醒。
- 新增文案 zh-Hans 用中文，其他语言先补英文（本地化 parity 测试要求每个 key 都存在；后续可补翻译）。

## 文件结构

新增：

- `Sources/StatusTrioCore/Monitoring/CollectionCollector.swift` — 采集器注册表、policy、preset、consumer 标签。
- `Sources/StatusTrioCore/UI/Settings/CollectionSettingsSectionView.swift` — 新设置页。
- `Tests/StatusTrioCoreTests/CollectionCollectorTests.swift`
- `Tests/StatusTrioCoreTests/CollectionSettingsTests.swift`

修改（核心）：

- `Sources/StatusTrioCore/Monitoring/HardwareMetricsModels.swift` — 每样本 freshness 窗口。
- `Sources/StatusTrioCore/Monitoring/HardwareMetricsService.swift` — cadence provider、active collectors、consumer 标签、删面板节流、阈值。
- `Sources/StatusTrioCore/Monitoring/NetworkThroughputReader.swift`、`DiskThroughputReader.swift` — 最大间隔 45。
- `Sources/StatusTrioCore/Store/SystemStatusStore.swift` — 电源切换立即读（可选、低成本）。
- `Sources/StatusTrioCore/Settings/SettingsStore.swift` — 两个新键、选项、访问器、preset、cadence publisher。
- `Sources/StatusTrioCore/App/AppEnvironment.swift` — 注入 cadenceProvider、订阅 cadence 变化。
- `Sources/StatusTrioCore/Presentation/Panel/StatusPanelViewModel.swift` — 删旧 provider/节流。
- `Sources/StatusTrioCore/Monitoring/HardwareBackgroundDemandController.swift` — 删 background provider，触发列表补新键。
- `Sources/StatusTrioCore/UI/Settings/SettingsView.swift` — 新 section。
- `Sources/StatusTrioCore/UI/Settings/HardwareMonitorSectionView.swift` — 删采样组，保留 Top Apps 开关。
- `Sources/StatusTrioCore/UI/Settings/GeneralSectionView.swift` — 删状态检查滑杆。
- `Sources/StatusTrioCore/UI/Settings/BatterySectionView.swift` — 删高耗能 App 滑杆，留开关+提示。
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstanceEditorModel.swift` — 用 CollectionCollector 映射。
- `Sources/StatusTrioCore/Localization/LocalizationKey.swift` + 12 个 `Localizable.strings` — 新文案。
- `Sources/StatusTrioCore/Settings/Semantic/SettingsSemanticCatalog.swift` — 新 pref/描述。
- `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift`、`Core/CoreSettingsProvider.swift` — 新键。
- `docs/settings/settings-inventory.md`、生成的 schema/skill 产物 — 重新生成。

## 任务

### 任务 1：注册表与 preset（TDD）

1. 写 `CollectionCollectorTests`：
   - 每个采样指标恰好属于一个硬件采集器；`.volume/.wifiSignal/.batteryLevel` 返回 nil；fan RPM 归 temperature。
   - `options` 包含旧值（CPU/GPU/mem 2–8、net/disk 1–8、temp 4–8）；新键默认 5/15。
   - preset 的每个值都在对应 options 内；`balanced` 等于默认值。
   - `CollectionPreset` 的 12 个值覆盖 8 硬件 + 系统两档 + topApps + appEnergy。
2. 新建 `CollectionCollector.swift`：
   - `enum CollectionCollector: String, CaseIterable, Identifiable, Sendable`，12 case。
   - `var titleKey: LocalizationKey`、`symbolName: String`、`summaryGroup`、`isHardware`、`hardwareMetrics`、`options: [Int]?`、`defaultSeconds: Int?`、`policy`。
   - `static func collector(for metric: HardwareMetricID) -> CollectionCollector?`、`func owns(_ metric:) -> Bool`。
   - `enum CollectionCadencePolicy { case picker(options:[Int], defaultSeconds:Int), slider(ClosedRange<Int>, defaultSeconds:Int), powerState(defaultSeconds:Int), fixed(Int) }`。
   - `enum CollectionPreset: String, CaseIterable, Identifiable { case eco, balanced, responsive }`，`values: [CollectionCollector: Int]`。
   - `enum CollectionConsumer: String, CaseIterable { case icon, dock, menuBar, panel, background }`。
3. 删除 `HardwareRefreshGroup.swift` 及 `HardwareRefreshGroupTests.swift`（由新类型取代）。
4. 跑 `bash scripts/test.sh 'CollectionCollectorTests'`。

### 任务 2：SettingsStore 键、访问器、preset

1. 新增键/默认/选项：
   - `hardwareCPUFrequencyRefreshSeconds`（默认 5，options 2–8,10,15,30）
   - `hardwareDiskCapacityRefreshSeconds`（默认 15，options 10,15,30,60,120,300）
2. 六个旧属性的校验改用 `CollectionCollector` 的 options；init 读取旧键 + 新键，越界落默认。
3. 访问器：
   ```swift
   func hardwareCadenceSeconds(for collector: CollectionCollector) -> Int
   func setHardwareCadenceSeconds(_ seconds: Int, for collector: CollectionCollector)
   func applySamplingProfile(_ preset: CollectionPreset)
   var currentSamplingPreset: CollectionPreset? // 12 值全匹配
   var samplingCadencePublisher: AnyPublisher<Void, Never> // MergeMany + map
   ```
4. 测试：默认/旧值/越界/新键默认；preset 应用后 12 值；单项改动后 `currentSamplingPreset == nil`。
5. 跑 `bash scripts/test.sh 'HardwareMonitorSettingsTests'`（会失败，后续修）。

### 任务 3：调度器

1. `HardwareMetricsService`：
   - 加 `var cadenceProvider: @MainActor (CollectionCollector) -> TimeInterval = { _ in 0 }`。
   - `interval(for:)`：`max(defaultMetricInterval, cadenceProvider(collector))`；删 demand cadence 分支。
   - 删 `backgroundCadenceProvider`/`panelCadenceProvider`。
   - `@Published private(set) var activeCollectors: Set<CollectionCollector>`，在 `begin/end`/温度开关后刷新。
   - `func cadenceDidChange()`：`forcedIDs.formUnion(requestedIDs); refreshIfNeeded(...)`。
   - `func consumerLabels(for:) -> [CollectionConsumer]`、`func lastSampleDate(for:) -> Date?`（可选）。
   - `nextWakeDelay`：正常 `min(max(soonest,0.05),3600)`；不再 30 秒上限；在途压力分支用样本 freshness。
2. `AppEnvironment.startHardwareSamplingSettings`：注入 provider；订阅 `settings.samplingCadencePublisher.debounce(80ms).sink { hardware.cadenceDidChange() }`。
3. `StatusPanelViewModel` 删 `panelCadenceProvider`/`panelDisplayCadence` 赋值；`HardwareBackgroundDemandController` 删 `backgroundCadenceProvider`。
4. 测试：不同采集器各自到期；同一 tick 批量；无 demand 不读；从无到有立即读；已活跃新使用方不额外读；改频率重算；`activeCollectors`。
5. 跑 `bash scripts/test.sh 'HardwareMetricsServiceTests'`。

### 任务 4：删面板节流、慢频率阈值

1. `HardwareMonitorObservable`：删 `panelStored`/`panelLastEmit`/`panelDisplayCadence`/`adoptPanelValues`；`panelSnapshot`/`panelSummarySnapshot` 直接用 `stored`；清理相关 clear/prune。
2. `HardwareMetricSample` 加 `freshnessWindow: TimeInterval = 8`；`isFresh`/`expiring`/snapshot 清理用 `max(8, freshnessWindow)`。
3. 服务在写入 merged 快照前按 `interval(for:)` 设置每个硬件样本的 freshnessWindow = `max(8, cadence*1.25+2)`。
4. 网络/磁盘 reader `maximumInterval` 15→45；更新相关测试。
5. 测试：cadence 30/300 时样本整周期 fresh；10 秒内不 stale；面板无节流；`HardwarePanelThrottleTests` 删除或改写为“无节流”。
6. 跑 `bash scripts/test.sh 'HardwareMonitor'`。

### 任务 5：设置页与旧位置

1. `SettingsView.Section` 加 `.collection`（monitor 后），glyph/tint/title/content。
2. 新建 `CollectionSettingsSectionView`：
   - `@ObservedObject store: SettingsStore`、`@ObservedObject hardware: HardwareMetricsService`、`@EnvironmentObject localization`。
   - 顶部状态行：运行/暂停计数、最快值；`采样档位` 组：segmented Picker（eco/balanced/responsive），当前/自定义文案；应用 preset 调 `store.applySamplingProfile` + `hardware.cadenceDidChange()`。
   - `硬件指标` 组：8 行，Picker 绑定 `store.hardwareCadenceSeconds(for:)`；副标题显示 consumer chips（`hardware.consumerLabels`）或“已暂停”；状态 badge；无使用方时灰显但可改。
   - `系统状态` 组：电池/电源两行 Slider（5...60），按 `statusStore.snapshot.battery.isConnectedToPower` 显示“当前生效”badge；常驻脚注。
   - `应用列表` 组：Top Apps Picker（1...30，副标题写 GPU 1/CPU 网络 2/内存 6 下限）；应用能耗 Slider（10...60，step 5，副标题写前台 5 秒）。
   - `按需采集` 组：电池详情 badge。
   - `历史与记录` 组：历史窗口 Picker（1...5）、后台记录 Toggle、按源点数脚注。
   - 所有行用现有 `SettingsGroup`/`SettingsRow`/`SettingsToggleRow`/`SettingsDivider`。
3. 旧位置：
   - `HardwareMonitorSectionView`：删 `samplingGroup`；加 `detailGroup` 只保留 `showsHardwareTopApps` 开关 + “刷新间隔在数据采集中调整”。
   - `GeneralSectionView`：删 `statusCheckGroup` 及 `refreshIntervalRow`。
   - `BatterySectionView`：删高耗能 App 滑杆块，保留开关 + 提示。
   - `MenuBarInstanceEditorModel.refreshSeconds`：用 `CollectionCollector` + `store.hardwareCadenceSeconds`。
4. 跑 `bash scripts/test.sh 'SettingsViewTests'`、`bash scripts/test.sh 'MenuBarInstance'`。

### 任务 6：本地化、目录、导出

1. 新增约 25 个 key（页面/分组/徽标/preset/说明/consumer），`LocalizationKey` enum + 12 个 strings 文件；zh-Hans 中文，其他语言先用英文。
2. `SettingsSemanticCatalog`：新增 `hardware.refresh.cpuFrequency`、`hardware.refresh.diskCapacity`；更新六个描述的 uiPath/文案/range。
3. `SettingsPreferenceCatalog`：新增两个键；六个范围更新。
4. `CoreSettingsProvider`：新增两个 read/write case。
5. 重新生成 schema/skill 产物与 `docs/settings/settings-inventory.md`（按 `SettingsSchemaExporter` 的现有入口）。
6. 跑 `bash scripts/test.sh 'SettingsTransfer'`、`bash scripts/test.sh 'CoreSettingsProviderTests'`、`bash scripts/test.sh 'Localization'`。

### 任务 7：验证与交付

1. `bash scripts/verify-local.sh full`（高风险：状态/并发/设置 schema）。
2. 修所有失败，不跳过。
3. 配置 `.dev-profile.json`（按 `status-trio-settings` 打开监控、面板、一个菜单栏实例），构建公证开发版：
   `DEV_CODENAME=... bash scripts/build-dev-app-notarized.sh`（按仓库实际参数）。
4. 记录开发版名称/代号、验证结果、未验证项。
5. 提交（分阶段 commit；最后 squash 不必须）。

## 验收对照

- [ ] 页面列出 12 个采集器；硬件行一个频率；系统/应用/按需/历史按 §7。
- [ ] 旧位置无重复频率控件；菜单栏提示读新频率。
- [ ] 无使用方暂停（系统状态常驻）；新使用方复用新鲜样本；改频率立即重排。
- [ ] 面板无节流；慢频率不误判 stale；网络/磁盘 30 秒仍出速率。
- [ ] 旧键迁移、新键默认、导出/导入往返。
- [ ] 本地 full 验证通过；公证开发版可启动。
