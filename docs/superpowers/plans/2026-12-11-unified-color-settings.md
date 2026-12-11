# 统一颜色设置页 实施计划

- 日期：2026-12-11
- 设计：`docs/superpowers/specs/2026-12-11-unified-color-settings-design.md`
- 分支/worktree：`unified-color-settings`

目标：新增设置页「颜色」，镜像展示并编辑主图标的全部颜色；不新增存储、不改导入导出。

## 文件结构

| 文件 | 责任 |
|---|---|
| `Sources/StatusTrioCore/UI/Settings/ColorsSectionView.swift`（新增） | 颜色总览页，组合 5 个分组 |
| `Sources/StatusTrioCore/UI/Settings/HardwareMonitorColorGroup.swift`（新增） | 从监控页抽出的「指标颜色 + 重置」分组，两页共用 |
| `Sources/StatusTrioCore/UI/Settings/HardwareMonitorSectionView.swift` | 改为调用抽出的分组 |
| `Sources/StatusTrioCore/UI/Settings/SettingsView.swift` | `Section.colors` + glyph/tint/title + 详情路由 |
| `Sources/StatusTrioCore/UI/Settings/SettingsSidebarGroup.swift` | 归入 `monitoringAndData`，排在 `.collection` 之后 |
| `Sources/StatusTrioCore/UI/Settings/SettingsSearchIndex.swift` | 页面关键词 + 5 个分组条目 |
| `Sources/StatusTrioCore/Localization/LocalizationKey.swift` | 3 个新 key：页面标题、AirPods 分组名、页脚提示 |
| `Sources/StatusTrioCore/Resources/*.lproj/Localizable.strings`（12 个） | 补齐 3 个 key |
| `Tests/StatusTrioCoreTests/SettingsNavigationModelTests.swift` | 侧栏顺序断言 |
| `docs/settings/settings-inventory.md` | 记录只读镜像页 |

## 任务

### 任务 1：本地化 key
新增：
- `settingsTabColors = "settings.tab.colors"` → 颜色 / Colors
- `settingsColorsGroupAirPods = "settings.colors.group.airPods"` → AirPods
- `settingsColorsHint = "settings.colors.hint"` → 「这些颜色作用于主图标的显示；对应功能未开启时，修改后需开启该功能才能看到效果。」

在 12 个 `Localizable.strings` 补齐。测试：`LocalizationTests`。

### 任务 2：Section + 侧栏 + 路由（先改测试）
- `SettingsView.Section` 加 `case colors`，glyph `paintpalette.fill`，tint `.pink`，
  title `.settingsTabColors`。
- `SettingsSidebarGroup.monitoringAndData.items = [.monitor, .collection, .colors]`，
  `group(for:)` 把 `.colors` 归到 `.monitoringAndData`。
- `SettingsNavigationModelTests` 两处断言加 `.colors`。
- 详情 `switch` 加 `case .colors: ColorsSectionView(...)`。

验证：`bash scripts/test.sh 'SettingsNavigationModelTests'`。

### 任务 3：抽出 HardwareMonitorColorGroup
把 `HardwareMonitorSectionView.colorGroup`（含 `colorGroups`、`colorBinding`、
重置按钮）整体移入新文件 `HardwareMonitorColorGroup.swift`，签名：

```swift
struct HardwareMonitorColorGroup: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var localization: Localization
}
```

监控页改为 `HardwareMonitorColorGroup(store: store)`。行为不变，
`HardwareMonitorCardTests` 仍通过。

### 任务 4：ColorsSectionView
```swift
struct ColorsSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @Binding var previewIsDark: Bool
    @EnvironmentObject private var localization: Localization
    @StateObject private var iconEditor: IconEditorContextBox
    @State private var batterySlice: BatteryStatus?
}
```
- `iconEditor` 由 `SettingsIconEditorContext(store: store)` 构造（与电池页一致）。
- 订阅 `statusStore.$snapshot.map(\.battery).removeDuplicates()` 得 `batterySlice`。
- body：`SettingsPage { 五个分组 + 页脚提示 }`。
- 分组：
  1. `BatteryStatusColorsGroup(context: iconEditor, hasBattery: battery.isPresent && !store.isNoBatterySimulationActive)`
  2. `BluetoothIconColorRow(store:)` + `BluetoothVolumeColorRow(context: iconEditor)`
  3. 三条 `AirPodsArcColorRow`（左/右/单弧，绑定 `iconEditor` 的
     `airPodsLeftArcColor`/`airPodsRightArcColor`/`airPodsSingleArcColor`）
  4. `HardwareMonitorColorGroup(store:)` + `MemoryPressureColorRows(store:context:)`
  5. `PanelLevelSliderColorRow(store:localization:)`
- 页脚 `SettingsHintRow(text: localization.string(.settingsColorsHint))`。

### 任务 5：搜索索引
`pageKeywords[.colors] = ["color", "colors", "颜色", "配色", "tint"]`；
`entries` 加 5 个分组条目（`.colors` 页，`isGroup: true`，各带 `reveal`）。

### 任务 6：文档与验证
- `docs/settings/settings-inventory.md` 注明该页为只读镜像，不新增设置。
- `bash scripts/verify-local.sh quick`。

## 不做

- 不删原页面颜色控件；不做实例选择器；不写 `SettingsPreferenceCatalog`。
