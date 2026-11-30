# 数据采集源注册表与插件化设计

2026-11-30
分支：`feat/data-collection-settings`
状态：设计待确认

## 0. 摘要

把“数据源、频率策略、使用位置、Preset、导出、语义目录、设置页行”收成一份**采集源注册表**。内置采集器也通过同一套注册接口登记；未来的新功能只注册 descriptor 和 usage，不再在 `SettingsStore`、设置页、导出目录、调度器里各改一遍。

插件化分阶段：先做内部注册表和内置插件协议，再考虑外部插件包。外部插件不在第一阶段加载，也不允许自己起定时器或直接读硬件。

## 1. 为什么现在要改

当前功能已经能工作，但新增一个数据源要跨多处修改：

| 位置 | 现在承担的事情 |
| --- | --- |
| `CollectionCollector` | 枚举、指标归属、频率范围、默认值、Preset 值 |
| `SettingsStore` | 8 个硬件源 × 前后台共 16 个 `@Published`、迁移、Preset 应用 |
| `HardwareMetricsService` | 指标到采集器的归属、`Demand` 到前后台频率的解析 |
| `CollectionSettingsSectionView` | 硬件行、前台/后台列、Popover 具体位置 switch |
| `CollectionPreset` | 固定档位和固定值 |
| `SettingsPreferenceCatalog` | 导出/导入 allowlist |
| `SettingsSemanticCatalog` / `CoreSettingsProvider` | 语义描述和读写 ID |
| 本地化、schema 产物 | 新增 key 和生成产物 |

这些列表目前是一致的，但一致性靠人记。新增一个源时，漏掉任何一处都会出现“设置页有、导出没有”或“面板在用、设置页不认”的问题。

本设计的目标不是把所有东西都做成动态插件，而是先把**唯一的注册点**建立起来。

## 2. 目标与非目标

### 2.1 目标

- **G1 一个源只声明一次**：ID、标题、指标、频率策略、存储、导出、语义、Preset、使用位置都来自 descriptor。
- **G2 设置页由 registry 驱动**：新增内置源不需要改设置页的 `switch`。
- **G3 使用位置由 UI 功能注册**：圆环、摘要行、详情页等 surface 自己声明“我在前台/后台使用哪个源”；设置页的绿点、灰点和 popover 都读同一份 usage。
- **G4 调度仍只有一个 owner**：插件只提供 reader，host 负责定时、合并、最小间隔、暂停和错误隔离。
- **G5 兼容现有设置**：旧 key、旧 Preset、旧导出文档、旧枚举 raw value 都能迁移。
- **G6 为插件化留出稳定边界**：稳定 ID、版本、manifest、校验、失败降级。

### 2.2 非目标

- 不在本阶段加载第三方动态库。
- 不让插件直接持有 `Timer`/`Task` 或直接读硬件。
- 不做“任意 SwiftUI 视图注入”；外部 UI 优先声明式 surface。
- 不一次性删除所有旧的 typed API；内置访问器保留为 adapter。
- 不改变现有用户可见的频率语义（前台/后台、双需求取 `min`）。

### 2.3 反目标

- 不是“把所有设置都变成字符串字典”。类型安全仍要保留。
- 不是“插件优先”。内置功能先走通注册表，再谈外部扩展。
- 不是“热插拔”。第一版插件在启动时加载，变更后重启生效。

## 3. 方案选择

### 方案 A：注册表 + 内置插件协议（采用）

- 内置采集器实现统一 descriptor/reader 接口。
- 设置页、Preset、导出、语义目录从 registry 读取。
- 外部插件在后续阶段通过 manifest + 签名包接入。

优点：现在就能消除硬编码，未来插件化不用重写；风险可控。

### 方案 B：只做集中清单/代码生成

保留枚举和 typed 属性，用一份 manifest 生成设置页和目录。

优点：改动小。
缺点：运行时需求、UI 使用位置、插件 reader 仍然无法统一；未来插件仍要改核心代码。适合作为过渡，不选。

### 方案 C：直接做外部插件运行时

