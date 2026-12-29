# 第 64 版复核说明（`0.3.44 (64)`）

本轮根据真实设备测试反馈与 GitHub 开源方案调研结论，落实用户确认的**方案 1（纯 Swift 离线直出式 PDF 转 Word 排版引擎）**：默认使用高兼容度的 `PDFWordDirect` 直接重建中/日/英可编辑文字、表格、矢量线条与图形，同时将原有的逐像素防隐字校验保留为可选开关「严格防隐字校验」（默认关闭），从根源解决真实中/日/英 PDF 动辄退化为「0 段可编辑文字」的问题。

## 1. 高兼容度直出式 PDF 转 Word 引擎（[`PDFWordDirect`](../App/Documents/PDFWordDirect.swift)）

原有严格模式在导出前会串行执行 6 道「一票否决」级防隐字校验（包括 `PDFWordArtwork.palette()` 要求 ≥ 10–20% 无抗锯齿纯实心像素、单字异常或行框微重叠整页回退等），导致细笔画 CJK 字体（如 KozGoPr6N / PingFangSC-Light）、双语紧行距表格、伪粗体描边、浏览器圆角卡片与图标遮罩在真实文档中仍易整页退化为 1 张 PNG。

第 64 版新增纯 Swift 离线引擎 [`PDFWordDirect`](../App/Documents/PDFWordDirect.swift)：

1. **轻量级隐字扫描（[`PDFWordDirect.hasOnlyInvisibleText`](../App/Documents/PDFWordDirect.swift)）**：
   - 使用 `CGPDFOperatorTable` 跟踪 `q`/`Q`、`Tr`、`gs`（`ca`）并递归进入 Form XObject，仅识别整页均为不可见文字（`3 Tr` 或 `ca < 0.05`）的扫描件 OCR 层，不再误拒合法裁剪（`W`/`W*`）、圆角卡片（`f*`）、伪粗体描边（`S`）或表单对象。
2. **容错逐字行提取（[`PDFWordDirect.extractLines`](../App/Documents/PDFWordDirect.swift)）**：
   - 基于 `PDFKit` 的 `string`、`attributedString` 与 `characterBounds(at:)` 按行重建 `WordLine`，遇到个别异常/越界字形时仅跳过该字而不放弃整页；
   - 自动识别 Apple 可变粗体字重（`Bold`、`Semibold`、`Heavy`、`wght226`），对双打伪粗体重复字形自动去重，并修复短标点（冒号、小数点）触发的假分行；
   - 当严格索引检测返回 `.ambiguous` 时通过末字符边界探测自动选择 `.indexed` 或 `.compact`，所有矩形严格裁入页面范围以保证 `WordLayout` 稳定输出 `<w:tbl>` 表格与 `<w:p>` 段落。
3. **墨迹选择性擦除与图形矢量分离（[`PDFWordDirect.compose`](../App/Documents/PDFWordDirect.swift)）**：
   - 放宽每行墨迹对比度采样（`marks >= 2`、`contrast >= 18`，不再要求纯实心核占比），完整保留细笔画日文/中文与浅灰正文，并优先采用与底色对比度 ≥ 24 的 PDF 原始文字色；
   - 擦除文字时仅清除纸色到墨色渐变像素，自动避开贯穿表格线以及被高升部 CJK 字框擦边的彩色图标/分隔线；
   - 已核实的纯色矢量矩形/分隔线提升为 DrawingML 矢量（`WordShape`），其余非白图形按空白带裁分为清晰 PNG（`WordGraphic`）。

## 2. 开关与诊断提示（[`WordExport`](../App/Documents/WordExport.swift) · [`Engine`](../App/Documents/Engine.swift) · [`Review`](../App/Documents/Review.swift)）

- [`DocumentStep`](../App/Documents/Engine.swift) 新增 `strictWordVisibility: Bool = false`（兼容旧工作流 JSON 解码，缺省为 `false`）。
- [`Review.ExtraOptions`](../App/Documents/Review.swift) 在「图文混排」模式下提供「严格防隐字校验」开关（`accessibilityIdentifier("word-strict-visibility")`，默认关闭），并展示对应的清晰说明。
- [`WordExport.convert`](../App/Documents/WordExport.swift) API 默认参数 `strictVisibility: Bool = true` 保持不变，既有安全回归单测零破坏；应用 UI 运行时传入 `step.strictWordVisibility`。
- 若遇到无法导出可编辑文字的页面，结果提示将明确告知真实原因（如「检测到仅含不可见文字层」「未检测到可选文字层」或「严格防隐字校验未通过」），并引导切换「整页识字」或关闭严格校验。

## 3. 合成回归验证

- 新增 [`WordDirectExportTests`](../DocumentTests/WordDirectExportTests.swift)（6 组全合成测试，不含任何私人文件）：
  - `testDirectExportPreservesBilingualTableRulesLogoAndFauxBold`：验证双打伪粗体、紧裁剪 CID 中文字、表格金额列、蓝色矢量分隔线与彩色三角形图标同时正确导出为可编辑文字 + DrawingML 矢量 + 独立 PNG 图标。
  - `testDirectExportHandlesRoundedCardEvenOddFillAndClippedIconMask`：验证页头文字 + `f*` 圆角浅灰卡片 + `W* n` 圆角图标遮罩 + 浅灰次要文字 + 蓝色链接文字全部可编辑且图标保留。
  - `testDirectExportFiltersInvisibleOnlyOCRLayerWithClearNotice`：验证纯 `3 Tr` / `ca 0` 不可见 OCR 层不会泄漏隐藏字并给出明确提示。
  - `testDirectExportReportsNoTextLayerForPureImageScan`：验证纯图像扫描页平滑回退为图片并提示「整页识字」。
  - `testDirectExportAllowsAnnotationsWithNoticeWhileStrictStillRejects`：验证直出模式允许含批注页面导出并给出核对提示，而严格模式继续拦截。
  - `testDocumentStepDefaultsStrictWordVisibilityOffAndDecodesLegacyPayload`：验证默认关闭与旧工作流 JSON 兼容解码。
- 保留并完整运行既有 `DocumentTests`（含 `WordVisibilityTests`、`WordClipVisibilityTests`、`WordClippedLedgerTests`、`PaletteTests`）与 `WorkshopUI` 模拟器回归。
