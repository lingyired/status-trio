# Menu Bar Instances — Manual Acceptance Matrix

Build: development bundle from this worktree (see `scripts/build-worktree.sh`).
Feature: `settings.tab.menuBarInstances` → 设置 › 菜单栏实例.

## How to test

1. Build the dev app for this branch: `bash scripts/build-worktree.sh` (or `release no-open`).
2. Open Settings › 菜单栏实例.
3. Add instances from the presets, edit them, and check the real menu bar.

## Cases

| # | Case | Expected |
|---|---|---|
| 1 | Add CPU preset | One status item shows `CPU 45%` (or current value) |
| 2 | Add two instances | Two independent status items; hiding/deleting one never removes the other |
| 3 | Two-line instance (top CPU usage, bottom CPU temp) | Both lines render, sharing one width |
| 4 | Single-line instance | Line is vertically centered |
| 5 | Empty value | Segment shows `--`, item stays in place |
| 6 | Inner/outer margin sliders | Item widens/narrows; no clipping |
| 7 | Value changes (CPU 45%→8%) | Item does not visibly jump (tabular digits; content-adaptive width) |
| 8 | Light / dark appearance | Text and inherited colours follow appearance |
| 9 | Retina display | Text and icons stay crisp |
| 10 | Column icon (leading icon) + row icon | Both render; text starts after the column |
| 11 | Click action = Summary | Opens the summary panel anchored under that instance |
| 12 | Click action = CPU/GPU detail | Opens the matching detail page anchored under that instance |
| 13 | Click action = App Settings | Opens Status Trio settings |
| 14 | Click action = Activity Monitor | Opens Activity Monitor |
| 15 | Click action = Wi-Fi settings | Opens the Wi-Fi pane |
| 16 | Right-click | Shows only “Disable This Instance” (intended); clicking it hides that instance, keeps its config |
| 17 | ⌘-drag one instance out of the menu bar | Only that instance is disabled; other items remain |
| 18 | Restart app | Instances return in best-effort position/order |
| 19 | Toggle an instance off then on | Item is hidden then restored (slot kept); sampling released while off |
| 20 | Export/import settings | Menu-bar instances round-trip; >20 instances rejected with a warning |
| 21 | Hover action = Summary/CPU | Hovering the instance opens that panel; it stays until you click elsewhere |
| 22 | Main icon untouched | Dock icon and main menu-bar icon behave exactly as before |

## Editor (v4)

Two columns: the left column has a top new-blank-instance action, a bottom
import/export bar, and lists the built-in presets plus ordinary instances; the
right column is the selected instance's editor. The editor is one
scrolling column: live preview, name/layout, menu-bar strip, the element
library under the strip, the selected-element inspector, row style, and
spacing/interaction.

