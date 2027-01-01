# 第 63 版复核说明（`0.3.43 (63)`）

本轮聚焦两项真实体验问题：将视觉配色升级为苹果原生「方案 A（iOS 设置风纯色圆角方标 + 纯净中性分组卡片）」，并彻底修复中/日/英真实文档在图文混排 PDF 转 Word 时仍退化为「0 段可编辑文字」的四类底层拦截原因。

## 1. 苹果原生「方案 A」配色（保留全部既有 SF Symbols）

- **移除 AI 感渐变与彩色描边**：[`PanelSurface`](../App/UI/ToolboxStyle.swift) 恢复纯净 Apple 分组表面（浅色 `#FFFFFF` / 深色 `#1C1C1E`），去掉所有卡片背景渐变光晕与彩色细边框，仅在系统「增强对比度」下显示清晰轮廓线。
- **统一 iOS 设置风纯色圆角方标**：[`ToolIcon`](../App/UI/ToolsView.swift) 保留全部原有 SF Symbol 图标不变，焦点磁贴（`34pt` / 圆角 `9pt`）与列表行（`29pt` / 圆角 `7.5pt`）统一改为纯色实心方标 + 白色符号，随 Dynamic Type 自动缩放并设上限。
- **6 组高明快苹果语义色**：[`ToolboxCategory`](../App/UI/ToolboxStyle.swift) 精简并校准为 6 组苹果原生色（`blue`、`green`、`orange`、`indigo`、`red`、`slate`）：
  - 实心方标背景与白色符号在常规外观下全部 ≥ 3.0∶1（WCAG 2.1 非文本图形标准），在「增强对比度」下全部 ≥ 4.5∶1。
  - 文本与行内语义前景色（`badgeForeground` / `toolboxWarning` / `toolboxSuccess`）在浅色、深色、抬高表面与增强对比度共 8 种组合下全部 ≥ 4.5∶1，由 [`PaletteTests`](../DocumentTests/PaletteTests.swift) 自动验证。

## 2. 修复中/日/英 PDF 转 Word 退化为整页图片的四类根因

1. **高行高 CJK 字体的垂直字框重叠（[`PDFWordClipInk.measure`](../App/Documents/PDFWordClipInk.swift)）**：
   - 高升部字体（如 Kozuka Gothic / 苹方 / 思源等）在紧密行距的双语表格中，下一行字框顶部会向上侵入上一行基线 `2–4 pt`。原有二值像素归属数组直接丢弃所有重叠像素，导致冒号、小数点与字符底部失去可见像素。
   - 改为单像素唯一归属（`Int32`）：同行或重度重叠（纵向重叠 ≥ 50%）仍严格禁用，防止隐藏字借用邻字墨迹；不同行之间的轻微行框重叠（< 50%）按归一化视觉中心唯一划归所属行，确保每像素至多计入一个字符。
2. **表格单元格紧裁剪的亚像素抗锯齿边缘（[`PDFWordClipInk.verify`](../App/Documents/PDFWordClipInk.swift)）与 ASCII 行框微超（[`PDFPaintCoverage.permits`](../Core/PDFPaintCoverage.swift)）**：
   - 紧贴大写字母高度的单元格裁剪会在 4× 渲染顶部产生 1–2 px（≤ 0.5 pt）可见抗锯齿微差。`comparison == .page` 仍保持逐字节精确比对；`.glyphs` 模式下按可见墨迹差（`delta ≥ 24`）统计，允许字母/数字存在 ≤ 2 px 细边微差且差值像素不超过剩余已验墨迹的一半（标点符号如小数点与负号继续保持零容忍）。
   - ASCII 字体升部行框微超单元格裁剪时改标 `unresolved`，交由像素级墨迹对照核实真实字形，纯文本索引路径仍严格保守。
3. **非 ASCII 正文后的圆角/实心卡片底色（[`PDFPaintCoverage.permits`](../Core/PDFPaintCoverage.swift)）**：
   - 浏览器/邮件导出的多语言账单与电子凭证常先绘制页头正文，再绘制圆角卡片底色（`m ... c ... h f*`），随后在卡片上方绘制正文。原逻辑在无法静态证明绘制顺序时直接返回失败，导致 `PDFWordClipProof` 从未被触发。
   - 新增 `Patch.solidFill` 标记：完全包裹字符的实心填充改交像素级墨迹对照（`original` vs `withoutText` 的 `3 Tr` 渲染），真正遮挡文字的覆盖块因墨迹差为 0 仍会被严格拦截，描边与局部遮挡继续直接拒绝。
4. **纯图像圆角遮罩 `W* n` / 曲线 `W n`（[`PDFClipOperators.variants`](../Core/PDFClipOperators.swift)）**：
   - Safari / Apple Mail / WebKit 导出的 PDF 普遍使用 `q ... c h W* n ... /Im Do Q` 裁剪圆角应用图标或头像，其作用域内不含任何文字。
   - 在 `allowUnclippedText == true` 模式下按 `q/Q` 栈跟踪非矩形裁剪：仅当平衡的 `q ... Q` 块内零 `BT` 且紧跟 `n` 时予以原样保留；任何位于复杂裁剪内的正文、未闭合裁剪或 `W* f` 仍立即拒绝。

## 3. 合成回归验证

- [`PDFClipOperatorTests.testNonTextComplexClipInsideBalancedFrameIsPreserved`](../Tests/PDFClipOperatorTests.swift)：覆盖平衡 `q ... W* n / W n ... Q` 图像遮罩放行与含正文/非 `n` 拒绝。
- [`WordClipVisibilityTests.testRoundedCardAfterCJKTextAndRoundedIconClipExportsEditableWord`](../DocumentTests/WordClipVisibilityTests.swift)：覆盖「CJK 页头 + 圆角 `W* n` 图标遮罩 + 圆角 `f*` 卡片 + 卡片正文」可编辑导出，以及反向「圆角卡片覆盖正文」严格拦截。
- [`WordClipVisibilityTests.testTightCellClipSubPixelEdgeAndStackedVerticalOverlap`](../DocumentTests/WordClipVisibilityTests.swift)：覆盖「高行高双语行框重叠 + 0.08 pt 紧裁剪」可编辑导出，以及「3.5 pt 真实裁切」严格拦截。
- [`PaletteTests.testContrastInLightDarkAndElevatedSurfaces`](../DocumentTests/PaletteTests.swift)：覆盖方案 A 全部 6 组色彩在 8 种外观组合下的实心方标与文本前景色对比度校验。
