# iToolbox（Bench）第 70 版验收交接

当前分支为 PR #1 的 `cursor/v51-layout-import-audit-4a78`，目标分支为 `dev`。版本号已更新至 `0.3.50 (70)`。未合入 dev，勿改 main。不要将私人样本、截图、识别结果、密钥或带签名的下载 URL 写入仓库、日志、构建附件或外部服务。

## 第 70 版变更摘要（[复核说明](Docs/Build70.md)）

1. **「解压专家」多格式离线解压 + 「文件 / 本地副本」重分类**：
   - [`project.yml`](project.yml) 集成 `SevenZip.swift`、`Unrar.swift` 与 `SWCompression`，新增 [`UniversalArchive.swift`](App/Documents/UniversalArchive.swift) 支持 `ZIP / 7Z / RAR / RAR5（含密码）/ TAR / GZ / BZ2 / XZ / LZMA / LZ4` 及 Windows GBK 中文文件名解码；[`ToolsView.swift`](App/UI/ToolsView.swift) 新增「解压专家」一级分组，[`LocalCopiesView.swift`](App/Documents/LocalCopiesView.swift) 精简为「副本整理」与「处理记录」。
2. **静默忽略无 App Group 时的分享收件箱提示**：
   - [`Inbox.swift`](App/Documents/Inbox.swift) 在当前签名环境无 App Group 容器权限时静默返回空列表，不再弹出「无法访问分享收件箱」报错框。

## 第 69 版变更摘要（[复核说明](Docs/Build69.md)）

1. **应用更名为 `Bench` 并更换纯矢量博朗极简图标（V4）**：
   - [`AppIcon.appiconset`](Resources/Assets.xcassets/AppIcon.appiconset/Contents.json) 替换为 `1024×1024` 默认/深色/着色三套纯矢量无损 PNG；四个 Plist 的 `CFBundleDisplayName` 及设置页、无线 U 盘、报告、小组件与分享扩展文案统一为 `Bench`（保留 `tech.itoolbox.dev` Bundle ID 支持覆盖升级）。

## 第 68 版变更摘要（[复核说明](Docs/Build68.md)）

1. **修复「跟随系统」外观切换不立即生效**：
   - [`ToolboxStyle.swift`](App/UI/ToolboxStyle.swift) 新增 `AppAppearance` 与 `toolboxAppearance(_:)` 直接同步 `UIWindow.overrideUserInterfaceStyle`（`.unspecified` / `.light` / `.dark`），取代 [`iToolboxApp.swift`](App/iToolboxApp.swift) 与 [`SettingsView.swift`](App/UI/SettingsView.swift) 中粘滞的 `.preferredColorScheme(nil)`；在 [`PaletteTests.swift`](DocumentTests/PaletteTests.swift) 新增回归测试。

## 第 67 版变更摘要（[复核说明](Docs/Build67.md)）

1. **苹果原生大标题与搜索栏层级修复**：
   - [`iToolboxApp.swift`](App/iToolboxApp.swift) 一级标签页（充电 / 文件 / 工具）改用 `.large` 大标题，抽离 `ToolboxScrollPage` 并改为 `.scrollBounceBehavior(.always, axes: .vertical)`，彻底解决大屏机型搜索栏收起后下拉回弹锁死。
   - [`ToolsView.swift`](App/UI/ToolsView.swift) 与 [`PDFWorkspace.swift`](App/PDF/PDFWorkspace.swift) 将 `.searchable` 正确挂在 `ScrollView` 外层并使用系统默认 `placement`，消除滑动变空灰条断层。

## 第 66 版变更摘要（[复核说明](Docs/Build66.md)）

