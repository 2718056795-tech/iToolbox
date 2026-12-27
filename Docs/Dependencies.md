# 文档工坊技术与许可

[应用内第三方清单](../Resources/Legal/NOTICE.txt)和[许可全文](../Resources/Legal/)涵盖已有工具。第 42 至 43 版新增的外部运行时依赖仅为 ZIPFoundation。

|项目|版本和许可|选择及核对范围|
|---|---|---|
|Apple SDK|Xcode 26，iOS 17 起，按 Apple 开发者条款|SwiftUI、UIKit、PDFKit、Core Graphics、ImageIO、Vision、VisionKit、Core Image、PencilKit、Quick Look、PhotosUI、UniformTypeIdentifiers。结构化表格和玻璃按钮按系统可用性启用|
|iToolbox 的 Core、App/PDF|仓库本身，Apache-2.0|PDF 页面整理、导出、文字层、OCR 和电子表格直接复用。XLSX 由原有 Swift 实现写 OOXML，无需 JS 桥|
|[ZIPFoundation](https://github.com/weichsel/ZIPFoundation/tree/e7048f0569f0ba37df26f8357f560b9d25e9a284)|[0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21)，[MIT](../Resources/Legal/ZIPFoundation-LICENSE.txt)|检查时最新发布版，SwiftPM 支持 iOS。按 40 位提交固定，系统 Compression。对路径、大小、条目数、链接和输出校验作额外限制。已在两种 IPA 包内检查许可|
|[XcodeGen](https://github.com/yonaskolb/XcodeGen/releases/tag/2.49.1)|2.49.1，MIT|仅构建机使用。[安装脚本](../scripts/install-xcodegen.sh)固定下载并核对 SHA-256。Actions checkout 和 upload-artifact 同样不打入应用|
|Python 与检查器|仅测试机|openpyxl、pypdf、Pillow、ReportLab、Poppler、DejaVu Sans 用于检查和合成样本。应用不携带这些库或字体文件|

## 第 53 版条码

优先使用 Vision。在没有可读结果时，二维码尝试 Core Image，Code 128 通过本项目的 Swift 扫描线实现读取。条空宽度是 ISO/IEC 15417 的编码常数，解码逻辑由本项目实现。备用读取支持 A、B、C 集与切换、校验位和方向识别，遇到不支持的 FNC 控制码会拒绝该候选。没有引入其他解码库、模型或在线服务。

## 第 45 版转换核对

[23 个候选项目和使用边界](ConversionResearch.md)。WordDocument 复用原 ExcelWorkbook 的 ZIP 写入逻辑，只生成内部固定部件名和本地关系。Swift 读取器回查正文与校验值。Python 的 python-docx、PyMuPDF、Pillow、NumPy、openpyxl、Tesseract 和桌面 LibreOffice 仅在测试机用于检查文件，不作为 iOS 产品组件分发。测试环境工具的许可证不涵盖将它们嵌入应用。

## 模拟器测试字形

DocumentTests/CIDFontFixture.swift 内的“中”字仅由三个自绘轮廓组成，测试把这一个字形和对应的 Unicode 映射写入合成 PDF。无需读取、分发或嵌入苹果系统字体。开发者可用 Python 3.12 和 [fontTools 4.61.1](https://github.com/fonttools/fonttools/tree/4.61.1)（[MIT](https://github.com/fonttools/fonttools/blob/4.61.1/LICENSE)）运行 `python3 scripts/make-test-glyph.py` 复现字形。应用、扩展、CI 构建和测试均不依赖该工具。两种 IPA 均检查不包含该测试字形。

## 与原功能的关系

已有硬件工具、媒体、CAD 与光学功能保持原有边界。充电工具参考 MiniWatts（Apache-2.0）。录音转写使用 whisper.cpp 及 ggml（MIT），模型按既有方式单独下载或导入。3D 处理使用 Three.js（MIT）、occt-import-js（LGPL-2.1）及 Open CASCADE（LGPL-2.1 与例外），保留[源码和重建说明](CAD.md)。光学数据采用 CC0，已有下载器相关代码的 parse-video、yt-dlp、file-type 来源和许可见 NOTICE。原工具的硬件接口、分发条款和外部内容授权需独立评估。当前目标是 iToolbox 个人开发构建，未审核 App Store 合规性。

## 维护约束

文档功能不装远端脚本，不新增模型或 CDN。未引入 pdf-lib、ExcelJS、docx、Mammoth、PptxGenJS、PapaParse、jsdiff、signature_pad、Ink、mind-map、markmap。OpenCV、PaddleOCR、Tesseract、ZXing、libarchive、GRDB、llama.cpp、Argmax 和 MLX 仅为候选，未逐库完成传递依赖、最低系统或商业授权审计。引入前检查维护状态、arm64 和模拟器构建、当前授权与分发义务，单列 GPL、AGPL、LGPL 与商业条款。权重、字体与数据集另行核对。

表格风险提示依据 [Vision 的文本行](https://developer.apple.com/documentation/vision/documentobservation/container/text-swift.struct/lines)和[候选置信度](https://developer.apple.com/documentation/vision/recognizedtext/confidence)。0.8 为安排人工检查的应用阈值，不能解释为正确率。
