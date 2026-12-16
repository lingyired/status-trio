# 图标实例：菜单栏上的多个圆环图标

- 日期：2026-12-08
- 状态：**已实现，待人工验收**
- 范围：Status Trio 主 App —— 图标渲染管线、菜单栏实例模型、设置界面、导入导出与文档。
  不涉及 Dock 多实例、Helper、发布流程。

## 1. 背景与意图

现在菜单栏只有一个圆环图标，圆弧、中间图标、底部显示是**一份全局配置**。
需求是让菜单栏同时出现多个圆环图标，每个图标各自决定这三层显示什么。
对应 issue #413（「支持多个独立的动态圆环菜单栏实例」），作者已回复「已排期」。

2026-12-08 与作者讨论定下的四条：

1. **布局走 B**：设置里「应用图标」收成一页 —— 左边实例列表，右边四段编辑器。
2. **主图标进列表第一项**，不可删除，继续驱动 Dock 和面板锚点。
3. **圆弧能力全量保留**：电池（含充电动效、阈值、状态色）、硬件监控（多槽多个环）、
   AirPods 都保留，不是简化成「一条弧一个指标」。
4. **外观共享**：尺寸、描边宽度、中间/底部字号缩放这类「多大」的设置全实例共用一份；
   Dock 相关设置只在主图标下出现。

意图：让「圆弧 + 中间图标 + 底部」这套已经很完整的表达，从一份变成多份，
并且不改变现有主图标的任何行为和存储。

## 2. 目标

1. 菜单栏可同时存在主图标 + N 个圆环实例，各自独立渲染，互不影响。
2. 每个圆环实例独立配置圆弧、中间图标、底部显示；能力与主图标一致。
3. 主图标保持原配置、原存储、原 Dock 行为；升级后视觉零变化、配置零迁移。
4. 实例可启用/禁用、改名、删除；点击、悬浮、右键沿用现有菜单栏实例语义。
5. 采样不重复、不新增轮询：所有实例共享同一份系统快照。
6. 设置页面一屏说清「有哪几个图标、正在编辑哪个」。
7. 导出导入、语义目录裁定、开发 profile、文档同步更新。

## 3. 非目标

- Dock 上显示多个图标（Dock 只能一个，仍由主图标驱动）。
- 每个实例独立的外观（尺寸/线宽/主题）。
- 圆环实例的第三方/插件内容（`iconSlotBindings` 不可在实例页配置，实例场景按全局绑定渲染）。
- 设置页里拖拽调整实例在菜单栏的顺序（位置仍由用户直接拖动状态项，系统记住）。
- 面板（popover）按实例分叉内容。

## 4. 反目标（技术上「能用」也算失败）

- 多一个实例导致主图标位置漂移、宽度抖动或消失。
- 多个实例对同一指标重复采样，或禁用/删除后仍在采样。
- 升级后老用户的图标外观发生变化。
- 编辑实例时把值写到主图标，或串到另一个实例。
- 隐藏的实例仍占用采样或耗电。

## 5. 现状（代码调查结论）

1. **渲染管线**：扁平设置 → `StatusIconAppearance` → `IconConfigurationV1` →
   `IconPresentationSettings` → `IconPresentationViewModel` → `IconSceneState` + 需求 →
   `StatusIconRenderer` → `NSImage`。菜单栏由 `StatusBarController` 用、
   Dock 由 `AppIconController` 用**同一个 scene**。
2. **场景映射是纯函数**：`IconPresentationMapper.scene(inputs:configuration:now:)`。
   `StatusIconAppearance` 的 17 个字段就是图标三层的完整投影，这是「实例化」的天然边界。
3. **每实例快照所需输入已存在**：`IconPresentationSettings` 已把
   `configuration`（电池/网络/音量/蓝牙选项）、`menuBarSize`、`iconConfiguration`、
   `runtimeOptions`、`slotBindings`、`hardwareMetricColors`、caps 打包在一起。