优点：一步到位。
缺点：安全、ABI、权限、崩溃隔离、UI 注入都未定；会把当前功能的重构和插件宿主绑在一起，风险过高。不选。

## 4. 核心模型

### 4.1 稳定 ID

所有源使用字符串 ID，内置源加 `builtin.` 前缀：

| 旧枚举 | 新 ID |
| --- | --- |
| `cpuUsage` | `builtin.hardware.cpuUsage` |
| `cpuFrequency` | `builtin.hardware.cpuFrequency` |
| `gpuUsage` | `builtin.hardware.gpuUsage` |
| `memory` | `builtin.hardware.memory` |
| `network` | `builtin.hardware.network` |
| `diskThroughput` | `builtin.hardware.diskThroughput` |
| `diskCapacity` | `builtin.hardware.diskCapacity` |
| `temperature` | `builtin.hardware.temperature` |
| `systemStatus` | `builtin.system.status` |
| `topApps` | `builtin.apps.top` |
| `appEnergy` | `builtin.apps.energy` |
| `batteryDetails` | `builtin.battery.details` |

规则：

- ID 一旦发布不可改；重命名只能新增 alias。
- 第三方 ID 使用反向域名，例如 `com.example.plugin.gpuClock`。
- 旧 raw value 只作为迁移 alias，不进入新 registry。

### 4.2 CollectionSourceDescriptor

```swift
struct CollectionSourceDescriptor: Identifiable, Sendable {
    let id: CollectionSourceID
    let version: Int
    let title: LocalizedText
    let symbolName: String
    let group: CollectionSourceGroup
    let metrics: [HardwareMetricID]
    let cadence: CollectionCadenceDescriptor
    let storage: CollectionStorageDescriptor
    let transfer: CollectionTransferPolicy
    let semantic: CollectionSemanticDescriptor?
    let presetValues: [CollectionPresetID: CollectionPresetValue]
}
```

配套类型：

```swift
struct CollectionSourceID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

/// 内置硬件继续使用 HardwareMetricID 的 raw value；插件 metric 使用独立的
/// 稳定字符串。Phase 1 只登记内置 metric，Phase 3 才扩展通用 sample store。
struct CollectionMetricID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

struct LocalizedText: Sendable {
    /// 内置源使用 LocalizationKey.rawValue；插件使用自己的本地化 key。
    let key: String
    /// 插件包提供 bundle；内置源为 nil。
    let bundleID: String?
}

struct CollectionStorageDescriptor: Sendable {
    let foregroundKey: String?
    let backgroundKey: String?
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

enum CollectionPresetValue: Sendable {
    case dual(CollectionCadencePair)
    case single(Int)
}
```

`CollectionSourceGroup` 决定设置页分组：`.hardware`、`.system`、`.apps`、`.onDemand`。

