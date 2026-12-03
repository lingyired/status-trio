# 设置页观察粒度与首次打开预热（2026-12-03）

## 结论

- 设置窗口不再整店观察 `SystemStatusStore`。根视图和需要实时值的 section 改用
  去重后的小切片订阅（电池、Wi-Fi、音量/输入、亮度、BetterDisplay、蓝牙发现、
  电源连接）；只有图标预览卡继续观察整个 store，因为它们本来就要重画当前图标。
  音量、电池、Wi-Fi 等无关 publish 不再重算整个设置页。
- 首次打开状态面板做一次性预热：启动 8 秒后在后台构建并 layout 一次 summary，
  首次展示直接复用这个 hosting view；15 分钟内没有打开就释放，不是常驻隐藏视图。
  背景 UI 测试启动不预热。
- 高耗能/CPU 详情页的身份解析只取前 128 行（CPU 按占用、内存按 RSS），每次
  采样从“全进程”降到 128 行。网络卡片的节奏由用户的“高占用应用刷新频率”
  设置决定（默认 4 s），仍保留 2 s 最小值，没有用固定 5 s 覆盖用户设置。
- 电池详情页的 High Power Mode 读取缓存能力结果，状态缓存 5 s；Top Apps 倒计时
  环从 20 Hz 降到 10 Hz；设备发现的 60 s sleep 加 10% tolerance。

## 实测数据

本机（Mac15,9，macOS 27.3，Xcode 27.0，release）：

| 项 | 值 |
|---|---|
| 进程身份解析，1192 个进程（改动前路径） | `ps` 约 40 ms；3 个 syscall 约 10.6 ms（未含 responsible PID） |
| 身份解析限 128 行后 | 约 1.25 ms（同机微基准） |
| `nettop -P -L 1` 单次 | 0.17–0.21 s wall，约 40 ms CPU；实际节奏跟随用户设置（默认 4 s） |
| `pmset -g cap` + `pmset -g` 一对 | 约 5 ms wall |
| 预热本身（release，启动后 8.8 s 的 `ColdOpen` 日志） | **117.5 ms**（构建 hosting view + 首次 layout） |
| 预热后的静置 footprint（dev profile：硬件监控模块开启） | 约 78–79 MB；无 profile 的同包约 66 MB（不是干净 A/B） |
| 预热后静置 CPU（同上 profile） | 约 0.0–2.8%，含 2 s 硬件采样 |

首次打开的真实点击延迟本次没有重测：需要 authorized 可见 UI 会话；改动前的
reference 是 release p50 104.7 ms（冷启动）、26.5 ms（5 秒内重开）、36.4 ms
（释放后重开），`sample` 归因约 80 ms 在 `NSHostingView`/AttributeGraph 首次
布局。预热日志会打印实际移走的时长，留待真机验收。

## 改动

- `StatusBarController`：`scheduleFirstOpenPrewarm` / `prewarmFirstOpenContent`，
  与现有 5 秒关闭释放路径兼容；首次展示取消预热和过期任务。
- `AppDelegate`：生产启动时调度；`--background-ui-testing` 下不调度。
- Settings：`SettingsView`、App Icon、Bottom Indicator、Battery、Audio、Network、
  Brightness、Bluetooth、Collection、General、Menu Bar Instances 改为按值订阅。
- `TopAppCommandReaders`：CPU/内存 reader 增加 `rowLimit`（默认 128），先排序
  再解析身份；补了行数上限测试。
- `TopAppsService`：network 保持 2 s 最小值，按用户设置运行；相关测试同步。
- `HighPowerModeSystemReader`：能力永久缓存、状态 5 s TTL；线程安全，带测试重置口。
- `TopAppsListView`：倒计时环 10 Hz。
- `AppleDeviceDiscoveryController`：60 s 刷新 sleep 加 10% tolerance。

## 验证

- `bash scripts/verify-local.sh full`：exit 0（最终工作树，包含上述改动）。
- 聚焦测试：`TopAppCommandReaderTests`、`TopAppsServiceTests`、
  `AppleDeviceDiscoveryControllerTests`、`HighPowerModeCommandTests`、
  `TopAppsPanelDemandTests`、`SettingsViewTests`。
- 开发版：`Panel Warmup`，bundle id
  `com.lingsmbp.StatusTrio.dev.panel-warmup-settings`；启动后设置窗口/面板需真机验收。

## 未做

- 没使用可见 UI 自动化点击面板；首次打开的实际端到端延迟留给用户验收。
- 设置页在真实音量拖动下的 CPU 没有重新采；改动前同一场景的参考值是 8.7%
  （`issue-263-volume-cpu-findings.md`），本次是观察粒度改造，需要真机确认。
- 未做签名/公证/发布验证以外的正式发布动作。
