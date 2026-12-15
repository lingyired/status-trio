# 实例详情并排展示 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 菜单栏实例点击详情时可每实例选择「仅详情」或「主面板 + 详情」，字段存在实例上且对旧版本安全。

**Architecture:** `MenuBarInstance` 新增 `detailPresentation` 字段（`.detailOnly` / `.withSummary`）。运行时把布尔的「仅详情」模式扩展成携带展示方式的实例模式：仅详情保持现状；主面板+详情走已有的附加详情窗口（`StatusPanelDetailCoordinator`），实例路径强制并排、几何不允许时安静回退 inline。设置菜单分两组列出两种变体。

**Tech Stack:** Swift 6、SwiftUI + AppKit、Swift Testing/XCTest、SwiftPM。

**Spec:** `docs/superpowers/specs/2026-12-15-instance-detail-presentation-design.md`

## Global Constraints

- 部署目标 macOS 13+；不得引入仅新系统可用的 API。
- 旧版本（v1.12）解码新数据时**实例不能丢**：新字段必须是独立 key，不能改 `InstanceActivation` 枚举形状。
- 仅详情路径行为必须零回归：独占面板、隐藏 summary 与 footer、返回按钮变关闭。
- 新增本地化 key 必须在全部 12 个 `Localizable.strings` 中出现且占位符一致（`LocalizationParityTests` 强制）。
- 不新增全局偏好；`SettingsSemanticCatalog` / dev-profile schema 不变。
- 测试入口统一 `bash scripts/test.sh <filter>`；交付前 `bash scripts/verify-local.sh full`。
- 开发版代号不使用 worktree 名，需按任务命名（见用户规则）。

## Review Focus

- 旧版本读到带新字段的实例：实例仍存在、点击仍按仅详情打开（不是崩溃或丢实例）。
- 全局「详情面板并排展开」关闭时，实例选「主面板 + 电池详情」仍并排。
- 屏幕空间不足时并排回退为 inline 详情，不留空白窗口。
- 实例选「仅详情」时行为与今天完全一致（隐藏 summary、footer、关闭语义）。
- 摘要模块被隐藏时，实例深链接仍能打开详情并保持采样。

---

### Task 1: 模型字段与 Codable

**Files:**
- Modify: `Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift:464`（`InstanceActivation` 之后新增枚举）、`:577`（`MenuBarInstance` 字段与两个 init）、`:744`（`Codable` 扩展）
- Test: `Tests/StatusTrioCoreTests/MenuBarInstanceModelsTests.swift`（若不存在则创建；项目测试名遵循 `MenuBarInstanceActivationTests` 风格，新建 `MenuBarInstanceDetailPresentationTests.swift`）

**Interfaces:**
- Consumes: 无
- Produces:
  - `enum InstanceDetailPresentation: String, Codable, Equatable, Sendable { case detailOnly, withSummary }`
  - `MenuBarInstance.detailPresentation: InstanceDetailPresentation`（默认 `.detailOnly`）
  - 两个 `init`（内容 init 与 schema-v2 文本 init）都带 `detailPresentation: InstanceDetailPresentation = .detailOnly` 参数
  - JSON key `detailPresentation`

- [ ] **Step 1: 写失败测试**

新文件 `Tests/StatusTrioCoreTests/MenuBarInstanceDetailPresentationTests.swift`：

```swift
import XCTest
@testable import StatusTrioCore

final class MenuBarInstanceDetailPresentationTests: XCTestCase {
    func testMissingFieldDecodesToDetailOnly() throws {
        let json = #"{"name":"A","layoutMode":"singleLine","top":{"elements":[]}}"#
        let instance = try JSONDecoder().decode(MenuBarInstance.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(instance.detailPresentation, .detailOnly)
    }

    func testWithSummaryRoundTrips() throws {
        var instance = MenuBarInstance.default()
        instance.detailPresentation = .withSummary
        let data = try JSONEncoder().encode(instance)
        let decoded = try JSONDecoder().decode(MenuBarInstance.self, from: data)
        XCTAssertEqual(decoded.detailPresentation, .withSummary)
    }

    func testLegacyDecoderIgnoresUnknownPresentationKey() throws {
        // 模拟旧版本：只读它认识的 key，未知 key 不报错。
        let json = #"{"name":"A","detailPresentation":"withSummary","layoutMode":"singleLine","top":{"elements":[]}}"#
        let instance = try JSONDecoder().decode(MenuBarInstance.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(instance.detailPresentation, .withSummary)
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `bash scripts/test.sh 'MenuBarInstanceDetailPresentationTests'`
Expected: 编译失败（`InstanceDetailPresentation` 不存在 / `detailPresentation` 无成员）

- [ ] **Step 3: 实现**

在 `MenuBarInstanceModels.swift` 的 `InstanceRightClick` 之后加入枚举（含文档注释说明旧版兼容理由），给 `MenuBarInstance` 加字段与两个 init 参数，在 `Codable` 扩展的 `CodingKeys` 加 `detailPresentation`，解码用 `decodeIfPresent(...) ?? .detailOnly`，编码 `encode(...)`。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash scripts/test.sh 'MenuBarInstanceDetailPresentationTests'`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift Tests/StatusTrioCoreTests/MenuBarInstanceDetailPresentationTests.swift
git commit -m "feat(menubar): add per-instance detail presentation field"
```

---

### Task 2: 持久化合并与导出导入

**Files:**
- Modify: `Sources/StatusTrioCore/MenuBar/MenuBarInstancesPersistence.swift:319-372`（`merge(instance:)`）
- Test: `Tests/StatusTrioCoreTests/MenuBarInstancesStoreTests.swift`、`Tests/StatusTrioCoreTests/MenuBarInstancesTransferTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `MenuBarInstance.detailPresentation`
- Produces: downgrade 合并时新字段永远保留 full 值；`menuBarInstances` 导出 JSON 自动包含该字段。

