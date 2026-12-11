# 统一颜色设置页（镜像总览）

- 日期：2026-12-11
- 状态：**已实现，待人工验收**
- 范围：Status Trio 主 App 的设置界面 —— 新增一个「颜色」页，把分散在各页的颜色控件集中展示。
  不改存储、不改渲染、不改导入导出。

## 1. 背景与意图

颜色控件现在散落在四个地方：

| 颜色 | 现在在哪 |
|---|---|
| 电池状态色（正常/充电/低电量/高功率/严重 + 单色充电动效） | 电池 → 状态与颜色；应用图标 → 电池圆弧 |
| 蓝牙中图标颜色 | 应用图标 → 中间图标 |
| 蓝牙音量颜色 | 应用图标 → 底部指示器 |
| AirPods 单/左右弧颜色 | 应用图标 → 圆弧（AirPods 电量时） |
| 硬件监控各指标颜色 | 监控 → 颜色 |
| 内存压力三档颜色 | 监控 → 颜色；应用图标 → 底部指示器/圆弧颜色 |
| 面板音量滑块颜色 | 状态面板 |

用户要「一个地方统一管理所有颜色」，不想为了改一个颜色在四个页面之间找。

已定：**镜像总览**。新页面复用现有控件，原页面保留。两边读写同一份
`SettingsStore` / `IconEditorContextBox`，不存在两份数据，也不会不同步。
等用一段时间确认新页面够用，再讨论是否收成唯一入口。

第二版定：**第一版只编辑主图标**。各菜单栏实例的颜色继续在实例编辑器里改，
新页面不做实例选择器。

## 2. 目标与非目标

目标：

1. 新增设置页「颜色」，一页看到并按分组编辑上述全部颜色。
2. 页面复用现有颜色控件，不复制粘贴实现，不新增存储字段。
3. 与原有入口行为完全一致：改一边，另一边立刻是同一个值。
4. 页面可被侧栏、搜索、深链正常打开；12 种语言的标题齐全。

非目标（第一版）：

- 不做唯一入口，不删除原页面里的颜色控件。
- 不做主图标 / 实例切换器。
- 不改颜色渲染、默认值、调色板、预设。
- 不把新页面写进 `SettingsPreferenceCatalog`（没有新设置，导出导入不变）。
- 不动 Dock 与菜单栏的渲染一致性逻辑。

## 3. 方案

### 3.1 页面位置

侧栏第一个文件夹由「图标与菜单栏」改名为「外观」，颜色页放在该文件夹**最后一页**：

```
外观
  应用图标
  程序坞
  菜单栏实例
  颜色          ← 新增，排最后
系统与设备
  电池 / 网络 / 蓝牙 / 音量 / 亮度 / 快捷操作
监控与数据
  系统监控 / 数据采集
面板与应用
  状态面板 / 通用 / 关于
```

理由（2026-12-11 定）：颜色页管的都是“看起来什么样”，与外观同源；
文件夹改名「外观」后，Dock、菜单栏实例、颜色都在这个语义下站得住。
默认首屏仍是「应用图标」，不因新增颜色页而改变。

### 3.2 页面结构

`SettingsPage` + 五个 `SettingsGroup`，顶层顺序：

1. **电池**：复用 `BatteryStatusColorsGroup(context:mainContext, hasBattery:)`，
   与电池页完全同一份控件（“是否有电池”由页面从 `SystemStatusStore` 读取）。
2. **蓝牙**：复用 `BluetoothIconColorRow(store:)` 和
   `BluetoothVolumeColorRow(context:)`。
3. **AirPods**：复用三条 `AirPodsArcColorRow`，绑定主图标的
   `airPodsLeftArcColor` / `airPodsRightArcColor` / 单弧颜色。
4. **系统监控**：每个指标一行颜色（复用现有指标颜色行逻辑），
   加 `MemoryPressureColorRows(store:context:)` 三档压力色。
5. **状态面板**：复用 `PanelLevelSliderColorRow(store:localization:)`。

分组标题复用已有本地化 key（`.settingsBatteryGroupColors` 之外的
分组名按需新增），不引入新的文案体系。

主图标上下文用 `SettingsIconEditorContext(store:)` 构造
`IconEditorContextBox`，和电池页一样由页面自己持有。

### 3.3 排版统一（2026-12-11 调整）

第一版截图在同页混了四种控件形态，看起来乱。统一的是**排版**，不是交互模型：

