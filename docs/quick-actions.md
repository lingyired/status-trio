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
| `appearanceMode` | 外观模式 | Shortcut 命令 | Shortcut 执行结果 | `/usr/bin/shortcuts run` → `Status Trio Appearance` | 用户创建 macOS Shortcut |
| `nightShift` | Night Shift | Shortcut 命令 | Shortcut 执行结果 | `/usr/bin/shortcuts run` → `Status Trio Night Shift` | 用户创建 macOS Shortcut |
| `focusMode` | 专注模式 | Shortcut 命令 / 选择器 | Shortcut 执行结果 | `/usr/bin/shortcuts run` → `Status Trio Focus` | 用户创建 macOS Shortcut |

外观、Night Shift 和专注模式作为独立按钮显示在「系统」分类中，执行层使用 macOS 自带 Shortcuts。每个 Action 对应一个固定名称的用户快捷指令；左键运行快捷指令，右键打开 Shortcuts App 进行配置。按钮展示快捷指令的配置与执行结果，不会把上次执行状态冒充为当前系统状态。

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
| `quickActionIDs` | 已启用 Action 的有序列表（空列表 = 整个网格隐藏） |
| `quickActionConfigurationVersion` | 一次性迁移版本标记 |
| `showsKeepScreenButton` / `showsLidSleepButton` | 旧版本的两个显示开关，仅作为迁移输入保留 |

迁移规则（`SettingsStore.resolvedQuickActionIDs`）：

1. `quickActionIDs` 已存在 → 以它为准；丢弃未知 / 重复 ID，保留顺序。
2. 不存在 → 从默认列表开始，按旧的 `showsKeepScreenButton` /
   `showsLidSleepButton` 是否为 `false` 去掉对应 Action，然后写回。
3. 迁移幂等：第二次启动不会再次合并旧值；旧键保留但不再参与。

`showsKeepScreenButton` / `showsLidSleepButton` 现在是 `quickActionIDs`
的计算桥接（get/set），继续服务语义目录与开发 Profile，不再单独持久化。

快捷操作配置**不进入**设置导出 / 导入（`SettingsPreferenceCatalog`）：它是面板
布局（与模块顺序同类），不是可移植偏好。运行态（开关、剩余时间、helper
所有权标记）同样不属于可导出设置。

## 4. 设置页

设置侧边栏的「保持唤醒」已更名为「快捷操作」（内部 section 标识保持
`.keepAwake` 不变）。页面包含：

- 面板总开关（`PopupSection.quickActions` 整体显示）。
- **已启用**：可拖动排序、逐项取消；顺序即面板网格顺序。
- **操作库**：按「保持唤醒 / 电源模式」分类，可展开 / 收起；当前 Mac 或
  当前授权下不可用的 Action 会禁用并说明原因。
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


## 7. 系统控制快捷指令

macOS 没有向普通第三方 App 提供外观、Night Shift 和专注模式的通用公开写入 API。Status Trio 不通过私有偏好键、私有框架或辅助功能 UI 自动化修改这些系统设置，而是使用 Apple 支持的 `/usr/bin/shortcuts` 命令行接口运行用户创建的快捷指令。

在 macOS「快捷指令」App 中创建以下三个快捷指令，名称需要完全一致：

| 快捷指令名称 | 应添加的 Apple 动作 | 建议行为 |
|---|---|---|
| `Status Trio Appearance` | Set Appearance（设定外观） | 切换浅色 / 深色；Auto 仍需到系统设置 → 外观中选择 |
| `Status Trio Night Shift` | Set Night Shift（设定夜览） | 切换 Night Shift；需要 macOS 13.3 或更新版本 |
| `Status Trio Focus` | Choose from Menu + Set Focus（设定专注模式） | 为勿扰、工作、个人、睡眠及自定义模式分别建立菜单项，并提供关闭选项 |


建议的快捷指令结构：

- `Status Trio Appearance`：添加一个 Set Appearance 动作并选择 Toggle。它只负责浅色 / 深色切换；macOS Shortcuts 的该动作不提供 Auto，用户需在系统设置 → 外观中选择 Auto。
- `Status Trio Night Shift`：添加一个 Set Night Shift 动作并选择 Toggle。该动作要求 macOS 13.3 或更新版本；旧系统的按钮会显示版本要求并禁用。
- `Status Trio Focus`：先添加 Choose from Menu，为每个用户需要的专注模式添加一个菜单项，在各分支使用 Set Focus 指定对应模式；再添加一个关闭当前专注模式的选项。专注模式列表由用户在快捷指令中配置，因此可覆盖本机自定义模式。

建议每个快捷指令末尾添加一个「文本」动作，输出本次执行结果（如 `Dark`、`On`、`Work`），Status Trio 会把返回文本显示在对应按钮下方。没有输出时显示「已执行」。这只是最近一次 Shortcut 的结果，不代表 Status Trio 能持续读取系统当前状态；用户从控制中心或系统设置另行修改后，按钮不会自行推断状态。

- 首次点击尚未创建的快捷操作会打开 Shortcuts App。
- 右键 / 触控板辅助点按按钮会打开 Shortcuts App；按钮右上角的省略号提示这一能力。
- 不需要额外 Accessibility 权限或特权 Helper。
- 官方命令行支持通过 `shortcuts list` 列出已安装快捷指令，并通过 `shortcuts run "名称"` 执行快捷指令。
