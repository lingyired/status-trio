# 温度 Key 交叉对照：Stats vs iSMC vs 本机实测

> 起因：issue #422（M4 Pro CPU 温度跳变）修复后，复查“其他型号是否也有问题”。
> 结论先说：**有，而且比哨兵值更严重——部分型号的 CPU 温度取错了 Key**。
> 这不是新发现：2026-11-23 的 `feat/sensor-capability-matrix` 已经换掉了一批 Stats 映射；本次是在那份记录的基础上补验证、清剩余的 candidate 项。

## 0. 之前的处理记录（2026-11-23，`feat/sensor-capability-matrix`）

| 提交 | 当时做了什么 |
| --- | --- |
| `4ee18c46` | 引入 `SensorCapabilityCatalog` / `MachineIdentity` / `SensorCapabilityCache`；M3 Base GPU 的损坏 `Tf*` 换成 12 个可读 `Tg*`（六对）；M5 Base 移除跟随 GPU 的 `Tp0O–Tp1E`；M6 排除 SoC die 探针；A18 Pro 独立建表；未知芯片不猜 |
| `9c715a15` | 能力矩阵记录每个 SKU 的策略、证据等级（measured/communityMapped/candidate）和未验证项 |
| `fc9c5bfa` | 保留风扇 RPM 上限和 Intel first-readable 回退 |
| `b01842d5` | 审计风扇/电池/电源/USB Key 的单位、字节序和边界 |

当时已经明确、但**故意没改**的项：

- **M2 Base / Pro / Max**：`candidate`。Stats 一张表混用 base 与 Pro/Max 布局，缺负载 dump，保留是为了避免回归。
- **M3 Pro/Max/Ultra CPU**：代码注释已写明 `Tf*` 是 fabric keys，但 `Tf*` 在 Mac15,9 实测可读，而 iSMC 的 `Tp*` P-core 布局“未做负载验证”，所以当时没有替换。
- **M4 Base / Pro / Max**：`candidate`。Stats 单表未按 SKU 拆分，Tp00-scheme 未验证，保留。
- **M1–M4 GPU**：除 M3 Base 外基本沿用 Stats；GPU 簇的 `Tg*` 成对语义留给后续。

所以本次不是推翻之前的结论，而是接着做：**M3 Pro/Max CPU 从“已知是 fabric、但没有验证过的替代”变成了“本机空载/满载验证过的替代”**。M2、M3 Base、M4、GPU 仍然维持当时的 candidate 状态，等真机 dump。

## 1. 方法

1. **Stats**：`Modules/Sensors/values.swift`（以及 CPU 模块的 10–120 °C 过滤修复）。
2. **iSMC**：`src/temp.txt`。它按 SKU 标注三元组（probe A / probe B / max），注释里带负载对比和 dump 来源，是本次的主要对照源。
3. **本机实测**：Mac15,9（M3 Max，macOS 27），用 `SMCReadOnlyClient` 直接读 Key，分别记录空载和 8 个 `yes` 满载时的值。

关键概念：Apple Silicon 的温度 Key 是**三元组**，不是单 Key。

- 一个探针组通常有 3 个 Key：A、B、max（第三个通常是最大值）。
- 多个三元组可能指向同一物理簇；把组里的 A/B/max 当三个核心平均会重复计数。
- `Tf*` 是 **Fabric Block**（片上互连/簇间），不是 CPU 核心；`Tp*`、`Te*` 才是 P/E 核心探针。

## 2. 本机实测（Mac15,9 / M3 Max）

空载（℃）→ 8×`yes` 满载（℃）：

| Key 类型 | 空载 | 满载 | 变化 | 说明 |
| --- | --- | --- | --- | --- |
| `Tf04` / `Tf09` / `Tf44` | 60.0 / 58.9 / 59.5 | 66.1 / 63.7 / 67.8 | **+5–8** | Fabric Block，跟负载升得少 |
| `Tp04` / `Tp05` / `Tp06` | 59.2 / 65.1 / 70.6 | 71.1 / 77.0 / 80.9 | **+12–18** | P 核三元组 |
| `Tp0b` / `Tp0c` | 67.5 / 70.8 | 82.3 / 91.0 | **+15–20** | P 核三元组 |
| `Tp0i` / `Tp0o` | 77.6 / 76.6 | 84.4 / 88.7 | **+7–12** | P 核三元组 |
| `Te06` / `Te0M` | 68.5 / 65.3 | 71.6 / 68.6 | **+3** | E 核三元组 max |
| `Tp1g` / `Tp1h` / `Tp1i` / `Tp2A` | -4.0 / 1.9 / 0.0 / 3.0 | 69.9 / 75.8 / 79.8 / 80.5 | 哨兵→真实 | 第二 bank，停核时是哨兵 |

同样一次采样里：

- 旧表（4 个 E 探针 + 12 个 `Tf*`）平均：空载 **60.2**，满载 **65.9**。
- 改成 iSMC 的 E 三元组 + 12 个 P 三元组后：空载 **71.6**，满载 **81.8**。