- [ ] **Step 1: 写失败测试**

在 `MenuBarInstancesStoreTests` 增加（复用现有 `fixedInstance` / `writeInterruptedState` 辅助）：

```swift
func testLegacyEditKeepsPendingDetailPresentation() throws {
    let defaults = scratchDefaults()
    let store = SettingsStore(defaults: defaults)
    let instance = fixedInstance(
        id: "11111111-1111-1111-1111-111111111111",
        name: "Original",
        elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
    )
    store.updateMenuBarInstance(instance)
    let savedState = try storedState(in: defaults)

    var pending = instance
    pending.detailPresentation = .withSummary
    try writeInterruptedState(
        configuration: MenuBarInstancesConfiguration(instances: [pending]),
        previous: savedState.previousLegacyProjection,
        to: defaults
    )

    var legacy = instance
    legacy.name = "Legacy rename"
    try writeFlatLegacy([legacy], to: defaults)

    let reloaded = SettingsStore(defaults: defaults)
    let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
    XCTAssertEqual(merged.name, "Legacy rename")
    XCTAssertEqual(merged.detailPresentation, .withSummary)
}
```

在 `MenuBarInstancesTransferTests` 的既有 round-trip 测试中给一个实例设 `.withSummary`，并断言导入后保持。

- [ ] **Step 2: 运行确认失败**

Run: `bash scripts/test.sh 'MenuBarInstancesStoreTests|MenuBarInstancesTransferTests'`
Expected: `testLegacyEditKeepsPendingDetailPresentation` FAIL（合并用 `mergedValue` 时旧值 `.detailOnly` 覆盖 pending）

- [ ] **Step 3: 实现**

在 `merge(instance:)` 中对 `detailPresentation` 直接保留 `full` 值（旧版本没有该字段，交集里不存在），并加一行注释说明。不把它放进 `mergedValue`。

- [ ] **Step 4: 运行确认通过**

Run: `bash scripts/test.sh 'MenuBarInstancesStoreTests|MenuBarInstancesTransferTests'`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/StatusTrioCore/MenuBar/MenuBarInstancesPersistence.swift Tests/StatusTrioCoreTests/MenuBarInstancesStoreTests.swift Tests/StatusTrioCoreTests/MenuBarInstancesTransferTests.swift
git commit -m "feat(menubar): keep detail presentation across downgrade merge and transfer"
```

---

### Task 3: 运行时实例面板模式

**Files:**
- Modify: `Sources/StatusTrioCore/Presentation/Panel/StatusPanelViewModel.swift:141`（`isInstanceDetailOnly`）、`:883-893`（setter）、`:1305`、`:1347`、`:1743`
- Modify: `Sources/StatusTrioCore/UI/StatusBarController.swift:1634-1661`（`presentInstancePanel`）、`:1401-1464`（`syncDetailPresentation`）、`:1848-1851`（`presentPopover`）
- Modify: `Sources/StatusTrioCore/UI/PopoverHoverPresentation.swift:197`（hover target 携带展示方式）
- Modify: `Sources/StatusTrioCore/App/MenuBarInstancesRuntime.swift:999-1018` 与 `:1079-1099`
- Test: `Tests/StatusTrioCoreTests/StatusPanelViewModelTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `InstanceDetailPresentation`
- Produces:
  - `StatusPanelViewModel.instancePanelMode: InstancePanelMode?`，`enum InstancePanelMode: Equatable { case detailOnly, withSummary }`
  - `func setInstancePanelMode(_ mode: InstancePanelMode?)`
  - `computed var isInstanceDetailOnly: Bool { instancePanelMode == .detailOnly }`（保留既有读取点）
  - `StatusBarController.presentInstancePanel(instanceID:routeRaw:presentation:anchorButton:presentedByHover:)`
  - `MenuBarInstanceHoverTarget.presentation: InstanceDetailPresentation`

