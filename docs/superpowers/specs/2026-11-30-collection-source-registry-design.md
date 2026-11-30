# 数据采集 Job 注册表与插件化设计

2026-11-30
分支：`feat/data-collection-settings`
状态：设计修订 2（已吸收 `collection-source-registry-review.md`）

## 0. 摘要

把“数据源、频率策略、静态使用位置、运行时需求、Preset、导出、语义目录、设置页行”收进一套以 **Job** 为中心的注册体系。内置功能与未来插件使用同一个注册入口；新增功能只注册 Job、Metric、Reader 和 Usage，不再分别修改设置页、导出目录、语义目录和调度器。

插件化分阶段推进：先做内部注册表、静态 Usage 和设置页驱动；再泛化存储和目录；然后做通用 Metric/Reader/Sample Store 和 Fake Plugin；最后才接外部插件包。

## 1. 修订 2 的关键变化

本版吸收 review 的 P0/P1，并做以下修正：

1. **静态 Usage 与运行时 Demand 彻底分离**
   - Usage 只声明“谁可能使用这个 Job”，注册 Usage 不启动采集。
   - 真正采集由显式的 `CollectionDemandLease` 控制；释放 lease 才停止。
   - 后台圆点表达“配置上存在使用关系”，不再直接等于当前活跃 consumer。

2. **术语从 Source 改为 Job**
   - `CollectionJobID`、`CollectionJobDescriptor`、`CollectionRegistry`。
   - 区分 Plugin / Provider / Job / Metric / Owner 五层，不再把“数据源”“采集器”“插件”混用。

3. **Cadence 模型覆盖全部策略**
   - 显式支持 `dual`、`single`、`powerState`、`fixed`。
   - Preset、Cadence Store、迁移都使用同一套 `CollectionCadenceValue`，不再假设所有 Job 都有前后台两个可写值。

4. **通用 Metric 链路放到 Phase 3**
   - Phase 1/2 只统一内置硬件的元数据和 Usage。
   - Phase 3 才统一 Request / Result / Sample / Metric Value，Fake Plugin 端到端走通后才算完成。

5. **阶段拆分**
   - Phase 1A：Registry + 静态 Usage + 设置行/位置读取。
   - Phase 1B：设置行完全由 descriptor 驱动。
   - Phase 2：通用 Cadence Store、Preset、Transfer、Semantic/Core Adapter。
   - Phase 3：通用 Metric/Reader/Sample Store/Scheduler，Fake Plugin 端到端。
   - Phase 4：外部插件。

6. **对 review 建议的两处修正**
   - 不把 Host 下限、Reader 物理下限、Job 预算合并成一个 `minimumEffectiveInterval`。三者分开记录，最终取 `max`；前后台双需求仍先取 `min`。
   - DemandLease 不依赖 `deinit` 释放。使用显式 scope/token，或只在 `@MainActor` 上成对管理。

## 2. 为什么现在要改

当前功能已经工作，但新增一个 Job 要跨多处修改：

| 位置 | 现在承担的事情 |
| --- | --- |
| `CollectionCollector` | 枚举、指标归属、频率范围、默认值、Preset 值 |
| `SettingsStore` | 8 个硬件 Job × 前后台共 16 个 `@Published`、迁移、Preset 应用 |
| `HardwareMetricsService` | 指标到 Job 的归属、Demand 到前后台频率的解析 |
| `CollectionSettingsSectionView` | 硬件行、前后台列、Popover 具体位置 switch |
| `CollectionPreset` | 固定档位和固定值 |
| `SettingsPreferenceCatalog` | 导出/导入 allowlist |
| `SettingsSemanticCatalog` / `CoreSettingsProvider` | 语义描述和读写 ID |
| 本地化、schema 产物 | 新增 key 和生成产物 |

这些列表目前一致，但一致性靠人记。新增 Job 时漏掉任何一处，就会出现“设置页有、导出没有”或“面板在用、设置页不认”。

目标不是把所有东西做成动态插件，而是先建立**唯一的 Job 注册点**。

