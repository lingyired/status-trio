# Module: panel

Generated from `SettingsSemanticCatalog`. Do not edit by hand.

| id | title | type | default | storage key |
|---|---|---|---|---|
| `panel.appearance.backgroundStyle` | 状态面板背景样式 | `enumeration` | — | panelBackgroundStyle |
| `panel.appearance.boldText` | 面板粗体文字 | `boolean` | — | — |
| `panel.appearance.boldText.mediumWeight` | 面板说明字重（底层） | `boolean` | — | statusPanelMediumTextEnabled.v2 |
| `panel.appearance.boldText.titleWeight` | 面板标题字重（底层） | `boolean` | — | statusPanelBoldTextEnabled.v2 |
| `panel.appearance.liquidGlassUsesSystemTranslucency` | 跟随系统液态玻璃通透度 | `boolean` | — | panelLiquidGlassUsesSystemTranslucency |
| `panel.behavior.detailsAlongside` | 详情面板并排展开 | `boolean` | — | showsPanelDetailsAlongside |
| `panel.behavior.keepOpenWhenOpeningSettings` | 打开设置时保持面板 | `boolean` | — | keepsStatusPanelOpenWhenOpeningSettings |
| `panel.behavior.openAnimation` | 面板打开动画 | `enumeration` | — | panelOpenAnimation |
| `panel.behavior.scrollWheelAdjustsSliders` | 滚轮调节滑杆 | `boolean` | true | popupPanelScrollWheelAdjustsSliders |
| `panel.behavior.scrollWheelStepPercent` | 滚轮步进百分比 | `number` | — | popupScrollWheelStepPercent |
| `panel.behavior.showOnHover` | 悬停展开状态面板 | `boolean` | — | showsPanelOnHover |
| `panel.behavior.sliderScrollTrigger` | 滑杆滚轮触发方式 | `enumeration` | `hover` | popupPanelSliderScrollTrigger |
| `panel.levelSliderColor` | 面板滑块颜色 | `taggedUnion` | — | panelLevelSliderColor |
| `panel.modules.enabled` | 启用的面板模块 | `set` | — | enabledPopupSections |
| `panel.modules.hardwareMonitor` | 面板显示系统监控模块 | `boolean` | — | — |
| `panel.sectionOrder` | 面板模块顺序 | `orderedList` | — | popupSectionOrder |
