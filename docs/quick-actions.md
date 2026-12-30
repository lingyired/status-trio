# 快捷操作（Quick Actions）

状态面板的快捷操作网格（#295 起，`#395` 扩展）。本页记录当前注册的 Action、
交互约定、配置存储、可用性条件与权限边界；实现位置在
`Sources/StatusTrioCore/UI/QuickActionsCardView.swift` 与
`Sources/StatusTrioCore/UI/QuickActionTilePresentation.swift`。

## 1. Action 注册表

Action ID 是稳定标识，持久化在 `SettingsStore.quickActionOrder` / `quickActionIDs` 中参与迁移，
因此重命名需要迁移。

| Action ID | 名称 | 交互 | 状态来源 | 执行方式 | 权限 |
|---|---|---|---|---|---|
| `keepScreenAwake` | 保持屏幕常亮 | 定时开关 | `SleepControlController.isPreventingDisplaySleep` | 本地 `PreventUserIdleDisplaySleep` assertion | 无 |
| `keepSystemAwake` | 保持系统唤醒 | 定时开关 | `SleepControlController.isPreventingSystemSleep` | 本地 `PreventUserIdleSystemSleep` assertion（等价 `caffeinate -i`） | 无 |
| `lidSleepOff` | 合盖不睡眠 | 定时开关 | `SleepControlController.isPreventingLidSleep` | privileged helper：`pmset -a disablesleep` | 特权辅助程序 |
| `lowPowerMode` | 低电量模式 | 互斥模式开关 | `LowPowerModeController.isLowPowerMode` | privileged helper：系统 Low Power Mode | 特权辅助程序 + `controlsLowPowerMode` 授权 |
| `highPowerMode` | 高电量模式 | 互斥模式开关 | `HighPowerModeController.isHighPowerMode` | privileged helper：系统 High Power Mode | 特权辅助程序 + 机型支持 + 接通电源 |
| `appearanceMode` | 深色模式 | 开关（右键：开 / 关 / 自动） | `SystemAppearanceController.isDark / isAutomatic` | SkyLight `SLSSetAppearanceThemeLegacy` / `SLSSetAppearanceThemeSwitchesAutomatically` | 无 |
| `nightShift` | 夜览 | 即时开关 | `NightShiftController.isEnabled` | CoreBrightness `CBBlueLightClient` 的 `setEnabled:` | 无 |
| `lockScreen` | 锁屏 | 一次性命令 | `SessionActionController.isLockAvailable` | 私有 `login.framework` 的 `SACLockScreenImmediate`（运行时解析） | 无 |
| `screenSaver` | 屏幕保护 | 一次性命令 | `SessionActionController.isScreenSaverAvailable` | 打开系统 `ScreenSaverEngine.app` | 无 |

低电量 / 高电量同时出现在两处：电池摘要行（可在 设置 › 电池 › 电量模式 关闭
「电量模式」，关闭后快捷操作里仍可用）和快捷操作网格。它们是同一个系统开关的两个互斥状态，但 UI 上保持两个独立按钮：
点击一个会立即压制另一个的高亮，等 helper 回读后两者收敛到同一状态；再次点击
已经选中的模式回到 Automatic。不提供第三个「自动」按钮。

`appearanceMode`、`nightShift`、`lockScreen`、`screenSaver` 是可选 Action：
全新安装只勾选默认的 4 个，这些在设置列表里默认不勾选；已存在的用户升级后它们
会被追加到列表末尾并保持未勾选，不会自己出现在面板上。

`keepSystemAwake` 同样默认不勾选：它是 #395 新增的本地 assertion，没有旧版
对应开关可继承，因此不随升级或全新安装自动出现，由用户自己勾选。

## 2. 面板交互

- 左键：执行 / 切换。定时类按上次选择的时长启动；模式类切换 Power Mode；
  再次点击当前已开启的定时类按钮会关闭它。