- 每行单行高度，统一走 `SettingsRow`（图标 26、文字 13、上下内边距一致）。
- 原本双行的电池状态色行，在本页隐藏「浅色/深色小圆预览 + 对比度说明」，
  改由页头一张共用的 `StatusIconPreviewCard` 负责预览。电池页自己的预览不变。
- 色块统一 16pt 圆点；取色器统一用 `CompactColorPicker`（40×22，点击弹紧凑取色面板，而不是整个「颜色」窗口）。
- 监控指标与内存压力行也改为 `SettingsRow`，与其它行同高同缩进。
- 电池卡片底部只保留一个「恢复默认颜色」按钮（放在临界阈值行之下），
  不再放那段说明文字，和监控颜色组的重置行一致。
- 系统监控的指标颜色加入与其它颜色相同的 6 色预设色板（色板 + 自定义色井）。
  内存压力三档保持单色井，因为它们是状态语义色而非任意配色。

### 3.5 主色（2026-12-11 追加）

「主色」= 跟随系统外观的前景色：深色显示白色、浅色显示黑色。它不是一个白色值，
UI 上用**对角分割圆点**（左上白、右下黑）表示，hover 提示与无障碍标签为
「主色：跟随系统外观，深色显示白色，浅色显示黑色」。

- 面板、音量的「自动」即主色，改名为「主色」并使用同一圆点。
- 蓝牙/AirPods 的 `primary` 使用同一圆点。
- 电池状态色新增 `.primary` 选择（存储串 `primary`）。
- 监控指标色与内存压力色用保留哨兵 `IconRGBA.primaryAdaptive` 表示
  （alpha 0，取色器不可达），渲染层映射为 `.primary` 语义角色，不改存储结构。

### 3.4 与现有「隐藏条件」的关系

原页面里有些颜色只在功能打开时出现（如 AirPods 弧色只在圆弧内容选
「AirPods 电量」时显示、监控颜色只在监控模块可见时显示）。总览页的
处理：**五组始终显示**，不跟随功能开关隐藏，否则「统一管理」会变成
「功能没开就看不到颜色」。代价是功能关闭时改颜色暂时看不到效果，
这一点在页脚用一行说明文字讲清楚，不改用户设置。

## 4. 需要改动的文件

| 文件 | 改动 |
|---|---|
| `Sources/StatusTrioCore/UI/Settings/SettingsView.swift` | `Section` 加 `.colors`，补 glyph / tint / title |
| `Sources/StatusTrioCore/UI/Settings/SettingsSidebarGroup.swift` | 新页归入 `iconAndMenuBar`，排在 `.appIcon` 之后 |
| `Sources/StatusTrioCore/UI/Settings/SettingsView.swift`（detail 路由） | 加一个分支渲染新页 |
| 新增 `Sources/StatusTrioCore/UI/Settings/ColorsSectionView.swift` | 新页面本体 |
| `Sources/StatusTrioCore/Localization/LocalizationKey.swift` + `Resources/*.lproj/Localizable.strings` | 新页标题、分组标题、页脚说明，12 种语言 |
| `Sources/StatusTrioCore/UI/Settings/SettingsSearchIndex.swift` | 「颜色」页和五个分组可被搜索到 |
| `Tests/StatusTrioCoreTests/SettingsNavigationModelTests.swift` | 侧栏顺序断言 |
| `Tests/StatusTrioCoreTests/SettingsViewTests.swift` | 页面组数 / 侧栏高度断言 |
| `docs/settings/settings-inventory.md` | 记录只读镜像页，不计新增设置 |

## 5. 验证

- `bash scripts/test.sh 'SettingsNavigationModelTests'`
- `bash scripts/test.sh 'SettingsViewTests'`
- `bash scripts/test.sh 'LocalizationTests'`
- `bash scripts/test.sh 'SettingsSearchIndexTests'`（若存在）
- 交付前跑 `bash scripts/verify-local.sh quick`。

侧栏高度：多一行页面 ≈ +26pt，默认 650pt 仍放得下，测试按实算断言。

## 6. 留给我判断的点

- 分组顺序：按「电池 → 蓝牙 → AirPods → 系统监控 → 状态面板」。
- 页头预览：第一版**不放**实时图标预览，保持页面轻；作者看实物后再定。
- 功能关闭说明：页尾一行 `SettingsHintRow` ——「这些颜色作用于主图标的显示；
  对应功能未开启时，修改后需开启该功能才能看到效果。」

以上三条与页面位置一样，等作者看到实物后调整。
