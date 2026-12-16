# 图标实例实作计划

> **给执行者**：按任务顺序做，每个任务的红/绿/提交都跑完再进下一个。
> 步骤用 `- [ ]` 跟踪。测试只写「名字 + 断言」，实现只写「签名 + 要点」。

**目标**：菜单栏上除主图标外，可以再放 N 个圆环图标；每个圆环实例独立配置
圆弧、中间图标、底部显示；主图标不改存储、不改 Dock，升级零迁移。

**架构**：现有管线「扁平设置 → `StatusIconAppearance` → `IconConfigurationV1` →
`IconPresentationSettings` → scene + 需求 → `StatusIconRenderer` → 图片」全部复用。
新增三件事：实例级的 `IconLayerFields`（三层配置值类型）、每实例的输入装配
（`IconInstanceSceneBuilder`）、让三层编辑页既能写 store 也能写实例的上下文
（`IconEditorContext`）。圆环实例作为 `MenuBarInstance` 的第二种内容类型，
与文字实例共用状态项生命周期、显示/隐藏、拖出检测、激活与采样协调。

**技术栈**：Swift 6 / AppKit + SwiftUI，macOS 13+；XCTest；
唯一测试入口 `bash scripts/test.sh '<filter>'`。

**设计依据**：`docs/superpowers/specs/2026-12-08-icon-instances-design.md`。

---

## 全局约束

1. macOS 13 起步；主图标仍是菜单栏与 Dock 的**唯一同源**场景（`.agents/rules/rendering.md`）。
2. 圆环实例是**菜单栏独有**的产品决策：必须在设计稿/文档写清，并有测试证明 Dock 不受影响。
3. 图标尺寸、描边缩放、中心字号缩放遵循 `docs/icon-sizing-standard.md`，实例**共用**一份。
4. 不新增轮询、不新增动画时钟、不新增常驻缓存清理；任何后台工作要有 owner 和停止路径。
5. 设置项变动要判断是否进 `SettingsPreferenceCatalog`（导出/导入白名单）；
   实例随 `menuBarInstances` blob 走，主图标扁平设置不变。
6. 交付前 `bash scripts/verify-local.sh full`；迭代期只跑聚焦过滤。
7. 需要真窗口的测试走 `VisibleUITestCase` 边界，默认跳过，不要为跑绿而打开。

## 审查重点

**1. 共用的充电动效时钟不会泄漏**
失败表现：移除/禁用充电实例后时钟还在跑，或第二个实例把主图标动画带卡。
测试：同一时钟只 `start` 一次；两个实例共享；禁用/删除后 `stop`；
`accessibilityReduceMotion` 时不申请。归属：任务 6。

**2. 实例字段与主图标投影一致**
失败表现：同一组配置在实例上渲染出不同的层（比如底部换成了 Wi-Fi 但样式还是音量）。
测试：`classic` 字段生成的 scene 与主图标完全相等；逐层改字段只影响该层。
归属：任务 3。

**3. 菜单栏宽度与位置不抖**
失败表现：数值位数变化或设备切换时图标横向跳动；隐藏一个实例导致其它实例重排。
测试：固定输入下宽度稳定；禁用/隐藏一个实例不影响其它实例的图与宽度。
归属：任务 4、5。

**4. 采样不泄漏**
失败表现：禁用或拖出的实例仍注册硬件指标采样，或删除后 owner 未释放。
测试：`metricSet` 为并集；禁用即 `unregister`；删除后 owner 消失；拖出只隐藏不释放。
归属：任务 5。

**5. 编辑器不串值**
失败表现：在实例 A 改圆弧，切到实例 B 或主图标后值跑到别处。
测试：两种上下文写入互不干扰；实例写回只改自己的 blob；主图标路径行为不变。
归属：任务 7、8。

**6. 旧数据与坏数据**
失败表现：老用户升级后实例消失/变文字实例；导入坏 JSON 崩溃。
测试：v2 JSON 解码为 `.lines`；ring 空配置被禁用；导出导入往返。归属：任务 2、12。

---

## Task 1：`IconLayerFields` 模型

