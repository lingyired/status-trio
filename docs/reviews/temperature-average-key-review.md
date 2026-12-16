# CPU / GPU 平均温度 Key 专项 Review

> 类型：只读 Review，未修改产品源码、测试、配置或既有文档；只新增本报告。

## 0. 执行基线

- worktree：`/Users/lingsmbp/Documents/aiwork/status-trio/.agents/worktrees/dsh-ed57ef3d-9220`
- branch：`dsh-ed57ef3d-9220`
- HEAD：`a7b098f7`；工作区干净（只新增本报告）
- 计划参考基线：`37b03f23`。`37b03f23..a7b098f7` 只有文档变化（交叉对照、待修清单），温度实现代码与 `86e10ba1` 之后一致。
- 输入：`docs/research/sensor-key-fix-list.md`、`docs/research/sensor-key-cross-check-stats-vs-ismc.md`、`docs/sensor-capability-matrix.md`
- 只读验证：`bash scripts/test.sh 'HardwareReaderTests|SensorCapabilityCatalogTests|HardwareSamplerTests'`，63 tests，0 failures。

## 1. 结论摘要

**当前 CPU/GPU 平均温度实现存在确定错误，但不是“所有型号都错”，也不能整单执行 DeepSeek 清单。**

确定或高度可疑的问题：

1. **M3 Base CPU 用的是 Fabric Block**：`Tf04…Tf4E` 被当成 CPU 核心；iSMC、macos-smc、本机 Mac15,9 负载数据都表明 `Tf*` 不是 P 核，且 Mac15,12 上多数 `Tf*` 根本不可读。当前 M3 Air 很可能只靠 `Te05` 一个 E 探针出数。
2. **M3 Pro/Max GPU 用的是 Fabric Block**：`Tf14…Tf2A` 不是 GPU 簇；iSMC、smctemp、Fanny、mectrics 与 macos-smc 的实测都把 GPU 归到 `Tg*`。当前 M3 Pro/Max 的 GPU 平均不是 GPU 温度。
3. **M2 CPU 的 E 核映射错**：`Tp1h/Tp1t/Tp1p/Tp1l` 被 Stats 标成 E 核，iSMC 的 dump 显示它们是第二 P bank；M2 真正的 E 聚合是 `Te04/05/06`。
4. **M4 CPU 混用 SKU 的三元组成员**：当前 12 个 Key 把 base/Pro/Max 的成员拼在一起；Pro 缺 P5–8，`Tp0V` 是 base 组、`Tp0e` 是 Fabric，`Te09/Te0H` 在 Pro 上不存在。
5. **分组归约不统一**：只有新的 M3 Pro/Max CPU 用 `.maximum`；M3 Base GPU、M3 Pro/Max GPU fallback、M5 Pro/Max、M6、A18 的探针组都用 `.mean`。同一“三元组/成对”语义在不同 SKU 上算法不同，会系统性地低报。
6. **40.0 °C 停核哨兵仍会被计入平均**：当前只过滤 `<10` 和 `>120`；M4 Max/M4 Pro 停核时整组 `Tp*` 读 40.0，会进入平均。

DeepSeek 清单的正确与错误：

- **方向正确的**：M3 Base CPU、M3 Pro/Max GPU、M2 E 核、M4 按 SKU 拆分；M3 Pro/Max CPU 已经修好。
- **明确错误的**：清单把 M4 Pro 的 `Tg04/Tg05`、`Tg0K/Tg0L`、`Tg0d/Tg0e`、`Tg0R/Tg0S`、`Tg0X/Tg0Y` 等配成 A/B 对；iSMC 把它们标成**不同的 GPU 编号**（GPU 11 vs 12、GPU 3 vs 4…），没有 dump 证据支持成对。这一项不能执行。
- **证据不足、不能直接执行的**：M2、M4 的完整替换表只有 iSMC 一家详细 dump；M4 Pro 的 bank A/B 选择需要按“Key 是否存在”判断，不能用“primary 全空才 fallback”；M5 Pro/Max 的 `Tm*` 存在 iSMC（P-cluster）与 macos-smc（memory）冲突。
- **不是错误、只是覆盖优化**：M1 GPU 从 4 个单键扩到 8 对；M1 CPU 从 probe B 升级到 max。

结论：**先做 P0/P1 中有多来源支持、且不改统计口径就无法正确的工作；M2/M4 的完整映射等目标机型 dump；不要做全局 40.0 过滤。**

## 2. 当前数据流

实际代码路径（不是从 UI 文案推断）：

```text
SMC raw keys
  -> SensorCapabilityCatalog plan（按 chip family / variant 选）
  -> SensorSMCReader.read(plan:)               SensorSMCReader.swift:229
  -> representatives(of:) 每组选一个代表       SensorSMCReader.swift:239
       -> SensorTemperatureGroup.representative  Catalog.swift:242
          .mean / .maximum / .firstReadable
  -> validTemperature + definition.validRange + plausibleDieTemperature
       SensorSMCReader.swift:252, :264；Catalog.swift:196；SensorSMCReader.swift:105
  -> average([Double]) 组间算术平均             SensorSMCReader.swift:260
  -> SensorReading(cpuTemperature:gpuTemperature:source:count:)
  -> HardwareSampler.map 转成 UI sample          HardwareSampler.swift:349, :398
  -> UI（CPU average / GPU area）
```

