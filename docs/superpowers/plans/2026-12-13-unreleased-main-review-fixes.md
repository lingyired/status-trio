# Status Trio 未发布改动修复计划

> 执行时使用 `executing-plans`，按复选框推进这六项审查修复。

**目标**　完成六项修复，并用故障注入、旧版解码和候选包实测确认结果。

**架构**　合盖防睡眠的写入和清理继续由现有串行控制器负责。菜单栏实例在持久化边界保留旧版可读的文字配置，并单独保存新版完整配置。颜色在绘制前解析，菜单栏唤醒和技能检查各自在现有入口修复。

**技术栈**　Swift、AppKit、SwiftUI、XCTest、Swift Testing、UserDefaults、Bash、Git。

**审查依据**　正式版 `v1.12.0`（build 120，`87cce799865f8575fd66cdd9b5f65b4cf1d79e3b`）到 `main` 的 `8e1ac028478c8eb567b9aa7e27e5bf67b1d801ee`，共 112 个提交、318 个文件。实现时从当时的 `origin/main` 起步，并重放本计划的复现步骤。

## 执行约束

- [ ] 执行 `git fetch origin main`，记录 `git status --short --branch` 和 `git rev-parse origin/main`，从该 SHA 创建 `codex/fix-unreleased-main-review` 分支和隔离 worktree，并关联到当前任务。保留主检出的本地 `.gitignore` 改动。
- [ ] 每个任务先在未修复代码上复现预期失败，再用现有入口修复并跑对应测试。普通 Swift 测试保持后台运行，`STATUS_TRIO_ALLOW_VISIBLE_UI_TESTS` 保持默认关闭。
- [ ] 保持 macOS 13 部署目标、现有 Helper/XPC 权限和菜单栏/Dock 的共享场景。实测前阅读项目的后台 UI 测试指引。
- [ ] 将合盖的两个任务按顺序完成。菜单栏实例、颜色、唤醒和测试入口可独立推进。每项记录失败证据、修复后结果和实机覆盖范围。

## 重点边界

| 输入或时序 | 预期行为 | 任务 |
| --- | --- | --- |
| Helper 已写入，回复和回读均丢失 | 所有权跨断线及重启保留，确认关闭后清理 | 1 |
| 计时到期时，恢复读回或写入正在等待 | 停止旧会话，必要时补一次关闭 | 2 |
| 新版保存后旧版删除、编辑或重排文字实例 | 返回新版后保留旧版变更及其余新版内容 | 3 |
| 「主色」与固定颜色混用，外观发生变化 | 系统前景跟随外观，固定颜色保留其透明度 | 4 |
| 唤醒通知重叠，随后再次睡眠 | 只有仍有效的唤醒能触发修复 | 5 |
| Git 忽略的缓存与缺文件的跟踪技能同时存在 | 忽略缓存，并报告受跟踪目录的问题 | 6 |

## 任务 1 · 保留结果未知的合盖清理记录 [P1]

**入口**　`Sources/StatusTrioCore/Monitoring/SleepControlController.swift` 的 `runLidWorker()`、`applyEnableLidSleep(current:)`、`markLidProtectionLost()`、`shutdown()` 和 `performResidualRecovery()`。

- [ ] 在 `Tests/StatusTrioCoreTests/SleepControlExternalResetTests.swift` 加入假 Helper 用例。先开启合盖防睡眠，再模拟外部重置。恢复写入将系统值设为 `true` 后丢失回复，并让回读失败。断言恢复失败时持久化所有权仍为 `true`。修复前应在此断言失败。
- [ ] 扩展测试覆盖三个清理入口。Helper 在会话内重新可用时清理，正常退出时清理，以及退出时仍失联、下次启动才清理。每条路径都断言最终系统值为 `false`，所有权只在确认关闭后清除。另断言未持有的外部 `disablesleep=1` 不会触发关闭写入。
- [ ] 给 `runLidWorker()` 的 `.retryableFailure`、`.failed` 和 `.blockedByPolicy` 分别保留明确的处理语义。将保护已丢失的 UI 状态更新与清理所有权分开。结果未知时撤销恢复意图，保留 `lidPendingRecovery` 和持久化所有权，走现有有界恢复及退出/启动清理。确认系统值已关闭后清除记录。
- [ ] 运行 `bash scripts/test.sh '(SleepControlExternalResetTests|SleepControlSafetyTests|SleepControlControllerTests)'`。三个测试套件通过，且启动、退出、Helper 重连及外部工具所有权用例都有执行记录。