**文件：**
- 新建 `Sources/StatusTrioCore/MenuBar/IconLayerFields.swift`
- 新建 `Tests/StatusTrioCoreTests/IconLayerFieldsTests.swift`

**接口：**
- 产出：
  ```swift
  struct IconLayerFields: Codable, Equatable, Sendable {
      static let classic: Self
      func validated() -> Self
      @MainActor init(settings: SettingsStore)
  }
  ```
- 字段取自 `SettingsStore` 同名属性，**类型照抄**：
  圆弧（`outerRingContent`、`airPodsRingUsesDualRing`、`showsAirPodsTopSymbolInRing`、
  `airPodsRingFallback`、`airPodsLeftArcColor`、`airPodsRightArcColor`、
  `airPodsSingleArcColor`、`hardwareRingConfiguration`）、
  电池弧（四个 marker、`batterySplitGapProgress`、`usesBatteryStatusColors`、
  `batteryCriticalThreshold`、`batteryFullThreshold`、`batteryStatusColors`、
  `monochromeChargingRing`）、
  中间（`connectionCenterSource`、`showsWiFiIconFor*` 四项、`prioritizesNetworkErrors`、
  `bluetoothAudioIconChoice`、`inputSourceMarkerStyle`）、
  底部（`bottomIndicatorSource`、`bottomIndicatorMetric`、`wifiBottomIndicatorStyle`、
  `batteryBottomIndicatorStyle`、`metricBottomIndicatorStyle`、`volumeDisplayStyle`、
  `bluetoothVolumeColor`）。
  不含：`iconSize`、`ringStrokeStyle`、`batterySymbolScale`、`wifiSymbolScale`、
  `hardwareMonitorMetricColors`、cap、`iconSlotBindings`、充电效果开关、Dock 相关。

- [ ] **步骤 1：先写测试** `IconLayerFieldsTests`
  - `testClassicRoundTrips`：`classic` 编解码后相等。
  - `testValidatedClampsThresholds`：临界/满阈值超范围被夹到 `0...100`。
  - `testSnapshotMatchesFreshStore`：`IconLayerFields(settings:)` 等于全新 store 的默认值
    （用 `UserDefaults(suiteName:)` 临时域）。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'IconLayerFieldsTests'`（编译失败即红）。
- [ ] **步骤 3：实现**：`classic` 抄主图标默认值；`init(settings:)` 逐字段读；
  `validated()` 只夹数值、不做业务判断。
- [ ] **步骤 4：跑到通过**：同一条命令，全绿。
- [ ] **步骤 5：提交**：`feat(icon-instances): add per-instance icon layer fields`。

## Task 2：实例内容类型与 schema v3

**文件：**
- 改 `Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift`
- 新建 `Tests/StatusTrioCoreTests/MenuBarInstanceContentTests.swift`
- 被编译错误波及的调用点（渲染器、编辑器、demand 协调器）一起改

**接口：**
- 产出：
  ```swift
  struct MenuBarLineContent: Equatable, Sendable {
      var layoutMode: MenuBarLayoutMode
      var top: MenuBarLine?
      var bottom: MenuBarLine?
      var leadingIcon: MenuBarIconSpec?
      var innerPadding: Double
      var outerMargin: Double
      var minimumWidth: Double?
  }
  enum MenuBarInstanceContent: Equatable, Sendable {
      case lines(MenuBarLineContent)
      case ring(IconLayerFields)
      var isRing: Bool { get }
      var lines: MenuBarLineContent? { get }
      var ring: IconLayerFields? { get }
  }
  ```
- `MenuBarInstance` 增加 `var content: MenuBarInstanceContent`；
  `hasVisibleContent` 按内容分支（ring：三层至少一层可见）。
- 写 `schemaVersion = 3`；解码时缺 `content` → 用旧字段组 `.lines`。
- 消耗：任务 1 的 `IconLayerFields`。

- [ ] **步骤 1：写测试**
  - `testDecodesV2AsLines`：v2 JSON → `.lines`，字段逐一相等。
  - `testRingRoundTrips`：`.ring` 编解码相等，`schemaVersion == 3`。
  - `testEmptyRingIsDisabled`：三层全空的 ring 经 `validated()` 后 `isEnabled == false`。
  - `testDuplicateIDsDropped`：沿用现有行为一条。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'MenuBarInstanceContentTests'`。