关键事实：

- **分组确实存在**：`SensorTemperatureGroup` 有 `definitions`、`aggregation`，不是扁平数组（`SensorCapabilityCatalog.swift:218`）。
- **组内归约**：`representative` 支持 `.mean`、`.maximum`、`.firstReadable`（`SensorCapabilityCatalog.swift:225-242`）。
- **组间平均**：`average` 只对“本轮至少有一个有效值的组”求平均（`SensorSMCReader.swift:260`）；分母是有效组数，不是配置 Key 数。
- **主/备路径**：`read(plan:)` 只有在 primary 返回空数组时才读 fallback（`SensorSMCReader.swift:229-237`）；primary 只要有一个组可读，fallback 不会参与。
- **没有额外平滑**：UI 拿到的就是每轮原始组平均；没有 EWMA/rolling 层。
- **来源与计数**：`cpuTemperatureSource` 只记录 `.single` 或 `.average(n)`，`n` 是本轮有效组数（`SensorSMCReader.swift:213-220`），不是配置组数。

## 3. 按 SKU 审核

结论词按计划定义：**符合 / 部分符合 / 不符合 / 未实现 / 无法验证**。置信度：高 / 中 / 低 / 待验证。

### 3.1 CPU

| SKU | 当前实现 | 结论 | 置信度 | 影响与依据 |
| --- | --- | --- | --- | --- |
| M1 Base | 10 个单键：2 个 E（`Tp09/Tp0T`）+ 8 个 P（`Tp01…Tp0b`），都是 probe B | 部分符合 | 中 | 家族与核心选择正确；但同一套 Key 跨 M1 全系，base 只有 4P，Ultra 的 die-2 未纳入；iSMC 的三元组 max 未使用。不是错误，只是口径不同 |
| M1 Pro/Max/Ultra | 同上，Ultra 不含 die-2 | 部分符合 | 中 | Ultra 少 die-2；M1 Pro/Max 的 E 核数量与 keys 基本匹配 |
| M2 Base | 12 个单键：`Tp1h/1t/1p/1l`（被当 E）+ `Tp01/05/09/0D/Tp0X/0b/0f/0j`（被当 P） | **不符合** | 中 | `Tp1*` 是第二 P bank；base 的 `Tp0X/0b/0f/0j` 不是 P5–8（是未知组/聚合）；没有 E 聚合 `Te04/05/06` |
| M2 Pro/Max/Ultra | 同上 | 部分符合 | 中 | P1–8 是正确核心的 probe B；`Tp1*` 被错标成 E；缺 `Te04/05/06`；Ultra 不含 die-2 |
| M3 Base | 4 个 E 探针 + 12 个 `Tf*` | **不符合** | 高 | `Tf*` 是 Fabric Block；Mac15,12 上大多不可读，实际可能只剩 `Te05` |
| M3 Pro/Max/Ultra | E 三元组（Pro 3 组，Max/Ultra 2 组）+ 12 个 P 三元组，`.maximum` | 符合（已修；权重待决策） | 中 | 本次 M3 修复；本机 Mac15,9 空载/满载验证 `Tf*` +5–8 °C、`Tp*` +12–20 °C。但存在“每核样本权重”问题，见 §4 |
| M4 Base | 12 个 Stats Key：4 E 探针 + 8 个混合 P 成员 | **不符合** | 中 | `Tp0V` 是 base 组、`Tp0e` 是 Fabric；缺 E 组与 P 组的完整拆分 |
| M4 Pro | 同上 | **不符合** | 中 | Pro 只有 2 个 E 簇；`Te09/Te0H` 不存在；缺 P5–8；没有 bank A/B 选择 |
| M4 Max | 同上 | **不符合** | 中 | 同 Pro，另缺 P11–12 |
| M5 Base | 4 Super + 4 E 单键 | 符合（现有证据） | 中 | 与 iSMC M5 Base 一致；Stats 的“6 Super”不成立 |
| M5 Pro/Max | 6 Super 三元组（`.mean`）+ 2 个 `Tm*` 4-key cluster（`.mean`） | 部分符合 | 待验证 | Super 三元组应取 max；`Tm*` 是 P-cluster（iSMC）还是 memory（macos-smc）有冲突 |
| M6 | 2 Super 对 + 4 Performance 对 + 1 E cluster，全部 `.mean` | 部分符合 | 低 | 对语义来自 iSMC 单次 run；pair  hotter key 应取 max |
| A18 Pro | 2 P 三元组 + 4 E 三元组，全部 `.mean` | 部分符合 | 低 | iSMC 三元组应取 max；无真机 |
| Intel | 32 个 `TC%C/TC%c` 单键 + 4 个 `TCAD/TC0D/TC0E/TC0F` fallback（firstReadable） | 符合 | 中 | 现有行为保留；fallback 只在 primary 全空时启用 |
| 未知芯片 | 空计划 | 符合 | 高 | 不猜 |

### 3.2 GPU

