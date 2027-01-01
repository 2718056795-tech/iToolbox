# 第 65 版复核说明（`0.3.45 (65)`）

本轮聚焦全应用 Apple 原生 UI 细节收口（统一二级页方案 A 实心圆角方标、原生列表按压态、动态字号对齐、PDF 工具页内搜索与充电页配色克制），并完善 [`PDFWordDirect`](../App/Documents/PDFWordDirect.swift) 的滑窗双打伪粗体去重以实现全部文档单元测试 321/321 全绿。

## 1. Apple 原生 UI 细节统一

1. **「媒体转换」二级页统一为方案 A 实心圆角方标（[`MediaViews.swift`](../App/Media/MediaViews.swift)）**：
   - 抽离可复用的 [`CategoryIcon`](../App/UI/ToolsView.swift) 实心圆角方标组件；
   - [`MediaConversionView`](../App/Media/MediaViews.swift) 去除旧版整行紫色文字，统一改为按功能分色的实心圆角方标 + `.primary` 主色标题 + 简明副标题，与「文件」「工具」「PDF 工具」保持完全一致的 iOS 设置风视觉语言。
2. **原生分组列表按压反馈与动态字号分割线对齐（[`Components.swift`](../App/UI/Components.swift) · [`ToolsView.swift`](../App/UI/ToolsView.swift) · [`PDFWorkspace.swift`](../App/PDF/PDFWorkspace.swift)）**：
   - 新增 [`ListRowButtonStyle`](../App/UI/Components.swift)，分组列表行采用原生轻底色高亮按压态而不再缩放内缩；浮空焦点卡片继续保留 [`PanelButtonStyle`](../App/UI/Components.swift) 轻柔缩放。
   - 列表分割线左侧缩进改为随 `@ScaledMetric` 动态跟随图标宽度（`min(40, rowIconEdge) + spacing`），开启系统大字号时仍与文字左缘对齐；同时统一主页与 PDF 工具页的分组标题（`.footnote.weight(.semibold)`）和右箭头字重。
3. **「PDF 工具」页内搜索与首屏紧凑化（[`PDFWorkspace.swift`](../App/PDF/PDFWorkspace.swift)）**：
   - 新增 `.searchable` 导航抽屉式页内检索（`PDFToolSearch`），支持直接按中文/英文/别名筛选 6 组 25 项 PDF 子工具，同时紧凑化顶部「整理与合并 PDF」导入卡片。
4. **「充电」页温度对比配色收口（[`HardwareView.swift`](../App/Power/HardwareView.swift)）**：
   - 「温度与功率对比」行保留橙色图表图标并将标题恢复为克制的 `.primary`；电池温度同步曲线改用经 WCAG 8 外观校验的 `Color.toolboxWarning`，与输入功率曲线的校准色保持一致。

## 2. 双打伪粗体去重增强（[`PDFWordDirect`](../App/Documents/PDFWordDirect.swift)）

- 在 `PDFWordDirect.extractLines` 中引入 64 字符滑窗 `recentGlyphs`，按字符值与几何位置去重双打重叠伪粗体（无论 `PDFKit` 连续输出、插空格输出或交错输出均可完整保留单份正文），并更新 [`WordDirectExportTests`](../DocumentTests/WordDirectExportTests.swift) 直接校验 `<w:t>` 文本节点。
