# Issue #302：右键菜单偶尔位置偏移，没有贴着菜单栏图标

## 现象

右键点击菜单栏图标弹出的菜单偶尔会偏离图标（截图里偏向图标左侧/下方），
1.9.4 版本报告。用户未提供复现条件，属于偶发问题。

## 代码里真实存在的问题

`StatusBarController.showMenu()`（右键 `.contextMenu` 路径）直接用状态按钮的
本地坐标定位菜单：

```swift
menu.popUp(
    positioning: nil,
    at: NSPoint(x: 0, y: button.bounds.maxY + 4),
    in: button
)
```

菜单本身的定位公式没问题；问题在于它**完全信任按钮当下的 `bounds` / 窗口坐标**。
AppKit 在状态项或菜单栏生命周期抖动（重建、切换分辨率/显示器、菜单栏显示隐藏、
图标刷新）时会短暂报告一个「看起来合理但其实是错的」矩形，导致 `in: button`
把菜单弹到错误位置。

左键面板走的 `presentPopoverFromShortcut → visibleMenuBarAnchor()` 早就有这层防护：
`StatusPanelShortcutPresentationPolicy.isUsableMenuBarRect` 会拒绝两种明确的错误矩形，
注释写得很直白：

> Reject a stale bottom-left frame and the whole menu-bar window that AppKit briefly
> reports during lifecycle churn; both produce a plausible but wrong keyboard anchor.

右键菜单路径没有复用这套校验，于是偶发偏移。

## 修复

- 新增 `StatusMenuPresentationPolicy`（`Sources/StatusTrioCore/UI/StatusMenuPresentation.swift`），
  复用 `isUsableMenuBarRect` 校验状态项屏幕矩形：
  - 矩形有效 → `.present`，立即弹菜单；
  - 矩形缺失或无效 → `.retry`，下一轮 run loop 再试（最多 `maximumRetries = 2` 次，
    正常路径无感知延迟）；
  - 重试预算用尽仍无效 → `.present` 兜底，保证右键不会「点了没反应」。
- `showMenu()` 改为先校验 `visibleMenuBarAnchor()?.screenRect` 再决定是否弹。
  菜单定位公式保持 `in: button` 不变，正常场景行为与之前完全一致，只把
  「几何还没准备好」的时刻从「弹到错误位置」改成「等一帧再弹」。
- 左键面板路径不受影响（仅把 `isUsableMenuBarRect` 从 `private` 改为 `internal`
  以便复用，行为不变）。

## 验收要点

- 单屏、多屏、切换分辨率/显示器、菜单栏自动隐藏、全屏与不同桌面下，右键菜单都
  贴着图标下方展开。
- 同一场景连续右键多次位置稳定。
- 左键打开面板的锚点行为不变。

## 测试

- `StatusMenuPresentationPolicyTests`：有效矩形立即展示、缺失/隐藏/整条菜单栏矩形/
  脱离菜单栏的矩形/屏幕外矩形/零尺寸矩形都先重试、重试预算后兜底展示。
- `StatusPanelShortcutPresentationPolicyTests`：原有 8 个用例全部通过，校验逻辑未被改坏。

注：真实菜单弹出位置属于可见 UI 行为，需人工在多显示器 / 菜单栏自动隐藏等场景验收，
本地单测只覆盖校验与重试决策。

## 后续修复（macOS 15：版本号首行被裁切，菜单变成可滚动）

现象（macOS 15）：右键菜单顶部出现一个向上箭头（滚动指示），版本号那一行被顶到
可视区外，鼠标移上去才滚动出来，同时整张菜单向下展开。截图见本机复现（2026-11-26）。

根因：旧代码用
`menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)`，
把菜单顶边锚在状态按钮自身坐标里。状态项是**垂直居中**在菜单栏中的，它的下边缘离菜单栏
下沿只有几 pt，`+4pt` 后菜单顶边仍落在菜单栏这条 38pt（带刘海）的条带里；于是第一行
（版本号）被菜单栏压住、裁掉，AppKit 把菜单变成可滚动并显示向上箭头，悬停滚动后整张菜单
下移。macOS 26/27 的菜单栏几何不同，同一偏移刚好落在栏下，所以之前没暴露。
（曾怀疑是 `NSStatusBarButton.isFlipped` 版本差异，实测这台 15.8.3 上它也是 `true`，已排除。）

修复：新增 `StatusMenuPresentationPolicy.anchorPoint(for:gap:menuBarBottom:)`，用状态项的
**屏幕坐标**算菜单左上角 `(x: rect.minX, y: rect.minY - 4)`（图标下边缘留 4pt），并把它
**钳到菜单栏下沿**（`min(计算值, visibleFrame.maxY)`）——因为状态项是垂直居中在菜单栏里的，
它的下边缘可能只比菜单栏下沿高几 pt，"下边缘 + 4pt"仍可能落进菜单栏；钳住后菜单一定从
菜单栏下方开始。`popUp` 改用 `in: nil`（屏幕坐标），不再依赖按钮坐标方向。
`StatusMenuPresentationPolicyTests` 增加锚点计算用例（含负 gap 夹紧与菜单栏下沿钳制）。

补充（实测 macOS 15.8.3）：菜单栏高 38pt、顶部安全区 32pt（刘海）。状态项下边缘离菜单栏
下沿很近，旧锚点因此把菜单顶边压进菜单栏；macOS 26/27 的菜单栏几何不同（更高/安全区不同），
同一偏移刚好落在栏下，所以之前没暴露。

## 2026-12-10：高版本系统仍偶发首行被裁切（实例图标与自动隐藏菜单栏）

