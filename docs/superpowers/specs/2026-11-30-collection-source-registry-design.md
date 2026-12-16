# 数据采集 Job 注册表与插件化设计

2026-11-30
分支：`feat/data-collection-settings`
状态：设计修订 4（Review 4 + 后台归属决策 A）

## 0. 摘要

把“数据源、频率策略、静态使用位置、运行时需求、Preset、导出、语义目录、设置页行”收进一套以 **Job** 为中心的注册体系。内置功能与未来插件使用同一个注册入口。**最终目标（Phase 3 完成后）** 是新增功能只注册 Job、Metric、Reader 和 Usage，不再分别修改设置页、导出目录、语义目录和调度器；Phase 1/2 仍保留部分 adapter。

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

## 1.1 修订 3 的补充

Review 2 的 P0/P1 主要补边界，不是推翻架构；本版做了以下修订：

- Usage 增加受限的声明式 Predicate 和插件自有设置/ Surface 贡献，内置强类型条件保留。
- 增加 Settings Presentation Descriptor 和动态 Job UI 状态，Phase 1B 才能真正删除行级 switch。
- Provider 采用**单 Reader** 模型；多 Provider fallback 推迟，不在当前模型里半支持。
- 明确 Phase 1/2 的接入范围，不再承诺“任何新 Job 只注册就完成端到端接入”。
- Usage ID 与 Owner ID 分离；Demand Lease 使用独立 token。
- Sample 改为 per-metric 时间戳、availability、quality；Job 级错误与 Metric 级失败分开。
- 明确 Preset 的“未参与”和“值不匹配”语义。
- 补齐 Semantic/Core Adapter、pluginExtensions 中的 cadence、History 职责拆分、Registry 原子提交。

## 1.2 修订 4：Review 4 与决策

已确认 **后台绿点采用方案 A：配置归属**。只要菜单栏/图标/Dock/后台历史配置上会用该 Job，就亮绿，不要求当前有运行时 Demand；运行时未激活不改变绿点。

Review 4 的 P0 决策：

- Metric 只由 Job Descriptor 声明；Registry 从 Job 构建全局 `metric -> owner job` 索引，不再维护第二份定义。
- 注册有效性与运行时可调度性分开：Phase 1/2 允许 legacy adapter Job 没有通用 Reader；Phase 3 才要求可调度 Job 绑定 Reader。
- 新增 `CollectionSettingsSnapshotProvider`，静态 Usage 只从它取快照，不直接读取多个 SettingsStore 字段。
- 新增 `CollectionDemandManager` 统一管理 demand token 的生命周期和释放。
- 新增 `CollectionCadenceResolver` 统一处理越界、类型错误、未知 Job 和固定值。
- 静态 Presentation 不包含权限/失败状态；`permissionRequired`、`failed` 只由运行时 `CollectionJobUIState` 提供。
- Phase 1A/1B 已批准；Phase 2–4 不随本次批准。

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
struct CollectionUsageID: RawRepresentable, Hashable, Sendable { let rawValue: String }
struct CollectionPresetID: RawRepresentable, Hashable, Sendable { let rawValue: String }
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
    let presentation: CollectionSettingsPresentationDescriptor
    let metrics: [CollectionMetricDescriptor]
    let cadence: CollectionCadenceDescriptor
    let activation: CollectionActivationPolicy
    let storage: CollectionStorageDescriptor
    let transfer: CollectionTransferPolicy
    let semantic: CollectionSemanticDescriptor?
    let recording: CollectionJobRecordingPolicy
    let presetValues: [CollectionPresetID: CollectionPresetValue]
}

enum CollectionJobGroup: Sendable {
    case hardware
    case system
    case apps
    case onDemand
}

struct CollectionSettingsPresentationDescriptor: Sendable {
    let order: Int
    let subtitle: LocalizedText?
    let control: CollectionCadenceControlStyle
    let visibility: CollectionSettingsVisibility
    let status: CollectionSettingsStatus
}

enum CollectionCadenceControlStyle: Sendable {
    case dual
    case single
    case powerState
    case fixed
}

enum CollectionSettingsVisibility: Sendable {
    case always
    case whenSettingEnabled(CollectionSettingKey)
    case whenSurfaceConfigured(CollectionSurfaceID)
}

enum CollectionSettingsStatus: Sendable {
    case none
    case onDemand
    case disabledBySetting(CollectionSettingKey)
    // 权限/失败是运行时状态，不放在静态 descriptor。
}