## 3. 目标与非目标

### 3.1 目标

- **G1 一个 Job 只声明一次**：ID、标题、Metric、频率策略、激活方式、存储、导出、语义、Preset、静态 Usage 都来自 descriptor。
- **G2 设置页由 Registry 驱动**：新增内置 Job 不需要改设置页的 `switch`。
- **G3 静态 Usage 与运行时 Demand 分离**：UI surface 声明所有权；运行时通过显式 lease 激活采集。
- **G4 调度仍只有一个 owner**：插件只提供 Reader，Host 负责定时、合并、最小间隔、暂停和错误隔离。
- **G5 兼容现有设置**：旧 key、旧 Preset、旧导出文档、旧枚举 raw value 都能迁移。
- **G6 为插件化留稳定边界**：稳定 ID、版本、manifest、校验、失败降级。

### 3.2 非目标

- 不在 Phase 1–3 加载第三方动态库。
- 不让插件直接持有 `Timer`/`Task` 或直接读硬件。
- 不做“任意 SwiftUI 视图注入”；外部 UI 优先声明式 surface。
- 不一次性删除所有旧 typed API；内置访问器保留为 adapter。
- 不改变现有用户可见的频率语义：前台/后台双需求仍取 `min`。

### 3.3 反目标

- 不是“把所有设置都变成字符串字典”。
- 不是“插件优先”。内置功能先走通注册表。
- 不是“热插拔”。插件在启动时加载，变更后重启生效。
- 不是“一个插件只能有一个 Job”。

## 4. 术语与 ID

### 4.1 五层模型

| 概念 | 含义 |
| --- | --- |
| **Plugin** | 一组能力的提供者；可包含多个 Job、Metric、Provider、Usage。 |
| **Provider** | 某个 Job 的一种读取实现；可选 fallback；内置 Job 可以只有一个 provider。 |
| **Job** | 一个可独立调度、有独立频率策略、失败和暂停状态的读取任务。当前 `CollectionCollector` 就是 Job。 |
| **Metric** | Job 产出的一个值；有单位、格式、历史和可用性语义。 |
| **Owner** | 一个使用位置，例如 `panel.hardware.ring.cpu`、`detail.hardware.cpu`、`menuBar.arc`。 |

Provider 在 Phase 1 不是必须；只有需要多实现/降级时才引入，避免为了抽象而抽象。

### 4.2 稳定 ID

```swift
struct CollectionPluginID: RawRepresentable, Hashable, Sendable { let rawValue: String }
struct CollectionProviderID: RawRepresentable, Hashable, Sendable { let rawValue: String }
struct CollectionJobID: RawRepresentable, Hashable, Sendable { let rawValue: String }
struct CollectionMetricID: RawRepresentable, Hashable, Sendable { let rawValue: String }
struct CollectionOwnerID: RawRepresentable, Hashable, Sendable { let rawValue: String }
```

内置 ID：

| 旧枚举 | 新 Job ID |
| --- | --- |
| `cpuUsage` | `builtin.job.hardware.cpuUsage` |
| `cpuFrequency` | `builtin.job.hardware.cpuFrequency` |
| `gpuUsage` | `builtin.job.hardware.gpuUsage` |
| `memory` | `builtin.job.hardware.memory` |
| `network` | `builtin.job.hardware.network` |
| `diskThroughput` | `builtin.job.hardware.diskThroughput` |
| `diskCapacity` | `builtin.job.hardware.diskCapacity` |
| `temperature` | `builtin.job.hardware.temperature` |
| `systemStatus` | `builtin.job.system.status` |
| `topApps` | `builtin.job.apps.top` |
| `appEnergy` | `builtin.job.apps.energy` |
| `batteryDetails` | `builtin.job.battery.details` |

规则：

- ID 发布后不可改；重命名只能加 alias。
- 第三方 ID 使用反向域名：`com.example.plugin.gpuClock`。
- 旧 raw value 只作为迁移 alias，不进入新 Registry。
- Owner ID 也稳定；同一个 Owner 不能重复注册同一 Job/Context。

