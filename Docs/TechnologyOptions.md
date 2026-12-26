# iToolbox 功能取舍

以单台 iPhone 能否完成常用任务为准。现已支持图片批量识字、表格提取、视频画面识字、双语字幕和下载后继续处理。无需账号，不上传文档、照片和录音。下载公开媒体、云盘原件、翻译语言包和可选模型时需要网络。

## 项目与代码对照

应用直接使用 **Three.js、occt-import-js、Open CASCADE Technology、whisper.cpp 和 ggml**。充电模块改写了 MiniWatts 的部分代码。Excel 和思维导图分别参考 ExcelJS、SimpleMindMap 的功能，采用 Swift 实现。系统语音包与 Whisper 模型可分别使用，Whisper 权重按需下载。

| 用户关心的功能 | 已接入的实现 | 对应代码 |
|---|---|---|
| 公开媒体下载 | 将 parse-video 的快手、好看视频和央视网，以及 yt-dlp 的 Pinterest、Bluesky 和 Streamable 公开解析逻辑移植到 Swift。文件格式识别采用 file-type 的部分判断。无需额外登录或自建下载服务 | [逐站能力、样本和许可](Downloads.md) · [解析入口](../Core/MediaResolver.swift) |
| 3D 文件 | Three.js 负责三维视图，Open CASCADE Technology 通过 occt-import-js 把 STEP、IGES 转为网格。单独读取 STEP 线框几何和透明度，提供自由旋转、光线与零件显隐 | [图层](../App/Professional/CADLayers.swift) · [视图](../scripts/cad/viewer.js) · [独立曲线](../scripts/cad/stepCurves.js) · [许可证和源码](CAD.md) |
| Zemax 和 CODE V | 本机读取静态处方，区分原始半口径、通光半径和机械外缘。SwiftUI Canvas 绘制共轴截面，点图定位面表或反向选中。特殊口径或坐标变换等有明确限制 | [读取器](../Core/OpticsDocument.swift) · [截面几何](../Core/LensSection.swift) · [绘图](../App/Professional/LensSectionDrawing.swift) · [面表](../App/Professional/LensDataView.swift) |
| 光线追迹 | 参考 Optiland 与 RayOptics 核对文件语义。独立 Swift 代码计算曲面交点和折射。内置 refractiveindex.info 六家厂商 1,609 项 CC0 色散数据，支持共轴透射镜头的主波长子午光线 | [追迹](../Core/LensTrace.swift) · [折射](../Core/LensRefraction.swift) · [离线目录](../Core/OpticalGlass.swift) · [参考与限制](Optics.md) |
| Excel | 原生生成 Office Open XML 工作簿，多表分别保存，可保留数字与文本编号 | [工作簿](../Core/ExcelWorkbook.swift) |
| 思维导图 | 本地生成层级，SwiftUI 绘制，导出 OPML 和单页 PNG | [结构](../Core/NoteMindMap.swift) · [交互](../App/Notes/NoteMindMapPanel.swift) |
| 硬字幕识别 | 参考 [video-subtitle-extractor](https://github.com/YaoFANGUK/video-subtitle-extractor) 的使用场景。用 AVFoundation 提取视频帧，Vision 识字，不运行 Python | [取帧与识别](../Core/ScreenCaptionReader.swift) · [字幕合并](../Core/ScreenCaptions.swift) |
| 双语字幕 | [Apple Translation](https://developer.apple.com/documentation/translation/translationsession) 系统语言包，逐批翻译，保留起止时间 | [翻译面板](../App/Notes/BilingualSubtitlePanel.swift) · [批次](../Core/BilingualSubtitles.swift) |
| 批量识字及表格 | [Apple Vision](https://developer.apple.com/videos/play/wwdc2025/272/) 本机文档识别。旧系统按文字位置估计行列。未集成桌面后端 | [图片](../Core/ImageTextBatch.swift) · [表格识别](../App/PDF/TableReader.swift) · [CSV](../Core/ExtractedTable.swift) |
| 下载后继续处理 | 保留同一批本机原件，按所选文件类型继续转换、转写或传输 | [操作](../Core/DownloadAction.swift) · [入口](../App/Downloads/DownloadDestination.swift) |
| 供电读数、充电头握手 | 裁剪并改写 [MiniWatts](https://github.com/ResistanceTo/MiniWatts) 的电源和传感器读取。按系统提供的字段显示，不推测厂商和型号 | [读取](../App/Power/PowerReader.swift) · [握手信息](../Core/AdapterHandshake.swift) · [归属与改动](../Resources/Legal/NOTICE.txt) |
| 离线语音识别 | 静态编译 whisper.cpp 和 ggml，按需安装 Whisper Small 多语种模型 | [版本和编译选项](../scripts/build-whisper.sh) · [C++ 接口](../Native/ITBWhisper.cpp) · [读取音轨](../Core/SpeechAssetReader.swift) · [Swift 调用](../App/Notes/WhisperEngine.swift) |
| 视频转时间轴笔记、导出 SRT | 参考 [BiliNote](https://github.com/JefferyHcool/BiliNote) 的时间轴，使用本机引擎取得片段，Swift 编排字幕。尚不支持把字幕压入画面 | [时间轴](../Core/TimelineNotes.swift) · [SRT 导出](../Core/SRTExport.swift) |
| PDF 扫描件转搜索版 | Apple PDFKit、Vision、Core Text。借鉴 BentoPDF 和 Stirling-PDF 的页面操作与导出流程 | [页面识别](../Core/PDFPageText.swift) · [透明文字层](../Core/PDFSearch.swift) |
| 文档转 Markdown 或 TXT | 参考 [MarkItDown](https://github.com/microsoft/markitdown) 的文件分类，Swift 本机转换。支持读取 DOCX 正文，暂不导出 DOCX 或 PPTX | [文档转换](../Core/DocumentMarkdown.swift) · [离线摘录](../Core/NoteHighlights.swift) |
| 主体抠图、换背景 | Apple Vision 前景分割和 Core Image 合成。支持批量导出 PNG，暂不自动裁成证件照 | [前景与背景](../Core/SubjectCutout.swift) |
| 普通视频、实况照片及 X 动图转 GIF | 系统 AVFoundation 和 Image I/O，本机编码并检查输出 | [选段计划](../Core/VideoGIF.swift) · [编解码](../App/Media/MediaVideo.swift) · [播放](../App/Media/GIFPlayback.swift) |

## 本轮采用

选好本机文件且转写模型或系统语音包已就绪时，下列操作都可离线完成。[许可和改动](../Resources/Legal/NOTICE.txt)随应用一同提供。

| 任务 | 入口 | 实现与限制 |
|---|---|---|
| 视频选段转 GIF | 工具 → 媒体转换 → 视频转 GIF | 由 AVFoundation 按视频轨定位，Image I/O 编码无声循环 GIF。选段最长 12 秒，6、10 或 15 帧每秒。保留旋转方向，按单帧长边 720 像素、全部帧约 1600 万像素的上限自适应缩小。导出后核对帧数、帧间隔和循环标志，再显示可暂停的预览。可用 [4 秒竖屏测试视频](Orbit.mov) 试用 |
| 转写中断时继续 | 文件 → 笔记与转写 → 音视频或链接 → Whisper | 直接使用 [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990)。系统和 Whisper 可单独选用，自动模式优先已安装的系统语音包。选用 Whisper 时直接读取音轨。视频和长录音按最长 45 秒分段，先合并左右声道，再检查解码时长。直接读取失败时尝试提取该段音频。只需重试未完成时段，保留已经完成的内容。长视频请在前台处理 |
| 原始时间轴导出 | 笔记与转写 → 字幕 SRT → 导出 SRT | 支持 SRT、WebVTT、公开字幕与语音转写。保留原有起止时间和多行字幕。缺少结束时间时，默认取下个时间点或三秒内的较早者。不会把摘要混入字幕。转写生成的时间戳和人名需要校对 |
| 扫描件加文字层 | 文件 → PDF 工具 → 更多 → 可搜索 PDF | 参考 [Stirling-PDF](https://github.com/Stirling-Tools/Stirling-PDF) 的处理流程。已有文字的页面直接保留。扫描页用 Vision 识别，用 Core Text 在原图上写入不可见文字层。用 [PDFKit](https://developer.apple.com/documentation/pdfkit/pdfdocumentwriteoption/savetextfromocroption) 重开副本，检查各行识别结果和重复行次数，并按页搜索开头和结尾的词。校验针对已识别文字，系统漏识或误识的内容仍需人工核对。混合图文、复杂表格、手写和低对比度页面需人工复核 |
| 批量抠图换底 | 工具 → 媒体转换 → 主体抠图 | 用 [Apple Vision 前景识别](https://developer.apple.com/documentation/vision/vngenerateforegroundinstancemaskrequest) 生成透明、白、蓝、红底 PNG。保留原图，逐图反馈。输出最长边 4096 像素，最多 1200 万像素。不会自动校验官方证件照规格 |

用[离线样本包](ImportCheck.zip)里的 08、09 可检查深浅背景、灰度和彩色照片。在 [Mac 的 Vision 测试](https://github.com/2718056795-tech/iToolbox/actions/runs/51362795172/job/158687233231)中，相机和咖啡杯样片分别生成了 176,355 和 124,422 个透明像素，两张图都保留了不透明的主体像素。这个检查能发现全透明或原图未处理的情况，边缘质量还需目视检查。两张样片来自 scikit-image 0.25.2，均为 CC0。相机由 [Lav Varshney](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L339-L358) 拍摄，咖啡杯由 [Rachel Michetti](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L912-L926) 拍摄，鸣谢 Pikolo Espresso Bar。样片不随应用分发。

### 为什么选择可选的 Small 模型

同一台 Linux 构建机、3 个 CPU 线程，使用 [whisper.cpp 的命令行工具](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990/examples/cli)、默认搜索参数和多语种 Q5_1 模型。输入为约 5.6 秒的[公开普通话样音](https://huggingface.co/FunAudioLLM/SenseVoiceSmall/blob/a55fe714873a85f65ef41d6d89072995b95d13b0/example/zh.mp3)及仓库中的 4 秒合成英语录音，均解码为 16 kHz 单声道。

| 模型 | 下载大小 | 普通话样本用时 | 进程峰值内存 | 普通话时间信息 |
|---|---:|---:|---:|---|
| Tiny | 32.2 MB | 0.85 秒 | 128 MiB | 将「九点」听成「酒店」 |
| Base | 59.7 MB | 1.17 秒 | 194 MiB | 下午的时间表达出错 |
| Small | 190.1 MB | 4.53 秒 | 462 MiB | 正确写出「早上九点至下午五点」 |

三款都识别出了英语样本的主要内容。这是少量样本的取舍依据，不能用来推算 iPhone 上的速度、内存或整体准确率。应用桥接采用贪心解码和本机 CPU，额外验证了普通话、英语与静音输入。可先试系统语音包，遇到缺包或中断再装 Small。目前开放普通话、英语和日语，粤语使用系统引擎。

[下载固定的 Small 多语种权重](https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin)后，可通过「从文件夹导入」选择。模型共 190,085,487 字节，SHA-256 为 `ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb`。应用校验文件后再安装。模型不放进 IPA，可在同一面板删除。模型采用 [OpenAI Whisper 的 MIT 许可](https://github.com/openai/whisper/blob/main/LICENSE)。模型与引擎的致谢和许可随包提供。

## 后续项目怎么取舍

| 候选项目 | 适合借鉴的部分 | 暂缓的理由和下一步验证 |
|---|---|---|
| [Stirling-PDF](https://github.com/Stirling-Tools/Stirling-PDF/blob/504c5dcb0b158356baaacbe57f36be1817730341/LICENSE) | 批处理、选页、OCR、导出后检查 | Java 服务及部分外部工具不适合直接嵌入本机应用。主许可证对多个目录列出例外。继续用系统框架实现常用操作 |
| [Filee](https://github.com/KnifeLemon/Filee/blob/4d070840fceffdd39fcbe91721d9784eec937e55/src/Filee.Engines/Pdf/PdfDocumentReader.Tables.cs) | 用矢量框线和文字坐标推断表格结构 | MIT 的 .NET 桌面项目。已用系统视觉框架实现表格转 XLSX 和 CSV。跨页重复表头、合并单元格和数字日期都需可复核。整页截图放进 Word 或 PPT 无法满足可编辑需求 |
| [BentoPDF](https://github.com/alam00000/bentopdf) | 对比两版 PDF 的内容 | 对于原生文字先比较段落和页码。扫描件需额外对齐页面，避免将轻微偏移或 OCR 差异当成修改 |
| [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) 和 [Tesseract](https://github.com/tesseract-ocr/tesseract) | 版面识别与额外语言 | 先用系统 OCR 完成可搜索文件。引入另一套模型前需实测中文表格、倾斜页面及内存占用 |
| [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) 和 [ncnn](https://github.com/Tencent/ncnn) | 在手机分块增强照片 | 可能补出与原件不同的纹理。应验证大图拼接边缘、发热和细小文字准确性，避免宣称「无损还原」 |
| [MediaPipe](https://github.com/google-ai-edge/mediapipe)、[rembg](https://github.com/danielgatis/rembg)、[HivisionIDPhotos](https://github.com/Zeyi-Lin/HivisionIDPhotos) | 人像分割、换底、证件照比例 | 目前采用系统前景识别。证件照还需按具体证件校对尺寸、头部占比和打印规格。头发单独染色需要更细的分割模型 |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/master/swift-api-examples) | 分辨讲话人、降噪、目标人声提取 | 给不同说话人标号和单独提取某人的音轨需要不同模型。提取特定人声还需经授权的参考语音与串音测试 |
| 视频内嵌字幕 | 把已校对的 SRT 写入画面 | 先开放可复用的字幕文件。烧录前需要验证旋转、竖屏、HDR、字体、音画同步和重新编码后的清晰度 |

## 为什么移除电量显示

[Apple 的 powerd 实现](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/pmconfigd/BatteryTimeRemaining.m#L5087-L5104)在启用低精度模式时会将电量四舍五入至 5 的倍数，再限制在 1 到 100 之间。[MiniWatts 的 iOS 27 样本](https://github.com/ResistanceTo/MiniWatts/blob/f39623f3bc4c7dc6ea436c2392499ee51a4d657e/CLAUDE.md#L240-L244)也观察到了这种现象。例如，68% 可能报告成约 70%。

从 0.3.9 起，功率卡、记录对比、分享报告和独立版系统显示都不再展示电量。剩余电量请看系统状态栏。已移除百分比查询及由此推算的增幅和掉电提示。旧记录在本机保留原始归档，读取时隐藏相关字段和事件。拔线时仍立即清除输入功率。