1. **高频文档流程页与二级页全面对齐方案 A**：
   - [`Preview.swift`](App/Documents/Preview.swift) 与 [`Composer.swift`](App/Documents/Composer.swift) 统一分组背景、圆角状态卡片、2×2 文档结构指标格、现代圆角卡片输入框、44pt 取消热区与胶囊主按钮。
   - [`LocalCopiesView.swift`](App/Documents/LocalCopiesView.swift) 快捷操作与 [`Workflows.swift`](App/Documents/Workflows.swift) 工作流列表接入 [`CategoryIcon`](App/UI/ToolsView.swift) 实心圆角方标与 `.toolboxList()`。
2. **首屏与全站视觉一致性收口**：
   - [`HistorySection.swift`](App/History/HistorySection.swift) 统一首屏卡片链接排版与箭头；[`LinkDownloadView.swift`](App/Downloads/LinkDownloadView.swift) 与 [`DriveView.swift`](App/Drive/DriveView.swift) 优化主次按钮层级与访问码信息卡。
   - [`ToolboxStyle.swift`](App/UI/ToolboxStyle.swift) 新增 `Color.toolboxDanger`，全站清零残余未校准 `.orange / .red / .green` 前景色，全部全宽主按钮统一胶囊形状。

## 第 65 版变更摘要（[复核说明](Docs/Build65.md)）

1. **全应用 Apple 原生 UI 细节统一**：
   - [`MediaConversionView`](App/Media/MediaViews.swift) 接入 [`CategoryIcon`](App/UI/ToolsView.swift) 实心圆角方标 + `.primary` 主标题 + 副标题，消除二级页视觉断层。
   - 新增 [`ListRowButtonStyle`](App/UI/Components.swift) 区分分组列表行按压高亮与焦点卡片轻缩放；主页与 [`PDFWorkspace`](App/PDF/PDFWorkspace.swift) 统一分组标题、右箭头与 `@ScaledMetric` 动态分割线缩进；PDF 工具页新增 `.searchable` 页内搜索。
   - [`HardwareView`](App/Power/HardwareView.swift) 温度与功率对比标题改回 `.primary`（保留橙色图标），电池温度曲线统一走校准色 `Color.toolboxWarning`。
2. **双打伪粗体滑窗去重**：[`PDFWordDirect.extractLines`](App/Documents/PDFWordDirect.swift) 改用 64 字符滑窗按坐标去重重叠字形，完善 [`WordDirectExportTests`](DocumentTests/WordDirectExportTests.swift) `<w:t>` 文本断言。

## 第 64 版变更摘要（[复核说明](Docs/Build64.md)）

1. **高兼容度纯 Swift 直出式 PDF 转 Word 引擎（方案 1）**：
   - 新增 [`PDFWordDirect`](App/Documents/PDFWordDirect.swift)：直接重建中/日/英可编辑文字、表格、DrawingML 矢量分隔线与独立裁剪图标；继续拦截纯 `3 Tr` / `ca < 0.05` 不可见 OCR 层，采用墨迹选择性擦除保护表格线与彩色图标，不再因细笔画 CJK 字体、双语行框重叠、圆角卡片或图标遮罩而整页回退为「0 段可编辑文字」。
   - [`DocumentStep`](App/Documents/Engine.swift) 与 [`Review.ExtraOptions`](App/Documents/Review.swift) 新增「严格防隐字校验」开关（默认关闭）；[`WordExport.convert`](App/Documents/WordExport.swift) 输出明确回退诊断原因，并保持底层 API 默认 `strictVisibility: true` 兼容既有全部安全单测。
   - 新增 [`WordDirectExportTests`](DocumentTests/WordDirectExportTests.swift) 6 组合成回归用例。

## 第 63 版变更摘要（[复核说明](Docs/Build63.md)）