| SKU | 当前实现 | 结论 | 置信度 | 影响与依据 |
| --- | --- | --- | --- | --- |
| M1 全系 | `Tg05/Tg0D/Tg0L/Tg0T` 4 个单键 | 部分符合 | 中 | 这 4 个是 4 个 GPU 簇的 max；但 M1 Pro/Max 有更多簇，覆盖不足；不是错误 |
| M2 Base | `Tg0f, Tg0j` | **不符合** | 中 | `Tg0f` 是 GPU1 max；`Tg0j` 不是 base 的 GPU 簇（base GPU3 是 `Tg0q/0r`） |
| M2 Pro/Max/Ultra | 同上 | **不符合** | 中 | 只覆盖 2 个簇，Pro 有 5 个、Max 有 8 个；`Tg0j` 是 Pro/Max GPU3 max |
| M3 Base | 6 对 `Tg*`，`.mean` | 部分符合 | 中 | 读性与成对关系来自 Mac15,12 dump；pair 是 probe+max，应该取 max 而不是 mean |
| M3 Pro/Max/Ultra | 8 个 `Tf*` 单键；4 对 `Tg*` 仅作 fallback | **不符合** | 高 | `Tf1*/Tf2*` 是 Fabric；iSMC/macos-smc/Fanny/smctemp 的 GPU 都是 `Tg*` |
| M4 Base | 12 个 Stats `Tg*` 单键 | **不符合** | 中 | iSMC base 是 9 对（probe+max），当前不是 pair 也不是完整集合 |
| M4 Pro | 同上 | **不符合** | 中 | iSMC Pro 的 GPU 3–8 与 11–26 是独立编号；当前 12 个 Key 只是 Stats 子集 |
| M4 Max | 同上 | **不符合** | 中 | iSMC Max 另有 11 对（GPU 27–37） |
| M5 Base | 8 个单键 | 符合（待验证） | 中 | 与 iSMC M5 Base GPU slots 一致；候选 |
| M5 Pro/Max | 8 个单键 | 符合（待验证） | 中 | 与 iSMC M5 Pro/Max slots 一致；候选 |
| M6 | 18 个单键 | 符合（待验证） | 中 | iSMC 18 slots；单次 run |
| A18 Pro | 4 对 `Tg*`，`.mean` | 部分符合 | 低 | iSMC 明确成对；应取 max |
| Intel | `TCGC/TG0D/TGDD` 单键 | 符合 | 中 | 不同 GPU 类型独立探测 |

### 3.3 建议配置摘要（详细 Key 见清单）

| SKU | 建议 CPU | 建议 GPU |
| --- | --- | --- |
| M1 全系 | 保留；可选把 probe B 升级为三元组 max | 可选扩展到 8 对；不是 correctness 修复 |
| M2 Base | `Te04/05/06` + 4 个 P 三元组 | 3 对（`Tg0e/0f`、`Tg0m/0n`、`Tg0q/0r`） |
| M2 Pro/Max/Ultra | `Te04/05/06` + 8 个 P 三元组 | GPU1–5 对；Max 再加 6–8 对 |
| M3 Base | `Te04–06`/`Te0K–0M` + 16 个 P 三元组 | 保持 6 对，考虑改成 `.maximum` |
| M3 Pro/Max/Ultra | 保持（已修） | `Tg*` 成对（P0） |
| M4 Base | 4 个 E 组 + 8 个 P 三元组 | 9 对 |
| M4 Pro | 2 个 E 组 + bank A 10 个 P 三元组；bank B 按 Key 存在性 fallback | iSMC 的独立 GPU 编号；**不要照清单配成对** |
| M4 Max | 2 个 E 组 + 12 个 P 三元组 | Pro 组 + Max 的 11 对 |
| M5 Base/Pro/Max | 保持 | 保持 |
| M6 | 保持（candidate） | 保持（candidate） |
| A18 Pro | 保持（candidate）；可改 `.maximum` | 保持（candidate）；可改 `.maximum` |
| Intel | 保持 | 保持 |

## 4. 重复计权与统计口径

### 4.1 同计划内的字面重复 Key

静态检查当前 `SensorCapabilityCatalog` 的每个计划，**没有发现同一个 Key 在同一 CPU 或 GPU 计划里出现两次**。这一点比“看起来像”更重要：没有把 A/B/C 直接当三个 Key 平铺。

### 4.2 但“组”不等于“核心”，权重因 SKU 而异

当前平均值是**按配置的独立组等权**，不是按物理核心等权：

| SKU | CPU 组数 | P/E 物理核心 | 每核样本权重 | 影响 |
| --- | --- | --- | --- | --- |
| M1 | 10（全系共用） | base 4P+4E / Pro·Max 8P+2E / Ultra 16P+4E | 无法按核心定义；Pro/Max 近似 1:1 | 同一套 Key 跨 SKU；Ultra die-2 未纳入 |
| M2 | 12（全系共用） | base 4P+4E / Pro·Max 8P+4E | 不是按核心；E 缺失 | 同一张表跨 SKU；base 的第二 bank 是未知组 |
| M3 Base | 16（当前）/ 18（建议） | 4P + 4E | 当前 4 E 探针 + 12 Fabric；建议 P 4、E 0.5 | 建议表会把 P 放大约 8× |
| M3 Pro | 15 | 6P + 6E | P 2、E 0.5 | P 被放大约 4× |
| M3 Max/Ultra | 14 | 12P + 4E | P 1、E 0.5 | P 约 2× |
| M4（当前） | 12（全系共用） | base 4P+6E / Pro 10P+4E / Max 12P+4E | 混合 SKU，无法定义 | 不可比 |
| M5 Pro/Max | 8 | 6S + 12P | S 1、P 0.17 | Super 被放大约 6× |
| M6 | 7 | 2S + 4P + 6E | S/P 1、E 1（cluster） | 近似 |
| A18 | 6 | 2P + 4E | P 1、E 0.5 | P 约 2× |

