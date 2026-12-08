# 温度 Key 待修清单（按型号）

> 基线：worktree `dsh-ed57ef3d-9220`，`37b03f23`。
> 记号：`A/B/C` 是一个三元组（probe A、probe B、max），组内取 `max`；`A/B` 是一对（probe、max），组内取 `max`。
> 主要依据：iSMC `src/temp.txt`；旁证：smctemp、Fanny、mectrics、本机 Mac15,9 空载/满载。
> 置信度：**高** = 多项目一致或本机实测；**中** = iSMC 单家详细 dump；**待验证** = 需要对应真机。
>
> **状态（2026-12-08 修订）**：M3 Pro/Max/Ultra CPU、M3 Base CPU、M3 Pro/Max/Ultra GPU、M3 Base GPU pair 归约（max）已修；组级 40.0 过滤保留。**M2 / M4 / M5 / M6 按 #358 / 1.10.3 已验证并发布的表为准，本清单里的 open-source 建议不覆盖它们**；M4 Pro 的双 bank 合并暂不采用。

## 0. 总表

| 型号 | CPU | GPU | 优先级 |
| --- | --- | --- | --- |
| M1 / Pro / Max / Ultra | 可用（probe B），可选升级 | 单键，可升级成对 | 低 |
| M2 Base | 保持 #358 表（已验证） | 保持 #358 表 | — |
| M2 Pro / Max / Ultra | 保持 #358 表（已验证） | 保持 #358 表 | — |
| M3 Base | **已修**（iSMC Tp/Te；待真机复核） | 已对（pair 改 max） | — |
| M3 Pro / Max / Ultra | **已修**（iSMC 三元组） | **已修**（`Tg*` 成对；待 GPU 负载复核） | — |
| M4 Base / Pro / Max | 保持 #358 表（已验证） | 保持 #358 表 | — |
| M5 Base / Pro / Max | 保持 #358 表（已验证） | 保持 #358 表 | — |
| M6 | 保持 #358 表（已验证） | 保持 #358 表 | — |
| A18 Pro | 保持 | 保持 | — |
| Intel | 保持 | 保持 | — |

## 1. 已修（M3 Pro/Max/Ultra CPU）

旧表（Stats）：

```text
Te05, Te0L, Te0P, Te0S,
Tf04, Tf09, Tf0A, Tf0B, Tf0D, Tf0E,
Tf44, Tf49, Tf4A, Tf4B, Tf4D, Tf4E
```

新表（iSMC，每组取 max）：

```text
E（Max/Ultra）: Te04/05/06, Te0K/0L/0M
E（Pro）      : Te04/05/06, Te0G/0H/0I, Te0R/0S/0T
P（三组共用） : Tp04/05/06, Tp0C/0D/0E, Tp0K/0L/0M, Tp0R/0S/0T,
                Tp0U/0V/0W, Tp0a/0b/0c, Tp0g/0h/0i, Tp0m/0n/0o,
                Tp16/17/18, Tp1E/1F/1G, Tp1I/1J/1K, Tp1Q/1R/1S
```

本机 Mac15,9：`Tf*` 满载只涨 5–8 °C，`Tp*` 涨 12–20 °C；旧平均 60→66，新平均 72→82（空载→满载）。

## 2. CPU 待修（M2/M4 建议暂不实施）

> M2/M4 以 #358 / 1.10.3 已验证表为准；下面是 open-source 建议，留作后续真机验收时参考。

### M2 Base

现在：

```text
Tp1h, Tp1t, Tp1p, Tp1l,
Tp01, Tp05, Tp09, Tp0D, Tp0X, Tp0b, Tp0f, Tp0j
```

问题：前 4 个是第二 P bank 的 probe B（Stats 标成 E 核）；`Tp0X/0b/0f/0j` 在 base 上不是 P5–8（是未知组/聚合）；完全没有 E 聚合。

改为：

```text
E: Te04/05/06
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E
```

依据：iSMC M2 Base；Fanny/mectrics 的家族分类。置信度：中。

### M2 Pro / Max / Ultra

现在：同 M2 Base。

改为：

```text
E: Te04/05/06
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E,
   Tp0W/0X/0Y, Tp0a/0b/0c, Tp0e/0f/0g, Tp0i/0j/0k
```

Ultra 的 die-2 暂不纳入（和 M1 Ultra 的口径一致）。置信度：中。

### M3 Base（已修，待真机复核）

原实现：

```text
Te05, Te0L, Te0P, Te0S,
Tf04, Tf09, Tf0A, Tf0B, Tf0D, Tf0E,
Tf44, Tf49, Tf4A, Tf4B, Tf4D, Tf4E
```

问题：`Tf*` 是 Fabric Block；Mac15,12 上大多不存在，实际只剩 `Te05`。

