# iToolbox 功能取舍

以单台 iPhone 能否完成常用任务为准。优先解决系统转写中断、扫描件无法搜索、视频字幕难导出和拍完照片要换底色这四件事。无需账号，不上传文档、照片和录音。下载公开媒体、云盘原件和可选模型时需要网络。

## 本轮采用

| 任务 | 入口 | 实现与限制 |
|---|---|---|
| 转写中断时继续 | 文件 → 笔记与转写 → 音视频或链接 → Whisper | 直接使用 [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990)。系统和 Whisper 可单独选用，自动模式优先已安装的系统语音包。只需重试未完成时段，保留已经完成的内容。长视频请在前台处理 |
| 原始时间轴导出 | 笔记与转写 → 字幕 SRT → 导出 SRT | 支持 SRT、WebVTT、公开字幕与语音转写。保留原有起止时间和多行字幕。缺少结束时间时，默认取下个时间点或三秒内的较早者。不会把摘要混入字幕。转写生成的时间戳和人名需要校对 |
| 扫描件加文字层 | 文件 → PDF 工具 → 更多 → 可搜索 PDF | 参考 [Stirling-PDF](https://github.com/Stirling-Tools/Stirling-PDF) 的处理流程。已有文字的页面直接保留。扫描页使用 [PDFKit](https://developer.apple.com/documentation/pdfkit/pdfdocumentwriteoption/savetextfromocroption) 和 Vision，必要时将识别文字按位置写成不可见文字层。重新打开文件检查搜索结果。混合图文、复杂表格、手写和低对比度页面需人工复核 |
| 批量抠图换底 | 工具 → 媒体转换 → 主体抠图 | 用 [Apple Vision 前景识别](https://developer.apple.com/documentation/vision/vngenerateforegroundinstancemaskrequest) 生成透明、白、蓝、红底 PNG。保留原图，逐图反馈。输出最长边 4096 像素，最多 1200 万像素。不会自动校验官方证件照规格 |

用[离线样本包](ImportCheck.zip)里的 08、09 可检查深浅背景、灰度和彩色照片。两张样片来自 scikit-image 0.25.2，均为 CC0。相机由 [Lav Varshney](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L339-L358) 拍摄，咖啡杯由 [Rachel Michetti](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L912-L926) 拍摄，鸣谢 Pikolo Espresso Bar。样片不随应用分发。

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
| [Filee](https://github.com/KnifeLemon/Filee/blob/4d070840fceffdd39fcbe91721d9784eec937e55/src/Filee.Engines/Pdf/PdfDocumentReader.Tables.cs) | 用矢量框线和文字坐标推断表格结构 | MIT 的 .NET 桌面项目。可先研究有明确框线和文字层的表格导出。跨页重复表头、合并单元格和数字日期都需可复核。整页截图放进 Word 或 PPT 无法满足可编辑需求 |
| [BentoPDF](https://github.com/alam00000/bentopdf) | 对比两版 PDF 的内容 | 对于原生文字先比较段落和页码。扫描件需额外对齐页面，避免将轻微偏移或 OCR 差异当成修改 |
| [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) 和 [Tesseract](https://github.com/tesseract-ocr/tesseract) | 版面识别与额外语言 | 先用系统 OCR 完成可搜索文件。引入另一套模型前需实测中文表格、倾斜页面及内存占用 |
| [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) 和 [ncnn](https://github.com/Tencent/ncnn) | 在手机分块增强照片 | 可能补出与原件不同的纹理。应验证大图拼接边缘、发热和细小文字准确性，避免宣称「无损还原」 |
| [MediaPipe](https://github.com/google-ai-edge/mediapipe)、[rembg](https://github.com/danielgatis/rembg)、[HivisionIDPhotos](https://github.com/Zeyi-Lin/HivisionIDPhotos) | 人像分割、换底、证件照比例 | 目前采用系统前景识别。证件照还需按具体证件校对尺寸、头部占比和打印规格。头发单独染色需要更细的分割模型 |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/master/swift-api-examples) | 分辨讲话人、降噪、目标人声提取 | 给不同说话人标号和单独提取某人的音轨需要不同模型。提取特定人声还需经授权的参考语音与串音测试 |
| 视频内嵌字幕 | 把已校对的 SRT 写入画面 | 先开放可复用的字幕文件。烧录前需要验证旋转、竖屏、HDR、字体、音画同步和重新编码后的清晰度 |

## 电量显示为什么可能有差异

[Apple 的 powerd 实现](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/pmconfigd/BatteryTimeRemaining.m#L5087-L5104)在启用低精度模式时会将电量四舍五入至 5 的倍数，再限制在 1 到 100 之间。[MiniWatts 的 iOS 27 样本](https://github.com/ResistanceTo/MiniWatts/blob/f39623f3bc4c7dc6ea436c2392499ee51a4d657e/CLAUDE.md#L240-L244)也观察到了这种现象。例如，68% 可能报告成约 70%。

应用只读取本机电池。电源服务、注册表和设备接口返回的精度不一致时，尽量选取同一档内更细的有效读数。处在可能经过取整的档位时保守地标「约」。点充电卡片右上角查看来源。记录同一时刻返回相同电量的接口，只有起止读数存在共同来源时才计算增量，防止换来源导致虚假的掉电提示。拔线时功率立即清空。若设备接口暂时只报同档近似值，会沿用两秒内的较细电量，等下一次刷新。系统只提供粗略值时，准确电量仍以状态栏为准。
