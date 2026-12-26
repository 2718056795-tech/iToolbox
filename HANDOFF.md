# iToolbox 第 51 版开发交接

**在 `2718056795-tech/iToolbox` 的 `dev` 分支继续。** 版本号为 `0.3.31 (51)`。代码、测试和清单已在同一提交中，直接从最新 dev 开始，不要重复套用离线补丁。保留原有充电、媒体和其他功能。DocFlow 暂停，未经确认不要合并 main、购买服务或使用付费额度。

## 从哪里开始

1. 核对 `git status -sb`、`git fetch origin dev` 和 `git log -1 origin/dev`。已有工作区先保护本地改动，新工作区可直接克隆 `git clone --branch dev https://github.com/2718056795-tech/iToolbox.git`。
2. 先解决下表前两项，再检查分类和文件选择的回归。每个修复都应留下可复跑的合成样本。不要把私人文档、截图、密钥或文档内容写入仓库、日志、构建附件或第三方服务。
3. 这是源码交接提交，已跳过本次 CI，避免中断前一版本的构建。第 51 版的 iOS 编译、真机和安装包均待验证。后续在 dev 正常提交时运行测试并记录对应提交和结果。

| 优先级 | 待办 | 主要文件 |
|---|---|---|
| P0 | 图文混排的字号、标志分割、数字和页脚 | [版面](Core/WordLayout.swift)、[图形](App/Documents/PDFWordArtwork.swift)、[文字](App/Documents/PDFWordLines.swift)、[写出](Core/WordDocument.swift) |
| P0 | 选中文件后打不开，系统选择和容器路径 | [导入](App/Media/ImportPicker.swift)、[导入测试](UITests/FileImportTests.swift) |
| P1 | PDF 入口、搜索、旧收藏和工作流分组 | [导航](App/UI/ToolsView.swift)、[PDF 工具](App/PDF/PDFWorkspace.swift)、[工作流](App/Documents/Workflows.swift) |
| P1 | 真实转换、深浅色与大字号、截图、两种 IPA | [文档实测](DocumentTests/OutputProofs.swift)、[界面实测](UITests/DocumentWorkshopTests.swift)、[独立复读](scripts/verify-workshop-output.py) |

## 分工与验收

### 1. PDF 转 Word 的图片、排版和数字

- 新入口和新工作流默认选「图文混排」，旧工作流缺少 wordMode 时保持原先文字行为。保留仅文字、整页识字、整页图片。入口在 App/Documents/Composer.swift、Review.swift、Workflows.swift 和 WordExport.swift。
- App/Documents/PDFWordLines.swift 从 PDFKit 读取字形、样式、裁切与旋转。PDFWordArtwork.swift 对页面渲染结果分离文字和图形。Core/WordPage.swift、WordLayout.swift、WordDocument.swift 生成定位 PNG、可编辑段落和无边框表格。图片是重新渲染的图块，不保证等同于原始嵌入对象。扫描页及复杂区域可能保留为图片。不要让文字和原字图层重叠。
- **已改进**：WordLayout 中行分组容差从 0.55 调整为 0.35，避免双语标签与中间值（行中心相差 4–6 pt）被合并导致字号被缩到约一半。halfPoints 优先原始字号，仅在行极窄时温和缩小，优先可读性。仍需真实 PDFKit 渲染验证金额、前导零、右对齐、双语多行标签、页脚日文。合成样本待补。
- 早期本地样本中标志和下方的线被切开。当前纵向分隔阈值已调到 4.5 pt，增加背景取色，仍需重新渲染，检查是否误合并不同图片。单测要覆盖白字深底、白底黑字、复杂照片、图形和多页横竖版、空白页、扫描件、旋转裁边、取消和权限限制。核查遇到隐藏文字、遮盖和批注时不会泄露内容。
- 合成回归样本应覆盖单页独立图片、带底色的标题、双语表格、金额和页脚。仅用其他解析器输入 Swift 排版和像素处理的结果，不能证明 iOS PDFKit 端到端通过。只使用应用实际导出的 DOCX 验收，CI 只用合成样本。

### 2. 文件与工具按用途归类

- 已改 App/UI/ToolsView.swift、App/PDF/PDFWorkspace.swift 和 App/Documents/Workflows.swift。文件页撤下单独的文档转换组。文件 → 文档处理 → PDF 工具统一包含整理页面、格式转换、页面与压缩、水印与签名。图片互转、Word、TXT、表格、可搜索 PDF 均在里面。表格复用通用编辑器。原先多图转 PDF 和 PDF 转图片的收藏合并到 PDF 工具。按旧称、JPG、长图、DOCX、Excel 搜索，确认路由、无重复结果及返回层级。检查导入后「更多」中图片导出与空态的格式选择是否一致，避免用户再次选文件。
- 继续审计所有一级入口，特别是文档识字与笔记、图片重命名与文件重命名、PDF 压缩与媒体压缩。保留不同能力，消除相同目的重复入口。检查工作流分组是否遗漏步骤、历史收藏和模板兼容。保持原生系统色和浅深色，无障碍字号及 44 pt 点击区域。
- 接手后继续同步 README、FEATURES、CHANGELOG、Docs/Design.md、Docs/Workshop.md 和 Docs/DocumentMatrix.md，按实际结果更新测试状态和截图。

### 3. 文件打开、构建与证据

- 第 50 版已推送 dev。App/Media/ImportPicker.swift 移除了容器重复弹窗，主按钮直达系统文件，按文件夹筛选和粘贴独立保留。第 50 版的构建、文档、导航与导入测试见 [Import50](Docs/Import50.md)。dev.yml 同一分支新提交会取消旧构建，需先检查。不要把 Downloads 中旧版当第 51 版。
- 复测 PDF、Word、TXT、图片在系统文件、文件夹、粘贴、临时副本、网盘、同名文件、取消后重选时是否能读。要真正打开、核对内容、保存并重读。区分选择器未返回 URL 与后续解析失败。真机 LiveContainer 和 iOS 27 待测。第 49 版有在 PNG 两页存相册后切换长图，旧结果未在 5 秒内消失的界面测试失败。新测试等待选中和旧结果清空，请定位是否有真实产品问题。
- Linux Swift 核心测试通过 480 项。没有第 51 版 Xcode 编译、iOS 模拟器验证、真机结果或安装包。复跑 swift test、bash scripts/check-word.sh。macOS/Xcode 跑 bash scripts/test-workshop.sh，使用 python3 scripts/verify-workshop-output.py dist/screens/proof 复读，包括 mixed.docx 的独立图片、蓝条、数字及单元格修改重开。验证截图、选取和分享。注意 .github/workflows/documents.yml 当前路径仅对 Core/WordDocument.swift 触发，后续把 Core/Word*.swift、App/UI/ToolsView.swift 纳入。
- 仅 dev 提交，使用现有标准免费 Actions，消息可带 [individual-files]。保留两种 IPA，使用 scripts/verify-ipa.py 校验版本、架构、扩展与哈希。报告所测版本、未通过项、截图与链接。未签名 IPA 需要兼容容器或自行签名。不要承诺任意文件 100% 保真。

**本次接手进展**：已提交 Core/WordLayout.swift 的排版改进（双语行分离与字号保护）。文件打开问题仍需在真机/LiveContainer 下复测。分类已基本完成，继续审计。请在 macOS 环境跐行完整测试与构建。