这不是“算错”，而是**统计口径没有定义**：UI 写的是 CPU average，但当前是“配置的温度组平均”。跨 SKU 比较（例如 M3 Pro 与 M3 Max 都显示 70 °C）不代表同样的物理含义。DeepSeek 清单把 M3 Base 的 16 个 P 三元组全部加进平均，会进一步把 P 权重推到 4×；这个结果需要产品决策，不能当成纯 Key 修复。

### 4.3 当前组与平均样本清单

| SKU | CPU 组（成员类型 / 归约） | GPU 组（成员类型 / 归约） | 是否参与平均 |
| --- | --- | --- | --- |
| M1 | 10 个单键（2 E + 8 P，probe B）/ 无组内归约 | 4 个单键（4 个 GPU 簇的 max） | 是；有效单键各算 1 个样本 |
| M2 | 12 个单键（4 个第二 P bank + 8 个 P probe B） | 2 个单键（`Tg0f`、`Tg0j`） | 是；无 E 样本 |
| M3 Base | 16 个单键（4 个 E 探针 + 12 个 `Tf*` Fabric） | 6 对 `Tg*` / `.mean` | 是；E 与 Fabric 混合 |
| M3 Pro | 15 组：3 个 E 三元组 + 12 个 P 三元组 / `.maximum` | 8 个 `Tf*` 单键；4 对 `Tg*` 仅 fallback / `.mean` | 是；GPU 主路径是 Fabric |
| M3 Max/Ultra | 14 组：2 个 E 三元组 + 12 个 P 三元组 / `.maximum` | 同上 | 是；GPU 主路径是 Fabric |
| M4 Base/Pro/Max | 12 个单键（混合三元组成员）/ 无组内归约 | 12 个 `Tg*` 单键 | 是；混合 SKU |
| M5 Base | 8 个单键（4 Super + 4 E） | 8 个单键 | 是 |
| M5 Pro/Max | 8 组：6 个 Super 三元组 / `.mean` + 2 个 4-key `Tm*` cluster / `.mean` | 8 个单键 | 是；`Tm*` 语义有冲突 |
| M6 | 7 组：2 个 Super 对 + 4 个 Performance 对 + 1 个 E cluster / 全部 `.mean` | 18 个单键 | 是 |
| A18 Pro | 6 组：2 个 P 三元组 + 4 个 E 三元组 / 全部 `.mean` | 4 对 `Tg*` / `.mean` | 是 |
| Intel | 32 个单键 + 4 个 fallback（`.firstReadable`） | 3 个单键 | 是；fallback 只在 primary 全空时 |
| 未知 | 空 | 空 | 否 |

### 4.4 别名 / 聚合 / 派生 Key

- **M3 Pro E 组**：`Te0R/Te0S/Te0T` 中 iSMC 明确说 `Te0S = Te0R + 8.000` 是派生、`Te0T` 是第三个 Key。用 `.maximum` 有可能选中派生值；当前 Max 用 `Te0K/0L/0M`，Pro 用 `Te0R/S/T`，需要确认 Pro 的 max 语义。
- **M5 Pro/Max `Tm*`**：iSMC 说是 P-cluster（former Memory），macos-smc 的 M5 Max 实测把 `Tm` 归为 memory、不参与 CPU。当前计划用 `Tm*` 作为 P-cluster，若 macos-smc 正确，则 CPU 平均混入内存温度。
- **M6 E cluster**：`Te07/08/09` 是 E-cluster probes，不是每核；当前作为 1 个 `.mean` 组，语义可接受但需确认没有聚合 Key。
- **A18 E 组**：`Tp0l/m/n`、`Tp0o/0q/0t` 是 iSMC 的 E 三元组；没有额外聚合 Key。
- **Intel 大小写家族**：`TC%C` 与 `TC%c` 同时探测；理论上如果两者都可读，会重复同一物理传感点。没有实测同时可读的证据，标为低风险。
- **M4 `Tp0e`**：在 Pro/Max 是 Fabric，不是 P 核；当前把它当 CPU 样本。

### 4.5 分母

`average([Double])` 用有效组数作分母（`SensorSMCReader.swift:260`），没有用配置 Key 数或配置组数。这个实现是对的。需要注意两个副作用：

1. **有效组数每轮可变**：某个组本轮全失败，分母就少 1；UI 的 `sourceCount` 也会变。这不是 bug，但会让平均值在样本抖动时跳动。
2. **fallback 只在 primary 全空时启用**：如果 primary 只有 1 个组可读，fallback 不会参与，分母就是 1。M4 Pro 的 bank A/B、Intel package fallback 都受这个语义影响。