改为：

```text
E: Te04/05/06, Te0K/0L/0M
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E,
   Tp0G/0H/0I, Tp0K/0L/0M, Tp0O/0P/0Q, Tp0S/0T/0U,
   Tp0W/0X/0Y, Tp0a/0b/0c, Tp0e/0f/0g, Tp0i/0j/0k,
   Tp0m/0n/0o, Tp0q/0r/0s, Tp0u/0v/0w, Tp0y/0z/10
```

依据：iSMC M3 Base（Mac15,13 dump + 4 核负载）。置信度：中（需要 Mac15,12/13 复核可读性）。

### M4 Base

现在：

```text
Te05, Te0S, Te09, Te0H,
Tp01, Tp05, Tp09, Tp0D, Tp0V, Tp0Y, Tp0b, Tp0e
```

问题：Stats 把 base/Pro/Max 的三元组成员混在一张表；`Tp0V` 是 base 组、`Tp0e` 是 Fabric。

改为：

```text
E: Te04/05/06, Te0R/0S/0T, Te08/09/0A, Te0G/0H/0I
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E,
   Tp0U/0V/0W, Tp0X/0Y/0Z, Tp0a/0b/0c, Tp0d/0e/0f
```

依据：iSMC M4 Base（6 个 m4* dump）。置信度：中。

### M4 Pro（未实施，以 #358 为准）

原实现：同 M4 Base。

问题：Pro 只有 2 个 E 簇（`Te04–06`、`Te0R–T`），Stats 的 `Te09/Te0H` 在 Pro 上不存在；`Tp0V` 是 base 组；`Tp0e` 是 Fabric；缺 P5–8。

改为（bank A，优先）：

```text
E: Te04/05/06, Te0R/0S/0T
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E,
   Tp0G/0H/0I, Tp0K/0L/0M, Tp0O/0P/0Q,
   Tp0S/0T/0U, Tp0W/0X/0Y, Tp0a/0b/0c
```

fallback（部分 14 核机型用 Tp1i-scheme，和 bank A “never both”）：

```text
P: Tp1i/1j/1k, Tp1m/1n/1o, Tp1q/1t/1u, Tp1v/1w/1x,
   Tp1y/1z/20, Tp21/22/23, Tp24/25/26, Tp27/28/29,
   Tp2A/2B/2C, Tp2D/2E/2G
```

依据：iSMC M4 Pro（Mac16,8/Mac16,7 dump）；#3270 的 `Te06/Te0T` 是这 2 个 E 簇的成员，不是“改名”；`Tp0H` 是 P core 5。置信度：中（需要 Mac16,8 dump 复核 bank 选择）。

### M4 Max

改为（bank A）：

```text
E: Te04/05/06, Te0R/0S/0T
P: Tp00/01/02, Tp04/05/06, Tp08/09/0A, Tp0C/0D/0E,
   Tp0G/0H/0I, Tp0K/0L/0M, Tp0O/0P/0Q,
   Tp0S/0T/0U, Tp0W/0X/0Y, Tp0a/0b/0c,
   Tp0d/0e/0f, Tp0g/0i/0k
```

fallback（Tp1i-scheme）：

```text
P: Tp1i…2G（同 Pro 的 10 组）,
   Tp2I/2J/2K, Tp2L/2M/2N
```

依据：iSMC M4 Max（Mac16,9）；Fabric 1–2 在 Max 上是 P11–12。置信度：中。

## 3. GPU 待修（M2/M4 建议暂不实施）

> M2/M4 以 #358 / 1.10.3 已验证表为准；下面是 open-source 建议，留作后续真机验收时参考。

### M1 全系

现在（单键）：

```text
Tg05, Tg0D, Tg0L, Tg0T
```

建议（成对，取 max）：

```text
Tg04/05, Tg0C/0D, Tg0K/0L, Tg0S/0T,
Tg0a/0b, Tg0i/0j, Tg0q/0r, Tg0y/0z
```

依据：iSMC M1 GPU 簇；smctemp/Fanny 用 `Tg` 家族。置信度：中。不是错误，只是覆盖更全。

### M2 Base

现在：`Tg0f, Tg0j`。

问题：`Tg0f` 是 GPU1 的 max，`Tg0j` 不是 base 的 GPU 簇。

改为：

```text
Tg0e/0f, Tg0m/0n, Tg0q/0r
```

### M2 Pro / Max / Ultra

现在：同 M2 Base。

改为：

```text
Tg0e/0f（GPU1，共用）,
Tg0W/0X（GPU2）, Tg0i/0j（GPU3）,
Tg1g/1h（GPU4）, Tg1k/1l（GPU5）,
Max 再加：Tg2W/2X（6）, Tg2e/2f（7）, Tg3Y/3Z（8）
```

