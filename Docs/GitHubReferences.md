# iToolbox GitHub 项目来源与参考总目

**0.3.42（62）沿用并归档** · 基线整理自第 61 版（`da5b31b`）工程记录与许可文件 · [现行界面规范](Design.md) · [第 62 版复核](Build62.md) · [第 40 版历史参考](References.md)

> 本文档作为仓库内的长期记忆，集中记录 iToolbox 历次迭代中**实际集成的组件与移植代码、设计规范参考、构建验证工具以及调研比较过的开源候选项目**（共 125 个去重 GitHub 仓库），便于后续维护、许可复核与避免重复调研。

## 第 70 版新增集成（解压专家多格式引擎）

- [`mtgto/SevenZip.swift`](https://github.com/mtgto/SevenZip.swift)（`0.5.0` / `0cd5222`，MIT + 7-Zip LZMA SDK Public Domain）：本机离线解压 `.7z`（LZMA / LZMA2 / BCJ2 / PPMd）。
- [`mtgto/Unrar.swift`](https://github.com/mtgto/Unrar.swift)（`0.6.0` / `ad29106`，MIT + RARLAB UnRAR 免费许可）：本机离线解压 `.rar`（RAR4 / RAR5 及带密码加密包）。
- [`tsolomko/SWCompression`](https://github.com/tsolomko/SWCompression)（`4.9.1` / `4896ffa`，MIT，依赖 [`tsolomko/BitByteData`](https://github.com/tsolomko/BitByteData)）：纯 Swift 离线解压 `.tar`、`.tar.gz`/`.tgz`、`.tar.bz2`/`.tbz2`、`.tar.xz`/`.txz`、`.gz`、`.bz2`、`.xz`、`.lzma`、`.lz4`。

## 第 62 版补充说明

- **运行库与许可边界无变化**：第 62 版未新增任何第三方运行依赖或原生静态库，仍维持第 01 节的 11 项组件/移植代码边界。
- **界面与设计系统参考更新**：结合 [`2718056795-tech/apple-style-ui-design`](https://github.com/2718056795-tech/apple-style-ui-design) 与 Apple HIG 重构「文件 / 工具」分类边界、引入 8 组经过 WCAG AA 对比度校验的语义分类色（`ToolboxCategory`），并统一修复列表与警示文本在浅/深色下的低对比度问题。
- **PDF 转 Word 持续改进**：在保留自有 Swift 管线与 `OfficeArchive` 写入的前提下，修复局部裁剪 + 伪粗体描边 CJK 字符退化为整页图片的问题，并改进命名色彩空间（如 `/Cs1`、`/Cs2`）解析与细实线 DrawingML 矢量提升。

## 概览

- 第 01 节有 11 个组件、数据或代码来源。转写模型和间接来源另见第 02 节。
- PDF 转 Word 和 Excel 导出由 iToolbox 的 Swift 代码实现。PDFKit、Core Graphics 和 Vision 来自 Apple SDK。Word、Excel 的文件写入共用 OfficeArchive。
- 第 61 版主要改进 Word 行距、跨行金额和 Excel 的 A4 打印布局与数字分组。未新增第三方运行库。
- 第 49 版用 Fanch-hui/Apple-design 复核过配色。第 04 节列出界面与动效参考。
- 文件选取与侧载见第 05 节。LibreOffice、python-docx、PyMuPDF 和 Tesseract 等工具用于开发或验收，不随 IPA 分发。

按第 61 版代码、两份 IPA 内的许可与致谢、构建配置和历次调研记录整理。目录合计 125 个关联仓库，已去除更名和重复项，不含 iToolbox 本身。数量包含备选、未采用项目、工具及旧版记录。历史记录中的调研不代表本轮逐个运行测试。

## 01　应用里的组件、数据和移植代码（11）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 02　可选模型与上游归属（3）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 03　PDF、Word、表格与笔记（10）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 04　界面、配色与交互（9）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 05　导入、安装环境与专业工具（6）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 06　媒体格式、外部接口和公开样本（9）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 07　构建与验证工具（15）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 08　格式转换候选，未集成（15）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 09　Swift 与 iOS 转换项目静态调研（23）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 10　其他已比较方案，未集成（9）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 11　offline100.md 中的技术备选（11）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 12　旧版记录，相关网络页面已移除（4）

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |

## 01　应用里的组件、数据和移植代码

以下 11 项有明确的构建、资源或代码来源记录。版本和许可按第 61 版工程记载，复用时请再查原文。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `001` | [weichsel/ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | 0.9.21 · MIT · e7048f0569 | ZIP 的压缩、解压和条目读取。DOCX、XLSX 的输出另用自有 OfficeArchive 写入。 |
| `002` | [ggml-org/whisper.cpp](https://github.com/ggml-org/whisper.cpp) | 1.9.6 · MIT · 96ec4d9823 | 离线转写引擎。真机版静态编译，调用 CPU 和 Accelerate。 |
| `003` | [ggml-org/ggml](https://github.com/ggml-org/ggml) | MIT · 随上述源码编译 | 转写的底层计算。使用 whisper.cpp 随附版本，没有另取 ggml 主分支。 |
| `004` | [mrdoob/three.js](https://github.com/mrdoob/three.js) | 0.188.0 · MIT · ef8cc6431e | 三维视图和 OBJ、STL 加载。旋转交互参考 TrackballControls。 |
| `005` | [kovacsv/occt-import-js](https://github.com/kovacsv/occt-import-js) | 0.0.23 · LGPL-2.1 · c2148e54b4 | 用本地 JavaScript 和 WebAssembly 读取 STEP、IGES。 |
| `006` | [Open-Cascade-SAS/OCCT](https://github.com/Open-Cascade-SAS/OCCT) | 7.6.1 · LGPL-2.1 与 OCCT 例外 · d2abb6d844 | 上一个组件内的几何引擎。分发前须核对源码、许可和替换要求。 |
| `007` | [polyanskiy/refractiveindex.info-database](https://github.com/polyanskiy/refractiveindex.info-database) | CC0 1.0 · e6d15e364f | 光学玻璃色散数据，取六家厂商的 1,609 条记录。 |
| `008` | [ResistanceTo/MiniWatts](https://github.com/ResistanceTo/MiniWatts) | Apache-2.0 · f39623f3bc | 沿用原有充电模块的电源读取、适配器信息和线路电阻相关实现。 |
| `009` | [wujunwei928/parse-video](https://github.com/wujunwei928/parse-video) | MIT · 00e8e118c7 | 把部分快手、好看视频、央视网公开作品解析逻辑移植到 Swift。 |
| `010` | [yt-dlp/yt-dlp](https://github.com/yt-dlp/yt-dlp) | Unlicense · 525b8ebc63 | 部分公开媒体字段解析和分片重试逻辑。未内置 yt-dlp 可执行文件或 Python。 |
| `011` | [sindresorhus/file-type](https://github.com/sindresorhus/file-type) | MIT · 5c400da13d | 把部分媒体文件签名与 EBML 格式判断移植到 Swift。 |

## 02　可选模型与上游归属

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `012` | [openai/whisper](https://github.com/openai/whisper) | 模型来源 · MIT | 可选多语种语音模型的上游。IPA 没有内置模型权重，使用时需另备本地模型。 |
| `013` | [gregsramblings/ios-charging-monitor](https://github.com/gregsramblings/ios-charging-monitor) | 间接来源 · MIT | MiniWatts 的 NOTICE 追溯了电源管理读取方法。 |
| `014` | [leptos-null/Batsie](https://github.com/leptos-null/Batsie) | 上游参考 | MiniWatts 在 NOTICE 中列为接口参考。未作为 iToolbox 的单独依赖。 |

## 03　PDF、Word、表格与笔记

这里记录的是方案对照。具体哪些输入能保留图片、表格或可编辑文字，取决于 iToolbox 的实现及文档本身。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `015` | [Dushiqi1987/pdf-to-word-fidelity-skill](https://github.com/Dushiqi1987/pdf-to-word-fidelity-skill) | PDF 转 Word | 可编辑表格重建、结构检查和逐页渲染对照。 |
| `016` | [longligooo/pdf-to-editable-word-skill](https://github.com/longligooo/pdf-to-editable-word-skill) | PDF 转 Word | 比较背景图和可编辑文字叠放。要单独检查图片是否含有本应能删除的旧字。 |
| `017` | [alam00000/bentopdf](https://github.com/alam00000/bentopdf) | PDF 工具 | 页面整理、选页和批量处理方式。 |
| `018` | [Stirling-Tools/Stirling-PDF](https://github.com/Stirling-Tools/Stirling-PDF) | 扫描 PDF | OCR、选页和输出检查流程，应用未部署对应 Java 服务。 |
| `019` | [KnifeLemon/Filee](https://github.com/KnifeLemon/Filee) | 表格识别 | 用文字位置和框线判断表格结构。应用使用 Vision 与自有坐标规则。 |
| `020` | [exceljs/exceljs](https://github.com/exceljs/exceljs) | Excel | 多工作表、文本与数值类型的处理。iToolbox 直接用 Swift 生成 XLSX。 |
| `021` | [microsoft/markitdown](https://github.com/microsoft/markitdown) | 文档转 Markdown | 对照多格式输入、正文提取和转换流程。 |
| `022` | [wanglin2/mind-map](https://github.com/wanglin2/mind-map) | 思维导图 | 节点层级与编辑方式，实际由 SwiftUI 绘制。 |
| `023` | [JefferyHcool/BiliNote](https://github.com/JefferyHcool/BiliNote) | 视频笔记 | 字幕、语音结果与原视频时间轴之间的关联。 |
| `024` | [YaoFANGUK/video-subtitle-extractor](https://github.com/YaoFANGUK/video-subtitle-extractor) | 硬字幕识别 | 视频帧取字和相邻字幕去重。应用使用 AVFoundation 与 Vision。 |

## 04　界面、配色与交互

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `025` | [Fanch-hui/Apple-design](https://github.com/Fanch-hui/Apple-design) | 第 49 版配色复核 | 对照第 6、7 章和 Motion 示例，检查语义色、深浅分组、图标和玻璃材质。保留蓝色操作入口，未复制示例代码或素材。 |
| `026` | [2718056795-tech/apple-style-ui-design](https://github.com/2718056795-tech/apple-style-ui-design) | 文档工具交互 | 对照工具分组、系统控件和颜色语义，未套用旧主题色板。 |
| `027` | [dickwu/apple-design-skill](https://github.com/dickwu/apple-design-skill) | 界面审查 | 视觉层级、动态字体、图表与辅助功能。 |
| `028` | [amosgyamfi/open-swiftui-animations](https://github.com/amosgyamfi/open-swiftui-animations) | 动效参考 | 轻点、展开和状态变化的短反馈。 |
| `029` | [EmergeTools/Pow](https://github.com/EmergeTools/Pow) | 动效参考 | 操作完成时的反馈，结合减少动态效果设置。 |
| `030` | [rit3zh/reacticx](https://github.com/rit3zh/reacticx) | 组件对照 | 交互与组件组织。 |
| `031` | [heroui-inc/heroui-native](https://github.com/heroui-inc/heroui-native) | 组件对照 | 按钮、面板和操作反馈。 |
| `032` | [callstackincubator/voltra](https://github.com/callstackincubator/voltra) | 组件对照 | 系统展示与交互，项目使用 ActivityKit 和 WidgetKit。 |
| `033` | [signerlabs/ShipSwift](https://github.com/signerlabs/ShipSwift) | 组件对照 | 页面结构和组件组织。 |

## 05　导入、安装环境与专业工具

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `034` | [LiveContainer/LiveContainer](https://github.com/LiveContainer/LiveContainer) | 文件选择和侧载 | 对照宿主可能改变文件选择模式、类型过滤和交付路径的情况。没有把宿主代码编入应用。 |
| `035` | [altstoreio/AltStore](https://github.com/altstoreio/AltStore) | 文件选择 | 系统选择器和文件类型声明对照。 |
| `036` | [SideStore/SideStore](https://github.com/SideStore/SideStore) | 安装环境 | 个人重签及配合 LiveContainer 使用的参考。 |
| `037` | [mjhoptics/ray-optics](https://github.com/mjhoptics/ray-optics) | 光学 | CODE V、Zemax 样本和镜片截面几何对照。 |
| `038` | [optiland/optiland](https://github.com/optiland/optiland) | 光学 | ZMX 的视场、通光限制和光线瞄准字段。 |
| `039` | [apple-oss-distributions/PowerManagement](https://github.com/apple-oss-distributions/PowerManagement) | 电源研究 | 早期电量取整行为排查。第 61 版保留充电与供电工具。 |

## 06　媒体格式、外部接口和公开样本

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `040` | [FFmpeg/FFmpeg](https://github.com/FFmpeg/FFmpeg) | 格式与测试 | 对照 MOV、AVI、EBML、MPEG-TS 的容器结构，并用于生成测试样本。应用未打包 FFmpeg。 |
| `041` | [FxEmbed/FxEmbed](https://github.com/FxEmbed/FxEmbed) | 外部接口 | 公开帖子、来源和媒体字段。旧仓库 FixTweet/FxTwitter 已归入此项。读取在线媒体会使用网络。 |
| `042` | [HUANG-J-J/muse-skill-scout](https://github.com/HUANG-J-J/muse-skill-scout) | 流程参考 | 按编号查询公开帖子及直接引用。 |
| `043` | [JoeanAmier/XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader) | 格式参考 | 对照图集与视频地址结构。 |
| `044` | [wikimedia/mediawiki](https://github.com/wikimedia/mediawiki) | 路径参考 | 核对文件原件、重定向及缩略图路径。 |
| `045` | [mikf/gallery-dl](https://github.com/mikf/gallery-dl) | 测试对照 | 公开链接、帖子引用和失效链接样例。 |
| `046` | [gitroomhq/postiz-app](https://github.com/gitroomhq/postiz-app) | 问题样本 | 多图帖、原图和缩略图的选择。 |
| `047` | [mastodon/mastodon](https://github.com/mastodon/mastodon) | 问题样本 | 公开 MP4 与 GIFV 附件差别。 |
| `048` | [scikit-image/scikit-image](https://github.com/scikit-image/scikit-image) | 图像样本 | 0.25.2 的相机和咖啡杯样片，用于验证前景识别和换底。 |

## 07　构建与验证工具

下面的项目用于生成工程、运行检查或读取导出文件。实际测试工具按脚本和本地验证记录列出，部分项目主页由工具名补查。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `049` | [yonaskolb/XcodeGen](https://github.com/yonaskolb/XcodeGen) | 2.49.1 | 将 YAML 配置生成 Xcode 工程。 |
| `050` | [evanw/esbuild](https://github.com/evanw/esbuild) | 0.25.12 | 把三维视图脚本打成随包分发的本地文件。 |
| `051` | [Kitware/CMake](https://github.com/Kitware/CMake) | 构建工具 | 生成并编译 whisper.cpp 和 ggml 静态库。 |
| `052` | [actions/checkout](https://github.com/actions/checkout) | v4 | 检出项目源码。 |
| `053` | [actions/upload-artifact](https://github.com/actions/upload-artifact) | v4 | 保存 IPA、日志和截图。 |
| `054` | [actions/download-artifact](https://github.com/actions/download-artifact) | v4 | 供后续作业读取上一步产物。 |
| `055` | [actions/setup-python](https://github.com/actions/setup-python) | v5 | 在验证作业中准备 Python 3.12。 |
| `056` | [LibreOffice/core](https://github.com/LibreOffice/core) | 桌面验证 | 用 Writer 重印 Word，用 Calc 检查 Excel 的打印分页和可计算金额。 |
| `057` | [python-openxml/python-docx](https://github.com/python-openxml/python-docx) | CI 固定 1.2.0 | 在测试副本中读写 DOCX，检查表格、图片和修改结果。 |
| `058` | [pymupdf/PyMuPDF](https://github.com/pymupdf/PyMuPDF) | CI 固定 1.26.5 | 在测试机读取 PDF 字形、渲染页面并核对位置。手机端走 Apple 框架。 |
| `059` | [python-pillow/Pillow](https://github.com/python-pillow/Pillow) | CI 固定 11.3.0 | 读取图像并核对重印结果。 |
| `060` | [numpy/numpy](https://github.com/numpy/numpy) | CI 固定 2.2.6 | 比较图像像素、区域差异和文字位置。 |
| `061` | [py-pdf/pypdf](https://github.com/py-pdf/pypdf) | 测试工具 | 检查 PDF 结构及页数。 |
| `062` | [tesseract-ocr/tesseract](https://github.com/tesseract-ocr/tesseract) | 测试工具 | 独立读取预览截图和打印结果中的文字。应用内 OCR 用 Apple Vision。 |
| `063` | [fonttools/fonttools](https://github.com/fonttools/fonttools) | 可选测试工具 4.61.1 | 复现测试用合成字形，应用运行不需要它。 |

## 08　格式转换候选，未集成

两轮转换调研分别记录了 23 个项目。前文已列出的项目不再重复，下面保留其余候选及筛除理由。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `064` | [shinjukunian/DocX](https://github.com/shinjukunian/DocX) | Swift | 富文本写入 DOCX，需要另做 PDF 阅读顺序和版面分析。 |
| `065` | [ArtifexSoftware/pdf2docx](https://github.com/ArtifexSoftware/pdf2docx) | Python | PDF 到 Word 方案对照，需另查底层 PDF 库许可。 |
| `066` | [Hopding/pdf-lib](https://github.com/Hopding/pdf-lib) | PDF | 编辑和创建 PDF 的 JavaScript 方案。 |
| `067` | [dolanmiu/docx](https://github.com/dolanmiu/docx) | Word | TypeScript 写入 DOCX。 |
| `068` | [mwilliamson/mammoth.js](https://github.com/mwilliamson/mammoth.js) | Word | 从 DOCX 提取语义化 HTML，不能保证原分页。 |
| `069` | [gitbrent/PptxGenJS](https://github.com/gitbrent/PptxGenJS) | 演示文稿 | 从图片和文字生成 PPTX。 |
| `070` | [mholt/PapaParse](https://github.com/mholt/PapaParse) | 表格 | CSV 引号、逗号与换行规则。 |
| `071` | [JohnSundell/Ink](https://github.com/JohnSundell/Ink) | Markdown | Swift 解析 Markdown 并输出 HTML。 |
| `072` | [CoreOffice/CoreXLSX](https://github.com/CoreOffice/CoreXLSX) | 表格 | 读取 XLSX 结构，打印和公式另行处理。 |
| `073` | [swiftlang/swift-markdown](https://github.com/swiftlang/swift-markdown) | Markdown | 解析语法树，供后续排版。 |
| `074` | [PaddlePaddle/PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) | 文字与表格 | 多语言 OCR、版面和表格模型候选。 |
| `075` | [pdfcpu/pdfcpu](https://github.com/pdfcpu/pdfcpu) | PDF | Go 语言的 PDF 优化和抽取方案。 |
| `076` | [mozilla/pdf.js](https://github.com/mozilla/pdf.js) | PDF | 浏览器里的 PDF 解析和渲染。 |
| `077` | [zxing-cpp/zxing-cpp](https://github.com/zxing-cpp/zxing-cpp) | 条码 | 条码识别候选。当前优先使用 Vision。 |
| `078` | [ONLYOFFICE/core](https://github.com/ONLYOFFICE/core) | Office | 版式和格式转换对照，须另审许可。 |

## 09　Swift 与 iOS 转换项目静态调研

该组 23 项来自 NativeConversionCandidates.md。记录的是源码、说明或用例线索，未在 iToolbox 中编译接入。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `079` | [TKY-27/SwiftOffice](https://github.com/TKY-27/SwiftOffice) | 多格式 | DOCX、PPTX、XLSX、CSV 和 PDF 输出。需验证字体替换与分页。 |
| `080` | [nanbu/SwiftSheets](https://github.com/nanbu/SwiftSheets) | 表格 | CSV 与 XLSX 双向转换，关注工作表选择和样式丢失提醒。 |
| `081` | [conlabx1/SheetSwift](https://github.com/conlabx1/SheetSwift) | 表格 | 逐行读写与大文件内存，另查公式缓存及 MPL 义务。 |
| `082` | [swiftcsv/SwiftCSV](https://github.com/swiftcsv/SwiftCSV) | 表格 | CSV 表头、空行和重复列名处理。 |
| `083` | [dehesa/CodableCSV](https://github.com/dehesa/CodableCSV) | 表格 | 流式输入和严格列数校验。 |
| `084` | [jpurnell/SwiftXLSX](https://github.com/jpurnell/SwiftXLSX) | 表格 | 样式及内联字符串，计算引擎需单独核查。 |
| `085` | [welshofer/rostrum](https://github.com/welshofer/rostrum) | 演示文稿 | 写入整页图片、比例与备注。 |
| `086` | [codelynx/pptx-swift](https://github.com/codelynx/pptx-swift) | 演示文稿 | PPTX 放映顺序、关系文件和静态绘制。 |
| `087` | [irrlphnt/powerpoint-generator-swift](https://github.com/irrlphnt/powerpoint-generator-swift) | 已排除 | 调研时未见明确许可。 |
| `088` | [oymus2016/PDF-to-Powerpoint](https://github.com/oymus2016/PDF-to-Powerpoint) | 已排除 | 调研时未发现可用的转换实现。 |
| `089` | [arraypress/swift-text-docx](https://github.com/arraypress/swift-text-docx) | Word | 段落样式、标题、粗体和列表写入。 |
| `090` | [mjanker4247/SwiftDocxTemplate](https://github.com/mjanker4247/SwiftDocxTemplate) | Word | 按模板填入正文、页眉、页脚和图片。 |
| `091` | [LitvinovichRoman/DocToPDF](https://github.com/LitvinovichRoman/DocToPDF) | Word | 固定字号和绘制顺序可能破坏图文混排。 |
| `092` | [techprimate/TPPDF](https://github.com/techprimate/TPPDF) | PDF | 按输入文字、图像和表格重新分页。 |
| `093` | [xiaosongji/SwiftDocx](https://github.com/xiaosongji/SwiftDocx) | Word | 表格 XML 行节点问题，未采用该写法。 |
| `094` | [m-rehder/Reglet-Swift](https://github.com/m-rehder/Reglet-Swift) | PDF | 双栏、行宽与列间空白判断的样本设计。 |
| `095` | [Shanks-021/Satsuma](https://github.com/Shanks-021/Satsuma) | PDF | 从内容流重组文字段落，关注表格与扫描页限制。 |
| `096` | [Cocoanetics/SwiftText](https://github.com/Cocoanetics/SwiftText) | HTML | 排版与 PDF 输出，需限制外部和本地图片访问。 |
| `097` | [nilkanthdesai76/swift-html-to-pdf](https://github.com/nilkanthdesai76/swift-html-to-pdf) | HTML | WebKit 打印分页参考。 |
| `098` | [radianttap/HTML2PDFRenderer](https://github.com/radianttap/HTML2PDFRenderer) | HTML | WebView 打印与本地读取边界。 |
| `099` | [nyg/HTMLWithImagesToPDF](https://github.com/nyg/HTMLWithImagesToPDF) | HTML | 冷启动时图片丢失的回归案例。 |
| `100` | [giordano137/MarkdownDocumentKit](https://github.com/giordano137/MarkdownDocumentKit) | Markdown | 富文本分页，关注超长内容遗漏。 |
| `101` | [Alektronnik/MarkdownPrint](https://github.com/Alektronnik/MarkdownPrint) | Markdown | 原生 PDF 绘制和图片来源限制。 |

## 10　其他已比较方案，未集成

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `102` | [LiLiKazine/Keraunos](https://github.com/LiLiKazine/Keraunos) | 媒体 | 比较在 iOS 上运行完整下载器的做法。 |
| `103` | [imputnet/cobalt](https://github.com/imputnet/cobalt) | 媒体 | 比较在线解析服务。 |
| `104` | [mhqamx/videoPick](https://github.com/mhqamx/videoPick) | 媒体 | 比较移动端和后端的分工。 |
| `105` | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) | 图像 | 超分辨率与修复。 |
| `106` | [Tencent/ncnn](https://github.com/Tencent/ncnn) | 图像 | 移动端模型推理。 |
| `107` | [google-ai-edge/mediapipe](https://github.com/google-ai-edge/mediapipe) | 图像 | 人体、头发和前景分割。 |
| `108` | [danielgatis/rembg](https://github.com/danielgatis/rembg) | 图像 | 背景移除。 |
| `109` | [Zeyi-Lin/HivisionIDPhotos](https://github.com/Zeyi-Lin/HivisionIDPhotos) | 图像 | 证件照尺寸和排版。 |
| `110` | [k2-fsa/sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | 语音 | 说话人区分、降噪与人声提取。 |

## 11　offline100.md 中的技术备选

以下仅列规划线索，不能据此判断当前应用已具备对应功能或通过许可审核。

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `111` | [ArtifexSoftware/mupdf](https://github.com/ArtifexSoftware/mupdf) | PDF | PDF 引擎，需评估 AGPL 或商业授权。 |
| `112` | [handsontable/hyperformula](https://github.com/handsontable/hyperformula) | 表格 | 电子表格公式计算，需单独核对引擎许可。 |
| `113` | [groue/GRDB.swift](https://github.com/groue/GRDB.swift) | 存储 | SQLite 持久化。 |
| `114` | [opencv/opencv](https://github.com/opencv/opencv) | 图像 | 图像处理和透视校正。 |
| `115` | [kpdecker/jsdiff](https://github.com/kpdecker/jsdiff) | 文本 | 文档差异对照。 |
| `116` | [szimek/signature_pad](https://github.com/szimek/signature_pad) | 签名 | 手写轨迹和笔画交互。 |
| `117` | [markmap/markmap](https://github.com/markmap/markmap) | 导图 | Markdown 生成思维导图。 |
| `118` | [libarchive/libarchive](https://github.com/libarchive/libarchive) | 归档 | 多种压缩格式。 |
| `119` | [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) | 本地模型 | 本地大语言模型推理。 |
| `120` | [argmaxinc/argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift) | 语音 | WhisperKit 与 Core ML 转写备选。 |
| `121` | [ml-explore/mlx-swift](https://github.com/ml-explore/mlx-swift) | 本地模型 | Apple 设备推理框架。 |

## 12　旧版记录，相关网络页面已移除

| 编号 | 仓库 | 类别 / 版本与许可 | 说明 |
| --- | --- | --- | --- |
| `122` | [Kyome22/SystemInfoKit](https://github.com/Kyome22/SystemInfoKit) | 旧版 | 网络接口采样与流量差分。 |
| `123` | [cloudflare/speedtest](https://github.com/cloudflare/speedtest) | 旧版 | 测速及负载延迟。 |
| `124` | [jason5ng32/MyIP](https://github.com/jason5ng32/MyIP) | 旧版 | 公网出口查询。 |
| `125` | [MetaCubeX/metacubexd](https://github.com/MetaCubeX/metacubexd) | 旧版 | 查询超时、重试与防止旧结果覆盖。 |

## 附录：仓库内依据与设计源码索引

- [第 61 版修改及复核范围](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/Build61.md)
- [第 60 版文档选取](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/Build60.md)
- [第三方致谢与固定提交](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Resources/Legal/NOTICE.txt)
- [充电模块的上游声明](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Resources/Legal/MiniWatts-NOTICE.txt)
- [文档依赖与许可边界](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/Dependencies.md)
- [第 49 版配色复核](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/Colors49.md)
- [交互和设计取舍](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/Design.md)
- [第一轮转换调研，23 项](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/ConversionResearch.md)
- [第二轮 Swift 与 iOS 静态调研，23 项](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/NativeConversionCandidates.md)
- [早期参考记录，第 40 版基线](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/References.md)
- [原始功能规划和候选](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Docs/offline100.md)
- [PDF 文字行提取](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/App/Documents/PDFWordLines.swift)
- [PDF 图片处理](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/App/Documents/PDFWordImages.swift)
- [Word 排版](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Core/WordLayout.swift)
- [Word 文件写入](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Core/WordDocument.swift)
- [Excel 文件写入](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Core/ExcelWorkbook.swift)
- [Office 文件封装](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/Core/OfficeArchive.swift)
- [文件选择器](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/App/Media/ImportPicker.swift)
- [Xcode 工程配置](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/project.yml)
- [文档验证环境](https://github.com/2718056795-tech/iToolbox/blob/da5b31babd745030060ad7ed578b7eb4c38747b3/.github/workflows/documents.yml)
- [Fanch-hui/Apple-design 的 iOS 设计技能](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/SKILL.md)
- [第 7 章，颜色、材质与动效](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/references/materials-motion.md)
- [Motion 示例的 SwiftUI 设计系统](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/examples/Motion/Sources/DesignSystem.swift)

## 核对说明

两份第 61 版 IPA 的 13 份许可、例外及致谢文本均与源码一致。已通过 GitHub 元数据核对所列仓库主页，并将旧名 FixTweet/FxTwitter 合并到 FxEmbed/FxEmbed。归类依据包含此前工程记录，部分构建和验收工具的 GitHub 主页由本轮补查。该清单不构成商业授权审计。