4. **菜单栏实例的机器已经现成**：`MenuBarInstancesController` 已为每个实例管独立
   `NSStatusItem`（显示/隐藏、autosave、拖出检测）；`MenuBarInstancesRuntime` 负责渲染；
   `MenuBarInstanceDemandCoordinator` 按 owner 注册硬件指标；右键菜单、激活路由、
   `MenuBarInstanceTransfer` 都在。模型 v2 = lines/elements + 激活；上限 20；
   整体存在 `menuBarInstances.v1` 一个 JSON blob 里，并且**已经在导出目录里整体导出**。
5. **设置界面**：窗口 940×650，侧边栏 196；「应用图标」有 4 个子页；
   「菜单栏实例」页是「列表 200–252 + 编辑器」主从，分组用 `SettingsGroup` /
   `SettingsRow` / `SettingsMetrics`。
6. **采样需求**：主图标用 `IconPresentationDemand`（`requiresHardwareMonitor` +
   `hardwareMetricIDs`）；实例用 `MenuBarInstanceDemandCoordinator`，禁用/删除只释放自己。
   Wi‑Fi、电池、音量、蓝牙等快照本来就全局采样，实例不需要新订阅。
7. **存储真相**：扁平 `@Published` 图标设置是渲染真相；`iconConfigurationV1` 只是投影。
   导出目录已收录 `wifiSymbolScale`、`ringStrokeStyle`、`bottomIndicatorMetric` 等扁平项。
8. **硬约束**：菜单栏与 Dock 必须同源（`.agents/rules/rendering.md`）；菜单栏独有的图标选项
   必须有明确产品决策 + 文档 + 测试；尺寸遵循 `docs/icon-sizing-standard.md`。

## 6. 方案取舍

### 6.1 设置界面布局

| 方案 | 说明 | 取舍 |
| --- | --- | --- |
| A 列表页 + 保留四子页 | 新增「图标实例」子页做增删，四页顶部加实例切换条 | 编辑器保全宽 744；但一个分类里出现两个「实例」页，选中态要跨页记住 |
| **B 单页主从（选中）** | 「应用图标」一页：左列表 + 右四段编辑器 | 一屏说清编辑谁；编辑器变窄约 540（和现有 chip 编辑器同宽）；侧边栏少四个直达入口 |
| C 并入「菜单栏实例」 | 主图标、圆环、文字实例同一条列表，按类型渲染编辑器 | 概念最统一；但主图标要和文字实例混排、导航改动最大 |

选 B。**底层模型仍按 C 的统一方式做**（实例带内容类型），只是设置界面拆成两个过滤视图
（「应用图标」只看圆环，「菜单栏实例」只看文字），避免两套生命周期。

### 6.2 圆弧粒度

「全量复用」入选：每个实例仍可落在电池 / 硬件监控（多槽）/ AirPods 三类圆弧上。
「简化成单指标」被否：会丢掉充电动效、多槽环、AirPods，且以后补回还要再改模型。

### 6.3 主图标的数据归属

不进实例存储，不改现有扁平设置 —— 主图标在列表里是一条**合成行**，
编辑时直接读写现有扁平设置。这样零迁移，Dock/面板/导入导出全部不受影响。
「把主图标迁进实例 blob」被否：迁移面太大，收益只是模型更整齐。

### 6.4 编辑器实现

旧页面全部依赖具体的 `SettingsStore`，无法直接编辑实例。做法是抽一个
`IconEditorContext`，三页（圆弧/中间/底部）改成依赖 context，两个实现：
主图标转发 store，实例读写实例配置。另写一套实例专用页面被否（双份 UI，必然漂移）。

## 7. 数据模型

### 7.1 `IconLayerFields`（新增）

实例级三层配置，`Codable, Equatable, Sendable`，`classic` 默认值与今天完全一致。

