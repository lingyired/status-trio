# Status Trio 主分支复审修复计划

> **执行方式**　使用 `executing-plans` 或 `subagent-driven-development` 按任务实施。每个任务先复现，再修复和验收。

**目标**　处理复审发现的 9 项问题，先恢复键盘输入的退出保障，再验证后台采样、合盖防睡眠、实例迁移和设置搜索。

**架构**　由现有面板和快捷操作控制器管理键盘过滤。合盖防睡眠继续使用串行写入、独立回读和持久化清理记录。采样生命周期、实例顺序合并和搜索定位各自在现有入口修复。

**技术栈**　Swift 6、AppKit、SwiftUI、Combine、XPC、UserDefaults、XCTest、Swift Testing。

**审查范围**　正式版 `v1.12.0`（`87cce799865f8575fd66cdd9b5f65b4cf1d79e3b`）至 `main`（`fd61659d18796e34def4dfa28608da449c384e50`），147 个提交、367 个文件。复审时 `verify-local.sh full` 通过，6,536 项通过、108 项跳过。故障注入已重现独立 AirPods 圆环不申请电量读取、6 个电池读取同时阻塞、到期后重新写入开启、清理后提示消失，以及降级新增实例的顺序丢失。键盘、设置搜索、跨线程内存配置和旧 Helper 回包问题来自代码路径核对。

**相关规格**　[上一轮修复计划](2026-12-13-unreleased-main-review-fixes.md) · [1.13.0 手动测试清单](../../verification/1.13.0-manual-test-checklist.md)

## 执行约束

- 实现时先 fetch 并记录 `origin/main` 的 SHA。从该提交创建 `codex/main-review-follow-up` 分支和独立 worktree，关联到任务。每个任务完成聚焦测试后提交，供逐项复核。
- 先做任务 1。合盖防睡眠按任务 2 → 6 → 7 串行执行。任务 3、4、5、8、9 可各自推进。共享文件的改动按完成顺序集成后再跑受影响测试。
- 保持 macOS 13 部署目标、Helper/XPC 权限和菜单栏/Dock 共用场景。执行者改动前阅读对应的 `.agents/rules/`。本轮新增本地化文案沿用全部已发布语言及占位符检查。
- 用 `bash scripts/test.sh '<filter>'` 作迭代入口。普通测试保持 `STATUS_TRIO_ALLOW_VISIBLE_UI_TESTS` 默认值。涉及实际屏蔽全局键盘输入的验收由用户操作，其他主动 UI 验证按项目的后台测试指引执行。
- 验收前保留分支和 worktree。本机开发版验收前，用 `status-trio-settings` 配齐目标功能及各层父开关，仅启用任务相关功能，再用 `bash scripts/build-dev-app-notarized.sh` 构建公证开发版。版本候选的远程构建与正式发布按项目发布流程和授权执行。

## 重点边界

| 场景 | 必须观察到的结果 | 任务 |
| --- | --- | --- |
| 面板关闭、快捷操作被隐藏，或用户只能用键盘 | 键盘过滤停止，已排队的旧提示也不会再弹出 | 1 |
| 已安装旧 Helper，回包是「关闭」但真实状态读不到 | 清理记录仍在，重连或下次启动可以继续清理 | 2 |
| 后台读取迟迟不返回，旧回包晚于新尝试 | 电池阻塞读取最多两个，过期结果不会覆盖当前读数 | 4 |
| 到期时恢复预检或写入仍在等待 | 预检回来后不再写开启，已发出的写入若生效则补一次关闭 | 6 |
| 两键保存中断后，在旧版新增并移动实例 | 保留旧版的插入位置、仍有效的新字段和已删除状态 | 8 |

---

### 任务 1 · 保证键盘清洁可以退出 [P1]

