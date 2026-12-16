# Volume 监听器 reconcile 离开刷新热路径（2026-12-02）

## 结论

- 普通音量刷新不再调用 `VolumeEventMonitoring.reconcile()`。监听器维护只在
  `start`、默认输出设备变化、设备列表变化、`recover`（唤醒恢复）和 `stop`
  时发生；默认设备切换期间连续到达的通知合并为一次维护。
- 注册失败不再依赖“每次刷新顺带重试”，改为有上限的 1 秒延迟重试（最多 3 次），
  `stop` 会取消。
- 用真实 CoreAudio 测同一份 `reconcile()`：**p50 0.096 ms、p95 0.143 ms、
  max 0.202 ms**（Debug 测试进程，210 次，含 `validDefaultOutputDevice`、
  `hasProperty` 等 HAL 查询）。这远低于计划里的 50 ms 门槛，所以**没有**把
  listener 维护搬到串行 utility 队列；那是没有测量依据的额外并发复杂度。
- 面板首帧（Release，临时打点 + agent-desktop 真实点击）：冷启动 p50
  **104.7 ms**、5 秒内重开 **26.5 ms**、释放后重开 **36.4 ms**；数据在首帧后
  14–26 ms 到达。冷启动略超 100 ms，`sample` 指向 SwiftUI 首次布局，不是
  reconcile 的 0.1 ms 量级。
- 功能验证：外部改音量面板同步；切到 Sona 后音量事件仍同步、再切回
  MacBook Pro 扬声器恢复正常。
- Release 静置 A/B：六次 121 秒采样里，baseline 均值 2.21 s、改动后均值 2.17 s
  （差异 0.04 s，小于重复样本 ±0.07 s 的波动）。静置时没有音量事件，
  预计不到收益，结论是**没有回归**，也不宣称 CPU 改善。
  RSS 在各配对里都低约 3.4 MB，但原因未定位，不归因于本次改动。
  真正的收益是每次音量刷新/打开面板少一次 HAL 维护，而不是常驻 CPU。

## 环境

| 项 | 值 |
|---|---|
| 机器 | Mac15,9（Apple Silicon，128 GB） |
| 系统 | macOS 27.3（26C5056a） |
| 工具链 | Xcode 27.0（27A266a），Swift 6.4 |
| 分支 | `perf/main-review-bama-performance`，基线 `bbea02f8` |
| 构建 | `DEVELOPMENT_CODENAME="Perf Review" bash scripts/build-worktree.sh release no-open` |
| Bundle ID | `com.lingsmbp.StatusTrio.dev.perf-main-review-bama-performance` |
| 设置 | 全新 dev 域，仅写 `hasCompletedIconGuideOnboarding.v1=true`（旧版标记，避免首次引导窗）；其余默认，面板与设置关闭 |

测量期间本机还有其他常驻负载，load average 在 4.6–15.7 之间波动，因此采用
**交替 A/B/A/B** 和进程自身 CPU 时间（`ps -o time=`），而不是只比较单次百分比。

## 改动

- `CoreAudioVolumeEventMonitor` 的通知处理改为“首条通知立即 reconcile，同一
  run-loop 突发内后续通知跳过”，下一轮主线程再允许下一次。
- `deviceListDidChange` 现在会标记设备监听器需要重建，再触发 UI 刷新；
  之前这一步只靠 `performRefresh` 的兜底 reconcile 完成。
- `performRefresh` 删除 `eventMonitor.reconcile()`。
- 新增注册失败的有界重试与取消路径（`registrationRetrySleep` 为测试注入点）。
- 测试覆盖：普通刷新不 reconcile；设备列表变化重建监听器；通知突发只维护一次；
  stop 后不重试；原有默认设备切换、`recover`、stale callback 测试保持通过。

## Release 静置测量

方法：启动后静置 20 s，再 `top -l 121 -s 1 -pid <PID>` 采样 121 秒；
CPU 时间取采样前后的 `ps -o time=` 差值。

| 运行 | CPU 时间 | CPU 占比 | RSS | 线程 |
|---|---|---|---|---|
| baseline-a | 2.14 s | 1.77% | 76.6 MB | 6 |
| fixed-a | 2.17 s | 1.79% | 73.3 MB | 7 |
| baseline-b | 2.20 s | 1.82% | 76.7 MB | 8 |
| fixed-b | 2.23 s | 1.84% | 73.4 MB | 6 |
| baseline-final | 2.28 s | 1.88% | 76.1 MB | 7 |
| fixed-final（最终树） | 2.12 s | 1.75% | 73.2 MB | 7 |