| 层 | 字段 | 对应现有设置 |
| --- | --- | --- |
| 圆弧 | `outerRingContent` | `outerRingContent` |
| 圆弧 | AirPods 行为与三色 | `airPodsRingUsesDualRing` / `showsAirPodsTopSymbolInRing` / `airPodsRingFallback` / `airPodsLeftArcColor` / `airPodsRightArcColor` / `airPodsSingleArcColor` |
| 圆弧 | `hardwareRingConfiguration`（槽位、环样式、环颜色） | `hardwareRingConfiguration` |
| 电池弧 | 四个顶部标识、缺口进度、是否用状态色、临界/满阈值、状态色、单色充电 | `batteryOnBatteryMarker` … `monochromeChargingRing` |
| 中间 | 中心内容源与相关开关 | `connectionCenterSource`、`showsWiFiIconFor*`、`prioritizesNetworkErrors`、`bluetoothAudioIconChoice`、`inputSourceMarkerStyle` |
| 底部 | 来源、指标、三种来源各自的样式、音量显示样式 | `bottomIndicatorSource`、`bottomIndicatorMetric`、`wifiBottomIndicatorStyle`、`batteryBottomIndicatorStyle`、`metricBottomIndicatorStyle`、`volumeDisplayStyle`、`bluetoothVolumeColor` |

**留在全局（不实例化）**：`iconSize`、`ringStrokeStyle`（共用描边缩放）、
`batterySymbolScale` / `wifiSymbolScale`（共用中心字号缩放）、`hardwareMonitorMetricColors`、
下载/上传 cap、`iconSlotBindings` 与本地图标插件、菜单栏/Dock 充电效果开关、
Dock 背景与显示面开关、`bluetoothDeviceOrder`、`testsChargingEffect`。

理由是 `docs/icon-sizing-standard.md` 要求所有图标共用一套尺寸与描边缩放，
而插件绑定与设备身份属于「数据来源」而不是「这一层的显示」。

其中 `testsChargingEffect` 对实例只是透传字段值：实例不使用测试充电合成态，
该合成态只作用于主图标（菜单栏与 Dock 共用 `menuBarTestScene`），实例不读也不生成它；实例的真实充电动效仍由渲染面
通过 `IconSceneState.withChargingEffectEnabled(_:)` 决定。

### 7.2 实例内容类型（schema v3）

```swift
enum MenuBarInstanceContent: Equatable, Sendable {
    case lines(MenuBarLineContent)   // 今天的 lines/elements
    case ring(IconLayerFields)
}
```

- `MenuBarInstance` 增加 `content`，`layoutMode/top/bottom/leadingIcon` 收进 `.lines` 载荷。
- 解码：v2 无 `content` → `.lines`（现有数据零迁移）；写回时 `schemaVersion = 3`。
- `validated()` 增加 ring 分支：`hasVisibleContent` = 三层至少一层非空；
  其余数值 clamp 不变。
- 上限仍 20；默认名「圆环 1/2/…」，可改名。
- 删除时继续调 `MenuBarInstanceAutosaveCleaner`。

### 7.3 主图标行

列表模型是 `[.mainIcon] + instances.filter { $0.content.isRing }`。
主图标行不持久化，固定 id；编辑写现有扁平设置；不可删、不可禁用（可见性仍由
现有「显示在菜单栏」控制）；带 Dock 标记。

## 8. 渲染与运行时

1. **每实例快照**：`IconLayerFields` + 全局外观字段 → `StatusIconAppearance`
   → 现有 `SettingsStore.iconConfiguration(from:appearance:inputSourceMarkerStyle:)`
   （抽成静态/纯函数）→ `IconPresentationSettings`。
2. **场景构建**：把 `IconPresentationViewModel` 里的纯计算部分抽成
   `IconSceneBuilder`（快照 + 状态 + 配置 → scene + 需求），主图标与实例共用。
   实例运行时只订阅一份合并发布者，谁变了只重算谁。
3. **渲染**：`StatusIconRenderer` 原样复用；宽度取自渲染结果；
   缓存键 = 实例 id + scene + 尺寸 + 主题；只在 scene / 主题 / 尺寸变化时重绘。
4. **状态项生命周期**：泛化 `MenuBarInstancesController` 的渲染注入，
   由 runtime 按 `content` 选择「文字渲染器」或「圆环渲染器」，
   不再写第二套 controller。
5. **采样需求**：`MenuBarInstanceDemandCoordinator` 支持 ring 内容 ——
   从 `IconLayerFields` 推导 `HardwareMetricID`（硬件环槽、顶部/底部指标）。
   运行时把所有可显示实例的指标合并到一个 `menuBarCenter` owner（不是每实例
   一个 owner）；禁用/删除后并集缩小，最后一个需求消失即释放采样；无新增轮询。