**改动入口**　`Sources/StatusTrioCore/PersonalActions/PersonalActions.swift`、`Sources/StatusTrioCore/PersonalActions/DesktopInput.swift`、`Sources/StatusTrioCore/UI/QuickActionsCardView.swift`、`Sources/StatusTrioCore/UI/StatusBarController.swift`。

- [ ] 在 `Tests/StatusTrioCoreTests/PersonalQuickActionsTests.swift` 引入可记录调用的键盘过滤替身。断言单独开启后，`⌃⌥⇧⌘ + Return` 停止过滤一次，普通按键仍被拦截。覆盖修饰键不全、长按重发、面板关闭、卡片离开页面、移除方块、退出 App 和旧提示回调晚到。测试使用内存事件和替身。
- [ ] 运行 `bash scripts/test.sh PersonalQuickActionsTests`，确认键盘退出和面板生命周期用例在修复前失败。
- [ ] 在 `PersonalActions` 提供幂等的 `stopKeyboardCleaning()`。面板关闭、快捷操作离开可见区域或键盘方块移除时调用它。保留按组合键退出屏幕清洁的行为，并让同一组合键也能结束键盘清洁。两项同时开启时，一次组合键结束两项。面板关闭只结束键盘清洁。
- [ ] 在键盘过滤返回前吞掉退出按键，将实际停止排到主线程回调。提示和退出回调在执行时复核会话身份，覆盖快速关掉再打开的情况。更新键盘清洁提示，使方块说明和屏幕提示都能告知用户如何退出。
- [ ] 运行 `bash scripts/test.sh '(PersonalQuickActionsTests|QuickActionsTests|StatusBarContentLifecycleTests|LocalizationParityTests)'`。候选包实测关闭面板、移除方块、组合键退出，确认三个入口都立即恢复正常输入。

### 任务 2 · 以独立回读确认合盖防睡眠状态 [P2，正式版已有]

**改动入口**　`Sources/StatusTrioPowerHelper/PowerModeService.swift` 的 `setDisableSleep(_:withReply:)`，`Sources/StatusTrioCore/Monitoring/SleepControlController.swift` 的启用、关闭、退出和残留清理路径。

- [ ] 在 `Tests/StatusTrioPowerHelperTests/DisableSleepCommandTests.swift` 加入服务回包测试。假 runner 的写命令成功，`readDisableSleepDiagnosed()` 返回失败，服务应返回诊断而非成功。用回读为 `true`、`false` 分别校验成功回包确实携带观测值。
- [ ] 在 `Tests/StatusTrioCoreTests/SleepControlSafetyTests.swift` 覆盖已安装的旧 Helper 对关闭回包 `false`、独立回读失败的场景。断言所有权保留，重连或重启后确认关闭才清除。再覆盖旧 Helper 开启回包 `true` 而独立回读失败，确保面板不报已启用、有界清理仍能继续。
- [ ] 运行 `bash scripts/test.sh '(DisableSleepCommandTests|SleepControlSafetyTests)'`，确认新用例失败在回包或所有权断言。
- [ ] Helper 使用 `readDisableSleepDiagnosed()` 回传实际值或诊断。主程序把 `setDisableSleep(_:)` 的回包视为写请求结果，各路径统一以 `readDisableSleep()` 确认系统状态，即使写请求报错也尝试独立回读。结果未知时保留所有权和现有有界清理。沿用现有 XPC 方法签名。验证退出等待上限到达时，持久化记录仍可供下次启动清理。
- [ ] 运行 `bash scripts/test.sh '(DisableSleepCommandTests|SleepControlSafetyTests|SleepControlControllerTests|SleepControlExternalResetTests|PrivilegedHelperManagerTests)'`。覆盖旧 Helper、当前 Helper 和外部工具持有的 `disablesleep=1`。

### 任务 3 · 接通独立 AirPods 圆环的后台读取 [P2]

**改动入口**　`Sources/StatusTrioCore/App/IconAirPodsDemandWiring.swift`、`Sources/StatusTrioCore/App/IconSourceDemandBridge.swift`。

