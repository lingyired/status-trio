# 内存压力百分比 — 设计文档

## 1. 目标

让用户看到内存压力的**数值**，而不只是三档状态。范围四处：

1. 详情页「内存压力」行显示百分比；
2. 图标**顶部指示器**：`memoryPressure` 从状态字形改为纯数字（不带 `%` 号）；
   图标**顶部外环弧**也按百分比绘制（此前是三档固定 0.5/0.75/1.0）；
3. 图标**底部指示器**：`memoryPressure` 改为按百分比连续填充（保持现有圆点/圆弧形式），颜色仍按三档走；
4. **系统监控 → 环内显示**：内存环内圈新增「内存压力」选项，与「已占用内存 / 剩余内存」并列。

## 2. 数据来源与边界

读 `kern.memorystatus_level`（0–100，可用内存百分比），压力百分比 = `100 - level`。这是 Activity Monitor 同款数据，macmon 与 exelban/stats 都这么读。

以下情况返回 `nil`，各界面按自己的方式处理（见下文各节）：

- `sysctlbyname` 失败（系统不支持 / sysctl 不存在）；
- 返回 size 不等于 `MemoryLayout<Int32>.size`；
- 值越界（< 0 或 > 100）。

**不显示 `0%`**（会被误读成「毫无压力」），**不用 vm_stat 自己算兜底**（语义不同，混进来会误导）。

## 3. 数据层

- `MemoryPressureReading` 加 `percent: Int?`，与现有 `level` 并存、各自表达「不可用」。
- `MemoryReader` 加 `pressurePercent()`，照现有 `pressureLevel()` 的 sysctl 读取模式写。
- 详情页从 `snapshot.memoryPressure?.percent` 取数值：`percent` 有值时显示 `正常 · 7%`，为 `nil` 时**只显示状态文本**（「正常」），不追加任何 `· —` 或 `· 0%`。`MemoryDetailReading` 不动。
- 顶部外环弧：`HardwareRingMapper` 的 `memoryPressure` 段用 `percent / 100` 作进度，颜色仍按三档，读不到时画空弧。

## 4. 图标顶部指示器与外环弧

- `HardwareRingMapper.memoryPressureAccessory` 改为输出 `.text(IconTextState(...))`，内容是 `7` 这样的纯数字（不带 `%`）。
- 颜色仍按三档取 `memoryPressureNormalColor / WarningColor / CriticalColor`，颜色规则不变。
- 读不到时显示灰色 `—`，保持位置不跳动。
- #398 的「pressure 不是数值、不做环弧」注释同步更新；不做环弧的约束保留。

## 5. 图标底部指示器

- `MemoryPressureFooterMapper` 增加接收 percent 的路径：
  - dots：按百分比连续算 activeCount（0–4），如 7% 亮不到一格、59% 亮两格多；
  - arc：`progress = percent / 100`；
  - 颜色仍从 `reading.level` 按三档取（绿/橙/红），不变。
- percent 为 nil 时画空轨道，不再用 2/3/4 格固定映射。
- Menu Bar 和 Dock 共用这条 mapper，两边同时生效（符合 parity 规则）。

## 6. 系统监控环内显示（两个独立枚举）

- 新建 `MemoryRingDisplayMode`，三个 case：`.used` / `.remaining` / `.pressure`。
- 保留 `RingValueDisplayMode`（仅 `.used` / `.remaining`）给 SSD 用，不再共用。
- `SettingsStore.memoryRingDisplayMode` 类型改为新枚举，`StatusPanelViewModel` 对应属性同步。
- `HardwareRingValuePresentation.memory(...)` 加 `.pressure` 分支，需要传入 percent；nil 时显示 `—`。
- 设置 UI：内存行传 `MemoryRingDisplayMode.allCases`，SSD 行继续传 `RingValueDisplayMode.allCases`。

**持久化兼容**：`memoryRingDisplayModeV1` 里旧值 `used` / `remaining` 在新枚举里 rawValue 相同，自动兼容，无需迁移；`.pressure` 是新增值。

## 7. 设置目录、schema 与本地化

- `SettingsPreferenceCatalog`：更新 `memoryRingDisplayMode` 的枚举值列表（加 pressure）。
- `SettingsSemanticCatalog`：更新 descriptor 的选项与说明，同步顶部/底部压力选项的文案（从「状态」改为「百分比」）。
- 重新生成 schema 与 `docs/settings/settings-inventory.md`。
- `LocalizationKey` 新增：环内显示「内存压力」选项文案、百分比格式串（如 `正常 · 7%`）；en / zh-Hans 两语言都补。

## 8. 测试

- 新增：`MemoryReader.pressurePercent()` 的边界测试（sysctl 失败、越界），可用注入 fake 的方式。
- 更新：`MemoryPressureFooterMapperTests` 覆盖百分比连续填充与 nil 空轨道。
- 新增：顶部 marker 百分比文本与颜色档位测试。
- 新增：环内显示 `.pressure` 分支的 `HardwareRingValuePresentation` 测试。
- 现有 Dock/Menu Bar parity、`Issue30WiFiAlignmentTests` 保持通过。

## 9. 兼容性

- `kern.memorystatus_level` 自 macOS 10.9 起存在且为 4 字节 int，macOS 13+ 无版本门槛。
- 本机 macOS 27.3 实测可用；macOS 13 真机验证按项目规则记为 NOT RUN，待真机确认。