6. **Dock**：完全不读实例。主图标仍是 Dock 场景源。
7. **充电动效**（「全量保留」的一部分）：实例与主图标共用现有的充电动画时钟 ——
   不新建时钟、不新建逐帧循环。只有「圆弧是电池 + 正在充电 + 状态项可见」的实例
   把自己的 overlay layer 挂到同一个 `ChargingEffectClock` 上；不需要的实例
   立刻摘掉，全部摘掉后时钟停止（owner + stop path 明确）。静态重绘仍走现有
   UI refresh interval。
   性能门：按 `.agents/rules/performance.md` 用现有菜单栏充电 CPU 脚本实测；
   若同时充电的实例 ≥2，降级路径是「只有主图标播动效，实例全部画静态帧」，
   并写进文档作为菜单栏实例的限制；实测数字与上限见 §12.1。
   **实施备注（T6，2026-12-08）**：按裁定 R10 落地，不新增状态项子层动画 ——
   runtime 只向共享 `ChargingEffectClock` 申请一个 consumer token，相位帧沿用
   `RingIconInstanceRenderer.render(scene:size:scale:appearance:phase:)` 重画，
   `phase` 进指纹缓存键，每帧只重算「圆弧是电池 + 正在充电 + 状态项可见」的实例。

   **菜单栏/Dock parity（T6 修复轮）**：实例 scene 和主图标一样在渲染时套
   `.withChargingEffectEnabled(showsMenuBarChargingEffect)`，所以「菜单栏效果关、
   Dock 效果开」时实例也不画效果、不申请时钟；开关变化当拍 `renderAll()`，
   不受 trailing 节流。Reduce Motion 走 `ChargingEffectMotionMonitor` 的通知，
   收到即重判 claim 并 `renderAll()`，不等 1–5 s 的数据帧。
   **相位帧成本（T6 修复轮）**：ring scene 与相位无关，按「数据帧 + 数据 key
   （实例配置 + live inputs + 设置版本）」缓存；相位帧只复用缓存重画 composite，
   不重建 scene。`ringSceneBuilds` 是可观测计数，测试断言 3 个相位帧不增加它。
   **降级判据**：`maxAnimatedInstances` 默认 1 —— 主图标不计入；可见充电 ring
   实例 ≤1 时实例跟着主图标播动效，≥2 时全部实例画静态帧、不申请时钟
   （主图标不受影响）；配置为 0 等价于「实例永不播动效」。
   **T12 实测（T6 不伪造数字）**：最终树上跑 `bash scripts/verify-local.sh full`，
   并用 `bash scripts/measure-menu-bar-charging-cpu.sh on|off <prefix>` 采
   「单实例充电」与「两实例充电（降级）」两组 CPU；实测数字与明确上限见 §12.1
   （mean CPU ≤ 2.0%，双实例实测 1.09% / 0.92%）。超上限就调
   `maxAnimatedInstances` 默认值并同步本表与报告。

   **已知限制（T6 修复轮）**：
   - 实例与主图标共用「菜单栏充电效果」这一个开关（菜单栏独有决策）；Dock 效果开、
     菜单栏效果关时实例同样不画效果，以主图标为准。
   - Reduce Motion 只靠系统通知即时生效，没有轮询兜底：通知丢失时最迟在下一个
     数据帧（1–5 s）恢复正确状态。
   - 相位帧省的是 scene 构建，整张 composite 仍按 20 Hz 栅格化；≥2 个充电实例
     走降级静态帧，真实成本由 T12 实测确认。

   T12 复核脚本：`bash scripts/test.sh 'RingIconInstancesRuntimeTests'` 应为 34 条
   通过，且 `MenuBarInstancesRuntime.swift` 中 `ChargingEffectClock(` 的构造次数为 0
   （时钟只作为注入参数出现）。