- [ ] **步骤 3：实现**：自定义 `init(from:)`；`validated()` 分 ring 分支；
  修所有 `instance.top` / `instance.layoutMode` 的读取为经 `content` 的匹配。
- [ ] **步骤 4：跑到通过**：`bash scripts/test.sh 'MenuBarInstance|MenuBarElementDragTests'`。
- [ ] **步骤 5：提交**：`feat(icon-instances): add ring content type to menu-bar instances`。

## Task 3：每实例输入装配与 scene 等价性

**文件：**
- 新建 `Sources/StatusTrioCore/MenuBar/IconInstanceSceneBuilder.swift`
- 新建 `Tests/StatusTrioCoreTests/IconInstanceSceneBuilderTests.swift`
- 必要时小改 `Sources/StatusTrioCore/Settings/SettingsStore+IconPresentation.swift`

**接口：**
- 产出：
  ```swift
  enum IconInstanceSceneBuilder {
      @MainActor static func appearance(fields: IconLayerFields, store: SettingsStore) -> StatusIconAppearance
      @MainActor static func presentationSettings(
          fields: IconLayerFields, store: SettingsStore
      ) -> IconPresentationSettings
      @MainActor static func resolutionInputs(
          fields: IconLayerFields, store: SettingsStore,
          environment: IconInstanceSceneEnvironment, tracker: HardwareRingStatusTracker,
          now: Date
      ) -> IconResolutionInputs
      /// 单帧预览：内部新建 tracker，硬件阈值不会升级，运行时不得使用。
      @MainActor static func previewScene(fields: IconLayerFields, store: SettingsStore, now: Date) -> IconSceneState
      /// 生产入口：调用方跨帧持有 tracker；testsChargingEffect 取 store 字段值，
      /// 是否绘制充电动效由渲染面在运行时调用 withChargingEffectEnabled 决定。
      @MainActor static func scene(
          fields: IconLayerFields, store: SettingsStore, now: Date,
          tracker: HardwareRingStatusTracker
      ) -> IconSceneState
      /// 测试/可注入入口（环境也显式传入）。
      @MainActor static func scene(
          fields: IconLayerFields, store: SettingsStore, now: Date,
          environment: IconInstanceSceneEnvironment, tracker: HardwareRingStatusTracker
      ) -> IconSceneState
  }
  ```
  **T3 实际接口（T12 校正）**：计划稿只列了四个方法；实现多了
  `previewScene`/`previewResolutionInputs`，且 `resolutionInputs` 与 `scene` 必须显式
  传入 `environment` + `tracker` + `now`（tracker 要跨帧持有，单帧预览不够）。
  `scene` 内部走与主图标相同的
  `IconCompositionResolver.resolve(inputs:configuration:now:bindings:registry:)`，
  `now` 是实际参数之一。
- 要点：`appearance` 的 17 个字段里，三层取 `fields`，其余（`iconSize`、
  `hardwareMetricColors`、cap）取 store；`scene` 走
  `IconCompositionResolver.resolve(inputs:configuration:now:bindings:registry:)`，
  与 `AppEnvironment.mapScene` 同一调用。
- `resolutionInputs` 相对 `AppEnvironment` 的覆盖点只有三处：
  `holdsAirPodsBattery = (fields.outerRingContent == .airPodsBattery)`、
  `hardwareRingLevels` 用 `fields.hardwareRingConfiguration` 重算、
  其余（设备地址、设备电池、caps、颜色）沿用全局。
- 消耗：任务 1、任务 2。