- [ ] 在 `Tests/StatusTrioCoreTests/IconAirPodsDemandWiringTests.swift` 加入用例。主图标始终用 Mac 电池，连接假 AirPods，仅新增或修改独立圆环时，激活和电量读取各申请一次，无需额外蓝牙事件。随后分别验证关闭实例、切到「仅程序坞」、断开 AirPods 和关闭电量显示。主图标也需要 AirPods 时，隐藏实例后保留主图标那份需求。
- [ ] 运行 `bash scripts/test.sh IconAirPodsDemandWiringTests`，复现独立实例的电量读取申请为 `0`。
- [ ] 将实例配置与放置方式加入已有的合并订阅。把参与实际显示的独立实例与主图标合为同一份 `IconContentDependencies`，传给连接监测和电量读取两条判断。保留现有的授权、设备选择和电量显示开关约束，复用现有重复请求防护和释放路径。
- [ ] 运行 `bash scripts/test.sh '(IconAirPodsDemandWiringTests|IconInstanceDemandWiringTests|RingIconInstancesRuntimeTests)'`。候选包连接真实 AirPods，在关闭状态面板时验证独立圆环读到电量，隐藏实例后其独占需求释放。

### 任务 4 · 限制电池读取超时后的并发 [P2]

**改动入口**　`Sources/StatusTrioCore/Monitoring/BatteryMonitor.swift` 的 `refresh()`、`abandonTimedOutRead(token:)` 和 `stop()`。

- [ ] 在 `Tests/StatusTrioCoreTests/BatteryMonitorTests.swift` 用可手动释放的 reader 和可推进的超时器锁住两次读取。在反复 `refresh()`、超时及恢复通知后断言峰值为 `2`。释放一个旧读取后只允许补一次待处理刷新。当前读数先发布、较早读数稍后返回时，后者不覆盖前者。停止后不得发起新读或发布旧读数。替身在用例结束前释放所有等待。
- [ ] 运行 `bash scripts/test.sh BatteryMonitorTests`，确认饱和后仍会发起第三次读取。
- [ ] 在主 actor 跟踪尚未真正返回的读取 token，最多保留两个，相当于一次原读取加一次替换尝试。超时只废弃结果，线程返回才释放槽位。槽位满时合并刷新，槽位释放后按当前生命周期兑现。队列闭包只持有读取所需资源，过期结果只负责释放槽位。继续使用现有 `ReadWatchdog` 的退避。
- [ ] 运行 `bash scripts/test.sh '(BatteryMonitorTests|SystemStatusStoreTests)'`。确认正常唤醒能恢复读数，持续阻塞时主线程仍可用，且资源上限由故障注入测试覆盖。

### 任务 5 · 让内存统计使用一致的设置快照 [P2]

**改动入口**　`Sources/StatusTrioCore/Monitoring/HardwareMetricsService.swift`、`Sources/StatusTrioCore/Monitoring/HardwareSampler.swift`。

- [ ] 在 `Tests/StatusTrioCoreTests/HardwareMetricsServiceTests.swift` 用假时钟锁住普通刷新间隔，并暂停一帧旧口径的内存读取。切换设置后断言无需推进时钟就安排新口径读取，旧帧回来不覆盖已切换的内存值。无内存读取需求时，切换不额外启动采样。
- [ ] 在 `Tests/StatusTrioCoreTests/HardwareSamplerTests.swift` 用固定 VM 数据断言同一批次的已用百分比、已用字节和内存详情采用同一口径。运行 `bash scripts/test.sh '(HardwareMetricsServiceTests|HardwareSamplerTests)'` 验证改前失败。
- [ ] 删除 sampler 的共享可变开关。由 `HardwareMetricsService` 在安排读取时取设置快照，按值作为 `HardwareSampler.read(ids:at:includeCPUFrequency:details:includePurgeableInMemory:)` 的参数传入。切换时只把已被请求的用量指标加入 `forcedIDs`。用内存配置版本隔离旧口径的用量与详情结果，同批次的其他指标正常合并。
- [ ] 运行 `bash scripts/test.sh '(HardwareMetricsServiceTests|HardwareSamplerTests|HardwareDetailTests|HardwareMonitorCardTests)'`。确认当前采样周期内，同一批读数在详情、面板和图标上口径一致。