8. **激活/交互**：圆环实例与文字实例共用 `clickAction` / `hoverAction` /
   `rightClick` 字段和默认值，但**当前交互段只接点击**。悬浮在运行时实际按
   `clickAction` 解析（`MenuBarInstancesRuntime` 不读 `hoverAction`），右键菜单
   也由运行时固定拼装，`rightClick` 字段未接运行时。这是既有能力边界，不是圆环
   实例引入的；补齐需要先接运行时字段，再在共享交互组加行。

### 8.1 实现备注（T12 收尾复核，2026-12-08）

- **动效预算 `maxAnimatedInstances` 默认 1**：预算只数「已启用 + 可见 + 圆弧正在
  显示充电效果」的圆环实例，主图标不占名额，也不受这个闸门影响。默认值下只有
  1 个充电圆环实例播相位帧；同时有 2 个及以上时，`animatedChargingInstanceIDs`
  返回空集，实例全部停在静态帧，动效只留给主图标。这是降级路径，不是隐藏开关；
  运行时参数可注入（测试里用 0 或 2 验证），没有新增时钟或逐帧循环。
- **合成位图不随系统重染**：圆环实例是单张自着色合成图（`regions: .all`），不是
  主图标那套「模板底图 + 彩色 overlay」。标签墨色在栅格化时按状态按钮的
  `effectiveAppearance` 烧进位图，深浅外观变化由 KVO 观察重画；代价是 AppKit 对
  模板图的 Space/选中强调重染，以及系统强调色着色，都作用不到已经烧好的标签墨色。
  彩色圆弧、中心与底部本来就不该被重染。完全没有彩色区域的场景仍会被
  `menuBarTemplateAdjusted` 标记为模板，交给系统正常着色；这条限制只针对混合
  彩色位图。
- **首帧墨色与模板墨的差异**：状态项刚创建时按钮可能还没进入菜单栏窗口，
  `button.effectiveAppearance` 可能短暂取到 App 外观；首帧标签墨色因此可能与
  系统随后给的模板墨不同。外观 KVO 会再画一次，差异是短暂的，不是持续错误。
  主图标用模板层没有这个问题。
- **交互段只接点击**：见上面第 8 条。圆环实例的交互段只暴露 `clickAction`；
  运行时悬浮按 `clickAction` 解析，`rightClick` 字段未接运行时。这是既有边界，
  T11 没有把它包装成「已支持」。

## 9. 设置界面（B 布局细化）

- **侧边栏**：「图标与菜单栏」里的「应用图标」由 4 个子页收成 1 页（标题不变）；
  「菜单栏实例」页保留，两类实例互不混排。
- **页面结构**：顶部固定预览条（模拟菜单栏，画出主图标 + 所有圆环实例，选中项高亮）；
  下方 `HStack`：实例列表（200–252，随宽度 34%）＋ 编辑器。
- **列表行**：32pt 缩略图、名称、一行摘要（圆弧内容 / 已禁用）、启用开关、
  右键菜单（重命名 / 复制 / 删除）。主图标行固定第一、无开关、带 Dock 标记。
- **编辑器**：分段控件 —— 主图标 4 段（外观 / 圆弧 / 中间图标 / 底部），
  实例 4 段（圆弧 / 中间图标 / 底部 / 交互）。「外观」段只在主图标出现，
  内容沿用今天的引导 / 放置 / 尺寸 / Dock 分组；「交互」段复用现有文字实例的
  交互分组，**当前只提供点击**（悬浮与右键的运行时限制见 §8 第 8 条，属既有边界）。
- **全局控件在实例编辑器里不出现**：顶部标识大小、中间图标大小、描边缩放、
  充电效果开关与测试按钮都是全局的，今天长在层页面里。实例编辑器隐藏这些行，
  并在分段控件下方放一行常驻说明「尺寸、描边、充电效果、指标颜色和插件来源对
  所有图标共用，请到『主图标』修改」，避免出现「看着只改了这个，其实改了全部」
  的控件。
- **插件来源只读归属主图标**：三个槽位的 `LocalIconPluginSlotPicker` 都写全局
  `iconSlotBindings`，本地 JSON 插件目录管理写全局目录；实例编辑器隐藏这两类行
  （`showsSharedAppearanceControls == false`）。实例场景本身仍按全局绑定渲染，
  所以外部插件来源确实是「所有图标共用」，只是在实例页不能改。