## 5. 核心模型

### 5.1 CollectionJobDescriptor

```swift
struct CollectionJobDescriptor: Identifiable, Sendable {
    let id: CollectionJobID
    let version: Int
    let pluginID: CollectionPluginID
    let providerID: CollectionProviderID?
    let title: LocalizedText
    let symbolName: String
    let group: CollectionJobGroup
    let metrics: [CollectionMetricDescriptor]
    let cadence: CollectionCadenceDescriptor
    let activation: CollectionActivationPolicy
    let storage: CollectionStorageDescriptor
    let transfer: CollectionTransferPolicy
    let semantic: CollectionSemanticDescriptor?
    let history: CollectionHistoryPolicy
    let presetValues: [CollectionPresetID: CollectionPresetValue]
}

enum CollectionJobGroup: Sendable {
    case hardware
    case system
    case apps
    case onDemand
}
```

`metrics` 必须是**完整归属**，不能只复制现有的 `hardwareMetrics` 数组。例如 temperature 的 `fanRPM` 必须显式包含在内，并配 `CollectionMetricDescriptor`。

`LocalizedText`：

```swift
struct LocalizedText: Sendable {
    let key: String          // 内置：LocalizationKey.rawValue；插件：自己的 key
    let bundleID: String?    // 内置为 nil；插件包提供
}
```

其余配套类型：

```swift
struct CollectionStorageDescriptor: Sendable {
    let foregroundKey: String?
    let backgroundKey: String?
    let singleKey: String?
    let onBatteryKey: String?
    let onPowerKey: String?
    let legacyKeys: [String]
}

enum CollectionTransferPolicy: Sendable {
    case exported
    case excluded(reason: String)
}

struct CollectionSemanticDescriptor: Sendable {
    let id: String
    let category: String
    let uiPath: String
    let unit: String
}

enum CollectionHistoryPolicy: Sendable {
    case none
    case chart
    case chartAndTable
    case recordingOnly
}

enum CollectionVisibilityScope: Sendable {
    case panel
    case detail
    case custom(String)
}

struct CollectionPluginDescriptor: Sendable {
    let id: CollectionPluginID
    let version: String
    let minHostVersion: String
    let displayName: LocalizedText
}
```

### 5.2 Metric descriptor

```swift
struct CollectionMetricDescriptor: Identifiable, Sendable {
    let id: CollectionMetricID
    let title: LocalizedText
    let unit: String
    let valueKind: CollectionMetricValueKind
    let history: CollectionHistoryCapability
}

enum CollectionMetricValueKind: Sendable {
    case scalar
    case percent
    case bytes
    case ratePerSecond
    case count
    case duration
    case text
}

enum CollectionHistoryCapability: Sendable {
    case none
    case chart
    case chartAndTable
}
```

- 内置硬件通过 adapter 映射到现有 `HardwareMetricID`。
- 插件 Metric 使用自己的稳定字符串 ID，不塞进 `HardwareMetricID` 枚举。
- 每个 Metric 只能属于一个 Job；Registry 校验全局唯一。
- Phase 1/2 仍使用现有 hardware sample；Phase 3 才引入通用 sample store。

### 5.3 Cadence 模型

```swift
enum CollectionCadenceDescriptor: Sendable {
    case dual(
        foreground: ClosedRange<Int>,
        background: ClosedRange<Int>,
        defaults: CollectionCadencePair
    )
    case single(
        range: ClosedRange<Int>,
        defaultSeconds: Int
    )
    case powerState(
        onBattery: ClosedRange<Int>,
        onPower: ClosedRange<Int>,
        defaultSeconds: Int
    )
    case fixed(seconds: Int)
}

enum CollectionCadenceKey: Hashable, Sendable {
    case foreground
    case background
    case single
    case onBattery
    case onPower
    case fixed
}

enum CollectionCadenceValue: Equatable, Sendable {
    case dual(CollectionCadencePair)
    case single(Int)
    case powerState(onBattery: Int, onPower: Int)
    case fixed(Int)
}
```