`CollectionCadenceDescriptor` 必须覆盖现有四类策略：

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
```

硬件 8 个源使用 `.dual`；`topApps`/`appEnergy` 使用 `.single`；`systemStatus` 使用 `.powerState`；`batteryDetails` 使用 `.fixed`。

### 4.3 CollectionUsageDescriptor

这是本次设计最关键的部分。UI surface 不能由设置页猜，必须由功能注册。

```swift
struct CollectionUsageDescriptor: Identifiable, Sendable {
    let id: CollectionUsageID          // 稳定 owner ID，如 panel.hardware.ring.cpu
    let sourceID: CollectionSourceID
    let context: CollectionSamplingContext
    let title: LocalizedText
    let condition: CollectionUsageCondition
}
```

`CollectionUsageCondition` 使用声明式条件，而不是任意闭包：

```swift
enum CollectionUsageCondition: Sendable {
    case always
    case panelSectionEnabled
    case ringEnabled(HardwareRingSlot)
    case ringCenterEnabled(HardwareRingSlot, HardwareRingCenterContent)
    case summaryMetricEnabled(HardwareSummaryMetric)
    case detailAvailable(HardwareDetailKind)
    /// 运行时消费者类别；后台圆点需要能复用 menu bar/icon/Dock/history 的现有语义。
    case runtimeDemand(CollectionConsumerCategory)
}
```

内置注册示例：

- `panel.hardware.ring.cpu` → `builtin.hardware.cpuUsage`，前台，`.ringEnabled(.cpu)`
- `panel.hardware.ring.cpu.center.frequency` → `builtin.hardware.cpuFrequency`，前台，`.ringCenterEnabled(.cpu, .frequency)`
- `panel.hardware.summary.download` → `builtin.hardware.network`，前台，`.summaryMetricEnabled(.download)`
- `detail.hardware.cpu` → `builtin.hardware.cpuUsage`，前台，`.detailAvailable(.cpu)`
- `menuBar.arc` / `dock` / `background.history` → 后台 usage

规则：

- 同一个 `ownerID` 不能重复注册同一个 source/context。
- 一个 source 可以有多条 usage；绿点 = 至少一条前台 usage 条件成立。
- popover 直接列出条件成立的 usage，不再在页面里写 `switch collector`。
- 运行时 demand 也使用同一组 `ownerID`；设置页和实际采集不再有两套“谁在用”的答案。

### 4.4 唯一注册点

Phase 1 的注册点固定为：

- `CollectionSources.builtIn`：12 个内置 `CollectionSourceDescriptor`。
- 各 surface 自己的 `registerUsage`：例如 `HardwarePanelSurface` 注册圆环/摘要行/详情页 usage。
- `CollectionUsageRegistry.builtIn`：只放无法归属到单一 surface 的全局 usage（例如后台历史）。

新增内置源时只做三件事：

1. 在 `CollectionSources.builtIn` 加 descriptor。
2. 在 reader 适配层加读取实现。
3. 在对应 UI surface 注册 usage（如果该 surface 使用它）。

设置页、Preset、导出、语义目录、Core provider 不再手写该源。

### 4.5 CollectionSourceRegistry

```swift
@MainActor
final class CollectionSourceRegistry {
    private(set) var sources: [CollectionSourceDescriptor]
    private(set) var usages: [CollectionUsageDescriptor]

    func register(_ source: CollectionSourceDescriptor) throws
    func register(_ usage: CollectionUsageDescriptor) throws
    func validate() throws
    func source(for id: CollectionSourceID) -> CollectionSourceDescriptor?
    func usagePlaces(
        for sourceID: CollectionSourceID,
        context: CollectionSamplingContext,
        settings: CollectionSettingsSnapshot
    ) -> [CollectionUsagePlace]
}
```

启动时校验：

1. ID 唯一。
2. 一个 metric 只能属于一个 source。
3. 默认值在两个范围内。
4. 每个 Preset 的值都在范围内。
5. usage 的 source 存在，ownerID 唯一。
6. 每个可编辑 source 有 transfer 决策（导出或明确不导出）。
7. 每个可编辑 source 有 semantic 描述或明确无描述。
8. 插件源版本在 host 支持范围内。

校验失败：

- 内置源：debug 直接 `preconditionFailure`，release 记录并跳过该源。
- 插件源：记录、禁用该插件，不影响其他源。

### 4.6 Preset

Preset 从固定 enum 改为 registry 贡献：

```swift
struct CollectionPresetDefinition: Identifiable, Sendable {
    let id: CollectionPresetID        // eco / balanced / responsive
    let title: LocalizedText
    let order: Int
}
```

每个 source 的 descriptor 带 `presetValues`。`currentPreset` 由 registry 比较所有 source 的当前值；缺值的 source 视为不匹配。

内置 Preset 保留现有 ID 和值；响应优先继续使用各源允许的最快值。新增源必须为三个内置 Preset 提供值，或明确声明 `presetValues` 为空并允许“自定义”。

### 4.7 Reader 与运行时

```swift
protocol CollectionSourceReader {
    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult
}

