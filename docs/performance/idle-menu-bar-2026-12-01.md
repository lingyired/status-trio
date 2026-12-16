# 静置 CPU 与隐藏面板内存优化（2026-12-01）

## 结论

在同一个 release 构建、同一组设置下，180 秒静置窗口的进程 CPU 从
**6.26 s（3.48%）降到 6.01 s（3.34%）**，约 **4%**。这个数字只覆盖
「菜单栏图标光栅化 + 采样/解析」的改动；真正的大头是隐藏的详情面板
SwiftUI 根视图，它不产生可见窗口却仍在布局和绘制，本次一并释放，
其 CPU 与内存收益需要在打开/关闭详情面板后单独测量（本机显示器在
测量期间一直亮着且会话锁定，无法用 UI 操作复现关闭路径）。

改动集中在四件事：

1. 菜单栏图标改为**立即光栅化**的 `NSImage`，不再使用 drawing handler。
2. 关闭面板后释放**并排详情面板**的 SwiftUI 内容（此前永不释放）。
3. 进程→应用归属解析改为**每次采样建一次索引**，不再每个进程重建字典。
4. SF Symbol 可用性检查加进程内缓存。

## 环境与方法

- 机器：MacBook Pro（Apple Silicon，128 GB），macOS 27.3（26C5047e）。
- 工具链：Xcode 27.0（27A266a），Swift 6.4，release 构建。
- 构建：`bash scripts/build-worktree.sh release no-open`，bundle id
  `com.lingsmbp.StatusTrio.dev.perf-memory-cpu`。
- 设置：从本机生产域复制硬件环、菜单栏预设、2 秒面板采样等键；
  9 个内置菜单栏预设全部启用；面板与设置窗口均未打开。
- 对照：分支基点 `847bcc67`（stash 后重建的同一 bundle）与优化后的树。
- 采样：`ps -o time=` 求 180 秒 CPU 时间差；`footprint` 读物理足迹；
  `xcrun xctrace record --template 'Time Profiler'` 做 20 秒归因。

## 归因

20 秒静置 trace（9 个菜单栏预设 + 主图标）显示：

- `NSStatusItem` 的 replicant 快照约 **150–180 ms / 20 s**，是最大的单项；
- 主图标每次采样都会重新渲染（硬件环的原始 progress 每 2 秒变化）；
- 隐藏的详情面板仍有 `HardwareDetailView`、`NavigationBackRow` 和
  `ViewGraph.renderDisplayList` 的布局/绘制样本；
- `ProcessAppResolver.resolve` 对每个进程重建一次
  `applications` 字典（O(进程数 × 应用数)）。

## 改动

- `StatusIconRenderer.menuBarTemplateBase` / `menuBarImage` 改用
  `rasterizedMenuBarImage`：一次性渲染成 `NSImage(cgImage:size:)`。
  AppKit 在每次 `CGImageForProposedRect:` 快照时不会再执行整个
  Core Graphics 渲染。回归测试断言不再出现 `NSCustomImageRep`。
- `StatusBarController` 在隐藏详情面板后清空
  `detailPanel.contentViewController`；关闭面板的 5 秒延迟释放路径也会
  清空。详情页重新打开时仍由 `installDetailContentIfNeeded` 懒加载。
- `ProcessApplicationIndex` 把 PID 与 bundle 路径查找表建一次，
  `ApplicationEnergyReader`、`TopAppAggregator` 在循环外复用。
- `SymbolFallback.isAvailable` 用 `NSCache` 记住 SF Symbol 可用性。
- 显示器全部休眠时，主图标与菜单栏实例最多每分钟安全重绘一次，
  唤醒立即重绘（本机未实测，逻辑由 60 秒上限兜底）。

## 未覆盖

- 显示器真正休眠时的 CPU 未实测（本机测量期间显示器未休眠）。
- 详情面板释放后的内存/CPU 未实测（需要打开并关闭面板的 UI 路径）。
- 未做签名、公证、DMG 或发布验证。