依据：iSMC M2；Pro 只有 GPU1–5。置信度：中。

### M3 Pro / Max / Ultra（已修，待 GPU 负载复核）

原实现（单键，Tf）：

```text
Tf14, Tf18, Tf19, Tf1A, Tf24, Tf28, Tf29, Tf2A
fallback: Tg0C/0D, Tg0K/0L, Tg0U/0V, Tg0u/0v
```

问题：`Tf1*/Tf2*` 是 Fabric Block；iSMC、smctemp、Fanny、mectrics 的 GPU 都是 `Tg*`。

改为（成对，取 max；缺的 Key 自动跳过）：

```text
Tg04/05, Tg0C/0D, Tg0K/0L, Tg00/01, Tg0U/0V, Tg0u/0v,
Tg12/13, Tg1A/1B, Tg1k/1l,
Max 再加：Tg0y/0z, Tg1E/1F, Tg16/17, Tg1s/1t, Tg1x/1y,
          Tg21/22, Tg29/2A, Tg2H/2I, Tg33/34, Tg3B/3C,
          Tg3J/3K, Tg3x/3y
```

依据：iSMC + smctemp + Fanny + mectrics。置信度：高（方向），数值仍需 GPU 负载验证。

### M4 Base

现在（12 个单键）：

```text
Tg0G, Tg0H, Tg0J, Tg0K, Tg0L, Tg0T,
Tg0d, Tg0e, Tg0j, Tg0k, Tg1U, Tg1k
```

改为（9 对）：

```text
Tg0C/0D, Tg0G/0H, Tg0K/0L, Tg0O/0P, Tg0U/0V,
Tg0X/0Y, Tg0d/0e, Tg0j/0k, Tg0m/0n
```

### M4 Pro（未实施，以 #358 为准）

改为（iSMC 的 Pro 簇；部分 SKU 缺 Key 会自动跳过）：

```text
Tg0K/0L, Tg0d/0e, Tg0j/0k,
Tg04/05, Tg0R/0S, Tg0X/0Y, Tg0y/0z,
Tg1E/1F, Tg1U/1V, Tg1c/1d, Tg1k/1l
```

### M4 Max

改为（Pro 的簇 + Max 专属）：

```text
Tg0K/0L, Tg0d/0e, Tg0j/0k,
Tg04/05, Tg0R/0S, Tg0X/0Y, Tg0y/0z,
Tg1E/1F, Tg1U/1V, Tg1c/1d, Tg1k/1l,
Tg21/22, Tg2H/2I, Tg2P/2Q, Tg2X/2Y, Tg2f/2g,
Tg2n/2o, Tg33/34, Tg3J/3K, Tg3Z/3a, Tg3h/3i, Tg3p/3q
```

依据：iSMC M4 GPU 段。置信度：中（M4 GPU 的 tag 需要真机复核）。

## 4. 跨型号行为

- **10–120 °C 过滤**：已完成（`755881ec`）。
- **40.0 °C 停核哨兵**：已做**组级**规则（iSMC 的 `keepReading` 语义）：同组有真实值就丢 40.0，整组都是 40.0 才保留。全组 40.0 时的 `TCMb/TCMz` die 回退仍未做，需要先在 M3 Max/M4 Pro 上验证 die key。
- **全核停核**：当前返回 nil；Fanny 的方案是回退 die 传感器。可作为后续改进。

## 5. 不需要改

- **M5 Base / Pro / Max**：现有表已按 iSMC 建；M5 Pro/Max 的 `Tm*` 按 P-cluster 聚合，暂不动。
- **M6 / A18 Pro**：现有表来自 iSMC；A18 的问题是覆盖率不是 Key 语义。
- **Intel**：`TC% C/c` + package fallback 保持。
- **M3 Base GPU**：现有 6 对来自 Mac15,12 实测，保持。
- **M1 CPU**：Stats 的 probe B 可用；如果要更接近 iSMC 的 max，可后续统一升级（低优先级）。

## 6. 验证建议

| 改动 | 需要的验证 |
| --- | --- |
| M3 Pro/Max GPU | 本机 Mac15,9 跑 GPU 负载，对比 `Tf*` 与 `Tg*` 的响应 |
| M4 Pro CPU/GPU | Mac16,8 dump（idle + P load + GPU load），确认 bank A/B 和 GPU 簇 |
| M4 Base/Max | 对应机型的 idle + load dump |
| M2 Base/Pro | 对应机型的 idle + load dump；重点看第二 P bank 与 E 聚合 |
| M3 Base | Mac15,12/13 dump，确认 16 个 P 三元组可读 |
| M1 GPU | 可选，Pro/Max 的 GPU 簇是否可读 |

所有改动都应单独提交、单独验收；不要把 Key 表重做和 #422 的哨兵修复混在一个发布里。