- **添加**：列表底部「＋ 添加图标实例」，插入后自动选中；满 20 时按钮禁用并提示。
- **删除**：沿用现有实例删除交互；删完选中相邻项。
- **预览**：现有 `StatusIconPreviewCard` 扩成多条图标；选中项描边高亮；
  禁用实例淡出。
- **空/满状态**：没有实例时列表只有主图标 + 添加入口；达到上限有说明。
- **深链接**：设置窗口从菜单栏实例入口进来的路由保留；
  「应用图标」四个子页的深链接移除（`SettingsSubtopic`、`SettingsNavigationModel`、
  `SettingsWindowController` 与相关测试同步改）。
- **文案**：新增页面副标题、添加按钮、空态、删除确认、Dock 标记、
  外观共享说明、上限提示、摘要模板等约 12 条，中英同步。

**2026-12-09 调整（对齐「菜单栏布局」页）**：预览条从「整页顶部」移到编辑器列顶部（与菜单栏实例页
同一形态）；列表计数改成 `n / 20`；列表底部增加「导入图标实例…」「导出全部图标实例…」，
文档格式沿用 `MenuBarInstanceTransfer`（`.statustrio-instances.json`），导出只含圆环实例、
导入时忽略文字实例并按共享 20 上限追加、选中第一个导入项。
主图标行改为渲染真实图标缩略图，并带一个「复制为新实例」菜单。
图标列表改用与菜单栏实例页相同的系统 `List`（行内边距、分隔线与选中色由系统提供），
不再手写高亮；两页的列表因此共用同一套外观。

**2026-12-09 调整（外观下放到实例 + 程序坞独立页）**：
- 「外观」从主图标专属改成**每个图标独立**：尺寸、外环描边、顶部标识字号、中间图标字号
  四项进入 `IconLayerFields`（可选字段；`nil` 表示沿用主图标当前值，兼容旧数据）。
  圆弧页与中间页里的两处字号行随之移入外观段，两种编辑器共用一个外观分组。
- 「图标与菜单栏」新增 **「程序坞」** 页：显示位置（菜单栏 / 程序坞 / 两处）、
  退出提示与 Dock 背景。Dock 仍然只有一个图标，因此这些设置只作用于主图标。
- 侧边栏顺序：应用图标 → 程序坞 → 菜单栏布局。
- 实例编辑器顶部有「名称」卡片（标签图标 + 圆角输入框，与「菜单栏布局」页一致），回车或失焦提交；交互段在点击之外增加**右键点击**：
  可选「与主图标一致」或任一快捷动作，运行时按实例解析并执行；
  不能执行时回退到实例菜单，绝不静默无响应。悬浮仍解析 `clickAction`，本次未改。
- 「显示位置」由三项扩为四项：菜单栏 / 程序坞 / **仅程序坞** / 两处。
  仅程序坞 = 主图标只在 Dock，且菜单栏上的所有自定义实例（圆环与文字）一并隐藏
  （不删除、不丢位置），同时释放它们的采样与充电动效；切换回其它选项即恢复。
  原来的「程序坞」仍保留「主图标隐藏、实例照常显示」，两种语义明确区分。

**2026-12-10 结构收敛与性能（review 后）**：
- 删除未被运行时使用的 `MenuBarInstanceRightClickMenu`（只被自家测试引用）。
- 两页的导入导出抽到 `MenuBarInstanceTransferService`（面板、宽容解码、错误提示一处）。
- 外观四项收成 `IconAppearanceFields?`，编辑器与场景共用一份兜底解析。
- 蓝牙/AirPods 的后台需求改由 `IconContentDependencyResolver` 逐实例推导，不再手写近似条件。
- 场景失效范围收窄：只订阅 `iconPresentationPublisher`，面板/快捷键等设置写入不再让 N 个实例重建场景；
  图标设置变化走合并重绘立即生效。