规则：

- `.dual`：前台/后台都可写；当前 8 个硬件 Job。
- `.single`：一个可写值；topApps、appEnergy。
- `.powerState`：电池/电源两项可写；systemStatus。
- `.fixed`：只读；batteryDetails；不产生可写 Store 项。
- 写入范围由 descriptor 校验；`fixed` 不进入设置写路径。

### 5.4 有效间隔与下限

前后台选择仍然先按实际 Demand：

1. 只有前台 Demand → foreground。
2. 只有后台 Demand → background。
3. 前后台都有 → `min(foreground, background)`。
4. 无 Demand → 暂停。

然后分别应用下限：

```text
effective = max(
    selectedTarget,
    hostMinimumInterval,
    providerMinimumInterval,
    jobMinimumInterval
)
```

- `hostMinimumInterval`：Host 的调度/合并节流。
- `providerMinimumInterval`：Provider 物理能力下限。
- `jobMinimumInterval`：Job 自身安全下限。
- 三者不合并成单个字段；测试要分别覆盖。
- 前后台的 `min` 只作用于目标值，不作用于物理下限。

### 5.5 静态 Usage

```swift
struct CollectionUsageDescriptor: Identifiable, Sendable {
    let id: CollectionOwnerID
    let jobID: CollectionJobID
    let context: CollectionSamplingContext
    let title: LocalizedText
    let condition: CollectionUsageCondition
}

enum CollectionUsageCondition: Sendable {
    case alwaysConfigured
    case panelSectionEnabled
    case ringEnabled(HardwareRingSlot)
    case ringCenterEnabled(HardwareRingSlot, HardwareRingCenterContent)
    case summaryMetricEnabled(HardwareSummaryMetric)
    case detailAvailable(HardwareDetailKind)
    case menuBarConfigured
    case appIconConfigured
    case dockConfigured
    case backgroundHistoryEnabled
}
```

```swift
struct CollectionUsagePlace: Identifiable, Sendable {
    let id: CollectionOwnerID
    let title: LocalizedText
    let context: CollectionSamplingContext
}
```

规则：

- 注册 Usage 只是声明，**不启动采集**。
- Usage 条件从 `CollectionSettingsSnapshot` 解析，不读取运行时 demand。
- 设置页绿点 = 至少一条前台 Usage 条件成立。
- 设置页后台绿点 = 至少一条后台 Usage 条件成立；不再直接使用活跃 consumer 列表。
- 这是一个有意的行为变化：后台圆点表达配置上的归属，而不是“此刻是否在跑”。需要单独迁移和测试。
- 运行时 Demand 使用同一个 `CollectionOwnerID`，但走独立的 lease。

静态解析使用的设置快照：

```swift
struct CollectionSettingsSnapshot: Sendable {
    let panelEnabled: Bool
    let hardwareRingsEnabled: Bool
    let enabledRingSlots: Set<HardwareRingSlot>
    let summaryRowEnabled: Bool
    let enabledSummaryMetrics: Set<HardwareSummaryMetric>
    let cpuRingCenter: HardwareRingCenterContent
    let gpuRingCenter: HardwareRingCenterContent
    let menuBarConfigured: Bool
    let appIconConfigured: Bool
    let dockConfigured: Bool
    let backgroundHistoryEnabled: Bool
}
```

它是只读投影，不包含运行时 demand。

### 5.6 运行时 Demand Lease

```swift
@MainActor
final class CollectionDemandLease {
    let ownerID: CollectionOwnerID
    let jobID: CollectionJobID
    let context: CollectionSamplingContext
    private(set) var isCancelled = false
    func cancel()
}

@MainActor
protocol CollectionDemandLeasing {
    func acquire(
        ownerID: CollectionOwnerID,
        jobID: CollectionJobID,
        context: CollectionSamplingContext,
        metrics: Set<CollectionMetricID>,
        reason: String
    ) -> CollectionDemandLease
}
```