### 任务 6 · 恢复写入前复核合盖截止时间 [P3]

**改动入口**　`Sources/StatusTrioCore/Monitoring/SleepControlController.swift` 的 `performEnableLidSleep(generation:)` 和 `applyEnableLidSleep(current:generation:)`。依赖任务 2 的独立回读。

- [ ] 在 `Tests/StatusTrioCoreTests/SleepControlExternalResetTests.swift` 暂停恢复预检，把注入时钟推进到 `lidExpiry`，释放预检且不手动调用 `lidTimerFired()`。预期 `setCalls == [true]`。再测试开启写入发出后才抵达截止时间，确认其生效时预期 `setCalls == [true, true, false]`。覆盖恢复期间改长计时、取消计时和更换意图。
- [ ] 运行 `bash scripts/test.sh SleepControlExternalResetTests`，确认预检用例改前会多写一次开启。
- [ ] 读取恢复会话当前有效的 `lidPreservedExpiry`，在预检返回、即将写开启以及已发出的写入回读返回后复核意图和时钟。到期通过现有计时结束路径撤销意图。仅对确认已开启或状态仍未知且属于本应用的值保留清理责任。
- [ ] 运行 `bash scripts/test.sh '(SleepControlExternalResetTests|SleepControlSafetyTests|SleepControlControllerTests)'`。断言计时结束提示和写入序列，确认断电与低电量的优先级仍成立。

### 任务 7 · 清理完成后继续显示保护丢失 [P3]

**改动入口**　`Sources/StatusTrioCore/Monitoring/SleepControlController.swift` 的 `markLidProtectionLost()`、`performDisableLidSleep()` 和残留清理。依赖任务 6 的会话结束语义。

- [ ] 在 `Tests/StatusTrioCoreTests/SleepControlExternalResetTests.swift` 模拟恢复写入生效但回包、回读都丢失，再让自动清理成功。断言系统值为 `false`、所有权为 `false`、`lidProtectionLost == true`。接着手动重新启用并确认成功，断言提示清除。另验证正常关闭和计时结束从未产生保护丢失提示。
- [ ] 运行 `bash scripts/test.sh SleepControlExternalResetTests`，复现自动清理使提示消失。
- [ ] 将清理结果和会话提示分开处理。后台确认关闭时释放所有权、结束重试。保护丢失提示保留到用户下一次成功开启该功能或重启 App。
- [ ] 运行 `bash scripts/test.sh '(SleepControlExternalResetTests|SleepControlSafetyTests|QuickActionsTests)'`。验证稍后打开面板仍能看到丢失原因，同时禁用状态如实显示。

### 任务 8 · 迁移时保留旧版新增实例的排序 [P3]

**改动入口**　`Sources/StatusTrioCore/MenuBar/MenuBarInstancesPersistence.swift` 的 `merge(configuration:baseline:legacy:)`。

