# 菜单栏分组（issue #454）设计

日期：2026-12-17
分支：`menubar-group-merge`

## 要解决的问题

主菜单栏图标、图标实例（圆环）和菜单栏实例（文本行）目前各自占一个
`NSStatusItem`。它们之间的间隙由 macOS 决定，用户无法调小。用户希望把任意几个
合并到同一个菜单栏项里，自己控制组内间隙。

## 范围

**做**：

- 新增设置页「菜单栏分组」，位于侧栏「菜单栏布局」之后。
- 组是"放置关系"，不是容器：成员保留自己的配置、启用状态、单独点击行为。
- 一个组占一个系统菜单栏项；组内成员横向排列，间隙由组的 `gap`（0–20 pt，
  默认 4）决定。
- 任意挑选成员、多组并存；一个成员同时只能属于一个组；未加入组的实例保持现状。
- 组级右键（组内任意位置）；组不再有自己的左键动作——点成员就是成员的动作，
  点在空隙时归"水平上最近的那个成员"，因此组里没有点击死区。
- 新建组、重命名、删除组、启用/停用组、上下移动成员、加入/移出组。
- 组配置进入设置导出/导入（`menuBarGroups`），与实例 id 一同迁移。

- 主图标可以加入分组，点击后面板锚定在分组按钮。位置设置决定主图标是否在菜单栏显示。
  分组只改变菜单栏的排列，Dock 仍然显示来自同一场景的主图标。
- 两栏共用实例行和原生拖放。右栏按组折叠，拖入满组时原有归属保持不变。
- 组内成员暂不支持独立的悬停动作，组内所有成员共用一个按钮。

## 结构

```
MenuBarGroupMember { .instance(UUID) | .mainIcon }
MenuBarGroup { id, name, members[], gap, isEnabled, clickAction, rightClick }
MenuBarGroupsConfiguration { schemaVersion, groups[] }   // 上限 10 组 / 每组 12 成员
```

- `MenuBarGroupsPersistence` 用一个 defaults 键存 JSON，解码失败回退"没有分组"。
- `MenuBarGroupsConfiguration.validated()`：组 id 去重、成员跨组唯一（先出现者保留）、
  gap 夹紧、组数/成员数上限。空组保留（用户先建组再加成员），但不占菜单栏项。
- `SettingsStore.menuBarGroups` 持久化，并提供 add/update/delete/join/leave/move/prune。

## 渲染

`MenuBarInstancesController` 维护两套 item：实例 item 与组 item。组成员不再拥有自己
的 item（不 purge 其 autosave，拆组后位置可恢复）。

`MenuBarInstancesRuntime.renderGroup` 组合成员图像。独立文字实例继续使用主线的实时文本视图。

- 文本成员 → `MenuBarInstanceRenderer.measure` + `renderLayers`，得到
  system/custom 两层与尺寸；
- 圆环成员 → `RingIconInstanceRenderer.render`，得到彩色位图；
- `MenuBarGroupRenderer.compose` 按 `gap` 横向排列、垂直居中，输出合成后的
  system/custom 两层与每个成员的 x 区间；
- 组 item 只写透明 footprint（宽度=合成宽度），墨迹仍由 CALayer 呈现，
  沿用"不反复改写 `NSStatusItem.image`"的既有约束。

## 交互

- 点击坐标换算到组图坐标，落在成员区间 → 执行该成员的左键动作（与独立时同一
  代码路径 `performClick(instance:button:)`）。
- 落在间隙/边缘 → 归距该点最近的成员，避免出现"点了没反应"的空带。
- 右键 → 组的 `rightClick`（默认"与主图标相同"）；需要菜单时在组按钮下方弹出主
  菜单（`StatusBarController.showContextMenu(anchoredTo:)`）。

## 验证

- `MenuBarGroupTests`：跨组唯一、gap 夹紧、上限、容错解码、持久化往返、合成宽度、
  间隙点击归属。
- 交付前按渲染类改动跑 `full`。真机 Ventura / 当前 macOS 的菜单栏行为仍需人工确认。
