# iOS 文档工具 · 100 项离线实现评估

按 2026-12-26 查询的 GitHub 数据，候选项目门槛为 1,000 星。仅核查公开资料和部分现有代码，未逐库编译、真机测试或做商用许可审计。

- **直**　已有库提供核心操作，仍需界面、文件和错误处理。JS 库需随包嵌入 WKWebView。
- **原**　优先用苹果原生框架，不计作开源项目。
- **组**　需要组合组件、编写业务逻辑或配套模型。
- **难**　没有核实到能直接满足完整要求的高星本地方案。
- **例**　涉及局域网或云端，不能当作完全离线功能。

## 可行性总览

按每项功能的主要实现方式归类，每项只计一次。**83 项有本地实现路线**，其中 5 项可直接复用库的核心操作，36 项优先使用苹果框架，42 项需组合开发。其余 15 项仍有技术难点，2 项需要联网或局域网。

| 分类 | 项数 | 典型功能 |
|---|---:|---|
| 直 · 现成组件 | 5 | 条码、表单、语音转写、全文索引、ZIP |
| 原 · 苹果原生 | 36 | PDF 页面处理、扫描、系统分享 |
| 组 · 组合开发 | 42 | 表格提取、批处理、本地问答 |
| 难 · 暂无完整方案 | 15 | Office 保真转换、永久涂销 |
| 例 · 网络依赖 | 2 | 91 无线 U 盘、92 iCloud 同步 |
| 合计 | 100 | 01–100 |

83 项的前提是源文件、字体、脚本、模型与语言包已在设备上。11 网页转 PDF 仅限本地 HTML 和本地资源。91 可不接入互联网，但需局域网。92 依赖苹果云服务，严格离线版应关闭。

**建议先做** 02、04、10、15–17、36、44、45、48、82、89。复用 iToolbox 的 PDFProcessor、TableReader、ExcelWorkbook 和 whisper.cpp，先用扫描表格、混合图文 PDF 和中文录音验证导出结果。89 首版仅承诺 ZIP。

## 首批 17 个候选库

星数会变化。许可证为 GitHub 仓库标识，依赖、字体及模型权重应单独核实。Swift、C++ 和 JS 库接入方式不同。JS 组件要打包本地资源、禁用远程依赖，并在断网环境测试。模型若要求首次启动也离线，必须预置或让用户从本机导入。