- [ ] **Step 1: 写失败测试**

`StatusPanelViewModelTests` 增加：

```swift
@Test func instanceWithSummaryModeKeepsSummaryVisible() {
    let fixture = PanelStoreFixture()
    fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
    let panel = fixture.makePanel()
    defer { panel.stop(); fixture.store.stop() }

    panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
    panel.setInstancePanelMode(.withSummary)
    panel.setDetailPresentation(.alongside)
    #expect(panel.isSummaryVisible)
    #expect(!panel.isInstanceDetailOnly)
}

@Test func instanceDetailOnlyModeStillHidesSummary() {
    let fixture = PanelStoreFixture()
    let panel = fixture.makePanel()
    defer { panel.stop(); fixture.store.stop() }

    panel.showBatteryPage(fromMenuBarInstance: true)
    panel.setInstancePanelMode(.detailOnly)
    #expect(panel.isInstanceDetailOnly)
    #expect(panel.detailPresentation == .inline)
    #expect(!panel.isSummaryVisible)
}
```

- [ ] **Step 2: 运行确认失败**

Run: `bash scripts/test.sh 'StatusPanelViewModelTests'`
Expected: 编译失败（`setInstancePanelMode` 不存在）

- [ ] **Step 3: 实现**

1. `StatusPanelViewModel`：把 `isInstanceDetailOnly` 存储属性换成 `@Published private(set) var instancePanelMode: InstancePanelMode?`，加计算属性 `isInstanceDetailOnly`，加 `setInstancePanelMode`（`detailOnly` 时强制 inline；其余读取点改为 `instancePanelMode != nil` 或 `isInstanceDetailOnly`，语义逐点核对：`updateHardwareMetricsDemand`、`updatePowerSamplingDemand`、`isRouteAvailable`）。
2. `StatusBarController.presentInstancePanel`：新增 `presentation: InstanceDetailPresentation` 参数；`detailOnly = isInstanceDetailRoute(routeRaw) && presentation == .detailOnly`；`withSummary` 时 `setInstancePanelMode(.withSummary)`，并在 `syncDetailPresentation` 中对该模式把 `alongside` 视为强制开启（`let alongside = forceAlongside || detailAlongsidePreference(...)`），几何回退仍由 coordinator 决定。
3. `presentPopover` 的 `instanceDetailOnly` 参数保持，但调用方传入基于 mode 的布尔。
4. Hover：`MenuBarInstanceHoverTarget` 增加 `presentation`，runtime 构造时传入 `instance.detailPresentation`，`presentHoverTarget` 透传。

- [ ] **Step 4: 运行确认通过**

Run: `bash scripts/test.sh 'StatusPanelViewModelTests|StatusPanelDetailCoordinatorTests'`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/StatusTrioCore/Presentation/Panel/StatusPanelViewModel.swift Sources/StatusTrioCore/UI/StatusBarController.swift Sources/StatusTrioCore/UI/PopoverHoverPresentation.swift Sources/StatusTrioCore/App/MenuBarInstancesRuntime.swift Tests/StatusTrioCoreTests/StatusPanelViewModelTests.swift
git commit -m "feat(panel): honor per-instance alongside detail presentation"
```

---

### Task 4: 设置菜单两组详情项

**Files:**
- Modify: `Sources/StatusTrioCore/UI/Settings/MenuBarInstanceInteractionGroup.swift:167-225`（`activationMenu`、`activationLabel`、`detailLabel`）、`:253-258`（`click` 编辑）
- Test: `Tests/StatusTrioCoreTests/MenuBarInstanceEditorModelTests.swift`、`Tests/StatusTrioCoreTests/IconInstancesSectionViewTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `InstanceDetailPresentation`
- Produces:
  - `MenuBarInstanceInteractionEdits.click(_ action: InstanceActivation, presentation: InstanceDetailPresentation, in instance: MenuBarInstance) -> MenuBarInstance`
  - 菜单第二组按钮的 action 同时写 `.panel(raw)` 与 `.withSummary`

- [ ] **Step 1: 写失败测试**

`MenuBarInstanceEditorModelTests`：