规则：

- 注册 Usage 不等于 acquire。
- 同一个 owner/job/context 重复 acquire 是幂等的；必须成对释放。
- 不使用 `deinit` 释放；由显式 scope、`withDemand` 或 MainActor 状态机负责。
- Host 汇总所有 lease；没有 lease 的 Job 暂停。
- 现有 `begin/end` 作为兼容 adapter，内部转换为 lease；迁移完成后删除或保留为测试接口。
- 前后台选择只看 lease 的 context 集合，不看 Usage。

### 5.7 CollectionRegistry

```swift
@MainActor
final class CollectionRegistry {
    private(set) var jobs: [CollectionJobDescriptor]
    private(set) var metrics: [CollectionMetricDescriptor]
    private(set) var usages: [CollectionUsageDescriptor]

    func register(plugin: CollectionPlugin) throws
    func register(usage: CollectionUsageDescriptor) throws
    func validate() throws
    func job(for id: CollectionJobID) -> CollectionJobDescriptor?
    func usagePlaces(
        for jobID: CollectionJobID,
        context: CollectionSamplingContext,
        settings: CollectionSettingsSnapshot
    ) -> [CollectionUsagePlace]
}
```

校验：

1. Job ID、Metric ID、Owner ID 唯一。
2. 每个 Metric 只属于一个 Job。
3. Cadence 默认值在范围内；Preset 值在范围内。
4. Usage 的 Job 存在；同一 owner/job/context 不重复。
5. `.single` 不产生前后台双 key；`.fixed` 不产生可写 key。
6. 每个可编辑 Job 有 transfer 决策和 semantic 决策。
7. Provider 存在，版本兼容；没有 Provider 的 Job 不能进入可调度状态。
8. 插件失败只禁用该插件，不影响内置 Job。

### 5.7.1 注册点与新增 Job 清单

固定注册入口：

1. `CollectionCatalog.builtIn`：12 个内置 `CollectionJobDescriptor`。
2. 各 UI surface 的 `registerUsage`：例如 `HardwarePanelSurface` 注册圆环、摘要行、详情页 Usage。
3. `CollectionCatalog.builtInUsages`：只放无法归属到单一 surface 的全局 Usage（例如后台历史）。

新增一个内置 Job 只做三件事：

1. 在 `CollectionCatalog.builtIn` 增加 descriptor。
2. 在对应 Reader/Provider 适配层增加读取实现。
3. 在真正使用它的 UI surface 注册 Usage。

设置页、Preset、导出、Semantic/Core 由 Registry 生成，不再手写该 Job。

新增一个插件时，插件入口返回 `CollectionPluginDescriptor` + 多个 `CollectionJobRuntime` + Usage；Host 校验后统一注册。插件不能直接写 `CollectionCatalog.builtIn`。

注册生命周期：

- 内置 Job 先注册；插件后注册；插件使用自己的 namespace。
- 同一 ID 重复注册直接失败；失败不覆盖已注册项。
- Registry 在启动时构建；不支持热插拔，插件安装/升级后重启生效。
- 插件未知 Usage 条件被忽略并记录，不能导致内置页面崩溃。
- 插件卸载后其 Job/Usage 从运行时消失；配置数据按 §7.3 保留。

### 5.8 Preset

```swift
struct CollectionPresetDefinition: Identifiable, Sendable {
    let id: CollectionPresetID
    let title: LocalizedText
    let order: Int
}

enum CollectionPresetValue: Sendable {
    case dual(CollectionCadencePair)
    case single(Int)
    case powerState(onBattery: Int, onPower: Int)
}
```

规则：

- 内置 Preset 保留 `eco` / `balanced` / `responsive` ID。
- 每个 Job 的 `presetValues` 显式声明；缺失表示该 Job 不参与这个 Preset。
- `currentPreset` 只在所有可编辑 Job 都有值且当前值匹配时成立；否则显示“自定义”。
- 内置 Job 必须提供三个 Preset 值；插件可以只提供一个子集，缺失项显示“该插件未提供预设”，不静默套用 balanced。
- `.fixed` Job 不参与 Preset 比较。
- 响应优先继续使用各 Job 允许的最快值。

