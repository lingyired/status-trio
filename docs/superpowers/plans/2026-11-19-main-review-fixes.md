# 主线复审修复实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**目标**　修复合盖恢复竞态、风扇详情状态及后台入口、悬停面板滞留、网络趋势时间轴错位。

**方案**　合盖恢复复用现有写入流程和持久归属。风扇页直接消费采样快照的风扇数量和平均读数，启动入口同步支持第六个详情。悬停收起和网络图分别提取可独立测试的区域判断和时间映射。

**技术栈**　Swift 6.4、SwiftUI、AppKit、XCTest / Swift Testing、Bash。

**需求依据**　对 `c37d6a76` 到 `2976f215` 的主线复审，以及[上一轮性能修复计划](2026-11-18-post-merge-performance-follow-up.md)的合盖恢复约束。网络图保留默认自动缩放和可选固定刻度。

## 执行边界

- 从执行时最新的 `origin/main` 建独立分支和 worktree，记录基线。建议先做任务 1，随后任务 2，最后处理任务 3 和 4。按任务独立验证和提交。用户验收后再合并和推送。
- 部署下限 macOS 13。保持现有 Helper 授权边界、设置存储和关闭面板后的按需采样。实机使用分支独立的开发包。后台 UI 按项目规则执行。
- 每项先跑能暴露问题的回归，再实现最小修复并重跑。最终对同一提交跑 `git diff --check <base> HEAD` 和 `STATUS_TRIO_ALLOW_VISIBLE_UI_TESTS=0 bash scripts/verify-local.sh full`。

## 容易漏测的场景

- 旧恢复读到关闭，返回前用户的新会话已经生效，恢复归属仍须保留。任务 1。
- FNum 未读到且只有索引 0 占位，风扇数量仍未知。任务 2。
- 同一 Debug 实例请求复用至另一详情，复用请求应失败。任务 2。
- 指针在面板外 8 pt 缓冲区停过关闭延时，随后移远，面板应收起。任务 3。
- 下载无有效点而上传有样本，仍可查看上传提示。任务 4。

## 任务 1 · 合盖残留恢复与用户开关串行化

