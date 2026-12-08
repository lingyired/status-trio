# 40.0 °C 停核占位值与其他开源项目的处理

> 目的：回答两个问题——(1) 其他项目怎么处理 40.0 °C 停核占位值；(2) 完整 Key 表能不能直接参考开源项目。
> 结论先说：**40.0 不能全局丢弃**，iSMC 的做法是“同组有真实值就丢 40，整组都停核才保留 40”；**完整表可以部分参考，但只有 iSMC 有逐 SKU 的 dump，其他项目多数在转抄 Stats 或 iSMC**。

## 1. 各项目对 40.0 °C 的处理

| 项目 | 处理方式 | 代码/证据 | 评价 |
| --- | --- | --- | --- |
| **iSMC** | 按“同一描述”保留第一个非 40 值；整行都 40 时仍显示 40 | `smc/smc.go:49-53`（`GatedTempCelsius = 40.0`）、`smc/smc.go:339-356`（`keepReading`）、`internal/cmd/guess.go:240-246`（guess 直接跳过 40） | 最保守、最贴合我们的“组”模型 |
| **macos-smc** | 全局丢弃 40.0；有效范围 15–120 | `docs/smc-keys.md` 的 library rule；M4 Max idle 所有 `Tp*` = 40.0，M3 Max `Tp1g..Tp3j` = 40.0 | 简单，但会把真实的 40.0 也丢掉 |
| **Fanny** | 全局丢弃 40.0；15–120；全核停核时回退 `TCMb/TCMz` | `TemperatureSelector.swift:48-52, 97-99` | 有 die 回退，但“全局丢 40”偏激进 |
| **Stats** | 不处理 40.0；CPU/GPU 用 10–120，40 会进入平均 | `Modules/Sensors/readers.swift:170`、`Modules/CPU/readers.swift:297`；#3271 关闭但无修复 commit | 只修了低值，没修 40 |
| **smctemp** | 不处理 40.0；Apple Silicon 10–120 | `smctemp.cc:465, 567-576` | 40 会进入平均 |
| **mectrics** | 不处理 40.0；1–125，取 CPU 前缀的最大值 | `SensorsProvider.swift:36, 61-76` | 用 max 而不是平均，40 可能被真实高温盖过 |
| **mactop** | IOHID 传感器，`temp > 0 && temp < 150` | `ioreport.m:428` | HID 层，没有 40 哨兵 |
| **macmon** | IOHID 传感器，`temp <= 0 || temp > 150` 丢弃 | `src/sources.rs:1598-1601` | 同上 |

### 对我们的含义

- **不要全局丢 40.0**：macos-smc/Fanny 的全局规则会把真实 40.0 也丢掉；Stats/smctemp 又完全不处理。
- **采用 iSMC 的组级规则**：同一个组里如果还有非 40 的真实值，丢掉 40；如果整组都是 40，保留 40（或后续用 die 回退）。这和我们的 `SensorTemperatureGroup` 正好对齐。
- 已实现：`SensorSMCReader.dropGatedPlaceholder(from:)` 在 `representative` 之前按组过滤。单 Key 组不受影响；M4 Pro 的双 bank 合并组会因此自动选中活跃 bank。
- 仍未做：全组 40 时的 `TCMb/TCMz` die 回退。Fanny 做了，但需要先在 M4/M3 Max 上验证 die key 的可读性和数值；目前全组 40 会保留 40，不会回到十几度。

## 2. 完整 Key 表：哪些项目能提供，哪些只是转抄

| 项目 | 逐 SKU 完整度 | 独立性 | 结论 |
| --- | --- | --- | --- |
| **iSMC** `src/temp.txt` + `internal/reports/` | 最完整：M1/M2/M3/M4/M5/M6/A18 都有报告；但 #41 自己列出仍缺 M2 Max/Ultra、M3 Max/Pro 的部分核心标签、M4 Max 只有 idle dump、M5 base E5–6 | 以真实 dump 为主；部分行引用社区/Stats | **首选**，但要接受它自己标注的缺口 |
| **macos-smc** `docs/smc-keys.md` | M1–M5 表；M5 Max 实测；M6 unknown | M1–M4 行标 `[stats]` 或 `[iSMC]`，不是独立 dump | 只能当二手整理；M4 行是 Stats 转述 |
| **smctemp** `smctemp.cc` | M1–M5 的 CPU/GPU 列表 | M2/M3 GPU/M4/M5 有注释引用 Stats；M3 CPU 用 Tp 不用 Tf | 部分独立；不能把它的 M2 E 标签当独立证据 |
| **Fanny** `SensorCatalog.swift` + `TemperatureSelector.swift` | 不按 SKU 建表，按 Key 家族选（Tp/Te/Tm CPU、Tg GPU、Tf fallback） | 独立代码选择，可能参考 Stats/iSMC | 适合验证“家族语义”，不适合当逐 SKU 表 |
| **mectrics** | 通用前缀分类，不按 SKU | 独立 | 只能验证 Tp/Te CPU、Tg GPU 的家族划分 |
| **Stats** | 按代际一张表，不区分 base/Pro/Max | 旧表来源 | 已知把 Fabric 当 CPU/GPU、M2 第二 bank 当 E 核；**不能当完整表** |
| **macmon / mactop** | IOHID 传感器名 | 独立数值参考 | 没有 SMC Key 表 |
| **Mac-Unseen** | 打包 iSMC 依赖 | 不独立 | 不算额外证据 |

结论：