- 「仅程序坞」隐藏时采样需求只释放一次，不再每次重绘重复处理。
- 语义目录的 `uiPath` 统一到「应用图标 / 程序坞」，并重新生成了设置 schema 产物。
- 拆分：运行时拆出 `MenuBarInstancesSceneCache`（场景/失效/阈值追踪）与
  `MenuBarInstanceContextMenuController`（右键菜单与动作）；设置页把分段枚举与上下文工厂
  移到 `IconInstancesEditorSupport`。两块页面文件仍偏大，但职责已单一（条目生命周期、
  页面布局），不再混着缓存与菜单实现。

## 10. 编辑器抽象

- `IconEditorContext`：以与现有设置同名的属性暴露三层字段（get/set），
  外加少量方法（`setHardwareColor`、阈值换算等）。
- 实现一：`StoreIconEditorContext` 转发 `SettingsStore`（主图标）。
- 实现二：`InstanceIconEditorContext` 读写 `IconLayerFields`，改动即时写回
  `menuBarInstances` 并发布（沿用现有实例编辑的写回策略）。
- 改造面：`AppIconRingView`、`MiddleIconSettingsGroup`、`AppIconBottomIndicatorView`
  及其子视图（约 2000 行）从 `store` 改为 `context`；外观页与预览仍用 store。
- 只有主图标才有的控件（外观、Dock、插件绑定）不进 context；
  全局外观控件（顶部标识大小、中间图标大小、描边缩放、充电效果开关）也不进
  context —— 实例编辑器直接不渲染这几行。

## 11. 导出导入、语义目录、开发 profile、文档

- **导出**：实例自动随 `menuBarInstances` blob 导出；主图标扁平设置保持现状。
  新增「ring 内容」的导入校验（坏数据按 `.lines` 外的默认值丢弃并记录警告）。
- **导出结论（T12，2026-12-08）**：`SettingsPreferenceCatalog` 不需要新增条目——
  实例（含 ring 的三层字段）已经在现有 `menuBarInstances` 条目的 JSON blob 里，
  导入时随该条目解码并走 `MenuBarInstancesConfiguration.validated()` 的边界检查；
  主图标的扁平设置、目录条目与顺序都不变。往返测试
  `MenuBarInstancesTransferTests.testRingInstanceRoundTripKeepsFieldsAndRenders`
  同时断言三层字段与硬件环配置相等、导入后还能生成带外环/中间/底部的场景与位图、
  主图标 `outerRingContent` / `bottomIndicatorSource` 不变。
- **语义目录：裁定不纳入**。菜单栏实例（文字与圆环）都不进
  `SettingsSemanticCatalog` —— 既有文字实例今天也不在，它是集合型 blob 而不是
  单值设置；一个分类里只有圆环进、文字不进会更不一致；开发 profile 也不提供
  逐实例开关。
- **开发 profile**：该页不进语义目录，dev profile 没有实例级开关（也没有可写的
  图标实例 feature，写进去会被判为 `unknownFeature`）；验收请手动开启页面。
- **文档**：本设计、`docs/settings/settings-inventory.md`、
  `docs/api/icon-presentation.md` 增补「每实例场景」说明；尺寸标准不变。

## 12. 测试与验证

- 模型：v2→v3 迁移、ring 载荷编解码、`validated()` 边界、上限 20。
- 等价性（关键）：同一组字段分别走「主图标扁平设置」和「实例配置」，
  生成的 `IconSceneState` 必须完全相同 —— 证明「全量复用」没走样。
- 运行时：多状态项创建/隐藏/删除、拖出检测、禁用即释放采样、
  只重绘变化实例、Dock 不受实例影响。Dock 的显式测试命名为
  `testRingInstanceLifecycleLeavesTheDockSourceUntouched`：加/删/禁用实例后，
  主图标 `StatusIconAppearance` 与 Dock 渲染输入（`DockIconRenderKey` 的
  scene/背景/像素长度）保持不变。
- 充电动效：多实例共用同一个时钟；不需要的实例不挂 overlay；
  全部释放后时钟停止（注入时钟断言 start/stop）；降级路径可切换。