### 5.9 Reader / Provider / Sample

```swift
protocol CollectionPlugin {
    var descriptor: CollectionPluginDescriptor { get }
    func makeJobs(services: CollectionPluginServices) throws -> [CollectionJobRuntime]
}

struct CollectionJobRuntime {
    let descriptor: CollectionJobDescriptor
    let reader: any CollectionJobReader
}

protocol CollectionJobReader {
    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult
}
```

Phase 1/2 不强制统一 Reader；内置硬件继续由 `HardwareMetricsService` 读取。Phase 3 引入：

```swift
struct CollectionReadRequest {
    let jobID: CollectionJobID
    let metrics: Set<CollectionMetricID>
    let reason: String
}

struct CollectionReadResult {
    let jobID: CollectionJobID
    let sampledAt: Date
    let values: [CollectionMetricID: CollectionMetricValue]
}

enum CollectionMetricValue: Sendable {
    case number(Double)
    case integer(Int)
    case bytes(UInt64)
    case text(String)
}
```

Host 负责 sample store、freshness、history、display projection；插件不写 UI 存储。

Provider 只在需要时引入：

- 一个 Job 可以有多个 Provider。
- 选择顺序由 descriptor 声明。
- Provider 失败可以 fallback；每个 Provider 有自己的物理下限和能力。
- 不要求内置 Job 都拆 Provider。

Provider 与失败处理：

- Phase 1/2 内置 Job 可以没有显式 Provider；Phase 3 才要求每个可调度 Job 至少有一个 Reader。
- Job 运行状态至少包括：`registered`、`running`、`paused`、`failed(reason)`、`disabled`。
- Reader 抛错时 Host 记录错误并按策略退避；连续失败超过阈值后禁用该 Job/插件，其他 Job 不受影响。
- 插件初始化失败只记录并跳过该插件；内置 Job 永远优先注册并可用。
- 不做热卸载；插件变更后重启生效。

### 5.10 动态存储

```swift
struct CollectionCadenceStorageKey: Hashable, Sendable {
    let jobID: CollectionJobID
    let key: CollectionCadenceKey
}
```

- 内置 typed 属性保留为 adapter。
- 旧 key 在 descriptor 的 `legacyKeys` 中声明。
- `.dual` 使用 foreground/background 两个 key；`.single` 使用 single；`.powerState` 使用 onBattery/onPower；`.fixed` 不存。
- 旧 `hardwarePanelRefreshSeconds` 只用于首次迁移。
- 旧单值复制到前后台；CPU 频率/磁盘容量不继承旧的 panel 间隔。

## 6. 设置页与 UI

### 6.1 页面生成

- 按 `group` 排序渲染。
- `.dual`：现有三列表格。
- `.single`：单滑杆行。
- `.powerState`：电池/电源两行。
- `.fixed`：固定说明，无滑杆。
- 标题、符号、范围、默认值来自 descriptor。
- 新增行不改页面 switch；只注册 descriptor。

### 6.2 圆点与 popover

- 前台绿点：`usagePlaces(for: .foreground)` 非空。
- 后台绿点：`usagePlaces(for: .background)` 非空。
- Popover 直接列 Usage 标题；不再按 Job 写 switch。
- 不显示实时频率、最近样本或“当前正在按哪套”。
- 绿点光晕属于视觉层，与采集无关。

### 6.3 激活/呈现语义

```swift
enum CollectionActivationPolicy: Sendable {
    case continuousPausedWhenIdle
    case visibleOnly(CollectionVisibilityScope)
    case backgroundOnly
    case fixed
    case systemFallback
}
```

- `.continuousPausedWhenIdle`：硬件 Job，有 Demand 时连续采，闲置暂停。
- `.visibleOnly`：topApps 等只在对应页面可见时采。
- `.backgroundOnly`：appEnergy 等后台记录。
- `.fixed`：batteryDetails。
- `.systemFallback`：systemStatus 常驻兜底。