/// Host 运行时状态；页面按 descriptor 的顺序和可见性渲染，再叠加这里的当前状态。
enum CollectionJobUIState: Sendable {
    case active
    case paused
    case onDemand
    case permissionRequired(String)
    case disabled(String)
    case failed(String)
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
    let title: LocalizedText
    let description: String
    let category: String
    let uiPath: String
    let unit: String
    let range: ClosedRange<Int>?
    let valueType: CollectionSettingValueType
    let legacyIDs: [String]
}

enum CollectionSettingValueType: String, Sendable {
    case integer
    case boolean
    case string
    case enumeration
}

enum CollectionJobRecordingPolicy: Sendable {
    case none
    case backgroundRecording
    case detailHistory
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
    let presentation: CollectionMetricPresentationCapability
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

enum CollectionMetricPresentationCapability: Sendable {
    case valueOnly
    case chart
    case table
    case chartAndTable
}
```

- 内置硬件通过 adapter 映射到现有 `HardwareMetricID`。
- 插件 Metric 使用自己的稳定字符串 ID，不塞进 `HardwareMetricID` 枚举。
- 每个 Metric 只能属于一个 Job；Registry 校验全局唯一。
- Phase 1/2 仍使用现有 hardware sample；Phase 3 才引入通用 sample store。
- `unit` 是展示单位（如 `%`、`MB/s`）；`valueKind` 是语义类别（用于格式化、排序、绘图能力判断）。UI 不能只从单位字符串推断行为。
- 版本语义分开：descriptor `version` 表示 Job/字段含义版本；plugin `version` 是包版本；extension `schemaVersion` 是数据传输 schema 版本。三者不能共用一个数字。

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
        defaults: CollectionPowerStatePair
    )
    case fixed(seconds: Int)
}

struct CollectionPowerStatePair: Equatable, Sendable {
    let onBattery: Int
    let onPower: Int
}

enum CollectionCadenceKey: Hashable, Sendable {
    case foreground
    case background
    case single
    case onBattery
    case onPower
    // 没有 .fixed：固定值不写存储。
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
- `.fixed`：只读；batteryDetails；不产生可写 Store 项，也不在 `CollectionCadenceKey` 中占位。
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

Cadence 选择顺序：

1. `.fixed`：直接返回固定值；不读取 Store，不参与 Demand 频率选择。
2. `.powerState`：按当前电源状态选 `onBattery`/`onPower`。
3. `.single`：忽略前台/后台 context，返回 single 值。
4. `.dual`：按 §5.4 的前后台规则选择。

### 5.4.1 Cadence Resolver

```swift
@MainActor
protocol CollectionCadenceResolving {
    func resolve(
        jobID: CollectionJobID,
        key: CollectionCadenceKey,
        snapshot: CollectionSettingsSnapshot
    ) -> Result<Int, CollectionCadenceResolutionError>
}

enum CollectionCadenceResolutionError: Error, Sendable {
    case unknownJob(CollectionJobID)
    case unknownKey(CollectionJobID, CollectionCadenceKey)
    case wrongValueType(CollectionJobID, CollectionCadenceKey)
    case outOfRange(CollectionJobID, CollectionCadenceKey, Int, ClosedRange<Int>)
}
```

统一规则：

- `.fixed` 不查询 Store，直接返回固定值；对 fixed 写 key 返回 `.unknownKey`。
- 未知 Job/Key 返回错误，设置页隐藏该行，运行时不为它创建 Job。
- 类型错误返回错误并使用 descriptor 默认值；记录诊断，不崩溃。
- 越界返回错误并 clamp 到范围后使用；记录诊断。
- 设置页显示和运行时调度共用同一个 Resolver，避免两边规则不同。
- Phase 1 可先用现有 typed accessor 实现 Resolver；Phase 2 接入通用 Store。

### 5.5 静态 Usage

```swift
struct CollectionUsageDescriptor: Identifiable, Sendable {
    let id: CollectionUsageID
    let ownerID: CollectionOwnerID
    let jobID: CollectionJobID
    let context: CollectionSamplingContext
    let title: LocalizedText
    let condition: CollectionUsageCondition
}

enum CollectionUsageCondition: Sendable {
    /// 内置 UI 使用强类型快捷条件，避免字符串拼写错误。
    case builtin(BuiltinUsageCondition)
    /// 插件或未来模块使用受限声明式条件；Host 解释，不执行任意闭包。
    case predicate(CollectionUsagePredicate)
}

enum BuiltinUsageCondition: Sendable {
    case alwaysConfigured
    case hardwareMonitorEnabled
    case ringEnabled(HardwareRingSlot)
    case ringCenterEnabled(HardwareRingSlot, HardwareRingCenterContent)
    case summaryMetricEnabled(HardwareSummaryMetric)
    case detailAvailable(HardwareDetailKind)
    case ownerConfigured(CollectionOwnerID)
    case backgroundHistoryEnabled
}

enum CollectionUsagePredicate: Sendable {
    case settingEquals(key: CollectionSettingKey, value: CollectionSettingValue)
    case settingEnabled(key: CollectionSettingKey)
    case surfaceConfigured(id: CollectionSurfaceID)
    case all([CollectionUsagePredicate])
    case any([CollectionUsagePredicate])
    case not(CollectionUsagePredicate)
}

struct CollectionSettingKey: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

enum CollectionSettingValue: Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
}

