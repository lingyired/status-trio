# 内存压力百分比 — 实现计划

> 依据 `docs/memory-pressure-percent-design.md`（主仓库工作区）执行。
> 本计划按依赖顺序拆成 7 个任务，每个任务独立可编译、可测试。

## 文件结构

### 新建

| 文件 | 职责 |
| --- | --- |
| `Sources/StatusTrioCore/Models/MemoryRingDisplayMode.swift` | 内存环内圈显示模式：`used` / `remaining` / `pressure` |
| `Tests/StatusTrioCoreTests/MemoryPressurePercentTests.swift` | 数据层转换 + mapper 边界测试 |

### 修改

| 文件 | 改动 |
| --- | --- |
| `Sources/StatusTrioCore/Monitoring/HardwareMetricsModels.swift` | `MemoryPressureReading` 加 `percent: Int?` |
| `Sources/StatusTrioCore/Monitoring/MemoryReader.swift` | 加 `pressurePercent()` 与纯函数 `pressurePercent(fromRawLevel:)` |
| `Sources/StatusTrioCore/UI/HardwareDetailView.swift` | 压力行显示 `状态 · N%`，nil 时只显示状态 |
| `Sources/StatusTrioCore/UI/HardwareRingValuePresentation.swift` | `memory(...)` 改收 `MemoryRingDisplayMode`，加 `.pressure` 分支 |
| `Sources/StatusTrioCore/Settings/SettingsStore.swift` | `memoryRingDisplayMode` 类型改为新枚举 |
| `Sources/StatusTrioCore/Presentation/Panel/StatusPanelViewModel.swift` | 对应 `@Published` 属性同步类型 |
| `Sources/StatusTrioCore/UI/Settings/HardwareMonitorSectionView.swift` | 内存行传新枚举 allCases，SSD 行不动 |
| `Sources/StatusTrioCore/Presentation/Icon/Behavior/HardwareRingMapper.swift` | 顶部压力 marker 改为输出百分比文本 |
| `Sources/StatusTrioCore/Presentation/Icon/Configuration/HardwareRingConfiguration.swift` | 更新 #398 注释 |
| `Sources/StatusTrioCore/Presentation/Icon/Behavior/MemoryPressureFooterMapper.swift` | 底部按百分比连续填充 |
| `Sources/StatusTrioCore/UI/Settings/AppIconBottomIndicatorView.swift` | 预览适配新 mapper |
| `Sources/StatusTrioCore/Localization/LocalizationKey.swift` | 新 key |
| `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift` | 更新枚举值列表 |
| `Sources/StatusTrioCore/Settings/Semantic/SettingsSemanticCatalog.swift` | 更新 descriptor 选项/文案 |
| `Resources/<lang>.lproj/Localizable.strings` (en, zh-Hans) | 新增文案 |
| `docs/settings/settings-inventory.md` | 重新生成 |

---

## 任务 1：数据层

**目标**：`MemoryPressureReading` 携带可选百分比，读取失败/越界返回 nil。

1. `HardwareMetricsModels.swift:171-178`：`MemoryPressureReading` 加 `let percent: Int?`。所有构造点补参数（搜索 `MemoryPressureReading(`）。
2. `MemoryReader.swift`：
   - 加纯函数 `static func pressurePercent(fromRawLevel level: Int32) -> Int?`：`level` 在 `0...100` 返回 `100 - Int(level)`，否则 nil。
   - 加 `static func pressurePercent() -> Int?`：用 `kern.memorystatus_level` + `Int32` + `MemoryLayout<Int32>.size` 走 `sysctlbyname`，失败返回 nil。
   - `readWithDetail` / `readDetail` 里构造 `MemoryPressureReading` 时传入 `pressurePercent()`。
3. 测试 `MemoryPressurePercentTests.swift`：`pressurePercent(fromRawLevel:)` 覆盖 0→100、93→7、100→0、-1→nil、101→nil、Int32.max→nil。

**验证**：`bash scripts/test.sh 'MemoryPressurePercentTests'`

---

## 任务 2：详情页

**目标**：压力行显示 `正常 · 7%`，percent 为 nil 时只显示 `正常`。

1. `HardwareDetailView.swift:349-363`：`pressureText` 改为接收 `MemoryPressureLevel?` 与 `Int?`。
   - level 为 `.unknown` / `.none` → `HardwareDetailFormat.dash`。
   - percent 有值 → `localization.string(levelKey) + " · \(percent)%"`，用本地化格式串。
   - percent 为 nil → 只返回 `localization.string(levelKey)`。