- [zxing-cpp/zxing-cpp](https://github.com/zxing-cpp/zxing-cpp) · 2,162 ★ · Apache-2.0 · iOS 封装
- [weichsel/ZIPFoundation](https://github.com/weichsel/ZIPFoundation) · 2,768 ★ · MIT · Swift
- [ggml-org/whisper.cpp](https://github.com/ggml-org/whisper.cpp) · 56,464 ★ · MIT · XCFramework
- [groue/GRDB.swift](https://github.com/groue/GRDB.swift) · 8,794 ★ · MIT · Swift
- [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) · 140,735 ★ · MIT · XCFramework
- [opencv/opencv](https://github.com/opencv/opencv) · 92,187 ★ · Apache-2.0 · iOS 原生桥接
- [Hopding/pdf-lib](https://github.com/Hopding/pdf-lib) · 8,731 ★ · MIT · 本地 JS
- [exceljs/exceljs](https://github.com/exceljs/exceljs) · 15,542 ★ · MIT · 本地 JS
- [mholt/PapaParse](https://github.com/mholt/PapaParse) · 13,622 ★ · MIT · 本地 JS
- [kpdecker/jsdiff](https://github.com/kpdecker/jsdiff) · 9,238 ★ · BSD-3-Clause · 本地 JS
- [szimek/signature_pad](https://github.com/szimek/signature_pad) · 12,089 ★ · MIT · 本地 JS
- [JohnSundell/Ink](https://github.com/JohnSundell/Ink) · 2,540 ★ · MIT · Swift
- [markmap/markmap](https://github.com/markmap/markmap) · 13,432 ★ · MIT · 本地 JS
- [dolanmiu/docx](https://github.com/dolanmiu/docx) · 6,041 ★ · MIT · 本地 JS
- [mwilliamson/mammoth.js](https://github.com/mwilliamson/mammoth.js) · 6,374 ★ · BSD-2-Clause · 本地 JS
- [gitbrent/PptxGenJS](https://github.com/gitbrent/PptxGenJS) · 6,503 ★ · MIT · 本地 JS
- [libarchive/libarchive](https://github.com/libarchive/libarchive) · 3,697 ★ · 需逐文件核对许可 · C 库自行编译

## 补充的 5 个高星项目

加上前面 17 个项目，共 22 个候选。以下项目可作为替代方案，无需全部打包。

- **[PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)** · 95,000 ★ · Apache-2.0 · 02、44、45、50。适合文字检测、识别及表格解析。需要选择移动端模型，适配推理运行时并验证包体、内存和精度。先用 Vision 作为对照。
- **[Tesseract](https://github.com/tesseract-ocr/tesseract)** · 78,102 ★ · Apache-2.0 · 15、45、49。适合离线印刷体识别。需编译 C++ 依赖并随包提供语言数据，不能据此承诺中文手写或公式识别。
- **[WhisperKit](https://github.com/argmaxinc/argmax-oss-swift)** · 6,507 ★ · MIT · 82、83。Swift 和 Core ML 转写备选。当前仓库标注最低 iOS 18，若沿用 iToolbox 的 iOS 17 基线，优先保留 whisper.cpp，按目标系统验证所选版本。
- **[SimpleMindMap](https://github.com/wanglin2/mind-map)** · 13,337 ★ · MIT · 79。适合拖拽和节点编辑。仅展示 Markdown 导图时优先 Markmap。编辑版需验证 WKWebView 中的触控、缩放、字体与离线导出。
- **[MLX Swift](https://github.com/ml-explore/mlx-swift)** · 2,125 ★ · MIT · 76、77、79–81、83–85。苹果设备上的推理基础库。需要另配模型实现、分词器和权重，先与 llama.cpp 对比峰值内存和首字延迟。

## 容易误判的能力与许可

- **[ExcelJS](https://github.com/exceljs/exceljs#formula-value)** 能写入公式和缓存值，但不会自行计算结果。浏览器版不提供流式工作簿，大表需做内存测试。
- **[HyperFormula](https://github.com/handsontable/hyperformula)** · 2,848 ★。本次核对的仓库将计算引擎标为专有软件，UI 的 MIT 许可不覆盖引擎。选型时应核对具体版本的 LICENSE 和分发条款。
- **[pdf2docx](https://github.com/ArtifexSoftware/pdf2docx)** · 3,554 ★。Python 项目，原维护方已停止主动维护。主仓库改为 MIT，仍需独立核对依赖许可。可用于桌面对照测试，暂不纳入 iOS 运行组件。
- **[MuPDF](https://github.com/ArtifexSoftware/mupdf)** · 3,110 ★。仓库标为 AGPL-3.0。闭源发行前需评估许可义务或商业授权，暂不作为默认依赖。

## 15 项高难度功能与首版边界

| 编号 | 功能 | 技术难点与建议 |
|---|---|---|
| 01 | PDF 转 Word | 分栏、表格、字体重建。先导出可编辑正文 |
| 03 | PDF 转 PPT | 难恢复独立对象。可选整页图像并说明无法逐元素编辑 |
| 07 | Word 转 PDF | 字体、页眉和分页会变化。先验证指定模板 |
| 08 | Excel 转 PDF | 需处理打印区域、缩放和公式结果。先支持选区 |
| 09 | PPT 转 PDF | 母版、字体与图形渲染。先验证静态页 |
| 23 | PDF 提取全部图片 | 要解析嵌套资源、遮罩与滤镜。页面截图不能替代原图 |
| 39 | 去除手写笔迹 | 避免误删印刷体，保留原件并允许前后对照 |
| 43 | 图片转 Word | OCR 后仍需重建段落和表格。先支持简单单栏 |
| 46 | 手写识别 | 中文连笔误识别。按语言和字迹分别测试 |
| 47 | 公式转 LaTeX | 分数、上下标、矩阵需结构识别和公式回显校对 |
| 51 | Word 编辑 | 往返保存可能损坏样式。先支持只读和新建 |
| 57 | Excel 公式 | 需依赖图、重算及函数兼容。首版标明缓存值 |
| 64 | PPT 阅读与导出 | 复杂母版可能失真。限制已验证的格式与效果 |
| 73 | 永久涂销 | 验证历史对象、文字、图片不可恢复后再发布 |
| 74 | 元数据清理 | 分格式检查作者、批注、历史和嵌入附件，列明清理范围 |

## 推荐技术架构

| 模块 | 首选组件 | 集成要点 |
|---|---|---|
| 界面 | SwiftUI + Liquid Glass | 旧系统回退到标准原生控件 |
| PDF | PDFKit + Core Graphics | 页面操作与绘制，按需用 pdf-lib 填表 |
| OCR | Vision + VisionKit | 扫描、文字、表格识别，旧系统保留手动校对 |
| 图像 | Core Image + OpenCV | 原生滤镜优先，按需加入专用算法 |
| Excel | ExcelWorkbook + ExcelJS | 简单导出复用现有代码，复杂读写走本地 JS |
| Word | docx + Mammoth.js | 生成文档、提取内容，分别验证 |
| PPT | PptxGenJS | 新建演示文稿 |
| 手写签名 | PencilKit | 透明笔迹图层与 PDF 定位 |
| 文件压缩 | ZIPFoundation | 7Z 另评估 libarchive |
| 全文检索 | GRDB.swift + SQLite FTS5 | 本机索引，文件删除时同步清除 |
| 文档对比 | jsdiff + OpenCV | 文字与页面图像分别比较 |
| 思维导图 | SimpleMindMap / Markmap | 分别用于编辑与展示 |
| 语音转写 | whisper.cpp | 本地模型与音频预处理 |
| 本地 AI | llama.cpp | 限制上下文长度，长文分段 |
| 文件管理 | FileManager | 沙盒副本、用户授权、导出与临时文件清理 |
| 隐私保护 | LocalAuthentication + Keychain | 配合文件保护，覆盖缩略图与缓存 |

### 离线验收

1. 在未缓存资源的设备上断网启动，分别验证内置资源和本机导入模型两条路径。
2. 禁止 WebView 请求远程脚本、字体和 CDN，检查文档在无网状态能打开、处理、保存和重新打开。
3. 用大文件、中文扫描件、复杂公式和低存储空间测试，记录耗时、峰值内存、导出大小和失败提示。
4. 用独立阅读器复核文字层、表格、排版和敏感信息。涂销失败时禁止输出带有“已永久删除”标记的文件。

参考苹果文档：[文档结构识别](https://developer.apple.com/videos/play/wwdc2025/272/) · [文档相机](https://developer.apple.com/documentation/visionkit/vndocumentcameraviewcontroller) · [PDFKit](https://developer.apple.com/documentation/pdfkit) · [本地翻译](https://developer.apple.com/documentation/translation/translationsession)

## 一、PDF 格式转换（15 项）

### 01 ⭐ PDF 转 Word，保留排版

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 02 ⭐ PDF 转 Excel

**组**　Vision 识别行列，ExcelJS 写 XLSX。先复用 iToolbox 的 TableReader 和 ExcelWorkbook，复杂合并单元格需人工校对。

### 03 PDF 转 PPT

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 04 PDF 转 JPG/PNG

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 05 PDF 转 TXT

**原**　PDFKit 提取文字层，扫描件走 OCR。阅读顺序需校验。

### 06 PDF 转 Markdown

**组**　PDFKit + Vision，分别重建标题列表或写入定位文字层。原项目已有可搜索 PDF。

### 07 Word 转 PDF

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 08 Excel 转 PDF

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 09 PPT 转 PDF

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 10 多图片合成 PDF

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 11 网页转 PDF

**原**　WKWebView.createPDF 处理本地 HTML。远程网页首次加载依赖网络。

### 12 Markdown 转 PDF

**组**　Ink 把 Markdown 转成本地 HTML，再用 WebKit 或原生排版导出。TXT 直接排版即可。

### 13 TXT 转 PDF

**组**　Ink 把 Markdown 转成本地 HTML，再用 WebKit 或原生排版导出。TXT 直接排版即可。

### 14 PDF 转长图

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 15 ⭐ 扫描版 PDF 转可搜索 PDF

**组**　PDFKit + Vision，分别重建标题列表或写入定位文字层。原项目已有可搜索 PDF。


## 二、PDF 编辑与处理（20 项）

### 16 PDF 合并

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 17 PDF 拆分

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 18 ⭐ 指定大小压缩，如压至 2 MB

**组**　自行按页重采样，迭代质量并检查大小。明确无法满足上限的情况，保护文字层。

### 19 页面删除、旋转、排序

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 20 PDF 插入空白页

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 21 PDF 提取指定页面

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 22 PDF 页面裁剪

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 23 PDF 提取全部图片

**难**　原始嵌入图片需要解析 PDF 对象、遮罩和滤镜。整页截图不等价。

### 24 PDF 提取全部文字

**原**　PDFKit 提取文字层，扫描件走 OCR。阅读顺序需校验。

### 25 PDF 添加页码

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 26 PDF 添加页眉页脚

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 27 PDF 添加水印

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 28 PDF 加密及密码管理

**原**　PDFKit 写入密码选项和 PDFOutline。密码存 Keychain，可见目录页需自己绘制。

### 29 PDF 添加书签和目录

**原**　PDFKit 写入密码选项和 PDFOutline。密码存 Keychain，可见目录页需自己绘制。

### 30 ⭐ PDF 两页合一、多页合一

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 31 PDF 统一页面尺寸

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 32 PDF 黑白化

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 33 PDF 奇偶页分离

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 34 ⭐ PDF 批量处理

**组**　自己实现任务队列、取消、失败重试和步骤组合。批处理复用各工具。

### 35 ⭐ PDF 两个版本差异对比

**组**　jsdiff 对比提取的文字或单元格，OpenCV 可辅助图像对齐。保留修改痕迹和复杂版式另做。


## 三、扫描与 OCR 识别（15 项）

### 36 ⭐ 文档自动扫描

**原**　VisionKit 扫描及边缘校正，Core Image 负责滤镜。

### 37 自动识别边缘并矫正

**原**　VisionKit 扫描及边缘校正，Core Image 负责滤镜。

### 38 去阴影、去灰底

**组**　OpenCV 做亮度校正、阈值分割和透明蒙版，需处理阴影和浅色笔迹。

### 39 ⭐ 去除手写笔迹，恢复空白试卷

**难**　需要专用笔迹分离或公式识别模型。普通 OCR 无法完成，未核实到直接满足要求的项目。

### 40 黑白、增强、原色扫描

**原**　VisionKit 扫描及边缘校正，Core Image 负责滤镜。

### 41 ⭐ 身份证正反面自动排版

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 42 银行卡、证件识别

**组**　Vision OCR + 字段规则与校验 + 可编辑确认。发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险。

### 43 ⭐ 图片转可编辑 Word

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 44 ⭐ 图片表格转 Excel

**组**　Vision 识别行列，ExcelJS 写 XLSX。先复用 iToolbox 的 TableReader 和 ExcelWorkbook，复杂合并单元格需人工校对。

### 45 多图片批量识别文字

**原**　Vision 批量识字，长截图分块后去重。

### 46 手写文字识别

**难**　可先用样本验证系统 OCR 对目标语种的手写识别效果，不能承诺通用准确率。

### 47 数学公式识别转 LaTeX

**难**　需要专用笔迹分离或公式识别模型。普通 OCR 无法完成，未核实到直接满足要求的项目。

### 48 二维码及条形码识别

**直**　ZXing-C++ 提供 iOS 封装，支持条码与二维码。也可直接用 Vision。

### 49 长截图文字提取

**原**　Vision 批量识字，长截图分块后去重。

### 50 ⭐ 发票识别及自动汇总

**组**　Vision OCR + 字段规则与校验 + 可编辑确认。发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险。


## 四、Word、Excel、PPT 办公（15 项）

### 51 Word 文档阅读与编辑

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 52 Word 提取全部图片

**组**　ZIPFoundation 解包 DOCX、PPTX，按关系文件取图片与文字。旧版 DOC、PPT 不适用。

### 53 Word 批量查找替换

**组**　Mammoth 提取文字后统计。保留格式替换需处理跨 XML 节点的文字。

### 54 Word 字数统计

**组**　Mammoth 提取文字后统计。保留格式替换需处理跨 XML 节点的文字。

### 55 ⭐ Word 文档差异对比

**组**　jsdiff 对比提取的文字或单元格，OpenCV 可辅助图像对齐。保留修改痕迹和复杂版式另做。

### 56 Excel 表格阅读与编辑

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 57 Excel 公式计算

**难**　ExcelJS 可写公式但不负责求值。公式引擎需另选并核对商用许可。

### 58 Excel 筛选与排序

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 59 ⭐ Excel 多表合并

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 60 Excel 按列拆分文件

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 61 ⭐ 两份 Excel 数据差异对比

**组**　jsdiff 对比提取的文字或单元格，OpenCV 可辅助图像对齐。保留修改痕迹和复杂版式另做。

### 62 Excel 重复数据清理

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 63 CSV 与 Excel 互转

**组**　ExcelJS 读写 XLSX，Papa Parse 处理 CSV。合并、分组、去重、排序及触摸编辑界面自行实现。

### 64 PPT 阅读与图片导出

**难**　没有核实到能直接保真往返的高星 iOS 库。docx、PptxGenJS 能生成新文件，Mammoth 仅适合提取 DOCX 语义内容，不能保证分页、字体和图形。

### 65 PPT 提取全部图片及文字

**组**　ZIPFoundation 解包 DOCX、PPTX，按关系文件取图片与文字。旧版 DOC、PPT 不适用。


## 五、签名与隐私保护（10 项）

### 66 ⭐ 手写电子签名

**组**　signature_pad 或 PencilKit 采集笔迹，再由 PDFKit 放置及保存。手写图像不含证书数字签名。

### 67 ⭐ 拍照提取本人签名并透明化

**组**　OpenCV 做亮度校正、阈值分割和透明蒙版，需处理阴影和浅色笔迹。

### 68 保存常用签名

**组**　signature_pad 或 PencilKit 采集笔迹，再由 PDFKit 放置及保存。手写图像不含证书数字签名。

### 69 PDF 填写表单

**直**　pdf-lib 填写常见 AcroForm 字段，需桥接，中文需嵌入字体。加密文件与 XFA 不在此方案内。

### 70 ⭐ 身份证添加用途水印

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 71 ⭐ 自动识别身份证号并打码

**组**　Vision OCR + 字段规则与校验 + 可编辑确认。发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险。

### 72 手机号、银行卡号自动脱敏

**组**　Vision OCR + 字段规则与校验 + 可编辑确认。发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险。

### 73 ⭐ PDF 敏感内容永久涂销

**难**　永久涂销必须验证底层文字、图片和旧版本对象不可恢复。清理元数据需分文件格式验证。画黑框不够。

### 74 清除文档作者及元数据

**难**　永久涂销必须验证底层文字、图片和旧版本对象不可恢复。清理元数据需分文件格式验证。画黑框不够。

### 75 Face ID 私密文件夹

**原**　LocalAuthentication + 文件保护 + Keychain。需要同时处理缓存、缩略图和导出副本。


## 六、AI 文档处理（10 项）

### 76 ⭐ 长文档自动总结

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。

### 77 ⭐ 针对 PDF 内容进行问答

**组**　PDFKit + GRDB 全文索引 + llama.cpp，自己做分段、检索及页码引用。

### 78 ⭐ PDF 中英文双语对照翻译

**组**　系统 Translation + 已安装语言包，提取文字与双栏重排需自行实现。原版面回填难度高。

### 79 文档自动生成思维导图

**组**　本地模型输出结构化 Markdown，markmap 离线渲染。所有脚本及字体随包提供。

### 80 文档自动生成大纲

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。

### 81 合同关键条款提取

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。

### 82 会议录音转文字

**直**　whisper.cpp 有 iOS XCFramework，需本地模型和音频预处理。可复用 iToolbox 已有转写组件。

### 83 ⭐ 自动生成会议纪要

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。

### 84 文档错别字及语病检查

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。

### 85 多份文档内容汇总

**组**　llama.cpp + 本地模型，分段汇总与校对。会议纪要前置转写，合同字段应保留原文位置。


## 七、文件管理与效率工具（15 项）

### 86 文件批量重命名

**原**　FileManager 批量改名，CryptoKit 比对文件摘要。处理重名和用户授予的文件访问范围。

### 87 ⭐ 文件全文搜索

**直**　GRDB.swift 提供 SQLite FTS5，需自己抽取文本并验证中文分词。

### 88 重复文件检测

**原**　FileManager 批量改名，CryptoKit 比对文件摘要。处理重名和用户授予的文件访问范围。

### 89 ZIP、7Z 等压缩与解压

**直**　ZIPFoundation 直接处理 ZIP。7Z 需另行编译 libarchive、配置编解码器并验证格式兼容性。

### 90 文件夹整体生成 PDF

**原**　PDFKit 与 Core Graphics 拆合、渲染、绘制。长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作。

### 91 Wi-Fi 无线 U 盘

**例**　本机启动 HTTP 服务，无需云后端，但必须有局域网。优先复用 iToolbox 无线 U 盘。

### 92 iCloud 文件同步

**例**　iCloud 跨设备同步需要苹果云服务，严格离线版只能保留本地文件管理。

### 93 文件标签与收藏

**组**　GRDB.swift 持久化标签、收藏、历史及文件书签，页面自行实现。

### 94 最近打开与处理历史

**组**　GRDB.swift 持久化标签、收藏、历史及文件书签，页面自行实现。

### 95 ⭐ 自定义批处理工作流

**组**　自己实现任务队列、取消、失败重试和步骤组合。批处理复用各工具。

### 96 系统分享菜单直接处理

**原**　Share Extension、App Intents、UIPasteboard、UIPrintInteractionController。实际打印需要可用打印机。

### 97 快捷指令集成

**原**　Share Extension、App Intents、UIPasteboard、UIPrintInteractionController。实际打印需要可用打印机。

### 98 ⭐ 剪贴板内容生成文档

**原**　Share Extension、App Intents、UIPasteboard、UIPrintInteractionController。实际打印需要可用打印机。

### 99 文件格式及编码检测

**组**　UTType 判断声明类型，结合文件头和文本解码试探。遇到歧义允许手动选编码。

### 100 文档打印预览与排版

**原**　Share Extension、App Intents、UIPasteboard、UIPrintInteractionController。实际打印需要可用打印机。