**文件**　[SleepControlController.swift](../../../Sources/StatusTrioCore/Monitoring/SleepControlController.swift#L687)、[SleepControlSafetyTests.swift](../../../Tests/StatusTrioCoreTests/SleepControlSafetyTests.swift#L322)。

**接口**　保留 `setLidSleep(_ enabled: Bool)`、`shutdown() async`、`recoverResidualIfOwned() async` 的现有调用边界。readiness 恢复通过现有 lid worker 消费，所有清理和开启写入有统一顺序。恢复读数和延迟重试绑定发起时的状态代次。

- [ ] 在 `SleepControlSafetyTests` 增加挂起回读用例。旧恢复读返回 `true` 时断言新开关意图被保留，没有在新会话后写入 `false`。旧恢复读返回 `false` 时断言 `ownership.ownsDisableSleep == true` 仍成立。覆盖恢复读期间退出以及旧的两秒重试跨会话返回。用可控等待安排顺序。
- [ ] 运行合盖聚焦测试，确认至少一个旧实现用例按断言失败。
- [ ] 由同一 worker 排序开启、关闭和残留恢复。恢复回读结束时重查代次、归属、用户意图、停止状态与 Helper readiness，再决定是否清理或更新归属。保持明确确认关闭才清标记，未知保持待恢复。延迟重试可取消，且仅服务同一次未知开启。
- [ ] 运行 `bash scripts/test.sh 'SleepControlSafetyTests|SleepControlControllerTests|PrivilegedHelperManagerTests'`。用签名开发包分别验收开启、拔电、退出和重启回收，记录真实 Helper 结果。通过后提交 `fix(sleep): serialize residual lid recovery`。

## 任务 2 · 风扇详情状态和后台测试入口

**文件**　[HardwareDetailView.swift](../../../Sources/StatusTrioCore/UI/HardwareDetailView.swift#L384)、[HardwareMetricsModels.swift](../../../Sources/StatusTrioCore/Monitoring/HardwareMetricsModels.swift#L242)、[HardwareDetailTests.swift](../../../Tests/StatusTrioCoreTests/HardwareDetailTests.swift)、[BackgroundUITestingConfiguration.swift](../../../Sources/StatusTrioCore/App/BackgroundUITestingConfiguration.swift#L23)、[launch-computer-use.sh](../../../scripts/launch-computer-use.sh#L9)、[computer-use-instance.swift](../../../scripts/computer-use-instance.swift#L22)、[启动器测试](../../../scripts/test-launch-computer-use.sh)、[Debug 配置验证](../../../scripts/test-background-ui-configuration.sh)。

**接口**　用 `HardwareMetricsSnapshot.fanCount` 读取已知数量。页面平均值复用 `averageFanSample`。启动参数统一为 `--panel --test-open-hardware-detail=fan`，复用校验继续比对真实进程参数。

- [ ] 给详情呈现加纯数据断言。`fanCount == 0` 时数量为 0、文案为现有无风扇提示且没有风扇卡。`fanCount == nil` 且只有不可用占位时数量为横线、无虚假卡。已确认两台风扇、一新一旧时，平均值采用新鲜读数，已确认但未测得转速的风扇保留占位。给启动器补 `fan` 启动与同页复用、错页拒绝以及裸参数拒绝用例。
- [ ] 运行详情和启动器聚焦测试，确认当前实现的占位语义和 `fan` 入口会触发新增用例。
- [ ] 用采样快照的已知数量、有效风扇样本和平均状态构造详情显示。平均值仅 stale 时沿用面板的过期提示样式。同步 Shell、Swift 启动辅助程序和 Debug App 参数校验及帮助文案。保持 `--panel` 为打开详情的前置条件。保持 Release 忽略测试参数。
- [ ] 运行 `bash scripts/test.sh 'HardwareDetailTests|HardwareSamplerTests|HardwareMetricsServiceTests|BackgroundUITestingTests'`、`bash scripts/test-launch-computer-use.sh` 和 `bash scripts/test-background-ui-configuration.sh`。用项目后台入口确认实际显示风扇详情，分别记录有风扇和无风扇的验收结果。通过后提交 `fix(monitor): present fan availability and support debug launch`。

## 任务 3 · 悬停面板离开缓冲区后收起

**文件**　[StatusBarController.swift](../../../Sources/StatusTrioCore/UI/StatusBarController.swift#L674)、[PopoverHoverPresentation.swift](../../../Sources/StatusTrioCore/UI/PopoverHoverPresentation.swift#L43)、[PopoverLifecycleTests.swift](../../../Tests/StatusTrioCoreTests/PopoverLifecycleTests.swift#L412)。

**接口**　沿用 `PopoverHoverPresentation.containsStatusItem(_:)` 和 `isWithinHoverArea(_:)`。用可测试的区域转换给出进入、离开和位置未变三种结果。进入图标触发 0.35 秒打开，离开整组保留区触发 0.30 秒收起。

- [ ] 增加事件序列用例。指针从面板移进 8 pt 缓冲区超过 0.30 秒后移远，断言新的关闭任务被安排且只执行一次。再覆盖从摘要穿过桥接区进入并排详情、离开后及时移回、点击固定后离开、隐藏菜单栏图标后移除监听。
- [ ] 运行悬停聚焦测试，确认旧事件路径漏掉从缓冲区移远的转换。
- [ ] 将现有跟踪事件和鼠标移动送入同一个区域判断。仅图标本体触发打开。收起判断覆盖图标、摘要、并排详情和缓冲区，边界变化才改动待执行任务。设置关闭或图标隐藏时移除监听并取消待处理任务。保留点击固定与减少动态效果行为。
- [ ] 运行 `bash scripts/test.sh 'PopoverHover|PopoverDismissalPolicy|StatusItemClickActionTests|PopoverRevealStyleTests'`。安排单屏和双屏真实菜单栏验收，核对扫过图标、停留、沿面板边缘移远、穿过并排详情及点击固定。通过后提交 `fix(panel): dismiss hover panel after leaving its full region`。

## 任务 4 · 网络图共用时间轴并校正文案

**文件**　[HardwareDetailHistoryChart.swift](../../../Sources/StatusTrioCore/UI/HardwareDetailHistoryChart.swift#L80)、[HardwareDetailView.swift](../../../Sources/StatusTrioCore/UI/HardwareDetailView.swift#L596)、[HardwareDetailTests.swift](../../../Tests/StatusTrioCoreTests/HardwareDetailTests.swift#L178)、[本地化资源](../../../Sources/StatusTrioCore/Resources)。

**接口**　保留 `HardwareDetailChartGeometry.samples(points:series:now:yMaximum:size:)`。基于 60 秒窗口内至少有一个有效值的时间点计算统一横轴。提示框基于同一组有效时间戳找最近样本。固定刻度继续按各方向上限独立计算纵轴。

- [ ] 增加双序列缺样用例。时间点间隔 1 秒，数据为 `[[1, nil], [2, 3], [4, 5]]`。画布宽 100 pt，中间时刻两方向都应为 `x=50`。覆盖第一条曲线缺失、单条曲线只有一个点、全图只有一个时间点以及固定和自动刻度的横坐标一致。提示只显示所选时刻有值的方向。
- [ ] 运行图表聚焦测试，确认当前双序列测试观察到中间时刻横坐标分别为 50 和 0。
- [ ] 用统一时间范围计算曲线、引导线和提示点。单个方向缺样时保留空缺。仅全图只有一个有效时间点时保留满宽平线，将平线端点用于绘制，悬停定位用真实样本。各语言设置说明明确图标外环一直使用网络上限，趋势图在开启固定刻度时使用网络上限。
- [ ] 运行 `bash scripts/test.sh 'HardwareDetailTests|HardwareMonitorPresentationTests|LocalizationParityTests|SettingsPreferenceCatalogTests'`。用实际网络详情核对自动刻度、固定刻度和悬停读数。通过后提交 `fix(monitor): align network trend timestamps`。

## 集成验收

- [ ] 对同一最终 SHA 记录各聚焦测试、`git diff --check` 和本地 full 的退出码、失败与跳过项。
- [ ] 单独记录真实 Helper、单屏和双屏悬停、有风扇和无风扇机型、网络刻度在当前 macOS 的结果。在 macOS 13 核对安装启动和相关面板行为。无法运行的场景记为 `NOT RUN`。
- [ ] 合盖时序回归与真实 Helper 验收优先完成，随后交付其余场景的验收结果。

## 执行结果（2026-11-19）

分支 `fix/main-review-fixes`，基线 `2976f215`，最终 `2ee4e7f2`。

- `22805abf` 合盖恢复串行化与代次校验。
- `ed2a7261` 风扇详情状态与 `fan` 后台入口。
- `78752c9d` 悬停面板整组区域收起。
- `a874a925` 网络趋势共用时间轴与上限文案。
- `2ee4e7f2` 退出不等待挂起的恢复读取。

验证：`bash scripts/verify-local.sh full` 在 `2ee4e7f2` 通过（exit 0，含 Release 构建、原生契约与离线发布模拟）。聚焦回归：合盖 39 项、风扇与图表 59 项、悬停 49 项、启动器与 Debug 配置脚本均通过。跳过项：可见 AppKit UI 用例与需 `STATUS_TRIO_DETAIL_SNAPSHOT=1` 的详情快照。

未验证（需实机）：真实 Helper 的拔电/退出/重启回收，单屏与双屏悬停，真实有风扇/无风扇机型，macOS 13 运行时。
