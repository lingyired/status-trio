# 前台 / 后台双采集频率实施计划

> 分支：`feat/data-collection-settings`
> 基线：`d4289504`
> 日期：2026-11-30

## 目标

在现有数据采集设置页上，把每个硬件 Collector 的单频率扩展为前台/后台两套目标频率；不改变“一个 Collector 只有一个物理采集任务、所有消费者共享样本”的原则。

## 已确认的产品语义

- **前台频率**：状态面板或详情页使用该数据源时的目标间隔。前台圆点亮表示面板功能包含对该数据源的依赖，与面板此刻是否打开无关；只有对应面板/详情打开时才产生前台采集需求。
- **后台频率**：菜单栏、应用图标、Dock 或后台历史使用该数据源时的目标间隔。后台圆点亮表示这些后台消费者存在，与面板是否打开无关；菜单栏/图标在面板打开时仍按后台频率工作。
- 两个圆点可以同时亮，只表示两类使用方都存在，不表示两个频率同时运行。
- 设置页不展示“当前正在使用哪套频率”，也去掉打开/关闭面板按钮。
- 实际生效间隔：
  - 只有前台需求，且对应面板/详情打开：前台频率。
  - 只有后台需求：后台频率，即使面板打开。
  - 前台和后台需求同时存在：`min(前台, 后台)`；面板关闭后回到后台频率。
  - 没有实际需求：暂停，不启动定时器。
- 默认值全部沿用当前单频率默认值：CPU 使用率前后台默认 2 秒；其它 Collector 前后台默认与当前默认相同。CPU 使用率前后台范围都允许手动设为 1 秒，默认不变。
- 旧设置迁移：旧单值复制到前台和后台；不做 Preset 特殊映射，不静默改变升级用户行为。
- 消费者展示先按类别：前台 = 状态面板/详情页；后台 = 菜单栏、应用图标、Dock、后台历史。暂不列自定义菜单栏实例名。

## 文件与职责

- `Sources/StatusTrioCore/Monitoring/CollectionCollector.swift`
  - 新增 `CollectionSamplingContext`、`CollectionCadencePair`。
  - 每个硬件 Collector 提供 `foregroundRange`、`backgroundRange`、`foregroundDefaultSeconds`、`backgroundDefaultSeconds`；CPU 使用率前后台范围 `1...20`。
  - Preset values 改为前后台值对。
- `Sources/StatusTrioCore/Settings/SettingsStore.swift`
  - 新增 16 个双频率存储键和 `@Published` 属性。
  - 保留旧 8 个 `hardware*RefreshSeconds` 作为前台只读/写别名，避免大范围调用点同时改动。
  - `hardwareCadenceSeconds(for:context:)` / `setHardwareCadenceSeconds(_:for:context:)`；旧无 context 方法保留为前台别名。
  - 旧键迁移、16 个属性的 clamp、`samplingCadencePublisher` 合并 16 个 publisher。
  - Preset 比较/应用同时覆盖前后台。
- `Sources/StatusTrioCore/Monitoring/HardwareMetricsService.swift`
  - `cadenceProvider` 改为 `(CollectionCollector, CollectionSamplingContext) -> TimeInterval`。
  - `interval(for:)` 根据 `.panel` 与后台 demand 求前台/后台需求；两者都有时取 `min`；CPU 使用率物理下限从 2 秒改为 1 秒。
  - `cadenceDidChange()` 不再无条件强制补采，只重排并让已到期指标自然补采。
- `Sources/StatusTrioCore/Monitoring/HardwareBackgroundDemandController.swift`
  - 改为订阅统一 `samplingCadencePublisher`，不重复列 16 个 publisher。
- `Sources/StatusTrioCore/Presentation/Panel/StatusPanelViewModel.swift`
  - 同样改用统一 cadence publisher；需求集合不变。
- `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift`
  - 增加 16 个新导出键；旧 8 个键保留兼容导出/导入。
  - Preset、预留的 schema 迁移路径同步文档。
- `Sources/StatusTrioCore/Settings/Core/CoreSettingsProvider.swift`
  - 增加 16 个 `hardware.refresh.<collector>.<context>` 读写；旧 ID 继续读前台，兼容。
- `Sources/StatusTrioCore/Settings/Semantic/SettingsSemanticCatalog.swift`
  - 增加 16 个语义描述，范围与 Collector 一致；旧 8 个保留。