- **M1、M3、M4 Pro、M5、M6、A18** 的 Key 表可以从 iSMC + 其他项目交叉到“可实施”的程度；M4 Pro 还有 Mac16,8 的 `report-m4-pro-4.txt` 和 issue #28，属于目标机型证据。
- **M2 Base/Pro、M4 Max、M4 Base** 仍不完整：iSMC #41 明确说 M2 Max/Ultra 的核心映射、M4 Max 的负载 dump、M5 base 的 E5–6 都还缺。多找几个项目也不能补上，因为其他项目要么转抄 Stats，要么没有这些 SKU 的 dump。
- 所以“完整 Key 表不能参考开源项目吗”的答案是：**能参考，但只有 iSMC 有完整到 Key 级的 dump；其他项目是二手/转抄。M2/M4 Max 的缺口不是“项目找得不够多”，而是上游也没有。**

## 3. 相关 issue 摘要

| Issue | 内容 | 对本次的意义 |
| --- | --- | --- |
| [Stats #3271](https://github.com/exelban/stats/issues/3271) | M4 Pro 停核所有 `Tp*` = 40.0；建议检测“全核同值” | 40.0 是真实哨兵；Stats 关闭但未修复 |
| [Stats #3692](https://github.com/exelban/stats/issues/3692) | M4 Pro CPU 显示 ~15 °C，停核低值被平均 | 我们 10–120 过滤的来源 |
| [Stats #3409](https://github.com/exelban/stats/issues/3409) | M4 Max 17 °C ↔ 高温来回跳，被标 duplicate | 证明 M4 Max 也受影响 |
| [Stats #3270](https://github.com/exelban/stats/issues/3270) | Mac16,8 的 `Te09/Te0H/Tp0V` 不存在，称 `Te06/Te0T/Tp0H` 是替代 | 实际是 Pro 只有 2 个 E 簇；`Tp0H` 是 P5；不是“改名” |
| [iSMC #28](https://github.com/dkorunic/iSMC/issues/28) | Mac16,8 两套 P bank 同时存在、交替 live；停核 bank 读 40.0；iSMC 之前把两边都映射到同一行，显示 40 | **最关键**：M4 Pro 应该合并两个 bank，而不是二选一；40 要按组丢 |
| [iSMC #32](https://github.com/dkorunic/iSMC/issues/32) | Mac16,7 M4 Pro 出现极低值 | 低值哨兵也存在于 M4 Pro 12 核 |
| [iSMC #40](https://github.com/dkorunic/iSMC/issues/40) | 新增 Mac16,7/10/12 报告 | 补了 M4 Pro/base 的 dump |
| [iSMC #41](https://github.com/dkorunic/iSMC/issues/41) | 公开征集 M2 Max/Ultra、M3 Pro/Max、M4 Max、M5 base 数据 | 明确说明哪些 SKU 仍不完整 |
| [iSMC #34](https://github.com/dkorunic/iSMC/issues/34) | M4 Max/M3 Max/M5 Max 输出差异 | 跨 SKU 差异的实例 |
| [iSMC #39](https://github.com/dkorunic/iSMC/issues/39) | M4 Air `TR1d/TR3d` 天文数字 | 解码/范围过滤问题，不是 40 |

## 4. 本次按证据做的改动

1. **组级 40.0 处理**（所有 SKU）：
   - 同一组里 40.0 + 真实值 → 丢掉 40.0；
   - 整组都是 40.0 → 保留 40.0（不回到十几度）；
   - 单 Key 组不变。
2. **M4 Pro 专用计划**（`SensorCapabilityCatalog.m4Pro`）：
   - E：`Te04/05/06`、`Te0R/S/T`；
   - P：10 个核心组，每组合并 bank A + bank B 两个三元组（如 P1 = `Tp00/01/02` + `Tp1i/1j/1k`），组内取 max，40.0 由组级规则丢弃；
   - GPU：iSMC `report-m4-pro-4` 的 22 个独立 `Tg*` 组（不是相邻 Key 成对）；
   - 依据：iSMC #28 + `report-m4-pro-4.txt`（Mac16,8）+ iSMC `temp.txt`。
3. **测试**：组级 40.0 规则、M4 Pro 双 bank 合并不让停核 bank 获胜、M4 Pro 计划结构、GPU 22 组。

## 5. 仍未解决

- **全组 40.0 的 die 回退**：`TCMb/TCMz` 还没验证；目前全停核会保留 40，不会显示十几度。
- **M4 Max / M4 Base / M2**：iSMC #41 自己说数据不足；不按“多找项目”硬凑。
- **M5 Pro/Max `Tm*`**：iSMC 说是 P-cluster，macos-smc 实测说是 memory；冲突未解。
- **M3 Max/Pro 的 P 核标签**：iSMC #41 说只标了 9/10–12 个 P 核；我们的 12 组是“按三元组平均”，不是严格每核映射。

## 6. 参考

- iSMC：<https://github.com/dkorunic/iSMC>（`src/temp.txt`、`internal/reports/`、`internal/cmd/guess.go`、`smc/smc.go`）
- Stats：<https://github.com/exelban/stats>（`Modules/Sensors/readers.swift`、`Modules/CPU/readers.swift`）
- macos-smc：<https://github.com/sebhildebrandt/macos-smc/blob/main/docs/smc-keys.md>
- Fanny：<https://github.com/DanielStormApps/Fanny>
- smctemp：<https://github.com/narugit/smctemp>
- mectrics：<https://github.com/farukkamcici/mectrics>
- macmon：<https://github.com/vladkens/macmon>
- mactop：<https://github.com/context-labs/mactop>