| # | Case | Expected |
|---|---|---|
| E1 | 两栏布局 | 左实例列表 / 右编辑区；默认窗口宽度（720）下右栏不横向裁切，最小宽度（640）下也能滚动使用 |
| E2 | 新空白/内置预设 | 首次启动直接生成 9 个内置预设实例：网络、CPU 占用+温度、GPU 占用+温度、内存、硬盘速度、功耗、风扇转速、CPU 占用、GPU 占用；顶部「新建空白实例」只创建空白普通实例 |
| E3 | 元素库添加 | 元素库在“菜单栏条带”下方；先选“添加到 上行/下行”，点指标/文字/图标 chip 即加入该行并自动选中 |
| E4 | 元素库拖放 | 从元素库把 chip 拖进任一行，落在指定位置；行内/跨行拖动排序同样可用 |
| E5 | 文字与图标 | 可加自定义文字、SF Symbol、Emoji；点击 chip 后在弹出的元素面板里编辑 |
| E6 | 单/双行切换 | 切单行时下行内容保留但不渲染；元素库的“添加到”只显示上行 |
| E7 | 选中元素编辑 | 点 chip 从 chip 旁弹出紧凑面板；可改文字/图标、颜色，可左移/右移/删除；点击面板外关闭，条带不再被下方表单撑高 |
| E8 | 行样式作用域 | 在「行样式」中选择上行或下行。单独设置过字体、字号、粗体或等宽数字的元素会列出独立样式。点「跟随行字体」只清除该元素的字体设置，保留颜色和其他元素的样式。 |
| E8A | 等宽功耗数字 | 双行使用相同字体、字号、粗细和对齐方式。开启等宽数字后，分别比较 23.6 W 与 23.3 W、11.1 W 与 88.8 W，两行的小数点和 W 应对齐。检查系统字体和自选字体，关闭等宽后恢复字体自身的间距。 |
| E9 | 显示开关与编辑区一致 | 用左侧开关隐藏实例后，再在编辑区改名称/元素，实例仍保持隐藏；预览同时变暗 |
| E10 | 列表管理 | 左列可切换、重命名后即时更新；内置预设可编辑、复制、上移/下移，但无删除；普通实例可删除并确认 |
| E11 | 行首图标 | 行条带框外最左侧固定图标槽，可分别设置上行/下行图标（SF Symbol/Emoji/资源）；空槽显示虚线加号，点击打开图标选择器 |
| E12 | 元素颜色 | 元素颜色默认跟随系统（旧实例可回退行颜色）；指标可选「跟随数据源」，所有元素可选固定蓝/绿/红或任意自定义颜色，互不影响 |
| E13 | 行首图标大小与颜色 | 图标选择器底部可调 10–30pt 大小；颜色默认跟随文字颜色，也可用色块设自定义固定颜色 |
| E14A | 文字清晰度 | 文本实例按屏幕倍率光栅化，位图宽度/行高取整到设备像素，图层 1:1 落在像素网格上，不再被合成器做小数重采样；绘制改走位图上下文，不再带 AppKit 字体平滑的灰边；系统默认墨色按不透明解析，设置页预览与菜单栏观感一致 |
| E14B | 双行行距 | 双行的「间距与交互」提供 −3 到 8 pt 的行距。负值收紧两行，单行高度与字号保持不变。单行布局隐藏滑杆，只有一行可见时不应用行距。保存、导出和导入都保留负值，旧数据缺少该字段时取 0。 |
| E14 | 最小宽度与低流量显示 | 宽度为 0 时状态项按内容自适应；设置非 0 值后作为最小宽度，读数更长时自动撑开，不再裁剪。低于 1 KB/s 的速率（含磁盘）显示 B/s，菜单栏与状态面板一致。 |
| E15 | 实例右键菜单 | 顶部显示版本号；提供「打开 App 设置」（默认进入菜单栏实例页）和「禁用此实例」 |
| E16 | 点击面板选项 | 「点击」菜单包含主面板、CPU、GPU、内存、电池，以及网络、磁盘、风扇 |
| E17 | 行首图标列表 | 行首图标固定在元素列表左侧，不参与元素换行和拖动排序；添加元素时不会在 chip 列表里重复显示图标 |
| E18 | 导入导出实例 | 实例行尾菜单可「导出实例…」；列表底部可「导出全部实例…」/「导入实例…」；导入的实例一律作为普通实例，最多 20 个 |
| E19 | 图标库 | 行首图标只保留 SF Symbol 与 Emoji；Emoji 扩充为约 150 个常用图案；不再显示普通用户难以理解的资源名称入口 |
| E20 | 双行布局 | 布局菜单包含单行、双行、双行-上大下小、双行-上小下大；后两种默认字号分别为 11/8 与 8/11，行高不等 |
| E21 | 实例右键菜单 | 顶部版本号；「设置…」打开普通设置；「修改样式…」打开菜单栏实例页并选中该实例；「禁用此实例」保留 |
| E22 | 数据刷新频率 | 菜单栏条带下方显示当前实例实际使用指标的数据刷新间隔，例如「下载 1 秒 · 上传 1 秒」 |
| E23 | 扩充数值指标 | 元素库新增 CPU 频率、已用/可用内存、硬盘读/硬盘写/硬盘总速率、已用/可用磁盘，外置磁盘总量/可用（按「硬件监控 → SSD 外置卷」勾选汇总），以及整机功耗/电源输入功率/电池功率；数值分别显示 GHz、GB、速率、W，不可用时显示 `--` |
| E24 | 悬浮行为 | 编辑器不再提供自定义悬浮动作；仅当设置中的「悬停显示状态面板」开启时，悬停跟随该实例的点击面板 |
| E25 | 磁盘容量指标 | 新增磁盘占用率、外接盘占用率、全部磁盘占用率、全部磁盘可用，以及外接盘总容量/可用；外接盘部分只汇总勾选的外置卷；未勾选或未接入外接盘时，纯外接盘指标不显示，全部磁盘指标回退到内置磁盘 |
| E26 | 内置预设名称与恢复 | 未改名的内置实例名称跟随当前语言；改名后保留 override；行尾菜单可「恢复默认名称」和「恢复预设…」；恢复预设会重置内容与名称，保留开关和顺序 |

### Text layout reference for E8A and E14B

These 9 pt samples use the menu-bar renderer at 2× scale, enlarged 2× for
inspection. The left pair compares Georgia with tabular digits enabled before
and after the fix. The right pair shows the system font with 0 and −2 pt
spacing. Compare the decimal points and units within each pair of readings.

![Georgia digit alignment and system font row spacing in dark and light appearances](verification/menu-bar-text/layout.png)

## Known limitations in this build (to verify/finish)

- **Hover** opens the configured panel (panel-type only) and leaves it open until you click elsewhere; there is no auto-close on leave yet.
- Instance position/order across restarts is best-effort (macOS `autosaveName`), not guaranteed.
- The menu-bar instance editor's copy is translated for English and Simplified/Traditional Chinese; other languages still fall back to English for the strings added by this editor.
- Instances are capped at 20; the top 新建空白实例 button and import menu are disabled at the cap.
- Built-in presets cannot be deleted; settings import may temporarily replace them and the next launch restores missing built-ins.

Record PASS/FAIL per row above; anything failing is a finding, not a retry.