- `Sources/StatusTrioCore/UI/Settings/CollectionSettingsSectionView.swift`
  - 硬件组改为三列表格：数据来源 / 前台频率 / 后台频率。
  - 每列：归属圆点（popover 说明）+ 无 step 的 Slider + 秒数。
  - 720 窗口内紧凑布局：每列约 154pt，Slider 84pt，数值 42pt，圆点 20pt；说明在表头换行。
  - 去掉运行中/未采集实时状态和顶部运行计数，改成前台/后台归属数量。
  - 保留界面、采样档位、系统状态、应用列表、按需采集、历史与记录分组。
- 本地化 12 个 `.lproj`：新增双列、圆点、归属摘要、说明文案；中文写实，其他语言英文 fallback 保持占位符。
- `docs/...`：修订设计稿、inventory、schema/skill 产物。

## 任务

### 任务 1：注册表与 Preset 数据模型

1. 在 `CollectionCollector.swift` 新增：
   ```swift
   enum CollectionSamplingContext: String, CaseIterable, Sendable {
       case foreground
       case background
   }

   struct CollectionCadencePair: Equatable, Sendable {
       var foreground: Int
       var background: Int
       subscript(context: CollectionSamplingContext) -> Int { ... }
   }
   ```
2. 硬件 Collector 提供前后台范围/默认值；CPU 使用率 `1...20`，前后台默认 2；其余 30 秒上限的滑杆统一降到 20 秒。响应优先使用各采集器允许的最快值（CPU 使用率 1 秒）。
3. `CollectionPreset.values` 改为 `[CollectionCollector: CollectionCadencePair]`；CPU 使用率 Preset 继续使用现有 5/2/2，前后台同值。
4. 保留 `cadenceRange` / `defaultSeconds` 作为前台兼容别名，避免旧调用点全部重写。
5. 测试：每个 Collector 默认值落在两个范围内；Preset 全部值落在范围内；CPU 使用率范围包含 1。

### 任务 2：SettingsStore 双频率、迁移、Preset

1. 新增 16 个存储键：
   `hardware<Collector>ForegroundRefreshSeconds` / `hardware<Collector>BackgroundRefreshSeconds`，Collector 为 `CPUUsage/CPUFrequency/GPUUsage/Memory/Network/Disk/DiskCapacity/Temperature`。
2. 新增 16 个 `@Published` 属性，didSet clamp 到对应前后台范围并写 defaults。
3. 旧 8 个属性改为计算属性，读写前台值；保留旧键常量用于迁移。
4. init 中迁移每个 Collector：
   - 两个新键都存在：用新键；
   - 缺一个：缺的用旧键，否则默认；
   - 都缺：旧键复制到前后台，否则默认；
   - 迁移写入缺失的新键，之后旧键不再覆盖。
5. `hardwareCadenceSeconds(for:context:)` / `set...`；旧无 context 方法转发前台。
6. Preset 比较：硬件同时比较前后台；system/topApps/appEnergy 仍比较单值（Preset pair 两边同值）。应用 Preset 同时写前后台。
7. `samplingCadencePublisher` 合并 16 个新 publisher。
8. 测试：默认、clamp、旧值复制两边、只存在一个新键、Preset 自定义检测、只改一边变 Custom、批量应用一次通知。

### 任务 3：调度器双频率

1. `HardwareMetricsService` provider 增加 context 参数。
2. `interval(for:)` 判断 collector 是否有 `.panel` demand（前台）与菜单栏/Dock/background demand（后台）；两者都有时取 `min`；否则取对应值；无需求时用较慢值仅用于 freshness。
3. CPU 使用率 metric floor 改为 1 秒。
4. `cadenceDidChange()` 去掉 `forcedIDs.formUnion`，只重启等待；到期指标由 `nextWakeDelay` 自然补采。
5. AppEnvironment provider 传入 context。
6. 测试：
   - 仅面板：前台；
   - 仅菜单栏：后台（面板打开时也后台）；
   - 面板+菜单栏：min；
   - 面板关闭后：后台/暂停；
   - CPU 1 秒真实调度；
   - 修改非当前 context 不强制补采。

### 任务 4：双列 UI 与归属圆点

1. 页头说明改为双频率规则；删除运行中/未采集和顶部实时计数。
2. 硬件组表头：数据来源 / 前台频率 / 后台频率；表头下注“面板/详情打开时”“菜单栏/图标/历史”。
3. 行结构：
   - 图标 + 标题，固定名称列；
   - 前台 cell：圆点 + Slider + 秒数；
   - 后台 cell：圆点 + Slider + 秒数；
   - 温度监控关闭时两个 Slider/圆点仍显示但禁用，dot popover 说明关闭。
