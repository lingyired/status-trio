# 连接电源时强制放电（SMC 适配器开关）—— 设计文档

> 状态：**方案已在真机验证，待实现**
> 验证环境：macOS 15.8.3（Build 24H241），MacBook Pro `Mac15,9` / Apple M3 Max
> 编写时间：2026-11-29
> 相关：`docs/privileged-helper.md`、`docs/charge-to-full-now-poc.md`

## 1. 背景与目标

macOS 原生「充电上限 / 优化电池充电」**只阻止继续充电，不会主动放电**。因此当电池停在
目标值之上（例如 83%，而目标是 80%）时，接着电源不会自行降下来。

一个常见诉求：**连着电源，但让电量回落到指定目标**（校准、控温、或就是想压到 80%）。
本方案提供：

- **目标**：一个「手动一键放电到 X%（默认 80%）」的能力——连接电源时临时断开适配器 →
  机器改走电池 → 到达目标 / 下限 / 超时 → 恢复适配器。全程**可恢复、防呆、崩溃可自愈**。
- **非目标**：
  - 不做「高于上限放电、低于下限充电」的自动化策略（本期不实现，见 §10）。
  - 不改变固件层面的充电上限（`bfD0` 等），放电只影响当前这一次。

## 2. 可行性结论

**可行，且本机只有这一条可用路径**：写 SMC 键 **`CHIE`** 关闭适配器输入，让机器在
「已接电源」状态下走电池。

补充：原生 `powerd` 手动充电上限（`PowerUI.framework` / `PowerUISmartChargeClient.setMCLLimit`）
需要 **macOS 26.4+**，本机 15.8.3 不具备；且其下限为 80%、接受范围有限。故本期只考虑 SMC。

## 3. 机制原理

| 键 | 类型 | 语义 |
| --- | --- | --- |
| `CHIE` | `hex_` 1 字节 | `0x00`=适配器开启（默认）；`0x08`=断开适配器 |
| `CH0J`（回退） | `ui8` 1 字节 | `0x00`=开启；`0x01`=断开适配器 |

- **写 `CHIE=0x08`**：约 2 秒内 IOPS `ExternalConnected` 变 `No`、`pmset` 转
  `Now drawing from 'Battery Power'`、`B0AC` 出现负电流（放电电力约等于整机功耗）。
- **写 `CHIE=0x00`**：恢复适配器，`ExternalConnected` 回 `Yes`。
- **权限**：SMC 读无需特权；**SMC 写必须 root**（非 root 写返回 `kIOReturnNotPrivileged`
  `0xE00002C1`）。因此必须经特权 helper 执行。
- **屏幕变暗**：切到电池供电时，若电池功耗档 `lessbright=1`（"电池供电时稍微调暗屏幕"），
  显示器会套用电池亮度档而变暗。放电期间临时 `pmset -b lessbright 0` 即可消除。
- **收尾顺序**（关键）：恢复时必须先 `CHIE=00` 接回适配器，**等 `ExternalConnected=Yes`
  真正回到 AC 之后**再恢复 `lessbright`。否则在"电池→AC"过渡的 ~1 秒窗口里
  `lessbright=1` 已生效，会闪一下变暗。

## 4. 真机验证记录（2026-11-29）

### 4.1 只读能力探测（AppleSMC，command 9/5）

| 键 | 结果 | 说明 |
| --- | --- | --- |
| `CHIE` | ✅ 存在，`hex_` 1B，值 `00` | 首选适配器开关 |
| `CH0J` | ✅ 存在，`ui8` 1B，值 `00` | 回退适配器开关 |
| `CH0B`/`CH0C`/`CH0I`/`CHWA`/`CHTE` | ❌ `0x84` 不存在 | 老式充电/适配器键已被本固件移除 |
| `bfF0`=`02` / `bfD0`=`0x50`(80) / `bfE0`=`0x4e`(78) | ✅ | 固件级充电上限在生效（按在 80/78） |
| `B0AC`/`B0AV`/`PDTR`/`ACLC` | ✅ | 电池电流/电压、适配器功率、适配器 LED |