1.12 的菜单栏实例右键菜单仍在用旧写法：

```swift
menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
```

它把菜单顶边放在按钮上方 4pt，仍落在菜单栏条带里。macOS 27 本机菜单栏为 31pt、
状态按钮约 22pt，菜单顶边只比菜单栏下沿低约 1pt；带刘海的 38pt 菜单栏更明显。
于是第一行（版本号）被卷到可视区外，AppKit 给出向上箭头，鼠标移上去才滚出来。

主图标路径虽然已改成屏幕坐标并钳到 `visibleFrame.maxY`，但还有两个缺口：

- 实例图标的右键菜单没有走这条路径，仍用按钮局部坐标。
- 菜单栏自动隐藏或在全屏里临时显示时，`NSScreen.visibleFrame` 不再预留菜单栏高度，
  `maxY` 落到屏幕顶部，钳制等于没做。

修复：

- 实例右键菜单改用与主图标相同的屏幕坐标锚点：
  `StatusMenuPresentationPolicy.statusItemScreenRect(for:)` 取按钮屏幕矩形，
  `anchorPoint(for:screens:)` 统一钳制，`popUp` 使用 `in: nil`。
- 菜单栏下沿不再只信 `visibleFrame.maxY`。状态项在菜单栏内垂直居中，所以
  菜单栏下沿 = `2 × 状态项中心 Y − 屏幕顶 Y`；取它与 `visibleFrame.maxY` 的较小值。
  自动隐藏/全屏显示的菜单栏、带刘海的高菜单栏都能保证版本号首行完整。

测试：`StatusMenuPresentationPolicyTests` 增加居中推导与「取较低值」的用例。
真实菜单仍需人工在多显示器、菜单栏自动隐藏、全屏与不同桌面下验收；本地单测只覆盖
几何计算。

## 2026-12-18：主屏在下方、外接屏在上方时主屏菜单仍折叠（macOS 27）

现象（1.13.0，macOS 27.3，1800×1169 内置 Retina 屏在下方并作为主屏，2560×1440
外接屏在上方）：

- 在内置屏菜单栏右键主图标，菜单顶部出现向上箭头，版本号首行被折叠；鼠标移到
  箭头上后版本号才出现，同时菜单框向下移动。
- 在上方外接屏右键正常。

根因不是「当前屏幕上方有另一块屏幕」。实测 macOS 27.3 的 AppKit 会把 Liquid Glass
菜单窗口画在 `NSMenu.popUp(positioning:at:in:)` 传入点的**上方约 5pt**；旧公式把传入点钳到
`visibleFrame.maxY`（菜单栏下沿），于是菜单实际顶边落进菜单栏内部：

- 内置主屏：`frame=(0,0,1800,1169)`、`visibleFrame.maxY=1130`（39pt 菜单栏）。
  旧锚点为 y=1130，菜单实际顶边约在 y=1135，高于 `visibleFrame.maxY`；AppKit
  把第一行判为被裁切，转成带向上箭头的可滚动菜单。
- 上方外接屏：`frame=(-760,1169,2560,1440)`，`visibleFrame` 未扣除 30pt 菜单栏
  （`visibleFrame.maxY=2609`）。旧锚点在 y=2576.5，菜单实际顶边约 2581.5，
  仍低于 `visibleFrame.maxY=2609`，没有被 AppKit 判为裁切，因此看起来正常。

修复：在 `StatusMenuPresentationPolicy` 中按 macOS 主版本处理 `menuTopPadding`，
版本默认取 `ProcessInfo.processInfo.operatingSystemVersion.majorVersion`，也可注入
以便单测覆盖各版本：

- macOS 26 及以后（Liquid Glass 菜单样式）：`menuTopPadding = 5`，表示 AppKit 画出的
  菜单可见顶边比 popUp 点高 5pt。
- macOS 13–15（旧菜单样式）：`menuTopPadding = 0`。这些版本把菜单顶边放在 popUp 点；
  保留此前针对 macOS 15 钳到菜单栏下沿的公式（0 偏移），避免菜单栏与菜单之间多出
  5pt 空隙。

`anchorPoint` 先算菜单可见顶边 `min(状态项下沿 − gap, 菜单栏下沿)`，再返回
`menuTop − menuTopPadding` 作为 popUp 点；主图标与实例图标右键菜单共用该路径。
实际菜单顶边落在菜单栏下沿或更低：

- 内置主屏（macOS 27，39pt 菜单栏）：popUp 点从 1130 下移到 1125，可见顶边为 1130。
- 上方外接屏（macOS 27）：popUp 点从 2576.5 下移到 2571.5，可见顶边为 2576.5，
  落在实际 30pt 菜单栏下沿（2579）以下。
- macOS 13–15 沿用既有公式：同一几何下 popUp 点保持在 1130，不新增 5pt 偏移。

测试：`StatusMenuPresentationPolicyTests` 覆盖版本分档（13/15 → 0pt，26/27 → 5pt）、
AppKit 5pt 上方偏移后的锚点换算，并加入本次真实布局（内置主屏 + 上方外接屏）以及
副屏在主屏下方（负坐标）的回归用例。主图标与实例图标右键菜单共用该锚点路径，一并生效。
真实菜单交互仍需人工在多显示器下验收；本地单测只覆盖几何计算。

macOS 26 目前按 Liquid Glass 菜单样式边界与 27 同档处理，尚未在 26 真机上实测菜单位置；
macOS 13/14 的运行时矩阵仍为 NOT RUN，13–15 保持既有公式不变。