protocol CollectionSourcePlugin {
    var descriptor: CollectionSourceDescriptor { get }
    func makeReader(services: CollectionPluginServices) throws -> any CollectionSourceReader
}
```

Host 负责：

- 一个 source 同一时刻只有一个物理任务。
- 按实际 demand 选择 foreground/background；两边都有时 `min`。
- 无 demand 暂停。
- 最小间隔、并发上限、超时、错误退避。
- 记录 sample、freshness、history。

Phase 1/2 的硬件仍由 `HardwareMetricsService` 持有 sample；registry 只是元数据和 usage 的单一来源。Phase 3 增加通用 `CollectionSampleStore`，内置硬件作为插件适配，插件 metric 不再塞进 `HardwareMetricID` 枚举。

插件只实现 `read`，不得：

- 创建自己的 `Timer`/`Task`。
- 绕过 host 直接持有硬件 reader。
- 在设置页插入任意 SwiftUI 代码。

### 4.8 动态存储

新增 `CollectionCadenceStore`：

```swift
struct CollectionCadenceKey: Hashable, Sendable {
    let sourceID: CollectionSourceID
    let context: CollectionSamplingContext
}
```

- 内部用字典保存值，`@Published` 或 revision 触发 UI。
- 内置源保留 typed accessor（例如 `hardwareCPUUsageForegroundRefreshSeconds`）作为 adapter，避免一次性改掉所有调用点。
- 旧 key 在 descriptor 的 `legacyStorageKeys` 中声明；首次读取时复制到新 key。
- 旧单值复制到前后台；CPU 频率/磁盘容量不继承旧的 panel 间隔。

## 5. 设置页与 UI

### 5.1 页面生成

- 按 `group` 排序渲染。
- `.dual` 使用现有三列表格：数据来源 / 前台频率 / 后台频率。
- `.single` 使用单滑杆行。
- `.powerState` 使用电池/电源两行。
- `.fixed` 只显示固定说明。
- 标题、符号、范围、默认值都来自 descriptor。

### 5.2 圆点与 popover

- 前台绿点：`registry.usagePlaces(for: sourceID, context: .foreground, settings: snapshot)` 非空。
- 后台绿点：后台 usage 非空，或后台历史策略成立。
- popover 直接列 `usagePlaces` 的标题；不再按 collector 写 switch。
- 绿点光晕属于视觉层，与数据无关。

### 5.3 导出、语义、Core provider

- `SettingsPreferenceCatalog` 从 descriptor 的 `storage` + `transfer` 生成条目。
- `SettingsSemanticCatalog` 从 descriptor 的 `semantic` 生成描述；schema 产物重新导出。
- `CoreSettingsProvider` 用 `(sourceID, context)` 读写；旧 ID 映射到内置源。
- 新增源只需要填 descriptor；三处目录不再手写。

## 6. 迁移

### 6.1 旧枚举

`CollectionCollector` 保留为兼容 adapter：

- `CollectionCollector(rawValue:)` 映射到内置 ID。
- 现有测试/调用点可继续工作。
- 新代码只接收 `CollectionSourceID`。

### 6.2 旧存储

- 16 个双频率 key 保留。
- 旧 8 个单频率 key 作为 `legacyStorageKeys`。
- 旧 `hardwarePanelRefreshSeconds` 只用于首次迁移。
- 导入旧文档时，按旧 key 写 foreground/background，再写新 key；新 key 优先。

### 6.3 旧 Preset

- `eco` / `balanced` / `responsive` ID 不变。
- 当前值比较改为遍历 registry；缺 source 值视为不匹配。
- 应用 Preset 一次写入所有 source/context，再由 host 合并重排。

### 6.4 未知插件数据

- 导入时遇到未安装插件的 source：保留原始值，不删除、不写入内置源。
- 设置页不显示该 source。
- 重新安装插件后恢复。

## 7. 插件化阶段

### Phase 1：注册表与 usage registry（本次建议先做）

- 新增 descriptor、registry、usage registry。
- 内置 12 个源全部登记。
- 设置页的圆点/popover 改为读 registry。
- 保留现有 typed store 和 scheduler，行为不变。
- 测试 registry 不变量和 usage 完整性。

### Phase 2：泛化设置与目录

- 引入 `CollectionCadenceStore`，旧属性做 adapter。
- 设置页、Preset、导出、语义目录、Core provider 改为 registry 驱动。
- 删除页面里的 collector switch。
- 旧 key 迁移测试。

### Phase 3：内置插件协议

- 内置源实现 `CollectionSourcePlugin`。
- 加 `FakeCollectionPlugin` 契约测试：只注册 descriptor/reader/usage 就能出现在设置页并参与调度。
- 仍不加载外部代码。

### Phase 4：外部插件（后续，不在本次）

- 签名插件包 + manifest。
- 版本范围、权限、采样预算、崩溃隔离。
- 外部代码优先独立进程/XPC；声明式 surface。
- 插件加载失败只禁用自己。

## 8. 外部插件协议边界

未来 manifest 至少包含：

```json
{
  "schemaVersion": 1,
  "id": "com.example.plugin.gpuClock",
  "version": "1.0.0",
  "minHostVersion": "2.1.0",
  "metrics": ["plugin.gpuClock"],
  "cadence": {
    "foreground": { "min": 1, "max": 20, "default": 2 },
    "background": { "min": 1, "max": 20, "default": 5 }
  },
  "usage": [
    { "owner": "panel.plugin.gpuClock", "context": "foreground", "condition": "panelSection" }
  ],
  "permissions": ["hardware.read"],
  "localization": "Localizable"
}
```

约束：

- 插件不能声明内置 ID。
- 插件不能覆盖已有 metric 归属。
- 插件必须声明最小间隔和采样预算。
- 插件 UI 只能注册声明式 surface；不在主进程执行任意 SwiftUI。
- 插件崩溃/超时只影响该源，host 继续其他源。

## 9. 测试契约

必须覆盖：

1. 每个 source ID 唯一；每个 metric 只属于一个 source。
2. 每个 `.dual` 默认值在前后台范围内；`.single` 默认值在范围内。
3. 每个 Preset 对每个可编辑 source 有值且在范围内；缺值判定为自定义。
4. 每个 usage 的 source 存在；ownerID 唯一；条件可解析。
5. 设置页每个 source 至少有一条可渲染行；`.fixed` 没有滑杆。
6. 旧 key 迁移：单值复制两边、只存在一侧新 key、CPU 频率/磁盘容量不继承 panel 间隔。
7. 导出/导入 round-trip；未知插件数据保留。
8. semantic/schema 产物与 registry 一致。
9. Fake plugin：注册 descriptor + reader + usage 后，设置页出现、Preset 可识别、host 能调度；不改内置 switch。
10. 调度契约：双需求 `min`、仅后台时后台频率、无 demand 暂停、插件不能自建 timer。

## 10. 实施顺序

1. 写 `CollectionSourceID`、`CollectionSourceDescriptor`、`CollectionUsageDescriptor`、`CollectionSourceRegistry`。
2. 用内置 12 个源填充 registry，保留 `CollectionCollector` adapter。
3. 把设置页的 `foregroundPlaces` switch 改为 usage registry 查询；先只替换显示，不改调度。
4. 加 registry/usage 测试，确认现有 UI 行为不变。
5. 再进入 Phase 2 的泛化存储和目录生成。

Phase 1 完成前不碰外部插件加载。

## 11. 风险与取舍

- **动态存储降低编译期约束**：内置源保留 typed adapter，关键路径仍有类型检查。
- **usage 条件枚举会增长**：只允许 host 认识的声明式条件；插件不能带任意闭包。
- **插件 UI 的安全边界**：外部插件不注入任意 SwiftUI；优先声明式 surface 或独立进程。
- **迁移复杂**：旧 key、旧 Preset、旧导出文档同时存在；用 adapter + round-trip 测试逐步切换。
- **不要过度设计**：Phase 1 只做 registry 和 usage 显示；调度、存储、插件加载分阶段。

## 12. 验收标准

- 新增一个内置数据源时，只改 descriptor、reader、usage 注册和本地化，不改设置页 `switch`、导出目录、语义目录。
- 设置页圆点/popover 与实际注册的 UI surface 一致。
- 现有 12 个源的频率、Preset、迁移、导出行为不变。
- 注册表不变量测试和 fake plugin 契约测试通过。
- 外部插件仍不加载，直到 Phase 4 单独评审。