- [ ] **步骤 1：写测试**
  - `testClassicParityWithMainIcon`：默认 store + `classic` 的 scene ==
    主图标 `IconPresentationViewModel` 输出的 scene（三表面一致）。
  - `testHardwareRingParity`：圆弧=硬件监控、CPU+内存两个槽，scene 相等且两个弧都在。
  - `testAirPodsRingParity`：圆弧=AirPods，scene 相等。
  - `testLayerIsolation`：只把 `bottomIndicatorSource` 改成 `.wifi`，只有 footer 变。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'IconInstanceSceneBuilderTests'`。
- [ ] **步骤 3：实现**四个静态方法；把 `AppEnvironment` 里可复用的输入装配抽成
  内部函数供两边调用，不复制逻辑。
- [ ] **步骤 4：跑到通过**：同一命令。
- [ ] **步骤 5：提交**：`feat(icon-instances): build icon scenes from instance fields`。

## Task 4：圆环实例渲染器

**文件：**
- 新建 `Sources/StatusTrioCore/MenuBar/RingIconInstanceRenderer.swift`
- 新建 `Tests/StatusTrioCoreTests/RingIconInstanceRendererTests.swift`

**接口：**
- 产出：
  ```swift
  struct RingIconInstanceRender: Equatable {
      let image: NSImage
      let width: CGFloat
  }
  @MainActor enum RingIconInstanceRenderer {
      static func render(
          scene: IconSceneState, size: CGFloat, scale: CGFloat,
          appearance: SystemIconAppearanceTheme, phase: ChargingEffectPhase?
      ) -> RingIconInstanceRender?
  }
  ```
- 实现只调 `StatusIconRenderer.menuBarImage(scene:size:scale:appearance:phase:)`，
  `width = image.size.width`；不改绘制逻辑。
- 消耗：任务 3 的 scene。

- [ ] **步骤 1：写测试**
  - `testRendersNonNil`：合法输入非 nil、宽高 > 0。
  - `testRejectsInvalidSize`：`size <= 0` 或 `scale <= 0` → nil。
  - `testThemeChangesImage`：dark/light 的位图不同。
  - `testPhaseChangesImage`：同一 scene 两个 phase 位图不同。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'RingIconInstanceRendererTests'`。
- [ ] **步骤 3：实现**渲染器。
- [ ] **步骤 4：跑到通过**：同一命令。
- [ ] **步骤 5：提交**：`feat(icon-instances): render ring icon instances`。

## Task 5：运行时接入与采样需求

**文件：**
- 改 `Sources/StatusTrioCore/App/MenuBarInstancesRuntime.swift`
- 改 `Sources/StatusTrioCore/MenuBar/MenuBarInstanceDemandCoordinator.swift`
- 新建 `Tests/StatusTrioCoreTests/RingIconInstancesRuntimeTests.swift`

**接口：**
- 产出：`renderAll()` 内按 `instance.content` 分派：`.lines` 走现有路径；
  `.ring` 走 `IconInstanceSceneBuilder.scene` → `RingIconInstanceRenderer.render`
  → `MenuBarRenderState(image:width:)`。
- `RenderFingerprint` 新增 ring 分支 = `scene` + `size` + `theme` + `phase`。
- `MenuBarInstanceDemandCoordinator.metricSet(for:externalVolumePaths:)` 支持 ring：
  硬件环启用槽位、`bottomIndicatorSource == .metric` 的指标、顶部标识指标；
  映射复用 `MenuBarMetricRegistry.hardwareMetricIDs(for:)`。
- 运行时实际合并到一个 `HardwareMonitorDemandOwner.menuBarCenter` demand，
  不是每实例一个 owner；为此 coordinator 另提供
  `static hardwareMetricSet(for:externalVolumePaths:)`，`metricSet(for:)` 保留并
  委托给它（既有 coordinator 测试不变）。
- 消耗：任务 3、4。