struct CollectionSurfaceID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}
```

插件只能使用自己的 namespace（例如 `com.example.plugin.*`）注册 setting/surface key；Host 只评估已注册且授权的条件。插件 Predicate 引用的 setting/surface 必须由同一插件在 manifest 中声明；Host 拒绝跨插件或未知 key，避免插件读取其他插件/内置设置。

```swift
struct CollectionUsagePlace: Identifiable, Sendable {
    let id: CollectionUsageID
    let ownerID: CollectionOwnerID
    let title: LocalizedText
    let context: CollectionSamplingContext
}
```

规则：

- `CollectionUsageID` 标识“一个声明”，`CollectionOwnerID` 标识“一个使用位置”；同一 owner 可以有多个 Usage（例如插件一个 Owner 使用两个 Job）。
- 注册 Usage 只是声明，**不启动采集**。
- Usage 条件从 `CollectionSettingsSnapshot` 解析，不读取运行时 demand。
- 设置页绿点 = 至少一条前台 Usage 条件成立。
- 设置页后台绿点 = 至少一条后台 Usage 条件成立；不再直接使用活跃 consumer 列表。
- 这是一个有意的行为变化：后台圆点表达配置上的归属，而不是“此刻是否在跑”。需要单独迁移和测试。
- 运行时 Demand 使用同一个 `CollectionOwnerID`，但走独立的 lease。
- 内置条件走强类型路径；插件条件只允许声明的 predicate，Host 不执行任意代码。

静态解析使用的设置快照：

```swift
struct CollectionSettingsSnapshot: Sendable {
    /// 内置 UI 的强类型投影。
    let builtin: BuiltinCollectionSettingsSnapshot
    /// 插件命名空间下的设置；Host 只读，不解释业务含义。
    let pluginSettings: [CollectionPluginID: [CollectionSettingKey: CollectionSettingValue]]
    let configuredSurfaces: Set<CollectionSurfaceID>
}

struct BuiltinCollectionSettingsSnapshot: Sendable {
    let panelEnabled: Bool
    let hardwareMonitorEnabled: Bool
    let hardwareRingsEnabled: Bool
    let enabledRingSlots: Set<HardwareRingSlot>
    let summaryRowEnabled: Bool
    let enabledSummaryMetrics: Set<HardwareSummaryMetric>
    let cpuRingCenter: HardwareRingCenterContent
    let gpuRingCenter: HardwareRingCenterContent
    let configuredOwners: Set<CollectionOwnerID>
    let backgroundHistoryEnabled: Bool
}
```

它是只读投影，不包含运行时 demand。插件必须通过自己的 Surface/setting 注册把状态投影进 snapshot；Host 不扫描插件 UI 树。

```swift
@MainActor
protocol CollectionSettingsSnapshotProviding {
    func snapshot() -> CollectionSettingsSnapshot
}
```

规则：

- Registry 和静态 Usage 只依赖这个 provider，不直接读 `SettingsStore`、`HardwareMetricsService` 或菜单栏运行时。
- Phase 1 提供 `LegacySettingsSnapshotProvider`，从现有 settings/hardware 状态组装快照。
- 插件贡献通过 `CollectionPlugin` 注册的 setting/surface 投影进入快照；Host 不扫描插件 UI 树。
- Snapshot 是值类型，可在主线程外只读传递；生成在主线程完成。


菜单栏/图标/Dock 不能用“任意一个菜单栏实例存在”这种粗粒度布尔值判断。它们按 `ownerConfigured` / `surfaceConfigured` 注册具体 Owner；例如只有菜单栏 CPU 实例时才点亮 CPU 的后台归属。

### 5.6 运行时 Demand Lease

```swift
struct CollectionDemandToken: Hashable, Sendable {
    let rawValue: UUID
}