## 5. 无效值、40 °C 与过滤范围

当前过滤顺序（`SensorSMCReader.swift:239-266`）：

1. `validTemperature`：finite、`> 0`、`<= 150`；
2. `definition.validRange`：默认 `0.01...150`（`SensorCapabilityCatalog.swift:196`）；
3. `plausibleDieTemperature`：`10...120`（`SensorSMCReader.swift:105`）；
4. 组内 `.mean/.maximum`；组间平均。

| 读数 | 当前行为 | 评价 |
| --- | --- | --- |
| NaN / ±inf | 丢弃 | 正确 |
| 负数、0 | 丢弃，并作为读取失败进入 cache backoff | 正确，但见下面的“唤醒样本”问题 |
| 1.5–5 °C | 保留在探测集合，但不进入平均 | 正确（停核占位值） |
| 6.7 °C | 同上 | 正确 |
| 10–120 °C | 进入组归约 | 正常 |
| **40.0 °C** | **进入组归约** | **未处理；M4 Pro/Max、M3 Max 第二 bank 都有停核 40.0 的独立证据** |
| 120–150 °C | 被 plausibility 丢弃 | 合理（但 120 的上限是 Stats/我们的选择，不是硬事实） |
| >150 °C | 丢弃 | 正确 |

### 40.0 °C 的证据与建议

- Stats #3271：M4 Pro 停核时所有 `Tp*` 读 40.0；#3692 的 15 °C 是低值占位值被平均。
- iSMC `internal/cmd/guess.go:240-246`：`v == smc.GatedTempCelsius`（40.0）直接跳过，注释明确说 M4 Pro/Max P-core bank 交替、停核 bank 的 40.0 不能参与 baseline/peak。
- macos-smc `docs/smc-keys.md`：M4 Max idle 所有 `Tp*` = 40.0；M3 Max `Tp1g..Tp3j` = 40.0；库规则是 15–120 且 drop 40.0。
- Fanny `TemperatureSelector.swift`：`placeholderCelsius = 40.0`，明确按 clock-gated 占位值剔除，并在全核停核时回退 `TCMb/TCMz`。

**建议**：不要做全局 40.0 过滤。只在有证据的 SKU/Key 组（M4 全系 per-core `Tp*`、M3 Max 第二 bank）剔除 40.0，并优先加 die 传感器（`TCMb/TCMz`）回退；这需要真机验证 die key 的可读性和数值。当前“接受 40.0”不是已证明正确的行为，只是未处理。

### cache backoff 的唤醒样本问题

`record(key, value:)` 对 `0`/负数记失败，`shouldProbe` 在 `wasReadable == false` 时按 30/120/600/1800/3600 秒退避（`SensorCapabilityCatalog.swift:701-724`）。如果某个核心停核时读 0、随后很快唤醒，它可能在退避窗口内不被读取，平均分母少一个组。M4 Pro 的停核值通常是 40.0（可读，不触发退避），所以当前 M4 影响较小；M3 第二 bank 不在计划内。但如果按清单加入会读 0 的 bank，需要重新评估这个交互。

## 6. 测试缺口

已有测试（都通过）：

- `HardwareReaderTests`：GPU/CPU 分离、占位值、全停核、10/120 边界、cache 可读性、跨家族过滤、GPU 占位值、M3 Air Tg 回退、Intel key 探测、无效样本。
- `SensorCapabilityCatalogTests`：M3 Base GPU 六对、M3 Pro/Max GPU 不复用 base、M3 Pro/Max CPU 三元组、M5 base/Pro 布局、M6 SoC die 排除、A18 计划、cache。
- `HardwareSamplerTests`：温度 source/count/label。

缺口（按影响排序）：

1. **没有断言组内 `.maximum` 的测试**：`testM3ProMaxCPUUsesISMCGroups...` 只断言 3 个成员、不含 `Tf`，没有断言 `.maximum`；如果代码回退到 `.mean`，测试仍绿。
2. **没有部分三元组测试**：只读到 A、或 A+B 时，是否仍算一个样本、取什么值、分母是否 +1。
3. **没有 M4 计划测试**：M4 Base/Pro/Max 的 Key 集、bank A/B、GPU 分组都没有覆盖。
4. **没有 bank 互斥 / 选择测试**：M4 Pro 的 `Tp0` 与 `Tp1i` 只能一个 live；当前没有“按 Key 是否存在选择 bank”的测试，也没有实现。
5. **没有 40.0 测试**：全 40.0、部分 40.0、40.0 + 真值混合都没有覆盖。
6. **没有别名/聚合重复计权测试**：M3 Pro `Te0S` 派生、M5 `Tm*`、M6 E cluster 都没有断言。
7. **没有 GPU pair 归约测试**：M3 Base / A18 的 pair 用 `.mean`，没有测试证明这是有意的。
8. **没有 fallback 部分可用测试**：primary 只有 1 个组可读时，fallback 不参与；没有测试固定这个语义。
9. **live test 只检查 0...150 范围**，不检查“平均值是否由正确的组构成”。

## 7. 最小整改建议

按“证据支持 + 影响平均值正确性”排序；不改架构、不扩 UI。

### P0：有强证据、建议先做