1. **苹果原生「方案 A」配色（保留全部既有 SF Symbols）**：
   - [`PanelSurface`](App/UI/ToolboxStyle.swift) 去除所有卡片渐变光晕与彩色细边框，恢复纯净 Apple 分组表面（浅色 `#FFFFFF` / 深色 `#1C1C1E`）。
   - [`ToolIcon`](App/UI/ToolsView.swift) 统一为 iOS 设置风纯色实心圆角方标 + 白色 SF Symbol（焦点卡 `34pt`/圆角 `9pt`，列表行 `29pt`/圆角 `7.5pt`），[`ToolboxCategory`](App/UI/ToolboxStyle.swift) 精简为 6 组明快苹果色（`blue`、`green`、`orange`、`indigo`、`red`、`slate`），由 [`PaletteTests`](DocumentTests/PaletteTests.swift) 校验实心方标与文本前景色对比度。
2. **修复中/日/英 PDF 图文混排转 Word 退化为「0 段可编辑文字」的四类根因**：
   - [`PDFWordClipInk`](App/Documents/PDFWordClipInk.swift)：高行高字体堆叠行框重叠（< 50%）改用单像素唯一归属，不再误弃基线标点；`.glyphs` 模式容忍字母/数字 ≤ 2 px（0.5 pt）紧裁剪抗锯齿边缘微差（标点零容忍）。
   - [`PDFPaintCoverage`](Core/PDFPaintCoverage.swift)：非 ASCII 正文后的圆角/实心卡片底色与 ASCII 升部微超改交像素级墨迹对照，真实遮挡仍严格拦截。
   - [`PDFClipOperators`](Core/PDFClipOperators.swift)：在 `allowUnclippedText` 模式下允许平衡 `q ... Q` 帧内且零正文的 `W* n` / 曲线 `W n` 圆角图像遮罩原样保留，含正文复杂裁剪仍拒绝。

## 第 62 版变更摘要（[复核说明](Docs/Build62.md) · [GitHub 125 项参考总目](Docs/GitHubReferences.md)）

1. **「文件」与「工具」重新分类（消除交叉、均衡入口）**：
   - **文件页**聚焦文件资产与办公文档：
     - `文件与传输`（首屏双列焦点卡）：`本地副本`、`无线 U 盘`
     - `文档处理`：`PDF 工具`、`笔记与转写`、`提取表格`
     - `扫描与归档`：`扫描文稿`、`证件排版`、`工作流`
   - **工具页**聚焦媒体处理、图像识别、附近设备与专业查看：
     - `媒体与下载`（首屏 1+2 Bento 焦点卡，窄屏/大字号自动折叠为单列）：`链接下载`、`按大小压缩`、`媒体转换`
     - `图像识别`：`批量识字`、`识别二维码与条码`（PDF 工具内保留快捷入口）
     - `附近设备`：`蓝牙扫描`、`NFC 标签`（硬件可用时显示）
     - `3D 与光学`：`3D 文件`、`光学文件`
   - 两页均支持 `.searchable`（含跨页兜底检索）与左上角「常用工具」星标菜单，所有一级入口与子工具均可长按置顶。
2. **参照 `apple-style-ui-design` 调整视觉且保留多语义分类色与对比度合规**：
   - 底栏「工具」图标改为 `wrench.and.screwdriver.fill`；卡片与图标采用同心圆角（外卡 `22pt`、磁贴图标 `10pt`、列表图标 `9pt`），图标框与符号字号均随 Dynamic Type 缩放并设上限。
   - 新增 8 组动态语义分类色（`ToolboxCategory`：钴蓝、海青、翠绿、暖琥珀、深靛蓝、紫罗兰、珊瑚粉红、光学青蓝），并确保并排焦点卡与同组相邻入口不重复同色；`PaletteTests` 校验 8 种外观组合下全部 ≥ 4.5∶1。
   - 统一替换本地副本快捷项、媒体转换、温度功率对比、历史与预览警示、PDF 差异对比中的低对比度原生色文本，改用校准后的 `toolboxWarning` / `toolboxSuccess` / `ToolboxCategory`；「设置 → 关于 iToolbox」新增版本号展示。
