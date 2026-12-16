# Issue #435 — 合盖不睡眠被外部重置后的状态漂移

## 根因

`pmset -a disablesleep` 是系统级持久设置，其他电源管理工具可以在 Status Trio
不知情的情况下把它改回 `0`。旧实现只在开启时读取一次，把
`isPreventingLidSleep = true` 当作会话事实；外部改写后，开关仍显示开启，
合盖时系统却会真的睡眠（实测与 UU Remote 同时运行时约 10 分钟被改写一次）。

## 事件来源

`powerd` 会在电源偏好变化时发布 Darwin notify key
`com.apple.system.powermanagement.prefschange`。Status Trio 通过
`PowerManagementNotificationMonitor` 监听它，不新增轮询：

- 通知突发（外部工具常连续启动多个 `pmset`）用 0.5 秒 debounce 合并为一次读取；
- 供电来源变化（`SleepControlController.updatePowerState`）也会触发一次读取；
- 系统唤醒（`NSWorkspace.didWakeNotification`）后延迟 1 秒读取，等待 helper 就绪。
- 会话进行中还有 30 秒一次的低频兜底读回，只在 App 持有有效合盖会话时运行，
  关闭、定时结束或退出时立即取消（与 Insomnia/Lidless 的做法一致）。
- 打开状态面板时立即读一次，避免面板刚打开的一瞬间还显示旧状态。

## 判定与恢复

只有「用户仍希望开启 + 本 App 持有会话 + helper 可用 + 供电策略允许」时才恢复：

1. 读取实际 `SleepDisabled`；为 `1` 则无需处理。
2. 实际为 `0` 时，先把开关如实置为关闭，再通过现有串行 worker 写回 `1`。
3. 恢复前保存 `lidTimer` / `lidExpiry`，恢复成功后按原截止时间重新调度；不会
   把 30 分钟定时重置成新的 30 分钟。
4. 写回失败时开关保持关闭，`lidProtectionLost` 置为真，面板显示
   「合盖不睡眠被其他程序关闭，且未能恢复，保护已失效」并记录 `DS-E1`。
5. 手动关闭、定时结束、低电量/拔电策略仍走原有 `requestLidState(false)`，
   会取消进行中的恢复并优先关闭。

## 覆盖

`SleepControlExternalResetTests` 覆盖：

- 供电来源变化触发的读回与恢复；
- `prefschange` 通知触发的恢复；
- 系统唤醒触发的恢复；
- 恢复失败后的保护失效提示与所有权清理；
- 手动关闭压过在途校验，迟到的读取不会重新开启；
- 无活动会话时通知不会产生 helper 读取。

## 社区参考

- Lidless（MIT）issue #21：同样的「外部改动 `SleepDisabled` 后开关变陈旧」问题，
  其修复方向也是定期读回并对账，而不是继续信任内存状态。
- Insomnia（MIT）：会话中每 30 秒读一次 `SleepDisabled`，发现被改回 0 时重新
  写回 1，并用 journal + launchd backstop 兜底；与本实现的会话内读回一致。
- Vigil（MIT）：README 记录 UU Remote 约每 10 分钟重写一次休眠设置，并在检测到
  外部覆盖时提示用户；其守护进程按意图重新施加设置。
- Sleepless（MIT）issue #13：合盖过夜后 Wi-Fi 掉线不重连、表现像「睡死」，属于
  另一类合盖过夜问题，不是本 issue 的状态漂移。

## 与「盒盖过夜后假死」反馈的关系

两者不是同一个缺陷。#435 是「开关显示开启、实际 `SleepDisabled` 已被外部改成
0」的状态漂移；用户反馈的「假死、无反应、退出重开才恢复」是进程/界面层无响应，
典型原因是主线程被同步系统调用卡住、菜单栏 status item 在显示拓扑变化后失效，
或合盖过夜本身进入了异常睡眠/唤醒路径。若外部重置恰好发生在合盖期间，本修复会
在读回后重新施加 `disablesleep`，从而避免「以为开着、实际睡着」这一条触发链；
但如果应用在整夜保持 `SleepDisabled = 1` 的情况下仍然无响应，则仍需要现场
`sample StatusTrio`、`log show`（subsystem `com.lingsmbp.StatusTrio`）和
`pmset -g log` 才能定位，不能归到本 issue 解决。

同批提交还加入了针对这类反馈的防御性改动，详见
[`docs/lid-overnight-hang-defense.md`](lid-overnight-hang-defense.md)。