- [ ] 在 `Tests/StatusTrioCoreTests/MenuBarInstancesStoreTests.swift` 生成当前双键配置 `A, B`，用 `v1.12.0` 格式回写 `C, A, B`，断言新版读出相同顺序。再覆盖连续插入 `A, C, D, B`、插在末尾、无共同实例、多次载入，以及上次保存中断后旧版插入。断言新版圆环、样式和「主面板 + 详情」字段仍在，旧版删除的已知实例没有复活。
- [ ] 运行 `bash scripts/test.sh MenuBarInstancesStoreTests`，确认首例改前实际顺序为 `A, B, C`。
- [ ] 保持现有共同实例重排与删除合并。对旧版新增的一段连续实例，以旧版顺序插到下一个仍存在的共同实例之前。有且只有前一个锚点时插在它之后。没有锚点时按旧版顺序追加。保持双键格式、UUID、写入 stamp 及现有容量限制。
- [ ] 运行 `bash scripts/test.sh '(MenuBarInstancesStoreTests|MenuBarInstancesTransferTests|MenuBarInstanceDetailPresentationTests)'`。在隔离配置环境中用正式版 `v1.12.0` 完成一次新增、拖动及重新升级，比较保留下来的 ID 和顺序。

### 任务 9 · 将主图标专属搜索结果定位到正确控制 [P3]

**改动入口**　`Sources/StatusTrioCore/UI/Settings/SettingsSearchIndex.swift`、`Sources/StatusTrioCore/UI/Settings/SettingsSearchReveal.swift`、`Sources/StatusTrioCore/UI/Settings/SettingsView.swift`、`Sources/StatusTrioCore/UI/Settings/IconInstancesSectionView.swift`、`Sources/StatusTrioCore/UI/Settings/AppIconRingView.swift`。

- [ ] 在 `Tests/StatusTrioCoreTests/SettingsSearchIndexTests.swift` 覆盖 `settingsBatteryDockChargingEffect`、`settingsBatteryMenuBarChargingEffect` 和 `settingsBatteryChargingBoltHeartbeat` 的定位信息。在 `Tests/StatusTrioCoreTests/SettingsDeepLinkRoutingTests.swift` 用不显示窗口的宿主覆盖从选中的独立圆环定位到主图标「圆环」页。主图标使用 AirPods 或硬件来源时，指向外环来源选择器并显示「系统电池」前置条件。搜索后来源、动画开关和实例参数均保持原值。
- [ ] 运行 `bash scripts/test.sh '(SettingsSearchIndexTests|SettingsDeepLinkRoutingTests)'`，确认索引与路由用例能在后台捕获缺陷。实际滚动的位置用现有 UI 测试入口验证。
- [ ] 为 `SettingsSearchIndex.Entry` 和 reveal request 携带主图标目标及对应锚点。`applyRevealIfNeeded()` 先提交当前编辑中的名称，再切换 `.main` 和 `.ring`。电池来源时定位相应动画开关，其他来源时定位外环选择器，沿用现有搜索前置条件展示。实例右键的设置深链接继续选中该实例。
- [ ] 运行 `bash scripts/test.sh '(SettingsSearchIndexTests|SettingsViewTests|SettingsDeepLinkRoutingTests)'`。从同页、跨页和重复点选三种入口各验证一次目标行。

## 集成与发布验收

1. [ ] 对照最新 `origin/main` 复核 9 项修复和共享文件冲突。在最终集成树执行 `git diff --check`（检查本轮差异）及 `bash scripts/verify-local.sh full`，分别记录通过、失败、跳过和工具链。若也改动了发布脚本或签名流程，再运行 `bash scripts/verify-local.sh release` 的离线验证。
2. [ ] 在候选包逐项验收。键盘由用户亲测关闭面板、隐藏方块和组合键退出。另验证真实 AirPods、主图标搜索定位、旧版重排后重新升级，以及装有旧 Helper 的 Mac 合盖、计时到期、正常退出和重新启动。当前 macOS 与 macOS 13 的运行时结果分别记录为 `PASS`、`FAIL`、`BLOCKED` 或 `NOT RUN`。
3. [ ] 正式候选使用获授权的远程 `build-candidate.yml`，以冻结的 `candidate_sha` 记录 `candidate_run_id`。验收通过后按授权合并与发布，`publish-candidate.yml` 使用同一个已验收候选。候选所含代码发生变化时重新构建并验收。发布后校对公开资产、manifest 和 appcast。
