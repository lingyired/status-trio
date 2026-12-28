# PR #471 隧道下的网卡优先级修复计划

> 原 PR 已按偏好顺序选择网卡。本计划修正评审期间一度引入的固定有线优先行为，并保留对非隧道接口的保护。

**目标**　当 TUN 隐藏底层连接类型时，按系统偏好顺序推断物理网卡，避免把优先的 Wi-Fi 显示成有线。

**方案**　沿用 Swift、Network.framework 和 XCTest。只在 `NetworkPathSnapshot.resolve` 的隧道分支选取第一个物理接口，保留现有名称检查。偏好顺序只能用于推断，无法证明实际流量路径。

**依据**　[PR #471](https://github.com/lingyired/status-trio/pull/471) 和 [Apple 对 availableInterfaces 的说明](https://developer.apple.com/documentation/network/nwpath/availableinterfaces)。工作区基于 `c95a82a2`，保留已有的桥接保护。

## Global Constraints

- 支持 macOS 13 及以上。
- 不改全局有线优先规则、权限、采样、设置和 UI。直接报告的物理类型优先于推断。

## Review Focus

1. TUN 与两块物理网卡共存时，两种顺序分别选中对应的第一块。
2. 首个 other 是桥接时，即使后面有隧道也不回退。
3. 未使用 other 或列表缺少 other 时，不推断网卡。
4. 断网时不凭可用接口补出连接，显式物理信号不被隧道覆盖。
5. 低数据模式随快照保留，无物理接口时仍为 other。

### Task 1: 恢复隧道下的接口顺序并补回归测试

**文件与接口**　先读 `.agents/rules/network.md`。测试改 `Tests/StatusTrioCoreTests/NetworkConnectionMonitorTests.swift`，实现改 `Sources/StatusTrioCore/Monitoring/NetworkConnectionMonitor.swift`，同步 `docs/ethernet-link-status.md`。保留 `NetworkPathSnapshot.resolve(connected:usesWired:usesWireless:usesOther:availableInterfaces:constrained:)` 的签名和返回类型。

- [x] 1. 将双网卡测试改名为 `testTunnelPathRespectsPhysicalInterfaceOrder`。断言有线在前返回 `.ethernet` 和 `(true, false)`，Wi-Fi 在前返回 `.wifi` 和 `(false, true)`，两个布尔值依次为 wired、wireless。至少一例传入并断言 `constrained: true`。
- [x] 2. 扩展普通 other 测试，覆盖 `bridge0 + Wi-Fi`、`bridge0 + utun4 + Ethernet`、缺少 other、`usesOther == false` 但有 utun4 和物理网卡。均断言 `.other` 及两个标志为 false。显式物理信号测试增加 `usesOther == true` 的交叉情况。断网测试同时断言两个标志为 false，保留原有单网卡和无物理网卡用例。
- [x] 3. 执行 `bash scripts/test.sh 'NetworkConnectionMonitorTests'`。确认中间版本把 Wi-Fi 在前的场景判成有线，记录失败断言。
- [x] 4. 仅在已联网、无显式物理信号、使用 other 且第一个 other 名称通过 `TunnelInterfaceClassifier.isTunnelInterface` 时，按列表顺序取第一个 wiredEthernet 或 wifi，仅置对应标志。保留 constrained 和原有兜底。修改英文注释与文档，区分系统显式报告和隧道推断。
- [x] 5. 重跑 `bash scripts/test.sh 'NetworkConnectionMonitorTests'` 并执行 `git diff --check`，均应成功。由主会话复核差异、执行网络与展示相关 quick 和 docs 验证，记录未实测项。

## 验证结果

- 评审期间的中间版本中，双网卡测试的 3 个断言失败，包括 Wi-Fi 排在前面时返回有线。修复后网络监控器的 9 个测试全部通过。
- `quick` 覆盖网络、状态面板、图标和菜单，共 63 项通过（含上述 9 项）。另跑 `PrimaryLinkResolverTests|PrimaryLinkControllerTests`，22 项通过。`docs` 和 `git diff --check` 通过。
- 真实 TUN 与双网卡切换、macOS 13 运行情况仍需实机验证。