- [ ] **步骤 1：写测试**
  - `testRingInstanceGetsImage`：一个 ring 实例 → item 有图且宽度 > 0。
  - `testDisableOnlyHidesThatInstance`：禁用 A，B 的图与宽度不变。
  - `testDeletePurgesAutosave`：删除调用 `purgeAutosaveState`。
  - `testDemandIsUnionAndReleased`：`metricSet` 为并集；禁用后该 owner 被 unregister。
  - `testUnchangedInstanceNotRerendered`：同输入二次 `renderAll` 不重绘。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'RingIconInstancesRuntimeTests'`。
- [ ] **步骤 3：实现**分派、指纹、指标映射。**T3 实际接口**：
  生产用 `IconInstanceSceneBuilder.scene(fields:store:now:tracker:)`，
  每个实例跨帧持有一个 `HardwareRingStatusTracker`（否则阈值永远 normal）；
  `previewScene` 只用于单帧预览，运行时不得调用。
- [ ] **步骤 4：跑到通过**：`bash scripts/test.sh 'RingIconInstancesRuntimeTests|MenuBarInstances'`。
- [ ] **步骤 5：提交**：`feat(icon-instances): run ring instances in the menu bar`。

## Task 6：充电动效

**文件：**
- 改 `Sources/StatusTrioCore/App/MenuBarInstancesRuntime.swift`
- 扩展 `Tests/StatusTrioCoreTests/RingIconInstancesRuntimeTests.swift`

**接口：**
- 复用共享 `ChargingEffectClock`（不新建时钟）。需要时申请 consumer token，
  条件消失或实例删除即释放；`accessibilityReduceMotion` 时不申请，画静态帧。
- 每帧只重算「正在充电且可见」的 ring 实例，缓存键含 `phase`。
- 注意：`testsChargingEffect` 只是透传字段值，实例不生成测试充电合成态（该合成态只在主图标/Dock 生效），
  实例动效由渲染面按 `showsMenuBarChargingEffect` 经 `withChargingEffectEnabled` 决定，再靠渲染时的 `phase` 播放。

- [ ] **步骤 1：写测试**（注入时钟）
  - `testClockStartsOnceForTwoChargingInstances`
  - `testClockStopsWhenLastChargingInstanceRemoved`
  - `testReduceMotionSkipsClock`
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'RingIconInstancesRuntimeTests'`。
- [ ] **步骤 3：实现**时钟申请/释放与按 phase 重绘。
- [ ] **步骤 4：跑到通过**；记录一条实测结果到设计稿备注（后续 T12 用脚本复核）。
- [ ] **步骤 5：提交**：`feat(icon-instances): animate charging effect on ring instances`。

## Task 7：编辑器上下文抽象

**文件：**
- 新建 `Sources/StatusTrioCore/UI/Settings/IconEditorContext.swift`
- 新建 `Tests/StatusTrioCoreTests/IconEditorContextTests.swift`

**接口：**
- 产出：
  ```swift
  @MainActor protocol IconEditorContext: ObservableObject {
      var fields: IconLayerFields { get }
      var showsSharedAppearanceControls: Bool { get }
      // 任务 1 的字段逐个 get/set
  }
  @MainActor final class SettingsIconEditorContext: IconEditorContext { init(store: SettingsStore) }
  @MainActor final class InstanceIconEditorContext: IconEditorContext {
      init(initial: IconLayerFields, onChange: @escaping (IconLayerFields) -> Void)
  }
  ```
- 消耗：任务 1。