- 右键（或触控板辅助点按）：原生 Context Menu。定时类只提供时长选择，
  **只更新预设**（若正在运行则按新时长重新计时），不会因为选时长而意外启动。
  外观类（tile 显示为「深色模式」）提供 `开 / 关 / 自动`（当前项打勾）；夜览和一次性命令没有菜单。
  模式类没有时长菜单，也不显示 `…`。
- 一次性命中类（锁屏、屏幕保护）：左键立即执行，没有开关状态，副标题显示
  `点按执行`；失败或入口不存在时显示 `切换失败` / `此 Mac 不支持`。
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
3. 两者都不存在 → 从默认勾选列表（`keepScreenAwake`、`lidSleepOff`、
   `lowPowerMode`、`highPowerMode`）开始，按旧的 `showsKeepScreenButton` /
   `showsLidSleepButton` 是否为 `false` 去掉对应 Action；`keepSystemAwake`
   不在默认勾选列表里，再写入完整顺序。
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
- 合盖不睡眠的电池选项与特权辅助程序状态沿用原设置页。

## 5. 保持系统唤醒（#395）

- `PreventUserIdleSystemSleep` assertion：屏幕仍可按系统设置熄灭，系统不会因
  用户空闲进入睡眠。
- 全新安装与旧版升级都默认不勾选，需要用户在「快捷操作」列表里自己打开。
- 电池 / 外接电源均可用；不沿用合盖不睡眠的「低电量自动关闭」策略。
- assertion 在关闭、到点、`stop()`、App 退出时释放；创建失败时不保留假开启
  状态，`lastError` 记录原因。
- 与合盖不睡眠的区别：后者通过 privileged helper 写 `pmset disablesleep`，
  需要管理员授权且会持久化；前者只是本进程持有的 IOKit assertion，程序退出
  即失效，不需要 helper。

### 5.1 不限时开关跨更新恢复（#470）

- 三个保持唤醒开关在「不限时」且已开启时，把用户意图记入本机
  `UserDefaults`（`sleepControl.keepsDisplayAwakeUnlimited` /
  `sleepControl.keepsSystemAwakeUnlimited` /
  `sleepControl.keepsLidAwakeUnlimited`）。关闭、改为有限时长、定时到点、
  拔电或低电量自动关闭都会清除对应记录；有限时长不跨启动恢复。
- 三个快捷操作上次选的时长档位同样存入本机 `UserDefaults`
  （`sleepControl.displayTimer` / `sleepControl.systemTimer` /
  `sleepControl.lidTimer`），无论开关是否正在运行、即使重新启动也会保留，
  下次点开快捷操作默认沿用；非法值回退到「不限时」。有限时长的运行状态不会
  跨启动恢复，只保留档位预设。
- 更新或重启后：屏幕 / 系统唤醒重新获取本地 assertion；合盖不睡眠等待
  helper 版本探测完成，并在当前供电策略允许时通过原有串行 worker 重新写入、
  回读确认。如果本地仍留有本 App 自己的 `disablesleep` 残留且意图为开启，
  直接认领为活动会话，不先写回 0。
- 正常退出仍会释放 assertion 并清理 `disablesleep`，但保留不限时意图供下次
  启动恢复。这些运行态记录不进入设置导出 / 导入。

## 6. 无快捷指令的系统动作

深色模式和夜览都不依赖「快捷指令」App，也不需要辅助功能 / 自动化授权。

### 6.1 深色模式（SkyLight）

- `SkyLight.framework` 的 `SLSGetAppearanceThemeLegacy()` /
  `SLSSetAppearanceThemeLegacy(_:)` 读写当前主题，
  `SLSGet/SetAppearanceThemeSwitchesAutomatically(_:)` 读写「自动」策略；
  `SystemAppearanceController` 通过 `dlopen` + `dlsym` 在运行时解析，四个符号
  缺一即视为不可用并显示「此 Mac 不支持」，不会崩溃。
- 系统版本门限：仅 `majorVersion >= 13` 才尝试加载；符号都是 10.14 起就存在的
  私有入口，运行时解析让未来版本移除或改名时安全降级。