### 4.2 受控放电（`CHIE=08`，约 8 秒，自动恢复）

| 阶段 | `pmset` | `ExternalConnected` | `B0AC` | `PDTR` |
| --- | --- | --- | --- | --- |
| 基线 `CHIE=00` | AC Power | Yes | 0 mA | ~11.5 W |
| 写 `CHIE=08` 后 | Battery Power / discharging | **No** | ≈ -0.7 ~ -0.9 A | **~0.17 W** |
| 结束 `CHIE=00` | 回 AC Power | Yes | — | 恢复 |

结论：`CHIE` 开关**有效且可逆**，切换在 2 秒内完成。

### 4.3 显示变暗修复验证

1. 放电期间 `lessbright=0` → **不变暗** ✅
2. 结束瞬间仍会闪暗一次 → 定位为**恢复顺序**问题（先恢复 `lessbright` 才切回 AC）。
3. 改为「`CHIE=00` → 轮询等 `ExternalConnected=Yes` → 再恢复 `lessbright`」→ **结束也不变暗** ✅

## 5. 架构设计

### 5.1 特权 helper（复用 `StatusTrioPowerHelper`）

现有 helper 仅经 `pmset` 做 Low/High Power 与 `disablesleep`（见
`docs/privileged-helper.md`）。本方案**扩大其权限面**：新增 SMC 写与 `lessbright` 控制。
这**必须**同步更新 `docs/privileged-helper.md` 的能力清单与威胁模型。

协议（`Sources/PowerHelperProtocol/PowerHelperProtocol.swift`）版本 **+1**，新增：

- `readAdapterDischargeSupport(withReply:)` — 探测 `CHIE`/`CH0J` 是否可用。
- `beginDischargeSession(withReply:)` — **一次调用内**完成：
  持久化原 `lessbright` → `pmset -b lessbright 0` → 写 `CHIE=0x08`（回退 `CH0J=0x01`）→
  回读校验 → 返回结果与诊断码。
- `endDischargeSession(withReply:)` — **一次调用内**完成收尾顺序：
  写 `CHIE=0x00` → 有界轮询等 `ExternalConnected=Yes` → 恢复持久化的 `lessbright` 原值 →
  清会话标记 → 返回结果。
- 启动自愈：helper 每次启动检查「会话标记 / `CHIE==0x08` / 曾改的 `lessbright`」，
  发现残留则无条件恢复。

设计取舍：**用会话级复合操作**（begin/end），而不是把裸原语暴露给 App。原因：收尾顺序
（先接回 AC 再恢复亮度档）与崩溃自愈是正确性关键，放在同一次 XPC 调用内更不易被 App 侧
误组合。daemon 内新增只写 `SMCWriteClient`（与只读的
`Sources/StatusTrioCore/Monitoring/SMCReadOnlyClient.swift` 分离，后者保持只读不变）。

持久化：会话标记与原 `lessbright` 存于 daemon 的持久文件（版本化），供崩溃/重启后自愈。

### 5.2 App 侧 `BatteryDischargeController`（状态机）

状态：`idle → preparing → discharging → restoring → idle / error`

- 前置校验：能力可用（§5.4）、接电源、有电池、当前 SOC > 目标、目标在允许区间。
- 进入：`beginDischargeSession`。
- 放电中：复用现有电池采样（约 2 秒）读取 SOC；UI 展示当前 SOC/目标/剩余时间。
- 退出条件 → `endDischargeSession`：到达目标 / 低于硬底线 / 超时 / 用户停止 /
  App 退出 / helper 空闲退出 / 睡眠·唤醒 / 合盖 / 重启。
- 幂等：重复调用 `end` 安全；`end` 成功后清 UI 状态。

### 5.3 睡眠 / 合盖

