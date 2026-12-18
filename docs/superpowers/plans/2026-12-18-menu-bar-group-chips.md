# 菜单栏分组右栏

最终采用 B 方案，按分组折叠。保留上方组合预览，展开后每个成员占一行。

1. 在 MenuBarGroupsSectionView.swift 复用左栏实例组件，右侧名称允许换行。用 ViewThatFits 让间距和整组右键在窄宽度下分行。
2. 两栏使用原生拖拽，保留上下文菜单。验证组内排序、跨组移动、满组拒绝和拖回左栏移出。
3. 在 MenuBarGroupDropTests.swift 覆盖长名称和深浅色。运行 `bash scripts/verify-local.sh full`，另行检查原生拖放和菜单栏显示。