4. 归属判断：
   - 前台：硬件监控模块开启且该 Collector 有对应面板/详情功能；温度关闭时 false。
   - 后台：`hardware.consumerLabels(for:)` 中除 `.panel` 外的类别非空；或后台历史开启且 Collector 有历史指标（CPU/GPU/内存/网络）。
   - 两点可以同时亮。
5. 圆点 popover：
   - 前台：`前台频率使用情况`；状态「已配置 / 未使用」；按当前圆环、摘要行配置列出具体位置（CPU 圆环、摘要行 下载、CPU 详情页等）。
   - 后台：`后台频率使用情况`；列出菜单栏/图标/Dock/后台历史；说明菜单栏/图标始终使用后台，历史只在面板关闭时记录。
   - 不显示“当前正在按哪套频率”。
6. Slider 始终可改（温度关闭除外），无 step 点；修改只保存设置，不启动采集。
7. 720 紧凑布局：名称列自适应，两个频率列固定；必要时允许窗口小幅加宽，不改变整体尺寸策略。
8. 测试：双列渲染、圆点状态、popover 文案、暂停时修改不采集、Preset 应用。

### 任务 5：导出、语义、文档

1. Preference Catalog 增加 16 个新键（旧键保留兼容）；测试 allowlist 与 round-trip。
2. CoreSettingsProvider 增加 16 个 ID，旧 ID 映射前台。
3. Semantic Catalog 增加 16 个描述，范围与注册表一致；regenerate schema/skill artifacts。
4. 更新 design doc、inventory、settings skill 参考。
5. 本地化 12 种语言，保持占位符一致。

### 任务 6：验收与构建

1. 运行：
   - `bash scripts/test.sh 'CollectionCollectorTests|CollectionSettingsTests|SettingsStoreHardwareRefreshTests|HardwareMetricsServiceTests|SettingsPreferenceCatalogTests|LocalizationParityTests'`
   - `bash scripts/test.sh`
   - `bash scripts/verify-local.sh full`
2. 构建开发版：
   `DEV_BUNDLE_ID=com.lingsmbp.StatusTrio.dev.datacollection DEV_CODENAME="Dual Cadence" bash scripts/build-dev-app.sh release no-open`
3. 用 agent-desktop + background-ui-testing 在 720 窗口检查双列布局、圆点 popover、滑杆可编辑，截图留档。
4. 不合并，等用户验收。

## 验收条件

- CPU 使用率默认前后台都是 2 秒；手动可设 1 秒并真实按 1 秒调度。
- 只被面板使用的 Collector：面板关闭后没有后台需求则暂停。
- 只被菜单栏/图标使用的 Collector：面板打开时仍使用后台频率。
- 同时被面板和菜单栏使用：面板打开时 `min(前台,后台)`，只读一次。
- 两个圆点可同时亮；不误显示“当前”。
- 旧设置升级后前后台都保留旧值；Preset 可识别/应用双值。
- 720 宽度下表格不溢出，说明不遮挡滑杆，UI 工整。

## 执行结果（2026-11-30）

- 代码提交：`2fb66891 feat(collection): add foreground and background cadences`
- `bash scripts/test.sh`：通过（4207 XCTest + 1381 Swift Testing，105 skipped）。
- `bash scripts/verify-local.sh full`：通过；`head=2fb66891667ba7c232a2652860f76512d6a498dc`。
- `bash scripts/verify-local.sh docs`：通过（文档/本地化改动）。
- 720×600 离屏渲染截图：`docs/design/data-collection-dual-cadence.png`（硬件模块开启、后台历史开启；前台归属 8、后台归属 4）。
- 开发版：`Status Trio Dev` / `Dual Cadence` / `com.lingsmbp.StatusTrio.dev.datacollection`，Developer ID 签名。仓库没有 `scripts/build-dev-app-notarized.sh`，本机也没有 notarytool profile，因此**未公证、未 staple**；这是本次唯一未满足的交付项。

## 追加调整（2026-11-30 验收反馈）

- 所有原来上限 30 秒的硬件/高占用应用滑杆改为最高 20 秒。
- 响应优先改为各采集器允许的最快值：CPU 使用率 1 秒；CPU 频率/GPU/内存 2 秒；温度 4 秒；磁盘容量 10 秒；系统状态 5 秒；高占用应用 1 秒；应用能耗 10 秒。
- 硬件分组顶部增加绿点/灰点图例，绿点增加轻微光晕。
- 上述改动通过 `scripts/test.sh` 与 `scripts/verify-local.sh full`（工作树基于 `d436ed79`）。