放电会话期间**自动禁止睡眠**（复用已有 `disablesleep` 能力），会话结束时恢复原状。
回收：仍保留"唤醒后核对 `CHIE`/`ExternalConnected`"的自愈校验，防止极端情况下漏恢复。
（已知 macOS 行为：重新接上适配器后可能立即睡眠，属系统 bug，不单独规避。）

### 5.4 能力门控与降级

运行时探测 `CHIE`/`CH0J`；不存在则**隐藏该功能**。未来 macOS 固件若把 `CHIE` 也收紧
（如 macOS 26/27 方向），自动降级/禁用，绝不硬编码假设。

## 6. 设置与权限

- 在 `SettingsSemanticCatalog` 增加描述符（id、标题、分类、类型、默认值、`requires`、
  `availableWhen`（能力可用且接电有电池）、`accessPolicy`、`performanceImpact`）。
- **`accessPolicy.developmentProfile = false`**：特权电源写入，**不得**进入 `.dev-profile.json`。
- **不进入** `SettingsPreferenceCatalog`（导出/导入）：它是本机硬件即时行为，不是可迁移偏好；
  这一点在实现时需在 catalog 注释中显式说明为「有意排除」。
- 默认**关闭**；开启需显式二次确认；目标默认 80%，允许区间 20–100%（硬底线 20%）。
- 按 AGENTS 要求：实现时重生成 schema 与 skill 产物，并更新 `docs/settings/settings-inventory.md`。

## 7. 安全与恢复（关键）

- **硬底线 20%**：低于 20% 无条件 `end` 并恢复适配器，无论目标设成多少。
- **超时**：单次放电最长 N 分钟（建议 30–60 分钟），超时自动恢复。
- **崩溃/被杀兜底**：LaunchDaemon 保活 + 启动自愈；持久化会话标记。
- **顺序不可颠倒**：`结束 = CHIE=00 → 等 ExternalConnected=Yes → 恢复 lessbright`。
- **用户偏好恢复**：`lessbright` 是用户设置，改动前持久化原值，结束时恢复；崩溃后自愈恢复。
- **不做深放**：有硬底线，避免频繁深放损伤电池。

## 8. 测试计划

- 纯逻辑单测（fake SMC / fake pmset）：到达目标、超时、硬底线、用户停止、崩溃恢复状态机。
- 真机受控测试：沿用本次 `/tmp` 受控脚本思路（`CHIE=08` → 校验转电池 → 恢复），作为手工项。
- 崩溃自愈测试：放电中 kill helper → 校验下一次启动恢复 `CHIE=00` 与 `lessbright`。
- 交付：属 Helper/XPC + 电源行为，按 AGENTS 跑 `full` profile；真实 Developer ID / XPC
  手工检查保持 `NOT RUN` 直到手工验证。可见 UI 相关若涉及，遵循背景 UI 测试边界。

## 9. 风险与限制

- 未来 macOS 固件可能把 `CHIE` 也加锁/移除，功能需能力门控并优雅降级。
- 放电中崩溃 → 可能持续放电，靠启动自愈兜底（仍需真机验证覆盖）。
- 放电中睡眠/合盖若无 `disablesleep` 兜底存在失控风险；本方案已选择会话内禁止睡眠。
- `lessbright` 属于用户偏好，必须可靠恢复，避免"顺手改了用户设置"。
- 需要 root LaunchDaemon、Developer ID 签名、`SMAppService`；不能上 Mac App Store。
- 本机固件已把充电按在 ~80%（`bfD0=80`），从 83% 放到 80% 的实际幅度可能只有 2–3%。

## 10. 未决 / 后续

- 自动化策略「高于上限才放、低于下限才充」复杂度与风险显著更高，本期不做。
- 若未来升级到带 `powerd` MCL 的系统，可评估用原生 `setMCLLimit` 做"降到 80"的更轻路径
  （但仍受其 80% 下限约束）。
