# 菜单栏实例详情：主面板 + 详情并排展示

- 日期：2026-12-15
- 状态：**设计待确认**
- 范围：Status Trio 主 App —— 菜单栏实例模型、持久化、面板运行时、设置界面、本地化与测试。
  不涉及 Helper、Dock 多实例、发布流程。

## 1. 背景与意图

菜单栏实例的点击动作可以直开详情页（电池、Wi-Fi、CPU 等）。目前实例打开详情时
一律是「仅详情」：`StatusBarController.presentInstancePanel` 把
`isInstanceDetailOnly` 置为 true，详情页独占面板、隐藏主面板与底部栏，左上角
变成关闭而不是返回。

用户希望每个实例自己选择打开方式：「仅详情」或「主面板 + 某个详情页」
（例如主面板 + 电池详情）。这是每实例自己的配置，不是全局开关。

全局设置里已有「详情面板并排展开」（`panel.behavior.detailsAlongside`），
它用附加窗口把详情放在主面板旁边；本次复用同一套并排机制，但由实例自己的
选择决定，不依赖全局设置。

## 2. 目标

1. 实例的点击动作在详情项上分两种：仅详情（保持现状）、主面板 + 详情。
2. 选择保存在实例上，随 `menuBarInstances` 一起持久化、导出导入。
3. 旧版本（v1.12）读到新数据不丢实例，只是按旧的「仅详情」打开。
4. 仅详情行为完全不变：独占面板、隐藏主面板与底部栏、关闭语义。
5. 并排时：主面板留在主弹窗，详情在附加窗口；不改变全局「详情面板并排展开」

## 3. 非目标

- `hoverAction` 的运行时接入（既有边界，运行时仍按 `clickAction` 解析悬浮）。
- 新增 Wi-Fi / 以太网 / 输入法等详情入口（点击菜单仍只列现有 8 个详情）。
- 改变全局「详情面板并排展开」的语义或默认值。
- 旧版本 UI 显示新选项（旧版本只会按默认行为打开）。

## 4. 方案

### 4.1 存储：实例上的独立字段（已选方案）

在 `MenuBarInstance` 上新增字段，而不是给 `InstanceActivation` 枚举加 case：

```swift
enum InstanceDetailPresentation: String, Codable, Equatable, Sendable {
    case detailOnly   // 现状：详情独占面板
    case withSummary  // 主面板 + 详情并排
}
```

- `MenuBarInstance.detailPresentation: InstanceDetailPresentation = .detailOnly`
- Codable：`decodeIfPresent(...) ?? .detailOnly`；旧版本解码时忽略未知 key，
  实例不会丢。
- 只在 `clickAction` 是详情路由时有意义；选择非详情动作时重置为 `.detailOnly`。

被否掉的方案：

- **枚举加 case**（如 `.panelWithSummary("battery")`）：旧版 `InstanceActivation`
  解码遇到未知 case 会抛错，而实例是逐个可失败解码的，结果整个实例被丢弃。
- **路由字符串混入**（如 `panel("battery+summary")`）：不动 schema，但把展示方式
  混进路由，旧版会当未知页面回退主面板，语义脏。

### 4.2 持久化

- 新字段随 `menuBarInstances.v3` 的实例 JSON 一起存取，无需迁移。
- `MenuBarInstancesPersistence` 的 downgrade 合并（full / baseline / legacy）：
  该字段属于「旧版没有的字段」，与 `fontSize` 等一样永远保留 full 值；
  旧版本改了别的字段不会冲掉它。补一条测试固定此行为。
- `MenuBarInstancesConfiguration.legacyProjection` 不含该字段，旧版本读不到、
  也不会因此丢实例。
- 设置导出导入走 `SettingsPreferenceCatalog` 的 `menuBarInstances` 整体 JSON，
  自动包含；补 round-trip 测试。

### 4.3 运行时

`StatusBarController` 与 `StatusPanelViewModel` 把布尔 `isInstanceDetailOnly`
扩展成三态：

```swift
enum InstancePanelMode: Equatable { case detailOnly, withSummary }
```

- 由实例打开时记录 mode；非实例打开为 nil。
- `detailOnly`：与现在完全一致 —— 强制 inline、隐藏主面板与底部栏、
  返回按钮变关闭。
- `withSummary`：
  - 不再 `isInstanceDetailOnly`，主面板正常显示，详情由既有附加窗口承载。
  - 对该路由强制启用并排（覆盖全局设置关闭的情况），几何不允许并排时
    （`StatusPanelDetailCoordinator` 返回 `.inline`）回退为 inline 详情，
    不报错。
  - 仍按「实例深链接」对待：即使摘要模块被隐藏，电池/硬件详情也能打开并保持
    采样需求（与现有 detail-only 深链接一致）。
  - 用户从详情返回主面板后，强制并排失效，恢复全局设置行为。
- 悬浮：悬浮目标同样携带实例的 presentation，行为与点击一致。

### 4.4 设置界面

`MenuBarInstanceInteractionGroup` 的点击菜单分两组：

1. 现有项：无、主面板、CPU/GPU/内存/电池/网络/磁盘/风扇详情（`.detailOnly`）。
2. 分隔线后：主面板 + CPU/GPU/… 详情（`.withSummary`）。

- 选中项标签：`主面板 + 电池详情`（新增格式化文案）。
- 纯变换仍集中在 `MenuBarInstanceInteractionEdits.click`，扩展为同时写入
  action 与 presentation，便于测试。

### 4.5 本地化

新增一个 key（例如 `menubar.editor.summaryAndDetailFormat`），12 个
`Localizable.strings`（en、zh-Hans、zh-Hant、ja、ko、de、fr、es、it、pt-BR、ru、ar）
全部补齐；`LocalizationParityTests` 会强制 key 与占位符一致。

### 4.6 测试

- `MenuBarInstance` Codable：有字段 round-trip；缺字段默认 `.detailOnly`。
- 持久化 downgrade 合并：旧版编辑其他字段后新字段保留。
- 设置导出导入 round-trip。
- `MenuBarInstanceInteractionEdits.click` 同时写 action 与 presentation。
- 面板运行时：仅详情仍强制 inline；主面板+详情不设 detail-only，
  并排几何允许时 `detailPresentation == .alongside`。
- 设置视图：点击菜单两组项存在、标签正确（行锚点不变）。

### 4.7 文档

- `docs/settings/settings-inventory.md` 增加该实例选项说明。
- 不新增全局偏好，`SettingsSemanticCatalog` 与 dev-profile schema 无需变更。

## 5. 约束与风险

- 旧版数据的 downgrade 兼容是硬约束（实例不能被旧版解码丢掉）。
- 并排窗口的几何回退必须安静：放不下时退 inline 详情，而不是空白。
- 仅详情路径的行为回归风险最高，测试要覆盖其「隐藏主面板 + 强制 inline」。

## 6. 验证

- `bash scripts/verify-local.sh full`（涉及运行时、展示状态与设置视图）。
- 人工验收：建一个实例分别选「电池详情」和「主面板 + 电池详情」，
  在全局并排开/关两种情况下点击对比。