- 编辑器：context 两种实现写入互不串值；实例改动不碰全局设置。
- 视图：主图标 4 段（外观/圆弧/中间/底部）与实例 4 段（圆弧/中间/底部/交互）
  切换、列表增删选中、空态/满态、深链接。
- 回归：`Issue30WiFiAlignmentTests`、`IconSurfaceIntegrationTests`、
  菜单栏/Dock 一致性、`SettingsViewTests`、`SettingsTransfer*`、
  `SettingsPreferenceCatalogTests`。
- 验证档位：改动到状态 schema 与渲染，交付前跑 `full`；迭代期用
  `bash scripts/test.sh 'IconInstance*|MenuBarInstance*|SettingsViewTests'` 聚焦。

### 12.1 充电 CPU 实测与上限（T12，2026-12-08）

测量对象是 `verify-local full` 产出的 `dist/StatusTrio.app`（Release、
非 Universal、dev bundle ID），用 `scripts/measure-menu-bar-charging-cpu.sh`
采样 60 s（settle 15 s）；单/双实例通过临时 fixture 写入，测量条件与限制见
`task-12-report.md` §6。

| 配置 | mean CPU（两次） | median | peak |
| --- | --- | --- | --- |
| 单实例，菜单栏动效开 | 0.58% / 0.69% | 0.40% / 0.40% | 1.40% / 4.90% |
| 双实例，菜单栏动效开 | 1.09% / 0.92% | 1.10% / 0.50% | 5.40% / 5.40% |
| 双实例，菜单栏动效关（静态） | 0.04% | 0.00% | 1.00% |

- **明确上限：菜单栏圆环实例在 1–2 个实例的充电场景下，mean CPU 必须
  ≤ 2.0%。** 超过即视为超出本期预算，须先降级（停实例动效/调
  `maxAnimatedInstances`）再交付。
- 实测均在限内；静态实例几乎不耗 CPU（0.04%），成本主要来自菜单栏合成与
  主图标 20 Hz 相位重绘。
- 降级口径：同时充电的实例 **≥2 时全部画静态帧**，只有主图标播动效
  （默认 `maxAnimatedInstances = 1`），不是「最多一个实例动」。
- **3–5 个实例未实测**；本上限只覆盖已测的 1–2 实例配置，更多实例需重新测量
  后再定。

## 13. 风险与回滚

| 风险 | 应对 |
| --- | --- |
| 三页编辑器改造（约 2000 行）引入绑定串值 | context 两种实现同一份测试；先落地 context 再改页面 |
| 540pt 编辑器宽度让圆弧页拥挤 | 只做必要的换行/紧凑化，不重排信息层级；先在窄宽下截图验收 |
| N 个状态项重绘开销 | 场景级缓存 + 只重绘变化实例 + 上限 20（文档建议 3–5） |
| 充电中多个实例同时播动效的 CPU 成本 | 共用现有 `ChargingEffectClock`（不新建循环）+ 实测门；超标则只主图标播、实例静态帧 |
| 导航重构破坏深链接/测试 | `SettingsSubtopic` 收敛与路由改动同批完成，补视图测试 |
| 实例 JSON 结构变化影响导入 | v2 解码兜底 + 坏数据丢弃告警 + 导出/导入往返测试 |

回滚：功能整体在「应用图标」页与实例内容类型后面，删除实例即隐藏；
最坏情况回退到「只有主图标」，不牵动主图标存储。

## 14. 分期

1. **模型与迁移**：`IconLayerFields`、`MenuBarInstanceContent`、v3 编解码、校验与单测。
2. **渲染与运行时**：`IconSceneBuilder`、多状态项渲染、缓存、需求协调与单测。
3. **设置界面**：侧边栏收敛、列表 + 三段/四段编辑器、context 抽象与页面改造、视图测试。
4. **收尾**：预览条、文案、导出导入、语义目录裁定、文档、`full` 验证与人工验收。

## 15. 留给实现者的决定

- `IconLayerFields` 字段的最终排列与默认值（以 `StatusIconAppearance` 与现有默认值为准）。
- 缓存淘汰策略与重绘合并的实现细节。
- 列表缩略图的渲染尺寸与取样频率。
- 摘要文案的具体措辞（走本地化 key）。