## 任务 2 · 让合盖计时到期优先于恢复 [P3]

**入口**　同一控制器中的 `lidTimerFired()`、`requestLidState(_:)`、`applyEnableLidSleep(current:)` 和 `finishLidReassertIfNeeded()`。沿用任务 1 的清理语义。

- [ ] 在 `SleepControlExternalResetTests.swift` 用测试时钟暂停恢复的预检读回，再触发计时到期。断言整个过程只有最初的 `setDisableSleep(true)`，恢复读回释放后始终为关闭状态。修复前应观察到第二次开启写入。
- [ ] 加入开启写入已经发出后才到期的用例。确认该写入生效时，现有串行控制器补一次关闭。另覆盖恢复期间用户改设计时、手动关闭、外接电源断开和低电量，确保旧恢复回调不会覆盖新的有效意图。
- [ ] `lidTimerFired()` 对正在恢复的旧会话同样生效，沿用 `requestLidState(false)` 撤销恢复意图。使用当前意图及保留的截止时间，在 Helper 等待返回后、处理已开启的回读结果和发出新开启写入前重检。写入途中到期时，结果已知则按实际状态关闭，结果未知则沿用任务 1 的清理。
- [ ] 重新运行任务 1 的三个测试套件。保留原计时截止时间的用例继续通过，且计时到期后只出现必要的关闭写入。

## 任务 3 · 修复菜单栏实例降级和重新升级 [P2]

**入口**　`Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift` 的编码边界、`Sources/StatusTrioCore/Settings/SettingsStore.swift` 的 `menuBarInstances` 加载和保存，以及 `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift` 的导入导出。

- [ ] 在 `MenuBarInstanceContentTests`、`MenuBarInstancesStoreTests` 和 `MenuBarInstancesTransferTests` 写回归。用包含固定 UUID 的文字实例、混合新旧数据源实例和圆环实例构造配置。断言旧版投影仍含旧版支持的文字、布局、顺序和启用状态。旧版修改文字、重排和删除后重新升级，断言修改可见、被删项没有复活，其余实例的圆环、新数据源和新版样式仍在。现有只写嵌套 `content` 的实现应无法通过首条。
- [ ] 保留 `menuBarInstances.v1` 作为 `v1.12.0` 可读的文字配置。按该版本支持的键和值写出顶层行字段，对旧版无法显示的内容生成可读投影。用 `menuBarInstances.v3` 记录完整配置及生成的旧版投影。新版按实例和元素的稳定 UUID 合并，以旧版投影的变更为准处理旧版能编辑的内容，并从完整版保留新版字段。种子实例、正常编辑以及设置导入走同一个保存边界。
- [ ] 处理迁移和中断。仅有旧键时可读取旧版平铺格式，也可读取当前未发布版本已写入的嵌套格式。两个键保存期间用新版记录保存待写投影和上一份投影。重新加载时，根据旧键匹配上一份、匹配待写值或已经被编辑三种情况，补齐写入、结束保存或合并变更。测试每个中断点及无效旧键，确认正常旧版编辑和可读的完整快照都可恢复。
- [ ] 保留新版备份的完整往返能力。导入旧版备份时继续迁移平铺文字内容。新版备份中的旧版可表示部分同样写出可读的平铺投影，圆环和新版专有字段由新版恢复。覆盖旧版不认识的数据源、动作及混合实例，验证其多个实例能一起解码。同步更新 `docs/settings/settings-inventory.md` 中的存储说明。
- [ ] 运行 `bash scripts/test.sh '(MenuBarInstanceContentTests|MenuBarInstancesStoreTests|MenuBarInstancesTransferTests|MenuBarInstancePresetSeederTests|SettingsPreferenceCatalogTests)'`。在临时目录另用 `git show v1.12.0:Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift` 取得旧解码器，编译探针读候选配置并用旧版格式回写。用新版重新读取后记录配置差异及圆环保留情况。

## 任务 4 · 解析「主色」后再绘制 [P2]

**入口**　`MenuBarMetricColorResolver.sourceColor(for:overrides:batteryContext:darkAppearance:)`、`HardwareRingSceneBuilder.outerRing(progress:color:splitGapProgress:)`、`HardwareDetailView.metricColor(_:)` 和 `HardwareRingMapper.topMarkerColor(for:configuration:metricColors:)`。

