# 菜单栏默认分组 Implementation Plan

> 按 subagent-driven-development 分工执行。基线 9b19c7c75e26d866217d8edbd706a7126b0a0851，分支 codex/default-menu-group。保留工作树等待人工验收。

**目标** 让两类实例能直接选择分组、缩小间隙。自动加入默认关闭，升级不擅自合并。

**架构** Swift / SwiftUI / AppKit，macOS 13+。沿用 MenuBarGroupsConfiguration 的成员顺序作为唯一归属来源，额外记录显式独立的实例 ID。只影响菜单栏布局，Dock 图标与原有主图标可见性设置保持不变。不增加轮询。

## 1. 存储、迁移与批量操作

- [x] 在 Tests/StatusTrioCoreTests 增加 DefaultMenuBarGroupTests，先跑 bash scripts/test.sh 'MenuBarGroup' 记录旧行为，再覆盖往返、重启、容量和非法移动。
- [x] 修改 MenuBarGroupModels.swift、MenuBarGroupsPersistence.swift、SettingsStore.swift。固定 MenuBarGroup.defaultID。存储加载和写入确保唯一默认组、始终启用、包含唯一主图标，允许组内排序，拒绝移出、跨组、删除、停用。旧主图标从原组迁回，保留其他成员、排序、间距。默认组另计容量，保留十个旧组并容纳全部实例。首次无自定义组时加两个普通空组，仅初始化一次，删后不补。
- [x] 对外约定 store.menuBarGroups.autoJoinDefaultGroup 和 hasPromptedForAutoJoin 均为 Bool，初始 false。store.setAutoJoinDefaultGroup(_ enabled: Bool, applyToExisting: Bool) 仅首次开启可批量加入未指定的全部实例（含关闭的预设），关闭可移出默认组全部实例并记为显式独立。拒绝批量时只改开关和提示记录。store.setMenuBarInstanceGroup(_ instanceID: UUID, groupID: UUID?) 中 nil 表示显式独立。拖放、移出、删组与下拉共用归属逻辑。
- [x] 新建、复制普通实例按当时开关明确赋值，编辑与重新启用不覆盖选择。旧未分组、内置预设初始为空，首次启用未指定预设时按开关确定。检查两个 Seeder、导入、引导入口，保留既有分组。
- [x] 回跑 bash scripts/test.sh 'DefaultMenuBarGroup|MenuBarDefaultGroup|MenuBarGroup|RingIconInstancesRuntime'，更新受影响旧断言并保留原测试意图。

## 2. 分组页及两个编辑器

- [x] MenuBarGroupsSectionView.swift 用现有组件显示默认关闭开关。首次开启弹窗提供「仅应用于新实例」「加入默认分组」，关闭时提供「保留当前分组」「独立显示」。选择后再落盘。说明覆盖尚未启用的预设。默认组置顶、说明与主图标绑定，隐藏删除停用和移出主图标入口，禁止拖出。保留普通分组操作。
- [x] 两种实例编辑页复用所属分组选择器，未指定显示独立，可选默认及自定义组。提示「加入分组后，可自由调整组内实例之间的间隙，让菜单栏更紧凑。」处理草稿取消、失效分组。保留菜单栏分组页原名。
- [x] 更新 LocalizationKey.swift 和全部语言 Localizable.strings，覆盖 UI 行为测试。由全量测试覆盖 MenuBarGroup、SettingsViewTests 和 Localization。

## 3. 运行时与设置传输

- [x] 检查 MenuBarInstancesRuntime.swift 与 StatusBarController。默认组仅有主图标可见时保留原生主图标位置、交互，其他成员加入后不重复显示。覆盖隐藏主图标、停用成员、空组无占位的测试。
- [x] SettingsPreferenceCatalog.swift 和 SettingsSemanticCatalog 记录自动加入及归属，复用 menuBarGroups 导入导出，旧文件兼容，校验不存在的引用。同步 SettingsSchemaExporter 生成物及 docs/settings/settings-inventory.md。由聚焦和全量测试覆盖 SettingsTransfer、SettingsPreferenceCatalog、MenuBarGroup 和 RingIconInstancesRuntime。

## 4. 交付

- [x] 检查 git diff --check、最新 origin/main 和跨文件冲突，执行 bash scripts/verify-local.sh full。记录失败、跳过和实机覆盖范围。
- [ ] 人工验收覆盖首次启用与拒绝、关闭两种选择、重启不补空组、两类实例归属及右键与间隙、主图标单独显示。未验收不合并、不推送。

## 验证记录

- bash scripts/verify-local.sh full 退出码 0。Release 编译、非 Universal 本地验证包、平台与 Helper 契约通过。未进行正式签名、公证、发布或实机验收。

- 基线通过 25 项。首轮联调发现已有测试允许主图标移出、普通组计数含默认组、模拟实例注册顺序及默认快照不匹配。已修正约束、测试数据和初始组 ID，保留 10 个普通组的容量。普通组编号只统计未命名组。
- 聚焦分组及运行时 96 项通过。全量 XCTest 两个目标分别报告 120 和 5222 项，后者跳过 108 项。Swift Testing 报告 1483 项，日志含 41 条可见 UI 跳过记录。均无失败。
- 实际交互仍需确认。测试时先开启一个预设，再打开自动加入并选择批量加入，检查手动设为独立的实例不受影响。关闭时选择独立显示，检查主图标仍在默认组。使用真实菜单栏核对位置、间隙和点击行为。