**P0-1 M3 Pro/Max/Ultra GPU：`Tf*` → `Tg*`**

- 问题：当前 `Tf14/Tf18/Tf19/Tf1A/Tf24/Tf28/Tf29/Tf2A` 是 Fabric，不是 GPU 簇。
- 影响：GPU 平均混入 Fabric 温度；iSMC 的 M5 Max 实测显示 Tf 会被 CPU 负载带动，读数不是 GPU。
- 证据：iSMC `temp.txt`（GPU 1–21 均为 `Tg*` 成对；Tf0*/Tf4* 在 M3/M4 Max 随 P 负载上升）；macos-smc 实测 M5 Max（Tf = GPU fabric，不用）；Fanny（GPU 家族 = Tg，Tf 仅 fallback）；smctemp（GPU = Tg）；本机 Mac15,9 的 Tf 随 CPU 负载上升。
- 范围：仅 M3 Pro/Max/Ultra。
- 验证：Mac15,9 GPU 负载，比较 `Tf*` 与 `Tg*` 响应；不要求立即做，但改前最好有一次 GPU 负载记录。

**P0-2 M3 Base CPU：`Tf*` → `Tp* + Te*`**

- 问题：`Tf*` 是 Fabric；Mac15,12 上多数不可读。
- 影响：M3 Air 的 CPU 平均可能只有 1 个 E 样本，或混入 Fabric。
- 证据：iSMC M3 Base（16 P 三元组 + 2 E 组）；macos-smc 明确写“Stats 的 M3 alt 表与 iSMC 冲突，raw dumps favour iSMC”；Fanny 的家族规则。
- 范围：仅 M3 Base（Mac15,12/13）。
- 验证：需要 Mac15,12/13 的 idle + P load dump，确认 16 个 P 三元组可读；没有 dump 前先把 `.maximum` 和分组写好，但不要宣称已验证。

### P1：方向正确，但需要目标机型 dump 或产品决策

**P1-1 统一组内归约语义（`.maximum` vs `.mean`）**

- 问题：M3 Pro/Max CPU 用 max，M3 Base GPU、M3 Pro/Max GPU fallback、M5 Pro/Max、M6、A18 用 mean；同一“三元组/成对”语义不一致。
- 影响：mean 会系统性地低报（第三 Key 通常最热；pair 的第二个 Key 通常更高）。
- 证据：iSMC “last non-zero wins” / “third key hottest”；Fanny/macos-smc 的 max/上限规则；当前代码的 `.maximum` 只在 M3 CPU。
- 范围：有明确 probe+max 语义、且已有实测/社区证据的组。M3 Base GPU 可以先加 `.maximum` 并补断言；A18/M6/M5 的 mean/max 差异先记录，不随本次 Key 修复自动改。
- 建议：先统一“什么时候用 max”的规则并落成测试，再逐个 SKU 应用；不要在没有目标机型数据时批量改。

**P1-2 M4 Pro CPU/GPU 按 SKU 拆分 + bank 选择**

- 问题：当前 12 个 Key 混用 base/Pro/Max；Pro 缺 P5–8，含 `Tp0V`（base）、`Tp0e`（Fabric）、`Te09/Te0H`（Pro 不存在）。
- 影响：M4 Pro 的 CPU 平均不是完整的 P/E 平均；#422 的机器就是这一类。
- 证据：iSMC `temp.txt` M4 段（Pro bank A `Tp00–0c` + `Tp0S/0U` + `Tp0W/0Y` + `Tp0a/0c`；bank B `Tp1i–2G`；两 bank never both）；`report-m4-pro*.txt`；#3270。
- 建议：不要用 DeepSeek 清单的“primary 空才 fallback”。先做 **Key 存在性探测**（像 Fanny 的 `cpuCoreKeyNames` 从完整 Key 列表选 bank），再决定 bank；fallback 只作为安全网。需要 Mac16,8 dump。
- 注意：DeepSeek 清单的 M4 Pro GPU 成对建议是错的（见 P1-4），不要照抄。

**P1-3 M2 Base / Pro 的 E 核与 P 核拆分**

- 问题：`Tp1h/1t/1p/1l` 是第二 P bank，不是 E；base 的 `Tp0X/0b/0f/0j` 不是 P5–8；缺 `Te04/05/06`。
- 影响：M2 平均没有 E 核，且 base 的 P 样本混入未知组/聚合。
- 证据：iSMC M2 段（`Te04–06` 是全 M2 的 E 聚合；第二 bank 是 `Tp1A…`；base 与 Pro/Max 布局不同）；smctemp 的 M2 列表照抄 Stats，**不算独立证据**；macos-smc M2 行也是 [stats]。
- 范围：M2 Base 与 Pro/Max 分开；Ultra die-2 暂不纳入。
- 验证：M2 Base/Pro 的 idle + load dump；没有 dump 不执行完整替换。

**P1-4 撤回 DeepSeek 清单的 M4 Pro GPU 成对建议**