2. `LocalizationKey.swift` 加 `hardwareDetailPressureValue`（格式串 `"%@ · %d%%"`）。
3. en / zh-Hans 两语言补文案。

**验证**：`bash scripts/test.sh 'HardwareDetailFormatTests'`

---

## 任务 3：内存环内显示

**目标**：内存环内圈三个选项，SSD 保持两个。

1. 新建 `MemoryRingDisplayMode.swift`：`String, CaseIterable, Identifiable, Codable, Sendable`，cases `used` / `remaining` / `pressure`，`titleKey` 对应三个本地化 key。
2. `HardwareRingValuePresentation.swift:48-59`：`memory(...)` 签名改为收 `MemoryRingDisplayMode`。
   - `.used` / `.remaining` 保持现有算法；
   - `.pressure`：用 `pressurePercent` 生成 `topText` = `7%`，`centerText` = 压力档位文本或 `—`，`progress = percent/100`；percent nil 时 `topText` = `—`、progress = 0。
   - `disk(...)` 签名不动，仍收 `RingValueDisplayMode`。
3. `SettingsStore.swift:1567-1569, 3574-3575`：`memoryRingDisplayMode` 类型改为新枚举，key 不变（`memoryRingDisplayModeV1`），rawValue 兼容。
4. `StatusPanelViewModel.swift:207, 302, 569-573`：类型同步。
5. `HardwareMonitorSectionView.swift:407-410`：内存行传 `MemoryRingDisplayMode.allCases`；SSD 行不动。
6. `SettingsPreferenceCatalog.swift:286-287`：更新 `memoryRingDisplayMode` 的选项列表。
7. 测试：`HardwareRingValuePresentation` 的三个模式各测一遍，含 pressure nil。

**验证**：`bash scripts/test.sh 'HardwareRingValuePresentationTests'`

---

## 任务 4：顶部指示器

**目标**：顶部 marker 显示百分比数字，颜色不变。

1. `HardwareRingMapper.swift:349-352`：`memoryPressureAccessory` 改为输出 `.text(IconTextState(text: "\(percent)%", color: 档位色, scale: ...))`。
   - percent nil → 灰色 `—`；
   - 颜色仍从 `colors` 按 level 取。
2. `HardwareRingConfiguration.swift:34-37`：更新 #398 注释——改成「显示百分比，仍不做环弧」。
3. 测试：顶部 marker 文本与颜色档位。

**验证**：`bash scripts/test.sh 'HardwareRingMapperTests'`

---

## 任务 5：底部指示器

**目标**：4 段圆点/圆弧按百分比连续填充，颜色三档不变。

1. `MemoryPressureFooterMapper.swift`：新增接收 `percent: Int?` 的 state 路径。
   - dots：`activeCount = min(4, max(0, Int((Double(percent)/100*4).rounded())))`
   - arc：`progress = Double(percent)/100`
   - 颜色仍从 level 取；percent nil → 空轨道。
2. `HardwareRingMapper.swift:178-195`：传 percent 给 footer mapper。
3. `AppIconBottomIndicatorView.swift` / `BottomIndicatorMetricPreview.swift`：预览适配。
4. 测试：7%→0 格、59%→2 格、100%→4 格、nil→空轨道，颜色档位不变。

**验证**：`bash scripts/test.sh 'MemoryPressureFooterMapperTests'`

---

## 任务 6：设置目录、schema、本地化

1. `SettingsSemanticCatalog.swift`：更新 `icon.outerRing.hardware.topContent` 与底部指示器的 pressure 文案（状态→百分比）；新增 `memoryRingDisplayMode` 的 pressure 选项。
2. 重新生成 schema：`swift run SettingsSchemaExporter`（按项目现有命令），更新 `docs/settings/settings-inventory.md`。
3. 本地化：`hardwareMonitorRingValuePressure`、`hardwareDetailPressureValue` 等 key 补 en / zh-Hans。

**验证**：`bash scripts/verify-local.sh docs`

---

## 任务 7：集成验证与开发版

1. `bash scripts/verify-local.sh full`（涉及图标渲染和状态，属高风险）。
2. 按全局规则准备 `.dev-profile.json`：打开硬件监控面板 + 内存环 + 顶部/底部压力指示器，递归打开父层；重新构建公证开发版。
3. 人工验收四处 UI，确认 Menu Bar 与 Dock parity。

---

## 提交策略

每个任务完成后提交一次，commit message 用 `feat:` 前缀，中文说明。验收通过后合并到 main，按 issue 状态规则处理（本任务无 issue）。
