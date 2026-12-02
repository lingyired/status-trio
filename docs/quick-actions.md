# 快捷操作（Quick Actions）

状态面板的快捷操作网格（#295 起，`#395` 扩展）。本页记录当前注册的 Action、
交互约定、配置存储、可用性条件与权限边界；实现位置在
`Sources/StatusTrioCore/UI/QuickActionsCardView.swift` 与
`Sources/StatusTrioCore/UI/QuickActionTilePresentation.swift`。

## 1. Action 注册表

Action ID 是稳定标识，持久化在 `SettingsStore.quickActionIDs` 中参与迁移，
因此重命名需要迁移。

| Action ID | 名称 | 交互 | 状态来源 | 执行方式 | 权限 |
|---|---|---|---|---|---|
| `keepScreenAwake` | 保持屏幕常亮 | 定时开关 | `SleepControlController.isPreventingDisplaySleep` | 本地 `PreventUserIdleDisplaySleep` assertion | 无 |
| `keepSystemAwake` | 保持系统唤醒 | 定时开关 | `SleepControlController.isPreventingSystemSleep` | 本地 `PreventUserIdleSystemSleep` assertion（等价 `caffeinate -i`） | 无 |
| `lidSleepOff` | 合盖不睡眠 | 定时开关 | `SleepControlController.isPreventingLidSleep` | privileged helper：`pmset -a disablesleep` | 特权辅助程序 |
| `lowPowerMode` | 低电量模式 | 互斥模式开关 | `LowPowerModeController.isLowPowerMode` | privileged helper：系统 Low Power Mode | 特权辅助程序 + `controlsLowPowerMode` 授权 |
| `highPowerMode` | 高电量模式 | 互斥模式开关 | `HighPowerModeController.isHighPowerMode` | privileged helper：系统 High Power Mode | 特权辅助程序 + 机型支持 + 接通电源 |

低电量 / 高电量是同一个系统开关的两个互斥状态，但 UI 上保持两个独立按钮：
点击一个会立即压制另一个的高亮，等 helper 回读后两者收敛到同一状态；再次点击
已经选中的模式回到 Automatic。不提供第三个「自动」按钮。

## 2. 面板交互

- 左键：执行 / 切换。定时类按上次选择的时长启动；模式类切换 Power Mode；
  再次点击当前已开启的定时类按钮会关闭它。
- 右键（或触控板辅助点按）：原生 Context Menu。定时类只提供时长选择，
  **只更新预设**（若正在运行则按新时长重新计时），不会因为选时长而意外启动。
  模式类没有时长菜单，也不显示 `…`。
- 右上角 `…` 只在确实有右键菜单的按钮上出现；Tooltip 写明左键 / 右键行为。
- 状态副标题：未开启显示 `已关闭` 或 `默认 30m`；运行中显示剩余时间；
  不限时显示 `不限时`；写入中显示 `正在切换…`；不可用显示具体原因
  （需要电源 / 辅助程序不可用 / 辅助程序需要更新 / 此 Mac 不支持）。
- 倒计时只有一个低频 `TimelineView`（15 秒），且只在至少一个有限时长 Action
  运行时存在；空闲面板不创建任何轮询。
- 网格使用自适应列宽：330pt 面板下为 3 列正方形，宽度不足时自动减少列数。

## 3. 配置与迁移

| 存储键 | 含义 |
|---|---|
| `quickActionOrder` | 设置页单张列表的完整顺序（含未勾选的 Action） |
| `quickActionIDs` | 其中已勾选（显示在面板）的 Action，按列表顺序排列；空 = 网格隐藏 |
| `quickActionConfigurationVersion` | 迁移版本标记（当前为 2） |
| `showsKeepScreenButton` / `showsLidSleepButton` | 旧版本的两个显示开关，仅作为迁移输入保留 |

迁移规则（`SettingsStore.resolvedQuickActionConfiguration`）：

1. `quickActionOrder` 已存在 → 以它为准；丢弃未知 / 重复 ID，新版本新增的
   Action 追加到末尾；已勾选项按该顺序过滤 `quickActionIDs`。
2. 只有 v1 的 `quickActionIDs`（已启用列表）→ 把它作为顺序开头，其余目录
   Action 追加在后，勾选状态保持原样。
3. 两者都不存在 → 从默认列表开始，按旧的 `showsKeepScreenButton` /
   `showsLidSleepButton` 是否为 `false` 去掉对应 Action，再写入完整顺序。
4. 迁移幂等：第二次启动不会再次合并旧值；旧键保留但不再参与。

`showsKeepScreenButton` / `showsLidSleepButton` 现在是 `quickActionIDs`
的计算桥接（get/set），继续服务语义目录与开发 Profile，不再单独持久化。

快捷操作配置**不进入**设置导出 / 导入（`SettingsPreferenceCatalog`）：它是面板
布局（与模块顺序同类），不是可移植偏好。运行态（开关、剩余时间、helper
所有权标记）同样不属于可导出设置。

## 4. 设置页

设置侧边栏的「保持唤醒」已更名为「快捷操作」（内部 section 标识保持
`.keepAwake` 不变）。页面包含：

- 面板总开关（`PopupSection.quickActions` 整体显示）。
- **快捷操作列表**：所有 Action 在同一张列表里。勾选 = 显示在状态面板，
  取消勾选 = 从面板移除但保留列表位置；拖动调整整张列表的顺序，面板网格按
  勾选项过滤后跟随该顺序。不再有单独的「操作库」或第二张列表。
- **系统快捷指令设置**：外观 / Night Shift / 专注模式所需快捷指令的名称与
  配置状态。
- 合盖不睡眠的电池选项与特权辅助程序状态沿用原设置页。

## 5. 保持系统唤醒（#395）

- `PreventUserIdleSystemSleep` assertion：屏幕仍可按系统设置熄灭，系统不会因
  用户空闲进入睡眠。
- 电池 / 外接电源均可用；不沿用合盖不睡眠的「低电量自动关闭」策略。
- assertion 在关闭、到点、`stop()`、App 退出时释放；创建失败时不保留假开启
  状态，`lastError` 记录原因。
- 与合盖不睡眠的区别：后者通过 privileged helper 写 `pmset disablesleep`，
  需要管理员授权且会持久化；前者只是本进程持有的 IOKit assertion，程序退出
  即失效，不需要 helper。

## 6. 验证

- `Tests/StatusTrioCoreTests/QuickActionsTests.swift`：迁移 / 顺序 / 持久化、
  系统唤醒 assertion 生命周期、tile 状态与可用性、网格列数。
- `bash scripts/test.sh 'QuickActions'`、`bash scripts/test.sh 'SleepControl'`。
- 交付前 `bash scripts/verify-local.sh full`（涉及状态、并发、面板与 helper 边界）。
- 真机人工验收（后台模式记为 **NOT RUN**）：保持系统唤醒时屏幕能按系统设置
  熄灭、系统不因空闲睡眠；电池与接电切换；合盖不睡眠的 helper 缺失 / 未授权 /
  需要更新状态；退出 App 后 assertion 与 `disablesleep` 的清理。