- 问题：清单把 `Tg04/Tg05`、`Tg0R/Tg0S`、`Tg0X/Tg0Y`、`Tg0K/Tg0L`、`Tg0d/Tg0e`、`Tg0j/Tg0k` 配成对。
- 证据：iSMC 把它们标为不同的 GPU 编号（如 `GPU 11:Tg04` 与 `GPU 12:Tg05`；`GPU 3:Tg0K` 与 `GPU 4:Tg0L`），不是同一组的 probe+max。只有同一 GPU 编号的多行才是 pair（M4 Base 的 `GPU 1:Tg0C/Tg0D`、M4 Max 的 `GPU 27:Tg21/Tg22`）。
- 结论：这条建议是推断，不是证据；从清单撤回。M4 GPU 的正确拆分需要 Mac16,8 的 GPU dump。

### P2：低风险或需要产品决策

**P2-1 40.0 °C 停核哨兵 + die 回退**
只在有证据的 SKU/Key 上剔除 40.0，并加 `TCMb/TCMz` 回退；不要全局过滤。需要真机验证 die key。

**P2-2 “CPU average”的统计口径**
当前是按配置组等权，不是按核心等权；M3 Base/Pro 的 P 权重明显高于 E，M5 Pro/Max 的 Super 权重高于 P。要么明确文档化为“热区平均”，要么改成按核心/簇加权。这是产品决策，不应混在 Key 修复里。

**P2-3 cache backoff 与停核 0**
如果未来把停核读 0 的 bank 加入计划，0 会触发 30s+ 退避，可能漏掉唤醒后的真实值。需要把“结构无效”和“停核占位”分开处理，或对已知的停核 slot 不记失败。

**P2-4 M1 GPU 覆盖、M4 Base/Max GPU**
M1 Pro/Max 的 GPU 簇覆盖不足；M4 Base/Max 的 GPU 分组需要对应 dump。属于覆盖率/精度，不是当前平均值的确定错误。

## 8. 明确不建议改动

- **M3 Pro/Max/Ultra CPU**：已经修好，且本机有 idle/load 证据；不要再动，除非重新定义统计口径。
- **M5 Base CPU/GPU**：与 iSMC 一致；没有发现 Stats 错。M5 Pro/Max 的 `Tm*` 语义冲突另列待验证。
- **M5/M6/A18 的组归约**：不建议在本次自动改 mean→max；这是统计口径决策（见 P1-1），需要单独评估。
- **M6**：iSMC 单次 run，证据不足；当前是 candidate，不要因为“项目多”就升为 measured。
- **A18**：无真机；保持 candidate。
- **Intel**：保持现有 `TC% C/c` + package fallback。
- **M3 Base GPU**：读性与 pair 来自 Mac15,12 实测；只讨论 mean vs max，不要换成未验证的 Tg 列表。
- **M1 CPU**：probe B 可用；升级到 max 是精度优化，不是 correctness 修复。
- **40.0 全局过滤**：不要做；只按 SKU/Key。
- **DeepSeek 清单的 M4 Pro GPU 成对建议**：不要执行。
- **M2/M4 的完整替换表**：没有目标机型 dump 前不要整表替换。

## 9. 需要真机验证的清单

| 机型 | 负载 | 要看的 Key | 期望 |
| --- | --- | --- | --- |
| Mac16,8（M4 Pro 12/14 核） | idle + 8×`yes` + GPU 负载 | 完整 `Tp*`/`Te*` Key 列表；`Tp00–0c` vs `Tp1i–2G`；`Tg*` 编号 | 只有一个 P bank live；E 只有 `Te04–06`/`Te0R–T`；40.0 只出现在停核 slot；GPU 同编号才是 pair |
| Mac16,9（M4 Max） | idle + P load + GPU load | `Tp0d–0f`/`Tp0g–0k`；GPU 27–37 | P11–12 在 Max 上按核心响应；GPU pair 同编号 |
| Mac16,12（M4 base） | idle + load | `Te08–0A`/`Te0G–0I`；`Tp0U–0f`；GPU 1–9 | E 4 组；P 8 组；GPU 9 对 |
| Mac15,12/13（M3 Air） | idle + P load | `Tp00–10` 16 个三元组；`Te04–06`/`Te0K–0M` | 16 个 P 三元组可读；Tf 不存在或不响应 P |
| Mac15,9（M3 Max） | GPU load | `Tf14…Tf2A` vs `Tg04/05…` | Tf 随 CPU/GPU 都不专一；Tg 才是 GPU 簇 |
| M2 base（如 Mac14,2） | idle + P load | `Te04–06`；`Tp1h/1t/1p/1l`；`Tp0X/0b/0f/0j` | E 是 `Te` 聚合；`Tp1*` 是第二 P bank 或不存在 |
| M2 Pro/Max（Mac14,9/10） | idle + P load | 同上 + `Tp0W–0k` | P5–8 是 `Tp0W/0a/0e/0i` 系列；E 是 `Te04–06` |
| M5 Max（Mac17,7） | idle + P load | `Tm*` vs `Tp*` | 判断 `Tm` 是 P-cluster 还是 memory |
| Mac18,5（M6） | idle + P load | `Tp07/09`、`Tp0g/0j`、E cluster | 复现第二次 run，确认 pair 与 E cluster |
| MacBook Neo（A18） | idle + load | A18 三元组与 4 对 GPU | 首次真机验证 |

## 10. 来源与证据依赖