- 写入后统一回读；回读与目标不一致时保留系统实际状态，并在 150ms 后复核一次
  再报错，避免系统慢半拍时把状态回滚成旧的，不伪造开关。
  选择开 / 关会先关闭「自动」再设置主题；选择「自动」只改策略。
- 写入后补发一次 `AppleInterfaceThemeChangedNotification`：系统自己也会发，
  但个别 app 收到通知时读到的仍是旧外观、会一直画旧的；补发一次让它重读。
- 未使用 AppleScript / System Events，因此不会弹「自动化」权限请求。

### 6.2 夜览（CoreBrightness）

- `CBBlueLightClient` 来自 `CoreBrightness.framework`。调用前先用 Objective-C
  运行时校验：方法参数个数、返回类型必须是 `BOOL`（`B` 或 `c`）、`setEnabled:`
  的参数必须是 `BOOL`；`supported` 存在时必须返回 true。
- `getBlueLightStatus:` 的结构体布局不硬编码：`NightShiftStatusBufferLayout`
  从方法类型编码（当前 macOS 为 `^{?=BBBi{?={?=ii}{?=ii}}QB}`）解析前两个
  `BOOL` 字段的大小 / 对齐，`enabled` 取第二个 `BOOL`（当前偏移 1，整个结构
  40 字节 / 8 字节对齐）。布局不符或结构体过大直接拒绝，避免越界读。
- 同样要求 macOS 13+；框架、类、方法签名或布局任一不满足时 `isSupported=false`，
  tile 显示不支持，写入不执行。
- 写入后回读确认；失败时保留最后一次观测值并记录错误。

### 6.3 锁屏与屏幕保护

- 锁屏用 `login.framework` 的 `SACLockScreenImmediate`，运行时 `dlopen` /
  `dlsym` 解析；符号缺失时 tile 显示不支持。它和系统菜单的「锁定屏幕」是同一
  入口，要求 macOS 13+，不需要辅助程序。
- 屏幕保护打开系统自带
  `/System/Library/CoreServices/ScreenSaverEngine.app`；只启动屏保，是否随即
  要求密码取决于系统「进入屏保后需要密码」设置，与锁屏语义不同。
- 两者都是一次性命令：不持久化 on/off，不参与设置导出。

### 6.4 未纳入 Focus

专注模式没有公开的写入 API（`INFocusStatusCenter` 只读），非快捷指令方案只能
走私有通知中心或 UI 自动化，因此本期不注册 Focus Action；设置页也不会出现它。

## 7. 验证

- `Tests/StatusTrioCoreTests/QuickActionsTests.swift`：迁移 / 顺序 / 持久化、
  系统唤醒 assertion 生命周期、tile 状态与可用性、网格列数。
- `Tests/StatusTrioCoreTests/SleepKeepAwakePersistenceTests.swift`：不限时开关
  跨启动恢复、有限时长与手动关闭不恢复、合盖恢复等待 helper / 供电策略，
  以及三个时长档位预设的跨启动保留与非法值回退。
- `Tests/StatusTrioCoreTests/SystemAppearanceNightShiftTests.swift`：外观 /
  夜览 controller 的注入 fake、写入回读、失败保留状态、CoreBrightness 布局解析
  （真实编码 + 非法编码）、tile 副标题，以及只读的运行时探针（符号缺失时 skip）。
- `bash scripts/test.sh 'QuickActions'`、`bash scripts/test.sh 'SleepControl'`。
- 交付前 `bash scripts/verify-local.sh full`（涉及状态、并发、面板与 helper 边界）。
- 真机人工验收（后台模式记为 **NOT RUN**）：保持系统唤醒时屏幕能按系统设置
  熄灭、系统不因空闲睡眠；电池与接电切换；合盖不睡眠的 helper 缺失 / 未授权 /
  需要更新状态；退出 App 后 assertion 与 `disablesleep` 的清理。