3. **修复 PDF 转 Word 遇到「局部裁剪 + 伪粗体描边 CJK 字符」时退化为整页图片的问题，并增强矢量提取**：
   - `Core/PDFClipOperators.swift` 新增 `suppressGlyphOutlines` 选项，仅在 `withoutText` 对照流中将与附近已绘制正文**同色**且满足既有严格轮廓几何条件的细描边 `S/s` 转为 `n`（保留异色描边、直线、粗线与独立矢量图形，不削弱隐藏文字防护）。
   - `App/Documents/PDFWordVectors.swift` 修复分词器对转义括号/注释的处理，以及 `/Cs1`、`/Cs2` 命名色彩空间的单/三/四分量解析；`App/Documents/PDFWordArtwork.swift` 支持将亚像素边界的细实线（如 `1.8 pt` 蓝灰横线）提升为清晰 DrawingML 矢量并清除抗锯齿残边。已补充 `PDFClipOperatorTests`、`WordClipVisibilityTests` 与 `WordOcclusionTests` 合成回归用例。
4. **开源与参考项目长期记忆**：完整归档 125 个关联 GitHub 仓库至 [Docs/GitHubReferences.md](Docs/GitHubReferences.md)。

先读[第 61 版 Word 排版与表格打印复核](Docs/Build61.md)。图文混排请核对双语堆叠标签、不同字号的行位置和修改后的金额。Excel 重点检查金额末列、千位分组、跨页行和不同工作表的打印方向。普通导出及工作流都应保留数值、合并范围与编号。

继续核对[第 60 版文档选取](Docs/Build60.md)。第 59 版在独立导入测试中，PDF 转 Word 首次成功，同一合成 PDF 进入笔记时一次未获交付。默认改用「选中后确认」，原来的单击方式可在设置中开启。两组都要首次成功，不能相互抵消。

沿用[第 59 版文件夹复核](Docs/Build59.md)，保留第 58 版扫码选图的首次失败，核对首次读取、单击勾选、条码内容与分享。

再读[第 58 版验收清单](Docs/Build58.md)。核对第 58 版的系统「文件」直选转 Word、Excel 金额数值开关和实算结果。旧版素材、日志及 IPA 只用于版本对照。

1. [第 57 版验证清单](Docs/Build57.md)涵盖文件首次选择、图文 Word、草稿和接收文件保护。保留原有充电、下载、媒体和转写。
2. [0.3.34 (54) 功能与复核清单](Docs/Build54.md)对应图文 Word、入口图标、分段控件和工具内返回。第 55 版把同一套返回和垃圾桶补到其余工具页。首批 30 项看[验收用例](Docs/WorkshopCases.md)，优先项与边界看[矩阵](Docs/DocumentMatrix.md)。
3. [上一轮 0.3.32 (52)](Docs/Build52.md) 已构建，版本、两种 IPA 的检查结果只适用于该提交。不要把 Downloads、旧 release 或上一轮测试的结果当作当前版本。
4. 验收时按提交 SHA 对齐测试、截图和双 IPA。在现有 PR 分支手动运行 dev 构建仅生成测试附件。签名真机、LiveContainer、物理相机与打印须单独记录。
5. 最新复核须包含异常小数点与负数首位缺字的合成输入与重印、普通笔记首次选择零额外确认，以及 3D 实体和线框实际画面变化。旧候选没有覆盖全部条件。
6. 同版本候选以提交和附件校验值区分。早期候选 `72efd3f` 的两轮界面检查结果不一致，见[交互复核](Docs/Build57.md)。新版核实单次拖动、单次菜单选择、文件勾选、文件名前缀以及最终两个输出文件，逐次记录实际失败和没有分到机器的任务。
7. 表格工作流要核对单次输入的完整内容、取消后保留、CSV 预览和返回后的值。候选 `2beccce` 的文档专项有 1 个交互失败，单独保留该记录。不要用同版本的其他任务代替本次结果。
8. `2beccce` 另有 1 项 TXT 重选，详见[导入记录](Docs/Build57.md)。逐次核对首次选择、主动取消、重新选择提示与真实正文。保留系统停留未回传的失败记录。云盘、真机和 LiveContainer 仍要独立核对。
9. 笔记取消后，先核对提示与下次「打开」一致。切换到字幕再返回或新建清空后，应恢复用户在设置中选择的方式。不要把本机选取状态检查记作 iOS 文件提供器实测。