| 来源 | 文件/链接 | 独立性 | 用途与限制 |
| --- | --- | --- | --- |
| Stats | `Modules/Sensors/values.swift`、`readers.swift` | 独立实现，但它是我们旧表的来源 | 证明 `average: true` 的扁平策略；不证明 Key 的物理分组；M1–M4 旧表来自它 |
| iSMC | `src/temp.txt`、`internal/cmd/guess.go`、`internal/reports/report-m*.txt` | 以 dump 为主；少量行引用社区/Stats | 本次主要证据；三元组、alias、40.0、M4 bank 都来自这里 |
| macos-smc docs | `docs/smc-keys.md` | M5 Max 实测；M1–M4 行标 [stats]/[iSMC] | M5 实测独立；M3 明确说 raw dumps favour iSMC；M4 行是 Stats 转述，不能当独立证据 |
| smctemp | `smctemp.cc` | M2/M3 GPU/M4/M5 有注释引用 Stats；M3 CPU 用 Tp 不用 Tf | 温度上下限 10–120 可独立参考；不能把它的 M2 E 标签当独立证据 |
| Fanny | `SensorCatalog.swift`、`TemperatureSelector.swift` | 独立代码选择；可能参考 Stats/iSMC | 家族规则（Tp/Te/Tm CPU、Tg GPU、Tf fallback）、40.0、die 回退；新项目，需谨慎 |
| mectrics | `SensorsProvider.swift` | 独立通用规则 | 前缀分类（Tp/Te/TC CPU、Tg GPU、Tm memory）；没有 SKU dump |
| macmon / mactop | `sources.rs` / `ioreport.m` | IOHID 传感器名 | 只证明数值量级，不提供 SMC Key |
| Mac-Unseen | 打包 iSMC 依赖 | 不独立 | 不作为证据 |
| 本机 Mac15,9 | 本次 idle + 8×`yes` dump | 独立实测 | 证明 M3 Max 上 Tf 只涨 5–8 °C、Tp 涨 12–20 °C；不覆盖 M2/M4 |

证据链结论：

- **M3 Tf vs Tp/Te/Tg**：iSMC 原始 dump + macos-smc（转述 iSMC）+ Fanny 独立家族规则 + 本机实测 → 高。
- **M3 精确的 16/12 个 P 三元组**：只有 iSMC 的逐型号 dump → 中。
- **M2 E 标签**：只有 iSMC 的详细分析；smctemp/macos-smc 的 M2 行都来自 Stats → 中偏低。
- **M4 Pro bank 与 GPU 编号**：iSMC 的 `report-m4-pro*.txt`；没有本机设备 → 中，必须真机复核。
- **DeepSeek 清单的 M4 Pro GPU 成对**：没有原始证据，且与 iSMC 的 GPU 编号冲突 → 低，撤回。

## 11. 对 DeepSeek 清单的逐项判定

| 清单项 | 判定 | 理由 |
| --- | --- | --- |
| M3 Pro/Max CPU 三元组 | 采纳（已完成） | iSMC + 本机实测 |
| M2 Base E 用 `Te04–06`、P 用 4 组 | 方向采纳，待 dump | iSMC 单家；base 布局需复核 |
| M2 Pro/Max P5–8 用 `Tp0W/0a/0e/0i` 系列 | 方向采纳，待 dump | iSMC 单家 |
| M3 Base 16 P 三元组 + 2 E 组 | 方向采纳，待 dump | iSMC + macos-smc 支持“Tf 非 CPU”；精确列表需 Mac15,12/13 |
| M4 Base CPU/GPU | 暂不执行 | 需要 Mac16,12 dump；当前清单的 E/P 组来自 iSMC，但目标机型未验证 |
| M4 Pro CPU bank A + fallback B | 部分采纳；需改为 Key 存在性选择 | fallback-on-empty 不够；iSMC 明确两 bank never both |
| M4 Pro GPU 成对 | **拒绝** | iSMC 是不同 GPU 编号，不是 pair |
| M4 Max CPU/GPU | 暂不执行 | 需要 Mac16,9 dump |
| M3 Pro/Max GPU `Tg*` 成对 | 采纳，P0 | iSMC/macos-smc/Fanny/smctemp；同编号成对 |
| M1 GPU 扩展到 8 对 | 可选，不紧急 | 覆盖优化，不是 correctness |
| M1 CPU 升级到 max | 可选 | 精度优化 |
| 40.0 + die 回退 | 单独后续，不混入 Key 修复 | 需要真机验证 `TCMb/TCMz` |
| 组内 max 统一 | 需要决策 + 测试 | 影响 M5/M6/A18/M3 Base GPU 的数值 |

## 12. 完成标准核对

- 已读完 `sensor-key-fix-list.md` 并逐项判定：§11。
- 已定位实际平均值代码路径：§2。
- 已区分独立组与原始 Key：§2、§4。
- 已核对 M2 分类争议、M3 Tf/Tp/Te/Tg、M4 GPU 分组与 CPU bank、40 °C 范围：§3、§4、§5、§9。
- 未提出未经验证的全局 40 °C 过滤：§5。
- 已明确分母与权重规则：§2、§4.4。
- 证据不足项均标“待验证/中/低”：§3、§9、§10。
- 未修改产品源码、测试、配置或既有文档；只新增本报告。
