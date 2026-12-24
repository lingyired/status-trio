# Issue #30 — 顶部圆环配件（插头 / 闪电 / 百分比）对齐

分支 `fix-issue30-menubar-alignment`。接续 `docs/issue-30-wifi-centering-analysis.md`
与 `docs/issue-30-final-verification.md`，本轮处理后续评论「新加一个插头图标看着也偏左」。

完整报告与全部截图/测量 JSON 在 `artifacts/icon-alignment/`（该目录被 .gitignore 忽略，属本地证据）。

## 根因（本轮定位）

三套 x 基准：`canvas.midX=60`、`artworkCenterX=59.5`（手绘艺术轴，圆环/中点用它）、屏幕像素中心。

1. **插头锚点继承闪电非对称 bbox**：`batteryTopIndicatorCenter(boltScale:)` 旧实现用
   `pivot + (bolt.boundingBoxOfPath.midX − pivot)*scale` 求 x。闪电 bbox.midX≈59.45，
   于是插头（及顶部 fallback 字形）中心 = `59.5 − 0.05·boltScale`，随尺寸放大而左漂。
2. **百分比按排版框而非墨迹居中**：`StatusIconRenderer.drawSceneText` 用
   `CTLineGetTypographicBounds` 的 advance 宽度居中，`"8"/"50"/"100"` 各自因左右侧承不同而偏移，
   离屏 8× 下 `"50"` 偏 +0.94 SVG 单位。
3. 闪电自身 bbox 中心 59.4375、面积质心更左，属**形状固有光学特性**，保留，不强行拉平。

（更早的用户可见「偏左」来自彩色 CALayer 不随 `NSStatusBarButton` resize，前几轮已修。）

## 修复

- `StatusIconGeometry.batteryTopIndicatorCenter`：x 直接钉 `artworkCenterX`（仅 y 随闪电缩放）。
  插头离屏偏移由 −0.1875 → −0.0625 单位，与闪电同中心；**闪电绘制与 App Icon 素材不变**。
- `StatusIconRenderer.drawSceneText`：改用 `CTLineGetBoundsWithOptions(.useGlyphPathBounds)`
  墨迹 bounds 居中；1/2/3 位百分比墨迹中心一致（≤0.0625 单位）。
- 未改 `artworkCenterX`、圆环/音量点设计；无按尺寸硬编码偏移表；无新增轮询/动画。

## 验证

- 新增 `Tests/StatusTrioCoreTests/RingAccessoryAlignmentTests.swift`（scale=8 离屏精确几何）。
- 真实菜单栏（Agent Desktop）矩阵 18/24/28/32/36 pt，插头/闪电/百分比(8/50/100) 全部 PASS，
  同一尺寸下各配件 `toRing` 一致（18pt≈0.20、24pt≈0.22、28pt≈0.20、32pt≈0.28、36pt≈0.36 px）。
- 动态切换（plug↔bolt、percent↔plug、24↔32、wifi↔bt）水平跳动 spread ≤0.06 px，PASS。
- `bash scripts/verify-local.sh full`：**PASSED**。

## 工具（可复现）

```bash
bash scripts/build-worktree.sh debug no-open
python3 scripts/run-menubar-accessory-alignment.py --sizes 24,28,32   # 真机矩阵
python3 scripts/run-menubar-accessory-alignment.py --sizes 18,36      # 抽测
python3 scripts/check-menubar-accessory-stability.py                  # 动态切换
```

## NOT TESTED

非 2× 显示器倍率、非焦点显示器淡化、充电动画真机逐帧、真实 macOS 13 运行时、正式签名/公证。

## 2026-12-24 — 顶部图标上移（仅 26pt 及以下）

用户要求：顶部缺口里的图标（闪电、插头、自定义顶部符号）在正常尺寸再往上
一点点；百分比数字保持原位。随后修订：该上移偏移仅针对 26pt 及以下；放大到
27pt 以上时不偏移（上移和自适应下压都取消），保持原始相对位置。

旧实现 `batteryTopIndicatorLift(forIconSize:)` 按画布单位下移，且固定只上移
1 个画布单位；24pt 只有 0.2pt、插头墨迹顶触到照片边缘，36pt 直接把顶部图标
和环顶裁到菜单栏外。新方案按**屏幕点**做预算，并用栅格 headroom 而不是压缩
画布来容纳上移：

- 默认渲染（App Icon 方形素材、120 单位测试栅格，未显式传 lift）保持原位置
  （`lift = 0`，不加 headroom），已批准的 App Icon 素材像素不变。百分比文字
  继续用 `batteryValueBaseline`，不上移。
- `batteryTopIndicatorPlugInkTop = 1.5`：插头是顶部缺口里最高的图标，它的墨迹
  顶决定整格预算。`batteryTopIndicatorCenter(boltScale:lift:)` 与
  `batteryTopIndicatorBolt(scale:lift:)` 改为显式 `lift` 参数；标准环、双环、
  heartbeat 闪电与自定义顶部符号都走同一 `lift`。
- `batteryTopIndicatorPlacement(iconSize:menuBarHeight:bottomPad:)`（由
  `StatusIconRenderer.menuBarPlacement` 调用，菜单栏高度由
  `currentMenuBarHeight()` 用 `screen.frame.maxY - visibleFrame.maxY - 1pt` 得出）：
  16–26pt 上移正好 1 屏幕点（`lift = 1pt × 120/iconSize`）；超过
  `batteryTopIndicatorMenuBarRaiseMaxSize = 26` 返回 `lift = 0, headroom = 0`，
  保持原始位置。结果：24pt `lift = 5` 画布单位，26pt `lift = 4.615`，
  27pt 及以上 `lift = 0`。
- `headroom`：上移后墨迹顶超出画布的部分（加 0.25pt 防抗锯齿/降采样触边）换算成
  透明栅格行加在画布上方，并在底部加等量 pad，AppKit 居中后圆环、中心图形、
  百分比位置都不动，只有顶部图标进入 headroom。`StatusIconRenderer` 的渲染、
  模板底图、彩色 overlay、透明占位与 `StatusBarController` /
  `RingIconInstanceRenderer` / `MenuBarInstancesRuntime` 都传同一
  `menuBarHeight`，保证底图与 overlay 同栅格。
- 覆盖：`RingAccessoryAlignmentTests.testTopIconMenuBarPlacementRaisesAtDefaultAndKeepsPlainCanvases`、
  `testTopIconRaiseStopsAbove26Points`、
  `testRaisedTopIconsUseHeadroomWithoutClipping`（默认 24pt 上移 1pt、
  26pt 仍上移 1pt、27–36pt 零偏移、有 headroom 的栅格像素不再触顶）。
- 真实 36pt 截图：零偏移时插头与圆环恢复原始相对位置；但 36pt 图标本身大于
  30pt 菜单栏，顶部插头白色墨迹第 0 行与外围绿环都会被菜单栏顶边裁切。
- Dock 图标：`DockIconRenderer.render` 对圆角瓦片（Dock 静态图标、预览、充电
  分层动画）传 `topIndicatorLift = batteryTopIndicatorDockLift = 5` 画布单位
  （等同菜单栏 24pt 默认的 1pt 上移）；方形 App Icon 素材继续传 0，已批准
  指纹不变。覆盖：`DockIconRendererTests.testDockTopPlugUsesTheMenuBarTopIconLift`。