下方为第 51 版历史交接，旧版记录不代表当前版本。

## 第 51 版开发交接

**在 `2718056795-tech/iToolbox` 的 `dev` 分支继续。** 版本号为 `0.3.31 (51)`。不要改 `main`。详细审核记录见 [Docs/AI_REVIEW_LOG.md](Docs/AI_REVIEW_LOG.md)。

## 版本与历史链接索引

分支 `cursor/v51-layout-import-audit-4a78`。PR：https://github.com/2718056795-tech/iToolbox/pull/1 。只追加提交，不 force-push，不改写已推送历史。

| 轮次 | 版本 | 分支 | 提交 | PR | 摘要 |
|---|---|---|---|---|---|
| 1 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [b8a2ec7e080dba08b166d3d379f9b641b2a76efb](https://github.com/2718056795-tech/iToolbox/commit/b8a2ec7e080dba08b166d3d379f9b641b2a76efb) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 分行、字号、导入取样与审核记录 |
| 2 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [920c8f15dc829ebcc6e256179bdc2883d09207a9](https://github.com/2718056795-tech/iToolbox/commit/920c8f15dc829ebcc6e256179bdc2883d09207a9) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 嵌入图透明通道与单页图文位置 |
| 3 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [47747378bf034e5350641e8a84837568798dbde0](https://github.com/2718056795-tech/iToolbox/commit/47747378bf034e5350641e8a84837568798dbde0) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | DrawingML 色带与 PR 测试触发 |
| 4 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [78e24daf20309e398de9e2c38013e3d28a9a3471](https://github.com/2718056795-tech/iToolbox/commit/78e24daf20309e398de9e2c38013e3d28a9a3471) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 模拟器卡点、Word 体检、dev 安装包直链 |
| 4 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [0155d29f51ebab6fb745a089c4cf86d7d2d72e0d](https://github.com/2718056795-tech/iToolbox/commit/0155d29f51ebab6fb745a089c4cf86d7d2d72e0d) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 第 4 轮审核记录与历史链接索引 |
| 4 索引 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [8d32cf440671582f8f8923409a0abf01452469a7](https://github.com/2718056795-tech/iToolbox/commit/8d32cf440671582f8f8923409a0abf01452469a7) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 把审核记录提交补进索引 |
| 5 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [6bdb62ec7268f00a011b521810eccb8b21e62f6e](https://github.com/2718056795-tech/iToolbox/commit/6bdb62ec7268f00a011b521810eccb8b21e62f6e) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 文字样式、细线线宽和涂黑脱敏 |
| 6 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [d9e0eea7008ff745539de9fc8bb13c1bba186d0e](https://github.com/2718056795-tech/iToolbox/commit/d9e0eea7008ff745539de9fc8bb13c1bba186d0e) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 白字采样顺序、DOCX 搜索和独立页脚 |
| 6 媒体 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [6d7f6dd9aacdc506c3cd00ec77274f95a1a2b60c](https://github.com/2718056795-tech/iToolbox/commit/6d7f6dd9aacdc506c3cd00ec77274f95a1a2b60c) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 下载处理动作默认展开 |
| 7 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [e41c96cf9d99986ea1957165ed31a16c77b68877](https://github.com/2718056795-tech/iToolbox/commit/e41c96cf9d99986ea1957165ed31a16c77b68877) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | PDF 差异对比与表格跨列标题 |
| 7 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [ee0b53cc114a1df04fb96a5095d0773ff9b9de7f](https://github.com/2718056795-tech/iToolbox/commit/ee0b53cc114a1df04fb96a5095d0773ff9b9de7f) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 第 7 轮记录与提交索引 |
| 8 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [4fde8ee69ed3c0f82bd8e2019d261f0bf65fb991](https://github.com/2718056795-tech/iToolbox/commit/4fde8ee69ed3c0f82bd8e2019d261f0bf65fb991) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 图文混排丢字修复与 PDF 隐私体检 |
| 8 导入 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [02c142e202b891721ba1886b51caeb34555f24c5](https://github.com/2718056795-tech/iToolbox/commit/02c142e202b891721ba1886b51caeb34555f24c5) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 文件夹文件行出现后再绑定导入测试 |
| 8 媒体 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [0ec4550a2b4df3aa13f704a8bc6e33f6c0d8a081](https://github.com/2718056795-tech/iToolbox/commit/0ec4550a2b4df3aa13f704a8bc6e33f6c0d8a081) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 下载处理按钮滚进屏幕后再点按 |
| 9 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [734716215f14de2d2ee367d3daef02155172c570](https://github.com/2718056795-tech/iToolbox/commit/734716215f14de2d2ee367d3daef02155172c570) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 金额小数点合并与防盗水印 |
| 10 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [1fa57f2b41d0fa304a0b57a9762ee2065e1eb2bf](https://github.com/2718056795-tech/iToolbox/commit/1fa57f2b41d0fa304a0b57a9762ee2065e1eb2bf) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 水印绘制上下文与笔记整句输入 |
| 10 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [1b25d6431efa15177084083b976e854588a9fb9c](https://github.com/2718056795-tech/iToolbox/commit/1b25d6431efa15177084083b976e854588a9fb9c) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 第 10 轮审核记录与历史链接索引 |
| 11 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [06afd7418d79f72e060c294429263cd67178921b](https://github.com/2718056795-tech/iToolbox/commit/06afd7418d79f72e060c294429263cd67178921b) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 单页页脚边距与 PDF 专业页码 |
| 11 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [d8266caf46a06d8004954e258fda5eba24838579](https://github.com/2718056795-tech/iToolbox/commit/d8266caf46a06d8004954e258fda5eba24838579) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 第 11 轮审核记录与历史链接索引 |
| 12 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [4dda630923a931fd208798e21dd2c2dde822ee63](https://github.com/2718056795-tech/iToolbox/commit/4dda630923a931fd208798e21dd2c2dde822ee63) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | PDF 矢量印章与主按钮层级 |

进入 `dev` 且打包成功后，免登录直链是：

- https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-compatible.ipa
- https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-standalone.ipa

历史构建保留在 `dev-b<构建号>-<短提交>` 预发布。PR 不发布安装包。

本轮优先改排版引擎、导入链路和信息架构，界面继续沿用仓库内已有的系统分组背景、蓝色操作色和 iOS 26 Liquid Glass，不重做表面样式。

## 从哪里开始

1. 核对 `git status -sb`、`git fetch origin dev` 和当前提交。已有工作区先保护本地改动。
2. 先看审核日志里的方案选择和未验证项，再改代码。每个修复都要留下可复跑的合成样本。不要把私人文档、截图、密钥或文档内容写入仓库。
3. 第 51 版的 iOS 编译、模拟器和真机仍待验证。Linux 已跑通的结果不能代替这些检查。

| 优先级 | 待办 | 主要文件 |
|---|---|---|
| P0 | 用真实 PDFKit 渲染核对原图透明通道、图文位置、金额、页脚和单页打印 | [原图](App/Documents/PDFWordImages.swift)、[版面](Core/WordLayout.swift)、[图形](App/Documents/PDFWordArtwork.swift)、[文字](App/Documents/PDFWordLines.swift)、[写出](Core/WordDocument.swift) |
| P0 | 真机 / LiveContainer 复测选中后能否打开 | [导入](App/Media/ImportPicker.swift)、[取样](Core/ImportItem.swift)、[导入测试](UITests/FileImportTests.swift) |
| P1 | 搜索、PDF 更多菜单与旧收藏 | [导航](App/UI/ToolsView.swift)、[PDF 工具](App/PDF/PDFWorkspace.swift)、[工作流](App/Documents/Workflows.swift) |
| P1 | 真实转换、截图、两种 IPA | [文档实测](DocumentTests/OutputProofs.swift)、[独立复读](scripts/verify-workshop-output.py)、[安装包](scripts/verify-ipa.py) |

## 上一版审核结论

上一版只改了 `Core/WordLayout.swift`：行容差 `0.55` → `0.35`，以及 `halfPoints` 经验缩小。方向是对的，但没有回归样本，也没有处理同列双语与跨列金额的差别。HANDOFF 里的“已改进”超前，错别字“跐行”已改正。文件打开、分类和 CI 路径当时都还没动。

本轮把分行收成 `WordLine.sharesBand`，字号按行高适配，并补了合成回归。没有采用跨行合并，那是下一轮更优解。

## 本轮已改

- PDF 转 Word：同列叠行与跨列同行分开判断；字号能放下就保留原大小；拆行后的右侧金额仍右对齐。嵌入图优先按原 XObject 和软掩模写出，并按 PDF 坐标锚定。色带和分隔线改写成 DrawingML 矩形，并从栅格层去掉。同列自然折行会合并成可编辑段落。最后一行限制在页内。合成样本覆盖 A4、透明标志、矢量色带、双语标签、金额、前导零和页脚。对照用的私人 PDF / DOCX 没有入库。
- 文件导入：选择器关闭期间重试呈现；路径含 `Inbox` 的副本立即取样；协调读取失败后回退到已授权 URL。
- 归类：搜索可找到「图文混排」「DOCX」「文档识字」；已打开 PDF 的「更多」可转 JPG 和长图。原有工具都还在。
- CI：`documents.yml` 现在会因 `Core/Word*.swift`、`App/UI/ToolsView.swift`、导入与 Word 测试而触发。指向 `dev` 的 pull request 会跑文档测试、核心测试和模拟器测试，但不上传 IPA 或截图产物。

## 第 4 轮已改

- 转图后切换长图会立刻清掉旧结果。下载处理改成可点按的整行按钮。Whisper 校验不再占住主线程，选中后预载模型。文档类模拟器测试拆到 `documents` 组。
- 图文混排补上表格底纹、按源细线决定的边框、列宽，以及 Helvetica Neue / PingFang SC 回退。结果页显示质量体检和原 PDF 对照。
- `dev` 推送在 IPA 校验后发布 `dev-latest` 和按构建号归档的预发布。PR 仍只读。

## 第 5 轮已改

- 图文混排保留加粗、斜体和文字颜色。矢量细线按 PDF 里的 `sc`/`SC` 颜色和源线宽写出。
- PDF 工具新增「涂黑脱敏」。匹配文字从页面上去掉，被涂黑的页变成图片。原有水印、压缩和页面整理都还在。

## Round 6 已改

- 图文混排先测量文字，再清除色带。深底白字不再让整页退回图片。
- 搜索 `DOCX` 只进入 PDF 工具。
- 页底文字写入独立 footer。
- 下载后的处理动作默认展开，避免「提取音频」按钮不出现。

## Round 7 已改

- PDF 工具可对比两份 PDF 的文字差异，并导出 Markdown 报告。
- 居中或较宽的表头用 `gridSpan` 跨列。

## Round 8 已改

- 图文混排遇到空的、过宽的、离线的或词内跳列的字形框时，保留字符并按前一个可靠字形补框。`17.25` 和 `A001` 不再让整页退回图片。
- UIKit 用路径画出的横平竖直色带按矩形导出。
- PDF 工具可做隐私体检，并清除元数据和可选批注后导出副本。
- 文件夹导入测试在文件行出现后再绑定元素。`1f0e114` 的 UI documents 任务里，4 条失败是等待绑到了尚未出现的 Other 元素，或导入后仍用旧的元素类型。
- 下载后的「提取音频」按钮先滚进屏幕再点。`fe85766` 的 media 任务里，这个按钮已经出现，但点按前不在可点区域。

## Round 9 已改

- 小数点的矮框不再把 `17.25` 拆成多个 `<w:t>`。写入前合并相邻且颜色接近的金额片段。
- 文件导入测试按缩略图坐标点选。笔记导入在选择器仍打开时重选一次，正文断言不变。
- 添加水印可斜向平铺，也可放在页眉或页脚，可调字号并预览。
- documents 工作流在失败时也上传 `mixed.docx` 和日志。

## Round 10 已改

- 水印文字绘制前，把 PDF 上下文设为当前 UIKit 上下文。
- 水印测试仍要求可见红墨多于 40，并多于原页。半透明红字按偏红像素计数。
- 笔记输入若没有得到整句，就删掉重输并等待。期望句子不变。
- `9bc9d12` 上 `testWordGraphicsAndEditableCells` 已通过。documents、imports、layout 被取消，没有跑。

## Round 11 已改

- 有页脚时，正文和末尾空段停在 560 twips 底边距之上，避免单页打印多出空白尾页。
- 与金额共用右缘的短表头改为右对齐。跨列表头仍居中。
- PDF 工具新增「PDF 专业页码」。可跳过封面，导出副本，原文件不改。
- 搜索「页码」「编号」「page number」进入 PDF 工具。`DOCX` 仍只进入 PDF 转 Word。

## Round 12 已改

- PDF 工具新增「PDF 矢量印章」。可选用预设或自定义文案，并设置日期、颜色、位置、角度和页范围。
- 差异对比、隐私体检和专业页码的主按钮改用实心操作样式。按钮文案和标识不变。
- 搜索「印章」「盖章」「签章」「stamp」进入 PDF 工具。`DOCX` 仍只进入 PDF 转 Word。

## 本轮实测

环境：Linux，Swift 6.0.3。GitHub macOS CI 要等本提交。

- `swift test`：**512 项通过，0 失败**。
- `bash scripts/check-word.sh`：**tables / editable / layout / mixed 通过**；mixed 检查加粗、斜体、白字、蓝字、0.28 pt 线宽、透明 PNG 和独立页脚。`SKIP PDF rendering (soffice not found)`。
- 未跑：本机 iOS 模拟器、`scripts/test-workshop.sh`、第 51 版 IPA、`dev-latest` 发布。印章墨迹和 `testStampKeepsTextAndMarksOnlyChosenPages` 要等 macOS CI。
- GitHub `d8266ca`：`iToolbox dev` 和 document tests 成功。页码用例 `testPageNumbersKeepTextSkipCoverAndDrawInk` 通过。UI 的 navigation、documents、media 因 runner 未分配而取消，不是断言失败。写记录时 layout 和 imports 仍在运行。

Linux 上 `ImportItemTests` 只跑了不含 `UniformTypeIdentifiers` 的 15 项。Inbox 用例要在 macOS 再跑。

## 待 macOS CI / 真机

1. 等 Round 12 提交的 macOS CI。`d8266ca` 的 UI navigation、documents、media 因 runner 未分配而取消，需要再跑。layout 和 imports 在写记录时仍未结束。
2. `bash scripts/test-workshop.sh`，再用 `python3 scripts/verify-workshop-output.py dist/screens/proof` 复读 `mixed.docx`。
3. 构建两种 IPA，用 `scripts/verify-ipa.py` 核对 `0.3.31 (51)`。
4. 模拟器跑文件导入、PDF 更多菜单、搜索和图文混排。
5. 真机与 LiveContainer 复测系统文件、文件夹、粘贴、取消后重选、网盘。区分选择器未返回 URL 与后续复制失败。

仅向 `dev` 提交。不要把 Downloads 里的旧 IPA 当成第 51 版。不要承诺任意 PDF 都能完全保真。