@MainActor
final class CollectionDemandLease {
    let token: CollectionDemandToken
    let ownerID: CollectionOwnerID
    let jobID: CollectionJobID
    let context: CollectionSamplingContext
    let metrics: Set<CollectionMetricID>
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

- 每次 `acquire` 返回独立 token；不把重复 acquire 静默当成一个 token。
- Host 按 token 汇总；`cancel` 只释放自己的 token。
- 同一 owner/job/context 需要变更 metrics 时：先 acquire 新 token，再 cancel 旧 token；Phase 1 不做原地 `replace`。
- 注册 Usage 不等于 acquire。
- 不使用 `deinit` 释放；由显式 scope、`withDemand` 或 MainActor 状态机负责。
- Host 汇总所有 lease；没有 lease 的 Job 暂停。
- 现有 `begin/end` 作为兼容 adapter，内部转换为 token；迁移完成后删除或保留为测试接口。
- 前后台选择只看 lease 的 context 集合，不看 Usage。
- 测试必须覆盖：重复 acquire、只取消其中一个、取消最后一个、metrics 变更、scope 异常退出。

### 5.6.1 Demand Manager

```swift
@MainActor
protocol CollectionDemandManaging {
    func acquire(
        ownerID: CollectionOwnerID,
        jobID: CollectionJobID,
        context: CollectionSamplingContext,
        metrics: Set<CollectionMetricID>,
        reason: String
    ) -> CollectionDemandToken
    func release(_ token: CollectionDemandToken)
}
```

规则：

- Manager 是 token 的唯一 owner；调用方只持有 token，不直接改 Demand 集合。
- `release` 幂等；未知/已释放 token 只记录，不崩溃。
- Manager 负责按 Job/Context 汇总 metrics、触发 Host 重排、清理最后一个 token 后的暂停。
- `CollectionDemandLease` 是 Manager 的 RAII/scope 包装；不自己实现计数。
- Phase 1 现有 `begin/end` 通过 adapter 调用 Manager；不改变采集行为。

### 5.7 CollectionRegistry

```swift
struct CollectionRegistryDraft {
    var jobs: [CollectionJobDescriptor]
    var usages: [CollectionUsageDescriptor]
}

struct CollectionMetricOwnership: Sendable {
    let metric: CollectionMetricDescriptor
    let jobID: CollectionJobID
}

@MainActor
final class CollectionRegistry {
    private(set) var jobs: [CollectionJobDescriptor]
    private(set) var metrics: [CollectionMetricID: CollectionMetricOwnership]
    private(set) var usages: [CollectionUsageDescriptor]

    func stage(plugin: CollectionPlugin) throws -> CollectionRegistryDraft
    func commit(_ draft: CollectionRegistryDraft) throws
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

1. Job ID、Metric ID、Usage ID 唯一；Owner ID 可以跨 Job 重复。
2. 同一个 owner/job/context 只能有一条 Usage。
3. Cadence 默认值在范围内；Preset 值在范围内。
4. Usage 的 Job 存在；同一 owner/job/context 不重复。
5. `.single` 不产生前后台双 key；`.fixed` 不产生可写 key。
6. 每个可编辑 Job 有 transfer 决策和 semantic 决策。
7. Phase 1/2 注册不要求 Reader；Phase 3 的运行时要求每个可调度 Job 绑定一个 Reader。Provider 版本兼容只对已绑定的 Reader 校验。
8. 插件失败只禁用该插件，不影响内置 Job。
9. 插件 Usage Predicate 引用的 setting/surface key 必须由同一插件声明并通过授权；跨插件或未知 key 拒绝。

原子性：

- 插件先 `stage` 成 draft；对 draft 做全部校验，`commit` 时一次发布。
- 校验失败不得留下半注册的 Job/Usage。
- 内置 Registry 也先构建完整 draft，再提交；任何内置冲突在启动时失败，不能带病运行。
- 启动后 Registry 只读；不支持运行中增删 Job/Usage，插件变更后重启生效。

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
> 这是 **Phase 3 完成后的目标**，不是 Phase 1/2 的现状。Phase 1 只在设置页/usage 层去 switch；Phase 2 才把 cadence/transfer/semantic 生成；Phase 3 才让新 Job 只靠注册接入运行时。阶段能力见 §8。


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
- `currentPreset` 只检查**参与了当前 Preset 的 Job**：参与项存在且值匹配才成立。
- 没有该 Preset 值的插件 Job 视为“不参与”，不因此强制全局显示“自定义”；应用 Preset 时不改它的当前值。
- 内置 Job 必须提供三个 Preset 值；插件可以只提供一个子集。设置页对不参与的插件显示说明，不静默套用 balanced。
- 插件如果声明了某 Preset 值但当前值不一致，仍判定为“自定义”。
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
    let requestedAt: Date
    let deadline: Date
    let reason: String
}

struct CollectionReadResult {
    let jobID: CollectionJobID
    /// 每个 Metric 独立时间戳；不允许用一个 job 级 sampledAt 冒充所有值。
    let samples: [CollectionMetricSample]
    /// Job 级失败（连接断开、整体超时）；与单 Metric 不可用分开。
    let jobError: CollectionJobError?
}

struct CollectionMetricSample {
    let metricID: CollectionMetricID
    let sampledAt: Date
    let value: CollectionMetricValue?
    let availability: CollectionMetricAvailability
    let quality: CollectionMetricQuality
    let error: CollectionMetricError?
}

struct CollectionJobError: Error, Sendable {
    let code: String
    let message: String
    let retryable: Bool
}

struct CollectionMetricError: Error, Sendable {
    let code: String
    let message: String
}

enum CollectionMetricAvailability: Sendable {
    case available
    case unavailable(reason: String)
    case notRequested
}

enum CollectionMetricQuality: Sendable {
    case exact
    case estimated
    case partial
}

enum CollectionMetricValue: Sendable {
    case number(Double)
    case integer(Int)
    case bytes(UInt64)
    case text(String)
}
```

Host 负责 sample store、freshness、history、display projection；插件不写 UI 存储。

Provider 模型采用**单 Reader**：

- 每个 Job 在 Phase 1–3 只有一个 `reader`。
- 现有 SMC/HID 等内部 fallback 仍然封装在 reader 内，Host 不感知。
- 多 Provider/fallback 延迟到 Phase 4 单独设计；当前模型不半支持。
- Phase 1/2 内置 Job 可以没有显式 `CollectionJobReader`；Phase 3 才要求每个可调度 Job 至少有一个 reader。

Provider 与失败处理：

- Job 运行状态至少包括：`registered`、`running`、`paused`、`failed(reason)`、`disabled`。
- Reader 抛错时 Host 记录错误并按策略退避；连续失败超过阈值后禁用该 Job/插件，其他 Job 不受影响。
- Job 级失败和 Metric 级不可用分开存储；不要把 `jobError` 复制成每个 Metric 的错误。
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

- 按 `presentation.order` / `group` 排序渲染。
- `.dual`：现有三列表格。
- `.single`：单下拉行。
- `.powerState`：电池/电源两行。
- `.fixed`：固定说明，无下拉。
- 标题、符号、范围、默认值、可见性来自 descriptor。
- `presentation.visibility` 决定是否出现：永远、某个设置开启、某个 Surface 已配置。
- `presentation.status` 只提供静态状态（按需、被设置关闭）；权限、暂停、失败只由 `CollectionJobUIState` 提供。
- 动态状态只影响说明/禁用，不改变静态 Usage 的绿点归属。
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
    case onDemand
    case systemFallback
}
```

- `.continuousPausedWhenIdle`：硬件 Job，有 Demand 时连续采，闲置暂停。
- `.visibleOnly`：topApps 等只在对应页面可见时采。
- `.backgroundOnly`：appEnergy 等后台记录。
- `.onDemand`：batteryDetails 等只在对应入口打开时读取。
- `.systemFallback`：systemStatus 常驻兜底。

这些策略只控制“何时可以采”，不能把固定/常驻项误当成可暂停 Job。设置页可以显示策略说明，但不重新引入实时运行状态。

### 6.3.1 本地化回退

- 内置 `LocalizedText.key` 解析不到时回退当前语言 key，再回退英文，再显示 key。
- 插件 `bundleID` 缺失或 key 缺失时显示插件名 + key，不崩溃。
- Usage 条件诊断中的 key 属于内部日志，不直接展示给用户。

### 6.4 UI 刷新与历史

- `hardwareUIRefreshIntervalSeconds` 是 UI 投影节流，不是采集频率。
- History window、recording policy 是独立策略，不进入 Cadence Store。
- **Metric 的展示能力**（`CollectionMetricPresentationCapability`）回答“这个值能不能画图/列表”；**Job 的记录策略**（`CollectionJobRecordingPolicy`）回答“历史是否记录、何时记录”。两者分开，不再共用一个 `HistoryCapability`。
- History window、recording policy 和 cadence 分开存储；修改 UI 刷新或历史窗口不能改变采集频率。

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
- 应用 Preset 只写有该 Preset 值的 Job；没有值的插件 Job 保持不变，Host 合并重排。

### 7.3 导出扩展

现有导出是扁平 key/value。插件必须能带自己的扩展数据，且未安装插件时不能丢：

```json
{
  "schemaVersion": 2,
  "preferences": {},
  "pluginExtensions": {
    "com.example.plugin": {
      "schemaVersion": 1,
      "jobCadences": {},
      "settings": {}
    }
  }
}
```

- `jobCadences` 保存插件 Job 的 cadence（dual/single/powerState），不能只塞进通用 `values`。
- `settings` 保存插件自己的设置；Host 不解释其业务含义。
- 未知扩展原样保留，重新安装插件后恢复；未安装插件的 `jobCadences` 也不能丢。
- 已知内置 Job 的配置仍走 typed/validated 写入。
- 插件 ID、版本和 extension schema version 进入扩展；插件负责自己的 extension migration。
- 内置 preferences 与插件 extensions 不能互相覆盖。

### 7.4 Semantic/Core Adapter

- 不重写整个 Settings 语义系统。
- `CollectionSemanticDescriptor` 生成 Collection 模块的描述和 schema；旧 semantic ID 保留映射。
- `CoreSettingsProvider` 提供通用 `collection.job.<id>.<key>`，旧 ID 转发到内置 Job。
- 旧 ID 和新 ID 双向可读。

Semantic/Core 的边界是 **Collection 局部 Adapter**，不是重写全局 Settings 语义系统：

- `CollectionSemanticDescriptor` 只提供 collection-specific 字段；`SettingsSemanticAdapter` 补 `accessPolicy`、`performanceImpact`、`provider`、`constraints` 和旧 ID alias，生成现有 `SettingsSemanticDescriptor`。
- 内置 Job 的旧 semantic ID 继续可读写；新 ID 是 canonical，旧 ID 是 alias。
- Core provider 只服务内置 Job；插件配置通过插件自己的 settings provider/权限入口，不直接暴露到 Core 任意读写。
- 外部插件没有 `.profileSafe` 等主机权限默认值；必须显式声明并经过 Host 授权。

## 8. 阶段

阶段承诺：

| 阶段 | 新增内置 Job 仍需改什么 | 新增插件 |
| --- | --- | --- |
| 1A | descriptor、现有 store 的 typed adapter、设置行接入 | 不支持 |
| 1B | descriptor、现有 store adapter、UI surface usage | 不支持 |
| 2 | descriptor、reader adapter、usage；cadence/transfer/semantic 自动 | 不支持 |
| 3 | descriptor、reader adapter、usage；runtime 端到端 | 内置/Fake Plugin |
| 4 | 同上 | 外部插件 |

**批准范围：Phase 1A / 1B。** 用户已确认后台绿点采用方案 A（配置归属）。Phase 2–4 的接口和边界保留在设计里，但实现前要各自再评审。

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

Manifest 示例是边界说明，不是最终 wire format；Phase 4 以 descriptor 为权威，再生成/校验 manifest，避免 descriptor 与 manifest 两套定义。

## 9.1 实际落地状态（2026-12-02 勘误）

主线上已合并的代码超出了上文「批准范围：Phase 1A / 1B」的声明，特此记录当前事实状态，避免设计文档与代码漂移：

- **已接线（生产路径）**：Phase 1A/1B 全部 + Phase 2 大部。`CollectionCadenceStore`、`CollectionSemanticAdapter`、`CoreSettingsProvider` 的通用 job ID 读写、设置页数据采集分组、preset、`CollectionJobRegistry` 内置目录均已上线。旧 cadence key 迁移保留在 `SettingsStore`。
- **已落地但未接线（仅测试引用）**：Phase 3/4 的运行时基础——`CollectionPluginRuntime`（注册表 + 调度 tick）、`CollectionPluginHost`（manifest 加载 + 签名校验）、`ExternalProcessCollectionPlugin`（外部进程 reader）。`AppEnvironment` 没有任何调用点；这些类型当前是带测试的基金会代码，不是可用的产品功能。
- **外部 reader 已按接线标准预先加固**：10s 超时 + SIGTERM→SIGKILL 升级、管道并发排空（不阻塞协作线程）、`anchor apple generic` 签名要求（ad-hoc 不通过）。若未来开放外部插件，还需把签名 anchor 收紧到分发 TeamID。
- **待决策**：Phase 3/4 是否继续推进、何时接入 `AppEnvironment`、外部插件的分发与 owner。在这些决策做出前，以上未接线代码不应被视作可用能力；删除或接线都需要一次显式评审。

## 10. 测试契约

必须覆盖：

1. Job/Metric/Usage ID 唯一；同一 owner/job/context 不重复；Metric 全局唯一归属。
2. 每类 Cadence 的默认值/范围；`.fixed` 没有可写 key；`.powerState` 有电池/电源两项。
3. Preset：每个内置 Job 完整；`.fixed` 不参与；插件缺某 Preset 值视为不参与，不强制全局自定义；参与但值不一致才是自定义。
4. Usage：Job 存在、Usage ID 唯一、owner/job/context 不重复、condition 可解析；注册 Usage 不产生 Demand。
4a. 通用 Predicate：插件的 setting/surface 条件可在 snapshot 中解析，不需要改 Host 的内置条件枚举。
5. 静态 Usage 与运行时 Demand 不一致时，设置页仍按静态归属显示。
5a. Presentation：顺序/可见性来自 descriptor；动态 `CollectionJobUIState` 只改状态说明，不改静态绿点。
6. Demand Lease：每次 acquire 产生独立 token；只取消自己的 token；取消最后一个后暂停；metrics 变更采用新 token 替换；scope 退出释放；不依赖 deinit。
7. 有效间隔：前后台 `min` 后分别应用 host/provider/job 下限，三者不互相覆盖。
7a. Sample：每个 Metric 独立 `sampledAt`；Job 级错误与 Metric 级 unavailable 分开；quality/availability 可表达部分失败。
7b. Reader 请求有 deadline/cancellation；超时不会被写成“成功空值”。
8. 旧 key 迁移：单值复制两边、单侧新 key、CPU 频率/容量不继承 panel 间隔、fixed 不产生存储。
9. 导出/导入：旧文档、pluginExtensions 中的 jobCadences/settings、未知插件数据保留。
10. Semantic/schema 与 Registry 一致；旧 semantic ID 仍可读。
11. Fake Plugin 端到端：注册 descriptor/reader/usage 后出现在设置页、可调度、可产生 sample；不改内置 switch。
12. 插件失败隔离：一个插件初始化失败不影响内置 Job；错误状态可见但不崩。
12a. 原子注册：插件 draft 校验失败后 Registry 不新增任何 Job/Usage；内置 draft 冲突启动失败。
13. 后台圆点：具体 owner 已配置但未激活时仍为绿；未配置为灰；运行时无 Demand 不启动；不能用任意菜单栏实例存在推断所有 Job。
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

- Phase 3 完成后，新增一个内置 Job 只改 descriptor、reader、usage 注册和本地化，不改设置页 `switch`、导出目录、语义目录。
- 设置页圆点/popover 与静态 Usage 注册一致；不因运行时 Demand 改变归属。
- 现有 12 个 Job 的频率、Preset、迁移、导出行为不变。
- `.powerState`、`.single`、`.fixed` 都有独立测试，不再假设全部是前后台双值。
- 前后台双需求仍取 `min`；Host/Provider/Job 下限分别生效。
- 注册表不变量测试和 Fake Plugin 契约测试通过。
- 外部插件仍不加载，直到 Phase 4 单独评审。

## 13. 当前实现进度（Phase 1A / 1B）

本分支已完成 Phase 1A 和硬件表的 Phase 1B 切片：

- `CollectionJobRegistry` 登记 12 个内置 Job，含稳定 ID、Metric ownership、Cadence 类型和激活策略。
- 8 个硬件 Job 的静态前台 Usage 由 Registry 计算；设置页不再按 collector 写位置 switch。
- 后台归属采用决策 A：自定义菜单栏实例、后台历史和主图标/Dock 的硬件依赖都按配置静态点亮；主图标/Dock 通过 `IconContentDependencyResolver` 读取持久化 icon bindings。
- 硬件表的数据源标题、图标、前后台范围、圆点、popover 位置来自 Registry。
- system/apps/on-demand 三组已从 Registry 取标题、图标、副标题、范围和分组；apps/on-demand 由 Job 列表迭代，system 的电源双行布局保留专用渲染。
- 单值 Job 通过 `CollectionJobSettingsBinding` 注册值/写入/启用/状态；内置 topApps/appEnergy 已接入，插件可注册自己的 binding。
- 主图标/Dock 的静态归属通过持久化 icon bindings + `IconContentDependencyResolver` 计算。
- 现有 `SettingsStore`、`HardwareMetricsService`、调度器和 Preset 行为未改。

未在本次迁移：外部插件运行时、动态插件设置存储和完整通用 Job 绑定来源；Phase 2/3 继续。

## 14. Phase 2–4 当前实现

### Phase 2

- `CollectionCadenceStore` 提供按 `(jobID, key)` 的读写 facade；硬件表已通过它读写。
- CPU 频率的详情/圆环中心现在作为独立前台 consumer 请求 `.cpuFrequency`；CPU 使用率 tick 不再刷新 P/E 频率，只保留上次频率样本，直到频率自身周期到期。
- `CollectionPresetCatalog` 从 Registry 生成 Preset 值和当前档位；仍保留旧 `SettingsStore` Preset API 作为兼容 adapter。
- `SettingsTransferDocument` 增加可选的 `pluginExtensions` 数据块；未安装插件的数据可原样 round-trip。
- `CollectionSemanticAdapter` 与 `CoreSettingsProvider` 支持 `collection.job.<id>.<key>`；旧 semantic/core ID 继续可用。

### Phase 3

- 新增通用 Metric Sample、Reader、Sample Store、Demand token 和 `CollectionPluginRuntime`。
- Fake Plugin 测试覆盖注册 → Demand → 读取 → Sample；`CollectionPluginScheduler` 覆盖最小间隔和 demand 释放。
- 尚未把现有 `HardwareMetricsService` 迁移成通用 runtime；硬件仍走原调度器。

### Phase 4

- 新增外部插件 manifest、校验器、package loader 和 `ExternalProcessCollectionPlugin`。
- 外部 reader 通过独立进程 JSON 协议读取；测试覆盖真实子进程。
- `CollectionPluginHost` 加载目录包，校验 `hardware.read` 权限、可执行文件与代码签名，失败包不影响健康包。
- `CollectionPluginScheduler` 执行最小间隔与每分钟读取预算。
- **尚未完成生产化边界**：插件 Team ID/公证策略、沙箱强制、设置页插件注册、应用内插件目录授权。当前代码签名验证、权限校验、进程隔离和预算限制是宿主边界实现，不等于可安全加载任意第三方包。

## 15. 仍未完成

- 外部插件在设置页的 Job/Usage 注册和完整 UI 展示。
- 文件系统插件目录、签名校验、权限与预算的生产级执行。
- 现有硬件服务迁移到 Phase 3 通用 runtime；目前是并行结构。
- 完整 Phase 2 的 Transfer/Semantic 全目录动态生成；当前是新旧 adapter 共存。

## 16. 验收反馈修复

- **历史页入口**：`HardwareDetailEntryResolver` 根据可见圆环、摘要行指标和已启用菜单栏实例的 `.panel(route)` 计算可用详情页；只有存在入口的历史序列才保留。GPU 圆弧关闭且没有菜单栏 GPU 详情入口时，GPU 历史会被清掉，不再继续记录。
- **后台历史归属**：后台圆点不再按“所有可画历史的 collector”点亮，而是按摘要实际启用的指标计算。关闭 GPU 圆弧后，GPU 不再出现在 `backgroundHistoryJobs` 中；后台历史真正记录的指标与摘要一致。
- **前后台取最小**：后台历史 Demand 在面板打开时保持活动，不再被 `.panel` 替换；前台 10 秒、后台 2 秒时实际读取间隔为 2 秒。没有后台历史/菜单栏/Dock 等后台消费者时，后台值不会单独生效。
- **温度与风扇拆分**：新增独立 Fan Job/Collector 与风扇前后台频率；温度 Job 只负责 CPU/GPU/电池温度，风扇只负责 `fanRPM`。温度可在圆环中心/摘要/菜单栏使用，风扇只由详情页消费（后台圆点保持灰色）。
- **CPU/GPU 温度未再拆分**：本机 100 次 SMC 读取探针（单次平均，开销随机器变化）约为 CPU 温度 3.45 ms、GPU 温度 1.48 ms、两者合并 4.96 ms、风扇 1.85 ms、全部 6.37 ms。CPU/GPU 处于同一次 SMC 连接读取，合并读取比拆成两次连接更省，且二者总是一起出现在温度卡；因此保留一个温度 Job，不按 CPU/GPU 拆行。