```swift
func testClickEditWritesPresentationTogether() {
    let instance = MenuBarInstance.default()
    let updated = MenuBarInstanceInteractionEdits.click(
        .panel("battery"), presentation: .withSummary, in: instance)
    XCTAssertEqual(updated.clickAction, .panel("battery"))
    XCTAssertEqual(updated.detailPresentation, .withSummary)
    let reset = MenuBarInstanceInteractionEdits.click(
        .panel("summary"), presentation: .detailOnly, in: updated)
    XCTAssertEqual(reset.detailPresentation, .detailOnly)
}
```

- [ ] **Step 2: 运行确认失败**

Run: `bash scripts/test.sh 'MenuBarInstanceEditorModelTests'`
Expected: 编译失败（旧签名不接受 `presentation`）

- [ ] **Step 3: 实现**

`activationMenu` 改为两组：第一组现有按钮（写 `.detailOnly`），`Divider()` 后第二组「主面板 + X 详情」（写 `.withSummary`）。标签用新 key `menubar.editor.summaryAndDetailFormat`。`activationLabel`：当 `clickAction` 是详情且 `detailPresentation == .withSummary` 时显示新格式。`MenuBarInstanceInteractionEdits.click` 换成上述签名并更新两个调用点。

- [ ] **Step 4: 运行确认通过**

Run: `bash scripts/test.sh 'MenuBarInstanceEditorModelTests|IconInstancesSectionViewTests'`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/StatusTrioCore/UI/Settings/MenuBarInstanceInteractionGroup.swift Tests/StatusTrioCoreTests/MenuBarInstanceEditorModelTests.swift Tests/StatusTrioCoreTests/IconInstancesSectionViewTests.swift
git commit -m "feat(settings): offer summary-and-detail variants per instance"
```

---

### Task 5: 本地化

**Files:**
- Modify: `Sources/StatusTrioCore/Localization/LocalizationKey.swift`
- Modify: `Sources/StatusTrioCore/Resources/{en,zh-Hans,zh-Hant,ja,ko,de,fr,es,it,pt-BR,ru,ar}.lproj/Localizable.strings`（`zh-Hans` 目录名以仓库实际 `.lproj` 为准）
- Test: `Tests/StatusTrioCoreTests/LocalizationParityTests.swift`（既有，自动覆盖）

**Interfaces:**
- Consumes: Task 4 使用的新 key
- Produces: `LocalizationKey.menuBarEditorSummaryAndDetailFormat = "menubar.editor.summaryAndDetailFormat"`，英文 `"%1$@ + details"`（以占位符与 `detailFormat` 一致的单占位符为准）。

- [ ] **Step 1: 写失败测试（无需新测试，运行既有回归）**

Run: `bash scripts/test.sh 'LocalizationParityTests'`
Expected: PASS（此时尚未使用新 key）；实现后必须再跑一次。

- [ ] **Step 2: 添加 key 与 12 种翻译**

`en`：`"%1$@ + details"`；`zh-Hans`：`"主面板 + %1$@"`；其余语言直译，保留 `%1$@`。

- [ ] **Step 3: 运行确认通过**

Run: `bash scripts/test.sh 'LocalizationParityTests'`
Expected: PASS

- [ ] **Step 4: Commit**

```bash
git add Sources/StatusTrioCore/Localization/LocalizationKey.swift Sources/StatusTrioCore/Resources Tests/StatusTrioCoreTests
git commit -m "feat(l10n): add summary-and-detail menu label"
```

---

### Task 6: 文档同步

**Files:**
- Modify: `docs/settings/settings-inventory.md:385`（图标实例章节）

**Interfaces:**
- Consumes: 全部实现
- Produces: 文档描述实例点击的两种详情打开方式。

- [ ] **Step 1: 更新文档**

在图标实例章节补充：实例的点击动作对详情页提供「仅详情」与「主面板 + 详情」两种变体，字段为 `detailPresentation`，默认仅详情，旧版本按仅详情打开。

- [ ] **Step 2: Commit**

```bash
git add docs/settings/settings-inventory.md
git commit -m "docs: describe instance detail presentation option"
```

---

### Task 7: 全量验证

**Files:** 无（验证）

**Interfaces:**
- Consumes: Task 1–6
- Produces: 验证证据

- [ ] **Step 1: 运行完整验证**

Run: `bash scripts/verify-local.sh full`
Expected: 全部通过；记录测试数与未验证项。

- [ ] **Step 2: 构建开发版交用户验收**

按用户规则构建公证开发版（`build-dev-app-notarized.sh`），代号按任务命名（如 `InstanceDetailSidecar`），更新 `.dev-profile.json` 后构建，只提示用户刷新页面。

- [ ] **Step 3: 等待用户验收**

验收通过后再合并 `main` 并推送；未通过先留在 worktree 修改。