均值：baseline 2.21 s，fixed 2.17 s；方向在不同配对间会翻转，差异小于波动，
只能得出“没有可重复的 CPU 回归”。静置期间没有音量事件，`reconcile` 本来
就不会被调用，因此这个场景只能证明**没有把额外的常驻工作带进来**，不能当成
优化收益。RSS 的 3.4 MB 差异在配对间稳定出现，但本次改动没有内存所有权变化，
原因未定位，不作为收益。

## 面板打开路径（Release，agent-desktop）

用 `agent-desktop` 的 `menu-bar-extras` 读取状态项；无头 AXPress 没有弹出面板
（transient panel 行为），改用 `--headed` 语义点击后正常。临时在 Release 构建里
给 `presentPopover` 加 `present-begin` / `will-show` / `show-returned`，给
VolumeMonitor 的首个 `volume-update` 打点；测量后已删除并重建干净包。

| 场景 | n | present→show p50（p95） | show→首个音量数据 p50（p95） |
|---|---|---|---|
| 冷启动后首次打开 | 6 | 104.7 ms（105.8） | 130.7 ms（136.7） |
| 5 秒内重开 | 7 | 26.5 ms（33.6） | 40.3 ms（49.0） |
| 关闭超过 5 秒、内容释放后重开 | 6 | 36.4 ms（38.7） | 51.2 ms（56.9） |

- 冷启动首个打开略高于 100 ms 参考目标（p50 104.7 ms，max 106.0 ms）；
  热开和释放后重开都在 40 ms 内。数据在首帧之后到达（热开约 +14 ms，
  冷启动约 +26 ms），没有把“数据未到”算成“面板没显示”。
- 一次冷启动点击的 `sample`：状态栏 mouse-down 处理约 145 ms，其中约 80 ms 在
  `layoutSubtreeIfNeeded` → `NSHostingView` / AttributeGraph 首次布局，约 22 ms 在
  `popover.show` 之前的安装。旧 reconcile 实测只有 0.1 ms 量级，不是冷启动
  超过 100 ms 的原因。
- 所以 R1 的收益上限就是 reconcile 的 0.2 ms：改动去掉了打开路径上的同步 HAL
  维护，但没有、也不应据此宣称首帧提升。冷启动首个打开超过 100 ms 是一个独立的
  SwiftUI 首次布局热点；按计划“不要为首次打开永久保留整个 view graph”的约束，
  本次没有动它，若要优化需单独评估内容预热/保留策略。

## 功能验证（真实 Release dev 包，agent-desktop）

- 外部把系统音量从 46% 改到 33%：面板滑杆同步到 33%。
- 默认输出设备从 MacBook Pro 扬声器切到 Sona：面板的“当前输出设备”同步为 Sona；
  随后把音量改为 21%，面板同步到 21%，说明切换后新设备的音量监听器已重建。
- 切回 MacBook Pro 扬声器并把音量恢复到 46%：面板与系统状态一致。
- 验证结束后已退出 dev 实例，系统音量/输出设备恢复原状。

## 本次未测量

- present-begin 之前的输入分发间隔：`--headed` 点击工具的自身时延混在里面，
  无法从外部干净拆分；表中数字从点击处理开始算。
- 3 个菜单栏实例的 Time Profiler：本次测量配置没有启用多实例预设，记为
  `NOT RUN`；没有据此改动 `MenuBarInstancesRuntime`。
- macOS 13 真机运行：本机只有 macOS 27.3，`NOT RUN`。
- 冷启动栈来自单次 `sample`，期间还有 agent-desktop 的 AX 查询噪声，只作为
  方向性归因，不作为精确占比。

## 验证

- `bash scripts/test.sh 'VolumeMonitor'`：定向用例通过。
- `bash scripts/verify-local.sh full`：exit 0；全量 Swift 用例
  **1402 tests / 198 suites passed**，Release 构建、SDK/平台契约和离线
  发布模拟均通过。
- 最终树重新构建开发包：
  `DEVELOPMENT_CODENAME="Perf Review" bash scripts/build-worktree.sh release no-open`
  → `com.lingsmbp.StatusTrio.dev.perf-main-review-bama-performance`。
- 本机未做签名/公证/DMG/发布验证；macOS 13 与多实例 profile 仍为 `NOT RUN`，
  不能用本次结果替代。