这些策略只控制“何时可以采”，不能把固定/常驻项误当成可暂停 Job。设置页可以显示策略说明，但不重新引入实时运行状态。

### 6.4 UI 刷新与历史

- `hardwareUIRefreshIntervalSeconds` 是 UI 投影节流，不是采集频率。
- History window、recording policy 是独立策略，不进入 Cadence Store。
- `CollectionHistoryPolicy` 放在 Job descriptor 或独立配置，和频率分开。

## 7. 迁移

### 7.1 旧枚举与 key

- `CollectionCollector` 保留为兼容 adapter，映射到 `CollectionJobID`。
- 16 个双频率 key 保留。
- 旧 8 个单频率 key 作为 legacy key。
- 旧 `hardwarePanelRefreshSeconds` 只做首次迁移。
- `batteryDetails` 固定 2 秒，不迁出可写 key。

### 7.2 旧 Preset

- ID 不变。
- 当前值比较遍历 Registry；缺值不匹配。
- 应用 Preset 一次写所有可写 Job；Host 合并重排。

### 7.3 导出扩展

现有导出是扁平 key/value。插件必须能带自己的扩展数据，且未安装插件时不能丢：

```json
{
  "schemaVersion": 2,
  "preferences": {},
  "pluginExtensions": {
    "com.example.plugin": {
      "schemaVersion": 1,
      "values": {}
    }
  }
}
```

- 未知扩展原样保留，重新安装插件后恢复。
- 已知 Job 的配置仍走 typed/validated 写入。
- 插件 ID 和版本进入扩展，不进入内置 preferences。

### 7.4 Semantic/Core Adapter

- 不重写整个 Settings 语义系统。
- `CollectionSemanticDescriptor` 生成 Collection 模块的描述和 schema；旧 semantic ID 保留映射。
- `CoreSettingsProvider` 提供通用 `collection.job.<id>.<key>`，旧 ID 转发到内置 Job。
- 旧 ID 和新 ID 双向可读。

## 8. 阶段

### Phase 1A：Registry + 静态 Usage

- 新增 Job/Metric/Usage descriptor、Registry。
- 12 个内置 Job 登记。
- 设置页的行 list 和圆点/popover 位置改读 Registry。
- 现有 `SettingsStore`/`HardwareMetricsService`/Scheduler 行为不变。
- 测试 Registry 不变量、Usage 解析、页面行数。

### Phase 1B：设置页完全由 descriptor 驱动

- 行标题、分组、符号、范围、默认值、powerState/fixed 渲染来自 descriptor。
- 不再有 collector switch。
- 仍然使用现有 typed store。
- 测试每种 Cadence 策略的渲染和迁移。

### Phase 2：Cadence Store、Preset、Transfer、Semantic/Core

- 引入 `CollectionCadenceStore` 和 adapter。
- Preset 从 Registry 生成。
- 导出增加 pluginExtensions；语义/Core provider 走通用 ID。
- 旧 key 迁移和 round-trip。
- 删除旧的双频率属性写路径。

### Phase 3：通用 Metric/Reader/Sample/Scheduler

- 引入通用 Metric、Request、Result、Sample Store。
- 内置硬件作为内置 Plugin/Job 适配。
- Fake Plugin 端到端：注册 → Usage → Demand Lease → 调度 → 读取 → Sample → 设置页显示。
- 调度器不再认识 `HardwareMetricID`。
- 插件不能自建 timer。

### Phase 4：外部插件

- 签名插件包 + manifest。
- 版本范围、权限、预算、崩溃隔离。
- 独立进程/XPC 优先；声明式 surface。
- 失败只禁用该插件。

## 9. 外部插件边界

Manifest 至少包含：