- [ ] **步骤 1：写测试**
  - `testStoreContextWritesStore`
  - `testInstanceContextDoesNotTouchStore`
  - `testContextsDoNotShareValues`（交替写两个上下文）
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'IconEditorContextTests'`。
- [ ] **步骤 3：实现**两个上下文；store 实现订阅 `objectWillChange` 转发发布。
- [ ] **步骤 4：跑到通过**。
- [ ] **步骤 5：提交**：`feat(icon-instances): add editor context for icon layers`。

## Task 8：三页改用上下文

**文件：**
- 改 `Sources/StatusTrioCore/UI/Settings/AppIconRingView.swift`
- 改 `Sources/StatusTrioCore/UI/Settings/MiddleIconSettingsGroup.swift`
- 改 `Sources/StatusTrioCore/UI/Settings/AppIconBottomIndicatorView.swift`
- 改它们的子视图与 `AppIconSectionView.swift` 的调用点

**接口：**
- 三个页面签名加 `context: any IconEditorContext`；三层字段读写改走 context
  （属性同名，机改 `store.` → `context.`）；状态快照、预览、外观仍用 store。
- `showsSharedAppearanceControls == false` 时不渲染：顶部标识大小、中间图标大小、
  描边缩放、充电效果开关与测试按钮。
- 消耗：任务 7。

- [ ] **步骤 1：先让现有测试在主图标上下文下保持绿**（行为不变）：
  `bash scripts/test.sh 'SettingsViewTests|AppIconRing'`。
- [ ] **步骤 2：加一条测试**：实例上下文下页面不含全局外观行。
- [ ] **步骤 3：逐页改**，每页改完跑一次聚焦过滤。
- [ ] **步骤 4：全部通过**：`bash scripts/test.sh 'SettingsViewTests|AppIconRing|MiddleIcon'`。
- [ ] **步骤 5：提交**：`refactor(icon-instances): edit icon layers through a context`。

## Task 9：「应用图标」页重构：列表 + 分段编辑器

**文件：**
- 新建 `Sources/StatusTrioCore/UI/Settings/IconInstancesSectionView.swift`
- 新建 `Sources/StatusTrioCore/UI/Settings/IconInstancesListModel.swift`
- 新建 `Sources/StatusTrioCore/UI/Settings/IconInstanceListRow.swift`
- 改 `UI/Settings/AppIconSectionView.swift`（收成单页容器）
- 改 `UI/Settings/SettingsView.swift`、`SettingsSidebarGroup.swift`、
  `SettingsNavigationModel.swift`、`SettingsWindowController.swift`
- 删 `UI/Settings/SettingsSubtopic.swift` 及 39 处引用
- 新建 `Tests/StatusTrioCoreTests/IconInstancesSectionViewTests.swift`

**接口：**
- 页面 = 预览条（任务 10）+ `HStack`（列表 / 编辑器）。
- 列表模型：
  ```swift
  enum IconInstanceRow: Identifiable { case main; case instance(MenuBarInstance) }
  @MainActor final class IconInstancesListModel: ObservableObject {
      var rows: [IconInstanceRow] { get }
      @Published var selection: IconInstanceRow.ID
      func addRingInstance() -> UUID
      func delete(_ id: UUID)
      func rename(_ id: UUID, to: String)
      func setEnabled(_ id: UUID, _ enabled: Bool)
  }
  ```
- 分段：主图标 `[外观, 圆弧, 中间图标, 底部]`；实例 `[圆弧, 中间图标, 底部, 交互]`。
- 写回：实例编辑用 `InstanceIconEditorContext(initial:onChange:)`，
  `onChange` 调 `store.updateMenuBarInstance(_:)`；主图标用 `SettingsIconEditorContext`。
- 列表只显示 `.ring` 实例；「菜单栏实例」页只显示 `.lines`。
- 消耗：任务 2、7、8。

- [ ] **步骤 1：写列表模型测试**：增删选中、20 上限、主图标行不可删、摘要 key。
- [ ] **步骤 2：跑到失败**：`bash scripts/test.sh 'IconInstancesSectionViewTests'`。
- [ ] **步骤 3：实现页面、列表、行、路由与侧边栏收敛**；修旧测试与深链接。
- [ ] **步骤 4：窄宽检查**：窗口拖到最小宽度（940）时，圆弧页仍可读可用；
  只做必要的紧凑化，不重排信息层级。
- [ ] **步骤 5：跑到通过**：
  `bash scripts/test.sh 'IconInstancesSectionViewTests|SettingsViewTests'`。
- [ ] **步骤 6：提交**：`feat(icon-instances): add icon instances settings page`。

## Task 10：多图标预览条

**文件：**
- 改 `Sources/StatusTrioCore/UI/Settings/StatusIconPreviewCard.swift`
- 扩展 `Tests/StatusTrioCoreTests/IconInstancesSectionViewTests.swift`

**接口：**
- 产出：
  ```swift
  struct IconPreviewItem: Identifiable {
      let id: UUID
      let scene: IconSceneState
      let isSelected: Bool
      let isEnabled: Bool
  }
  ```
- 渲染走 `StatusIconRenderer`；选中描边、禁用 0.4 透明；点击缩略图切选中。
- 消耗：任务 3、9。

- [ ] **步骤 1：写测试**：选中高亮、禁用淡出、点击切换联动。
- [ ] **步骤 2：跑到失败**。
- [ ] **步骤 3：实现**。
- [ ] **步骤 4：跑到通过**：`bash scripts/test.sh 'IconInstancesSectionViewTests'`。
- [ ] **步骤 5：提交**：`feat(icon-instances): preview all icon instances`。

## Task 11：交互段

**文件：**
- 改 `Sources/StatusTrioCore/UI/Settings/MenuBarInstanceEditorView.swift`
- 扩展 `Tests/StatusTrioCoreTests/IconInstancesSectionViewTests.swift`

**接口：**
- 把 `spacingAndInteractionGroup` 抽成可复用视图
  `MenuBarInstanceInteractionGroup(instance:onChange:)`，文字实例行为不变。
- 圆环实例的第 4 段复用它。

- [ ] **步骤 1：先跑现有文字实例测试保持绿**。
- [ ] **步骤 2：抽取组件**并加圆环实例渲染测试。
- [ ] **步骤 3：跑到通过**：`bash scripts/test.sh 'MenuBarInstance|IconInstancesSectionViewTests'`。
- [ ] **步骤 4：提交**：`feat(icon-instances): configure ring instance interactions`。

## Task 12：收尾

**文件：**
- `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift`（评估后大概率不改）
- `Sources/StatusTrioCore/Settings/Semantic/SettingsSemanticCatalog.swift`：不涉及（裁定不纳入，见步骤 2）
- `Sources/StatusTrioCore/Resources/*.lproj`（en、zh-Hans 先落，其余 10 种补齐）
- `docs/settings/settings-inventory.md`、`docs/api/icon-presentation.md`
- `Tests/StatusTrioCoreTests/SettingsTransferTests.swift`（或同名文件的扩展）

- [ ] **步骤 1：导出导入**：加一条往返测试（含一个 ring 实例，导入后能渲染）；
  确认主图标扁平设置与目录条目不变，把结论写进设计稿。
- [ ] **步骤 2：语义目录（裁定不纳入）**：不补图标实例 feature 与字段描述——实例是
  集合型配置，开发 profile 也不提供逐实例开关；只更新设置清单文档，写明不纳入及理由。
- [ ] **步骤 3：文案**：约 12 条 key（副标题、添加、空态、删除确认、Dock 标记、
  外观共享说明、上限提示、摘要模板、交互段），en + zh-Hans 先做，
  按本地化回归过滤补齐其余语言。
- [ ] **步骤 4：文档**：`docs/api/icon-presentation.md` 增补「每实例 scene」；
  设计稿补实现备注（时钟降级是否启用、实测数字）。
- [ ] **步骤 5：验证**：
  - `bash scripts/test.sh 'IconInstance|MenuBarInstance|SettingsViewTests|Issue30WiFiAlignmentTests|IconSurfaceIntegrationTests'`
  - `bash scripts/verify-local.sh full`
  - 充电 CPU 用现有脚本实测，记录数字
- [ ] **步骤 6：人工验收**：按 `status-trio-settings` 写 `.dev-profile.json`，
  构建公证开发版（自定义代号），请用户测：主图标不变、Dock 不变、多图标叠放、
  禁用/删除、重启后仍在、导出导入往返。
- [ ] **步骤 7：提交**：`feat(icon-instances): ship multiple ring icons in the menu bar`。

---

## 执行方式

**1. 子代理逐任务执行（推荐）**：每个任务派一个全新子代理，带上本计划路径与任务编号，
它只读该任务需要的文件，做完跑过滤测试并提交；你只负责验收提交与冲突。

**2. 本会话顺序执行**：按任务 1→12 直接做，不做 `/clear` 式隔离，适合想随时插话调整。

---

## 不做的事

- 不做每实例独立外观、Dock 实例、插件实例化、菜单栏内拖拽排序 UI。
- 不改 `StatusIconRenderer` / `StatusIconGeometry` 的绘制逻辑（只复用）。
- 不新增轮询、不新增动画时钟、不新增常驻缓存清理。
