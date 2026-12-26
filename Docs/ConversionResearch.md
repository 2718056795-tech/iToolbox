# 离线转换范围与 GitHub 核对

本轮核对公开仓库元数据及 README。以下是工程选型记录，不代表每套项目已经在 iOS 编译。公开的自动化样本均由脚本本地生成，不将用户材料提交仓库、上传至 CI 或送往第三方服务。具体版本见[测试报告](WorkshopTests.md)。

## 当前可以用什么

|原编号|文件路线|输出边界|
|---|---|---|
|01|PDF 工具 → PDF 转 Word|第 45 版新增。正文可编辑，按输入页插入分页。文字层有缺字时可整页识字。整页图片模式保留可见版面，但字和表格不能单独编辑。|
|02、44|提取表格 → 核对 → XLSX、CSV 或 Word|第 47 版支持可编辑的原生 Word 表格，只导出核对后的单元格。照片、扫描或无边框表可能需要改行列。无可靠证据时不能承诺识别准确率。|
|04、14|PDF 转图片 → PNG、JPG 或长图|导出可见页。14 限 2400 万像素。与 23 提取嵌入图片原始字节不同。|
|05、06、24|PDF 工具提取文字，笔记与转写导出 Markdown 或 TXT|单栏正文优先。复杂分栏、表格和字体不保留。|
|10、15、18|图片 → PDF → 可搜索 PDF 或压缩|压缩以文件实际字节判定。搜索文字层与扫描底图需要分别验证。|
|43、45|工作流 → 图片识字转 Word，或批量识字 → 文本|第 45 版的 Word 模板将图片按顺序合成 PDF，再逐页 OCR 写 DOCX。未重建段落样式。|
|82|音视频 → 本地转写 → 笔记、字幕|依赖设备和本地模型。|
|89|本地副本 → ZIP 压缩与解压|不声明支持 7Z。|

## 适合进一步实现的方向

|编号|路径与候选|开始展示入口前需要通过的检查|
|---|---|---|
|03|PDF → PPTX，从整页照片模式开始。可参考 PptxGenJS。|明确说明图片不可拆分。跨方向时居中留白，按页在另一套办公软件检查放映顺序和裁边。|
|07、08、09|DOCX、XLSX、PPTX → PDF|可以先提供明确标注的正文或选区重排。复杂 Office 原样打印涉及页边距、字体替代、分页、公式和母版，仅能预览不足以认定可保真导出。|
|11、12、13、98|本地 HTML、Markdown、TXT 或主动粘贴 → PDF|优先 Core Text 和系统绘制。拒绝网络资源及脚本，核对中文换行、长文、超长链接、分页和可复制文字。|
|23、52、65|提取 PDF、DOCX 或 PPTX 内嵌图文|Office 文件按关系表过滤外部引用，限制解压和图片像素。PDF 需兼顾对象复用、透明蒙版及压缩格式。|
|30、31、32、33、90|PDF 拼版、统一纸张、黑白化、奇偶页和有序文件夹合成|先验证不同 CropBox、旋转、扫描底图、注释及文字层，再复用工作流。|
|46、47、48、49、50|手写、公式、条码、长截图及票据 → 文字或数据表|一般 OCR 与条码优先 Vision。数学公式和复杂表格需专项模型、许可和独立误识别样本。|
|51 至 64|Office 阅读、导出、编辑与 CSV ⇄ XLSX|CSV 先区分文本与数字，覆盖 BOM、引号、多行字段、前导零、公式注入和多工作表导出。读取单元格与可重算是不同能力。|
|78 至 85|翻译、思维导图、大纲、转写与摘要|依赖本机语言和模型资源。不可用时直接说明。|

## 查到的项目

最后推送日期来自 GitHub API 的 pushed_at 字段。它只说明仓库有推送。许可证列为 GitHub 对仓库的识别，接入前仍需审核源文件、依赖、模型和商用条款。本文涉及的新增 Word 功能只使用系统框架与现有项目代码。