```json
{
  "schemaVersion": 1,
  "id": "com.example.plugin.gpuClock",
  "version": "1.0.0",
  "minHostVersion": "2.1.0",
  "jobs": [
    {
      "id": "com.example.plugin.gpuClock",
      "metrics": ["com.example.plugin.gpuClock.value"],
      "cadence": {
        "foreground": { "min": 1, "max": 20, "default": 2 },
        "background": { "min": 1, "max": 20, "default": 5 }
      },
      "usage": [
        {
          "owner": "panel.plugin.gpuClock",
          "context": "foreground",
          "condition": "panelSection"
        }
      ]
    }
  ],
  "permissions": ["hardware.read"],
  "budgets": { "readsPerMinute": 60 }
}
```

约束：

- 插件不能声明内置 ID。
- 插件不能覆盖已有 Metric 归属。
- 插件必须声明 Host 可理解的 condition；不能带任意闭包。
- 插件不能自建 timer，不能直接持有硬件 reader。
- 外部 UI 优先声明式 surface；不在主进程执行任意 SwiftUI。
- 插件崩溃/超时只影响该 Job，Host 继续其他 Job。

## 10. 测试契约

必须覆盖：

1. Job/Metric/Owner ID 唯一；Metric 全局唯一归属。
2. 每类 Cadence 的默认值/范围；`.fixed` 没有可写 key；`.powerState` 有电池/电源两项。
3. Preset：每个内置 Job 完整；`.fixed` 不参与；插件缺值显示自定义。
4. Usage：source 存在、owner 唯一、condition 可解析；注册 Usage 不产生 Demand。
5. 静态 Usage 与运行时 Demand 不一致时，设置页仍按静态归属显示。
6. Demand Lease：acquire/release 幂等；无 lease 暂停；scope 退出释放；不依赖 deinit。
7. 有效间隔：前后台 `min` 后分别应用 host/provider/job 下限，三者不互相覆盖。
8. 旧 key 迁移：单值复制两边、单侧新 key、CPU 频率/容量不继承 panel 间隔、fixed 不产生存储。
9. 导出/导入：旧文档、pluginExtensions、未知插件数据保留。
10. Semantic/schema 与 Registry 一致；旧 semantic ID 仍可读。
11. Fake Plugin 端到端：注册 descriptor/reader/usage 后出现在设置页、可调度、可产生 sample；不改内置 switch。
12. 插件失败隔离：一个插件初始化失败不影响内置 Job；错误状态可见但不崩。
13. 后台圆点：配置存在但未激活时仍为绿，运行时无 Demand 不启动。
14. UI 节流/history 与 Cadence 独立；改 UI 刷新不改变采样频率。

## 11. 风险与取舍

- **动态存储降低编译期约束**：内置 Job 保留 typed adapter，关键路径仍有类型检查。
- **Usage 条件枚举会增长**：只允许 Host 认识的声明式条件，插件不能带任意闭包。
- **静态 Usage 与运行时 Demand 可能不一致**：这是设计意图；测试必须覆盖，不把两者合并。
- **外部插件 UI 的安全边界**：优先声明式 surface 或独立进程，不做任意 SwiftUI 注入。
- **迁移复杂**：旧 key、旧 Preset、旧导出文档同时存在；用 adapter + round-trip 测试分阶段切换。
- **不要过度设计**：Provider 可选；Phase 1 不重写 Scheduler；外部插件最后做。
- **DemandLease 生命周期**：不使用 deinit；显式 scope/MainActor 管理，避免异步泄漏。

## 12. 验收标准

- 新增一个内置 Job 时，只改 descriptor、reader、usage 注册和本地化，不改设置页 `switch`、导出目录、语义目录。
- 设置页圆点/popover 与静态 Usage 注册一致；不因运行时 Demand 改变归属。
- 现有 12 个 Job 的频率、Preset、迁移、导出行为不变。
- `.powerState`、`.single`、`.fixed` 都有独立测试，不再假设全部是前后台双值。
- 前后台双需求仍取 `min`；Host/Provider/Job 下限分别生效。
- 注册表不变量测试和 Fake Plugin 契约测试通过。
- 外部插件仍不加载，直到 Phase 4 单独评审。
