# 盒盖过夜后「假死」的代码防御

这是对用户反馈「盒盖过夜后第二天无反应、退出重开才恢复」的防御性改动。它不是
对某个已确认单点根因的修复，而是把两类在睡眠/唤醒路径上最可能把主线程或菜单栏
状态卡死的工作，移出危险路径并加上恢复动作。

## 1. 电池读取移出主线程

`BatteryMonitor.refresh()` 原先在 MainActor 上同步调用
`IOPSCopyPowerSourcesInfo()` / `IOPSCopyPowerSourcesList()`。这两个 API 是到
`powerd` 的同步 IPC；`powerd` 在睡眠唤醒或异常时若暂时不响应，主线程会一直
卡在调用里，和 #122（locationd）、#259、VPN 行（configd）属于同一类问题。
这会直接表现为 app 假死，而新进程重启后新建的 XPC 连接又正常。

现在：

- `IOPSBatteryReader.performsBlockingIPC == true`，读取在专用 utility queue 上执行；
- `ReadWatchdog` 默认 2 秒超时；超时后放弃旧队列、换新队列重试（旧 block 不能取消）；
- 连续事件合并为一次在途读 + 一次跟进读，不会堆积；
- 测试用 reader 保持同步路径，行为测试不受影响；
- 新增 `testBlockingBatteryReadRunsOffMainThread` 证明阻塞读不占用主线程。

## 2. 菜单栏图标与状态面板的唤醒恢复

macOS 26/27 上，菜单栏 `NSStatusItem` 在显示拓扑变化或睡眠唤醒后可能失去
backing window，图标还在但点击无反应；状态面板也可能停在不可见但 `isShown`
的状态，吞掉下一次点击（社区对应：CodexBar #997、Wooshy 的 phantom menu bar
windows workaround）。

现在 `StatusBarController` 在 `store.$isDisplayAsleep` 的睡眠/唤醒边沿上：

- 进入睡眠时关闭状态面板/详情面板，清除 `isPopoverClosing`、hover 和点击闸门；
- 唤醒时检查主 `NSStatusItem`：若 `button?.window == nil`，用
  `isVisible = false → true` 重新安装并恢复图标；
- `MenuBarInstancesController.repairDetachedItems()` 对可见的圆环实例做同样处理；
- `SystemStatusStore.systemWakeGeneration` 在所有系统唤醒后触发一次延迟 500ms
  的同类检查，即使 `screensDidSleep` 通知丢失也能覆盖；
- 首次的 `isDisplayAsleep == false` 不触发修复，避免启动早期误重装。

## 3. 边界

这些防御不会掩盖真正的死锁：如果用户仍能复现，现场 `sample StatusTrio 10` 会
显示主线程是否还卡在某个同步 API；`log show`（`StatusBarLifecycle` /
`battery` / `SleepControl`）会记录状态项重装、电池读超时和睡眠控制事件。
若样本显示的是新的阻塞点，应按同一套「专用队列 + watchdog + 合并」模式继续处理。

参考：

- WebKit bug 318319：macOS 26/27 屏幕参数变化在 UI 进程主线程同步收集属性，
  睡眠/唤醒时容易卡 5 秒以上；
- Chromium review：`IOPSCopyPowerSourcesInfo` 应放在 worker pool，而不是 UI 线程；
- CodexBar #997：外部显示器移除后 `NSStatusItem` 仍绑定旧屏幕，需重新 materialize；
- Wooshy release note：macOS 27 唤醒/合盖会产生 phantom menu bar windows。