- [ ] 在 `MenuBarMetricColorResolverTests`、`HardwareRingSceneBuilderTests` 和 `HardwareRingMapperTests` 加回归。CPU 跟随数据源使用系统前景，面板环和硬件详情切换浅/深色后仍可见，音量和 Wi-Fi 顶部读数使用 `.primary`。对比固定黑色及半透明自定义色。当前实现应出现透明读数或 `.custom(.primaryAdaptive)`。
- [ ] 复用 `IconRGBA.isPrimaryAdaptive` 区分「主色」。菜单栏文字返回现有系统前景表示 `nil`，共享渲染场景使用 `.primary`，SwiftUI 详情曲线使用 `Color.primary`。保存值继续使用现有表示。核对受影响字段在菜单栏和 Dock 的场景输入、更新订阅及缓存键。
- [ ] 运行 `bash scripts/test.sh '(MenuBarMetricColorResolverTests|MenuBarInstanceRendererTests|HardwareRingSceneBuilderTests|HardwareRingMapperTests|Issue30WiFiAlignmentTests|DockIconRendererTests|DockIconRenderCacheTests)'`。保持 Wi-Fi 像素对齐与指纹测试的现有断言。

## 任务 5 · 唤醒修复只运行当前有效的任务 [P3]

**入口**　`Sources/StatusTrioCore/UI/StatusBarController.swift` 的 `scheduleStatusItemRepairAfterWake()` 和 `prepareForSystemSleep()`。

- [ ] 给延迟等待和修复回调加可控测试边界，用普通测试验证通知时序。两次唤醒在 500 毫秒内到达，只让后一次触发一次修复。等待中再次睡眠，修复次数为零。只有一次唤醒，即使另一种通知漏发，也要在完整等待后修复一次。当前 `try?` 吞掉取消的实现应提前执行回调。
- [ ] 在等待取消时直接返回，等待结束后复核任务取消状态及显示休眠状态。有效任务仍使用现有 `repairStatusItemAfterWake()` 的可见性及窗口检查和位置恢复逻辑。
- [ ] 运行 `bash scripts/test.sh '(StatusBarControllerVisibilityTests|StatusItemPlacementTests|StatusItemWakeRepairTests)'`，其中 `StatusItemWakeRepairTests` 为本任务添加的普通测试。候选包验收时再记录一次真实合盖唤醒后的菜单栏位置和第一次点击。

## 任务 6 · 跳过未受 Git 管理的本地技能缓存 [P3]

**入口**　`scripts/check-agent-context.sh` 的 `check_skills()` 和 `--self-test`，以及标准测试入口 `scripts/test.sh`。

- [ ] 给 `--self-test` 添加临时 Git 仓库 fixture。保留一个只含被忽略缓存的目录，同时分别构造已跟踪技能缺少 `SKILL.md`、已暂存的新技能和 frontmatter 名称不匹配。当前实现应将被忽略的缓存误报为缺少 `SKILL.md`。
- [ ] 对 Git checkout 使用索引文件清单建立技能目录集合，并在工作树读 `SKILL.md`，覆盖已跟踪和已暂存内容。对 `--root` 指向的独立文件树保留目录扫描能力。版本控制查询失败时返回明确错误。
- [ ] 运行 `bash scripts/check-agent-context.sh --self-test`、`bash scripts/check-agent-context.sh` 和 `bash scripts/test.sh SleepControlExternalResetTests`。在隔离副本保留相同的忽略缓存验证。普通无过滤流程由下面的 `full` 负责。

## 集成、候选和验收

1. [ ] 比对最新 `origin/main`，检查六项修复都在最终集成树。执行 `git diff --check` 和 `bash scripts/verify-local.sh full`，记录 SHA、工具链、测试失败和跳过项、Release 构建和本地包检查结果。
2. [ ] 在隔离环境逐项重放六个审查场景。用实际 `v1.12.0` 读取并修改新版生成的测试配置，再回到新版验证。若实现改动触及发布链路，补跑 `bash scripts/verify-local.sh release` 的离线验证。
3. [ ] 获得远程操作授权后，对冻结的最终 SHA 运行 Build Candidate。记录 `candidate_run_id`。候选实测覆盖接电的 Mac 合盖与唤醒、Helper 清理、菜单栏首次点击、浅/深色和菜单栏/Dock，以及带旧设置的升级、降级和再次升级。将仍缺少的机型、系统版本及分发覆盖逐项记为待验收。
4. [ ] 用户验收通过后，按授权将 `main` 快进到候选 SHA，并以同一个 `candidate_run_id` 发布。若集成产生新的最终 SHA，对新 SHA 重新验证、构建和验收。发布后核对公开工件和 appcast 与验收包一致。