|仓库|语言|许可证|最近推送 UTC|用途与限制|
|---|---|---|---|---|
|[longligooo/pdf-to-editable-word-skill](https://github.com/longligooo/pdf-to-editable-word-skill)|Python|MIT|2026-10-29|文字层叠在背景上，表格线可见，单元格仍需重建。作者标注 Alpha，不含扫描 OCR。|
|[Dushiqi1987/pdf-to-word-fidelity-skill](https://github.com/Dushiqi1987/pdf-to-word-fidelity-skill)|Python|MIT|2026-10-16|参考原生表格重建、结构审计和逐页渲染。需要桌面工具与人工核对。|
|[shinjukunian/DocX](https://github.com/shinjukunian/DocX)|Swift|MIT|2026-11-04|iOS/macOS 从富文本写 DOCX。PDF 的阅读顺序、页眉与列结构需要另行分析。|
|[ArtifexSoftware/pdf2docx](https://github.com/ArtifexSoftware/pdf2docx)|Python|MIT|2026-05-01|上游已停止主动维护。Python 及 PDF 解析依赖要分别审查，主仓 MIT 不能代替传递依赖许可。|
|[Hopding/pdf-lib](https://github.com/Hopding/pdf-lib)|TypeScript|MIT|2024-07-17|编辑和创建 PDF。当前 PDFKit、Core Graphics 已能完成首批页面操作。|
|[exceljs/exceljs](https://github.com/exceljs/exceljs)|JavaScript|MIT|2025-01-21|XLSX 读写候选。不是 Office 版式渲染器。复杂公式不能默认视为已计算。|
|[dolanmiu/docx](https://github.com/dolanmiu/docx)|TypeScript|MIT|2026-12-24|Word 写入候选。现有 Swift 写入器和 XLSX 共用 ZIP 封装，减少脚本运行时依赖。|
|[mwilliamson/mammoth.js](https://github.com/mwilliamson/mammoth.js)|JavaScript|BSD-2-Clause|2026-12-13|DOCX 语义转 HTML，适合正文导出。无法据此保证原版分页及字体。|
|[gitbrent/PptxGenJS](https://github.com/gitbrent/PptxGenJS)|TypeScript|MIT|2025-11-28|PPTX 写入候选，支持图像和文本。PDF 整页转幻灯片不等于恢复对象。|
|[mholt/PapaParse](https://github.com/mholt/PapaParse)|JavaScript|MIT|2026-12-24|CSV 引号、逗号、换行解析参考。保留长编号时需要显式列类型。|
|[JohnSundell/Ink](https://github.com/JohnSundell/Ink)|Swift|MIT|2024-03-27|Swift 解析 Markdown 并转 HTML，需另做本地分页和资源隔离。|
|[CoreOffice/CoreXLSX](https://github.com/CoreOffice/CoreXLSX)|Swift|Apache-2.0|2024-03-25|Swift 读取 XLSX 源结构，不负责打印布局和公式计算。|
|[swiftlang/swift-markdown](https://github.com/swiftlang/swift-markdown)|Swift|Apache-2.0|2026-12-20|适合 Markdown 语法树到富文本，再用 Core Text 分页。需核对 cmark 传递依赖。|
|[weichsel/ZIPFoundation](https://github.com/weichsel/ZIPFoundation)|Swift|MIT|2026-12-17|现有 ZIP 工具所用依赖。限制条目数、输出大小和路径，固定版本见依赖清单。|
|[PaddlePaddle/PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)|Python|Apache-2.0|2026-12-03|表格、文字与版面模型候选。iOS 推理成本和每套权重的分发授权需另验。|
|[LibreOffice/core](https://github.com/LibreOffice/core)|C++|GPL-3.0|2026-12-26|桌面参照渲染。许可按组件检查，GitHub 自动识别不能涵盖 MPL、LGPL 等实际义务。|
|[pdfcpu/pdfcpu](https://github.com/pdfcpu/pdfcpu)|Go|Apache-2.0|2026-11-02|Go 的 PDF 优化、抽取工具参考。暂不增加移动端运行时。|
|[mozilla/pdf.js](https://github.com/mozilla/pdf.js)|JavaScript|Apache-2.0|2026-12-25|浏览器 PDF 解析渲染方案。iOS 首选系统框架，避免再打包渲染引擎。|
|[microsoft/markitdown](https://github.com/microsoft/markitdown)|Python|MIT|2026-12-14|多种格式提取为 Markdown 的参考。Python 桌面工具，不集成带外部资源的加载器。|
|[tesseract-ocr/tesseract](https://github.com/tesseract-ocr/tesseract)|C++|Apache-2.0|2026-12-25|可离线识字，需逐语言核对训练数据，当前优先 Vision。|
|[zxing-cpp/zxing-cpp](https://github.com/zxing-cpp/zxing-cpp)|C++|Apache-2.0|2026-12-22|条码读取候选。Apple Vision 可覆盖常见格式。|
|[ggml-org/whisper.cpp](https://github.com/ggml-org/whisper.cpp)|C++|MIT|2026-12-11|原有音视频转写，另需本地模型。引擎与模型授权分开。|
|[ONLYOFFICE/core](https://github.com/ONLYOFFICE/core)|C++|AGPL-3.0|2026-10-15|Office 布局转换参考。AGPL 和单独商业许可须专门评估，未接入。|

## 文件选中却没有返回

[LiveContainer 文件选择器实现](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/TweakLoader/DocumentPicker.m#L29-L62)中可见宿主可能改写选择模式和格式。iToolbox 不调用该项目的内部实现。文件选中、交回 URL、获得访问权限、复制完整、解析成功、生成文件与二次重开是分开的检查点。

另见[第二轮 iOS 原生转换候选](NativeConversionCandidates.md)。

第 44 版一次 TXT 测试只到系统选择器显示，未出现交回 URL 的标记，不能认定为 TXT 解码错误。第 45 版笔记直选改为选择一项并点「打开」。该版首次协调读取时各有一次 PDF、TXT 停在系统选择器，未收到 URL。第 46 版保留明确的「打开」，首次请求临时副本，取消再选走只读访问。第 47 版在收到笔记选择器的取消通知后继续使用副本。文件夹、粘贴仍为独立入口。新增文档页同样在选择器回调时保留临时文件句柄，分块复制后才交给处理器。需要真机另测容器、云盘未下载原件、权限拒绝与存储不足。

[依赖和许可](Dependencies.md) · [100 项原始编号](DocumentMatrix.md) · [可重复步骤](WorkshopCases.md)