也就是说，**M3 Max 上旧表的 CPU 温度在满载时低报约 16 °C**，而且不跟 P 核负载走。这不是哨兵问题，是映射问题。

第二 bank 的哨兵（`Tp1g` 等）也说明：10–120 °C 过滤是必要的，但这些 Key 本来就不该进平均，否则停核时会被过滤、满载时又被计入，造成另一种跳变。

## 3. 各型号结论

| 型号 | 原表来源 | 对照结论 | 处理 |
| --- | --- | --- | --- |
| M1 全系 | Stats（每组取 probe B） | 三元组语义正确，只是没用 max；偏差小 | 保留 |
| M2 Base | Stats 单表 | `Tp1h/Tp1t/Tp1p/Tp1l` 被标成 E 核，实际是第二 P bank；`Tp0X/0b/0f/0j` 在 base 上对应未知组/聚合，不是 P5–8；缺 E 聚合 `Te04–06` | 待改 |
| M2 Pro/Max | Stats 单表 | P1–8 的 probe B 基本可用；E 标签错误，缺 `Te04–06` E 聚合 | 待改 |
| M3 Base | Stats | 12 个 `Tf*` 是 Fabric Block；Mac15,12 上大多不存在，实际只剩单个 E 探针 | 待改 |
| M3 Pro/Max/Ultra | Stats | 12 个 `Tf*` 是 Fabric Block；P 核是 12 个 `Tp*` 三元组 | **已改（本次）** |
| M4 Base | Stats 混用 SKU | 12 个 Key 是不同三元组的成员拼起来的；base 的 P 核与 E 核都有更完整的组 | 待改 |
| M4 Pro | Stats 混用 SKU | 缺 P5–8；`Tp0V` 是 base 组、`Tp0e` 是 Fabric；#3270 说的 “Te09/Te0H 不存在” 实际是 Pro 只有 2 个 E 簇，新增的 `Te06/Te0T` 是这两个簇的成员，不是替代 Key | 待改 |
| M4 Max | Stats 混用 SKU | 同 Pro，且少 11–12 号 P 核 | 待改 |
| M1–M4 GPU | Stats | 除 M3 Base（本机 dump）外，GPU 用 `Tf*` 或单 Key；iSMC 的 GPU 簇是 `Tg*` 成对 | 待改 |
| M5/M6/A18 | iSMC | 本次对照未发现同类问题 | 保留 |

## 4. Stats 的问题出在哪

1. **把热区当核心**：Stats 的 Sensors 页列的是 thermal zone，数量与核心数无关；`Tf*` 只是随 CPU 负载上升，就被标成 “CPU performance core”。
2. **一张表套所有 SKU**：`m2Gen`/`m3Gen`/`m4Gen` 不区分 base / Pro / Max，三元组成员和缺失 Key 混在一起。
3. **只修了数值范围**：Stats 的 10–120 °C guard 解决了哨兵拖低平均，但没有修正 Key 语义。

iSMC 的注释里有逐型号的 dump 和负载对比，这也是这次能把 M3 的问题坐实的原因。

## 5. 本次已改

- `SensorCapabilityCatalog.m3ProMax`：CPU 改为 iSMC 的 E 三元组 + 12 个 P 三元组，每组取 `.maximum`（等价于 iSMC 的 “max” Key），不再平均 `Tf*` Fabric Block。
- M3 Pro 用 3 个 E 三元组，M3 Max/Ultra 用 2 个。
- 新增/更新测试：M3 Pro/Max 计划结构、42 个 CPU Key 的探测、占位值过滤在每组三元组上仍生效。
- 本机 Mac15,9 空载/满载对照：`Tf*` +5–8 °C，`Tp*` +12–20 °C，确认新表跟随 P 核负载。

## 6. 待改（需要真机 dump 或决策）

1. **M2 Base / Pro / Max**：按 iSMC SKU 标签拆表；E 用 `Te04–06` 聚合，P 用各自三元组。
2. **M3 Base**：换 16 个 P 三元组 + 2 个 E 三元组；需要 Mac15,12/13 的负载 dump 确认 Key 可读性。
3. **M4 Base / Pro / Max**：按 iSMC 的三元组拆 base/Pro/Max；Pro 的 `Tp0` 与 `Tp1i` 两个 bank “never both”，需要用 fallback 组覆盖。
4. **GPU（M1–M4）**：按 iSMC 的 `Tg*` 成对列表重建；M3 Pro/Max 目前仍用 `Tf1*/Tf2*` Fabric，需要 GPU 负载 dump 确认。

这些改动会改变用户看到的温度数值，建议各自单独验证/验收，不和 #422 的修复混在一起发布。

## 7. 参考

- Stats 温度表：<https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift>
- Stats CPU 模块 10–120 °C 修复：<https://github.com/exelban/stats/commit/5de11712ca182d134e28c2db0b543dca0c17a407>
- Stats 停核占位值：#3271、#3692
- Stats M4 Pro Key 讨论：#3270
- iSMC 温度映射：<https://github.com/dkorunic/iSMC/blob/master/src/temp.txt>
- 本仓库能力矩阵：[`docs/sensor-capability-matrix.md`](../sensor-capability-matrix.md)
