# iToolbox 开发参考与来源清单

**0.3.23（40）** · [打包代码 8dd3852](https://github.com/2718056795-tech/iToolbox/tree/8dd3852c11daf760e8619b6682c06488e0bef3b4) · [开发和安装指南](../README.md) · [测试与限制](../FEATURES.md)

本清单记录第 40 版的设计参考。第 61/62 版完整的 125 个 GitHub 项目来源总目见[GitHub 项目来源与参考总目](GitHubReferences.md)，现行配色与分类规范见[界面规范](Design.md#颜色和材质)。

## 开发和验收范围

请按 iToolbox 0.3.23（40）开发一款原生 iPhone 工具箱，支持 iOS 17 及以上，保留「充电、文件、工具」三栏和各页滚动位置。用 SwiftUI、系统字体、SF Symbols 和薄荷绿强调色。文档、照片、音视频处理以本机为主，下载和模型安装再联网。只显示设备能实际读取的数据。按模块交付源码、许可、未签名兼容 IPA 和可核对的测试结果。

验收时从另一款应用的文件夹选入 TXT、DOCX、PDF，确认编辑器正文。Zemax 模式只接受 ZMX，CODE V 只接受 SEQ。用真实设备核对充电握手、后台恢复、文件权限和无线传输。链接下载应区分原图、预览、音轨和视频轨。充电器名称、连接方式、协商档位与上限直接显示，序列号仅在展开后显示。光学工具保留 Lens Data 与带限光检查的二维截面。3D 工具支持任意方向拖动和分别隐藏光线、零件、辅助曲线。

下表收录 63 个外部 GitHub 仓库地址（含项目旧址），以及设计文章、网站、框架文档和工程入口。以提交记录、源码、许可证及设计资料为范围，未将未留记录的浏览经历算入。标注「补充文档」的是为交接新增的官方链接。

## 开发交接与版本基线

交接前先核对版本、界面和许可。清单按 0.3.23（40）整理，对应应用代码 8dd3852。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|原始工程|[iToolbox · dev](https://github.com/2718056795-tech/iToolbox/tree/dev)|持续开发分支，可能比本清单更新。工程用 Swift 和 SwiftUI 编写，最低支持 iOS 17。|[`App/iToolboxApp.swift`](../App/iToolboxApp.swift)|
|版本快照|[0.3.23 源码](https://github.com/2718056795-tech/iToolbox/tree/8dd3852c11daf760e8619b6682c06488e0bef3b4)|以此版本为准。三个底栏分别是充电、文件、工具。硬件与充电合并，没有总览、网速页或电量百分比。|[`README.md`](../README.md)|
|界面规范|[布局与操作](../Docs/Design.md)|系统字体、SF Symbols、薄荷绿主色、浅雾背景。由内容决定布局，支持深浅色、大字和减弱动态效果。|[`App/UI/ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift)|
|界面实图|[模拟器截图](../Docs/Screens)|先看 Charge、FileTools、Tools，再看 Gallery、Optics 和 NotesTextResult，核对操作层级。|[`App/UI/ToolsView.swift`](../App/UI/ToolsView.swift)|
|功能取舍|[技术选型记录](../Docs/TechnologyOptions.md)|对照每个模块的实际实现、适用范围和未采用的候选方案，避免把评估项目列为安装依赖。|[`FEATURES.md`](../FEATURES.md)|
|操作说明|[手机使用指南](../Docs/Guide.pdf)|查看图文示例。版本差异以本次固定源码、README 与功能记录为准。|[`README.md`](../README.md)|
|构建入口|[iOS 构建脚本](../scripts/build.sh)|Xcode 26.3、iOS 26.2 SDK、Swift 5 语言模式。compatible 无扩展，standalone 含小组件，均需签名或兼容容器。|[`project.yml`](../project.yml)|
|验收记录|[功能与已知限制](../FEATURES.md)|分开检查模拟器、真机和容器。私有传感器、蓝牙、NFC、语音包、后台暂停需要单独验证。|[`.github/workflows/dev-ui.yml`](../.github/workflows/dev-ui.yml)|
|开源条款|[主工程许可证](../LICENSE)|主工程为 Apache-2.0。复用时保留适用许可和致谢，注明改动，逐项遵守第三方许可。|[`Resources/Legal/NOTICE.txt`](../Resources/Legal/NOTICE.txt)|
|分发核对|[CAD 重建与替换](../Docs/CAD.md)|含对应的源码版本、构建方式和替换步骤。分发 LGPL 组件前应核对这些义务。|[`scripts/build-cad.sh`](../scripts/build-cad.sh)|

## 实际采用的代码与模型

充电模块改写了上游代码。离线语音使用静态库，三维查看器在本机运行。模型权重需要另外安装。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|改写代码|[MiniWatts](https://github.com/ResistanceTo/MiniWatts/tree/f39623f3bc4c7dc6ea436c2392499ee51a4d657e)|Apache-2.0。电源与 HID 传感器、充电头握手和线路电阻。真实输入、当前协商档位与公布上限分别显示。|[`App/Power/PowerReader.swift`](../App/Power/PowerReader.swift)|
|上游来源|[ios-charging-monitor](https://github.com/gregsramblings/ios-charging-monitor)|Greg Wilson 的 MIT 项目。MiniWatts 注明其电源管理单元读取方法源于这里，保留上游声明。|[`Resources/Legal/MiniWatts-NOTICE.txt`](../Resources/Legal/MiniWatts-NOTICE.txt)|
|上游参考|[Batsie](https://github.com/leptos-null/Batsie)|MiniWatts 的 NOTICE 引用的 BatteryCenter 接口参考，未作为 iToolbox 独立依赖引入。|[`Resources/Legal/MiniWatts-NOTICE.txt`](../Resources/Legal/MiniWatts-NOTICE.txt)|
|静态编译|[whisper.cpp](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990)|v1.9.6，MIT。CPU 与 Accelerate 后端，本地识别、时间轴和取消由 C++ 与 Swift 桥接。|[`Native/ITBWhisper.cpp`](../Native/ITBWhisper.cpp)|
|随引擎编译|[ggml](https://github.com/ggml-org/ggml)|MIT。实际使用 whisper.cpp 固定源码中附带的 ggml、ggml-base 和 ggml-cpu，无需另装仓库最新版。|[`scripts/build-whisper.sh`](../scripts/build-whisper.sh)|
|模型来源|[OpenAI Whisper](https://github.com/openai/whisper)|MIT。采用 Small 多语种模型，可选用系统语音包。语音识别不要求 OpenAI API 密钥。|[`Resources/Legal/Whisper-LICENSE.txt`](../Resources/Legal/Whisper-LICENSE.txt)|
|可选模型|[Hugging Face · Small](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin)|ggml-small-q5_1.bin，约 190 MB。下载或导入后校验，不随 IPA 分发。网址指向固定版本的文件说明页。|[`Core/WhisperModelFile.swift`](../Core/WhisperModelFile.swift)|
|打包组件|[Three.js](https://github.com/mrdoob/three.js/tree/ef8cc6431ec0caea30aa9326dcf5d55d83f77391)|0.188.0，MIT。Three.js、STLLoader 和 OBJLoader 用于显示模型。触控算法参考 TrackballControls。|[`scripts/cad/viewer.js`](../scripts/cad/viewer.js)|
|打包组件|[occt-import-js](https://github.com/kovacsv/occt-import-js/tree/c2148e54b456b571238d35cac037d304053d64b2)|0.0.23，LGPL-2.1。使用发布包的 JavaScript 和 WebAssembly 文件，在本机导入 STEP 与 IGES。|[`scripts/cad/package-lock.json`](../scripts/cad/package-lock.json)|
|间接组件|[Open CASCADE · OCCT](https://github.com/Open-Cascade-SAS/OCCT/tree/d2abb6d844231cb8f29be6894440874a4700e4a5)|7.6.1，LGPL-2.1 与 OCCT 例外。随导入模块处理几何和生成网格。独立曲线另由本地脚本处理。|[`Docs/CAD.md`](../Docs/CAD.md)|

## 功能参考与独立实现

这一组用于对照产品流程、文件格式或系统行为。Swift 实现可从每条旁边的源码入口查看。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|文件选择|[LiveContainer](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/TweakLoader/DocumentPicker.m)|宿主可能放宽可选类型。文档可按文件夹筛选，光学与三维工具只采用单文件直选。|[`App/Media/ImportPicker.swift`](../App/Media/ImportPicker.swift)|
|文件选择|[AltStore](https://github.com/altstoreio/AltStore/blob/56854e66fef2eac32dad88dcbad1dc131d430e60/AltStore/My%20Apps/MyAppsViewController.swift#L933-L938)|对照系统文件选择器与类型查询。独立安装时限制可选类型，ZMX 和 SEQ 分别声明并再次校验。|[`Core/ImportFormat.swift`](../Core/ImportFormat.swift)|
|文档整理|[BentoPDF](https://github.com/alam00000/bentopdf)|借鉴页面整理、选页和批处理。PDFKit、Core Graphics 在本机处理。未打包 BentoPDF 的网页代码。|[`App/PDF/PDFWorkspace.swift`](../App/PDF/PDFWorkspace.swift)|
|扫描件|[Stirling-PDF](https://github.com/Stirling-Tools/Stirling-PDF)|借鉴选页、OCR 和结果检查。Vision 识别扫描页，Core Text 添加透明文字层，不需要 Java 服务。|[`Core/PDFSearch.swift`](../Core/PDFSearch.swift)|
|表格方案|[Filee](https://github.com/KnifeLemon/Filee/blob/4d070840fceffdd39fcbe91721d9784eec937e55/src/Filee.Engines/Pdf/PdfDocumentReader.Tables.cs)|评估 PDF 框线和文字坐标推断。当前用 Vision 及坐标规则提表，未移植 .NET 引擎。|[`App/PDF/TableReader.swift`](../App/PDF/TableReader.swift)|
|文档转换|[MarkItDown](https://github.com/microsoft/markitdown)|借鉴格式分类和转换流程。Swift 读取 DOCX 正文、PDF、TXT、CSV、TSV、JSON 和 Markdown。|[`Core/DocumentMarkdown.swift`](../Core/DocumentMarkdown.swift)|
|视频笔记|[BiliNote](https://github.com/JefferyHcool/BiliNote)|借鉴原视频与时间轴笔记的关联，字幕和语音结果按时间编排，支持 SRT 导出。|[`Core/TimelineNotes.swift`](../Core/TimelineNotes.swift)|
|硬字幕|[video-subtitle-extractor](https://github.com/YaoFANGUK/video-subtitle-extractor)|借鉴画面取字的使用方式。AVFoundation 提取视频帧，Vision 识字并合并重复字幕。|[`Core/ScreenCaptionReader.swift`](../Core/ScreenCaptionReader.swift)|
|电子表格|[ExcelJS](https://github.com/exceljs/exceljs)|参考多工作表、数字和文本类型。Swift 直接写入 XLSX，保留前导零，不加载 ExcelJS。|[`Core/ExcelWorkbook.swift`](../Core/ExcelWorkbook.swift)|
|思维导图|[Simple mind map](https://github.com/wanglin2/mind-map)|参考节点层级与编辑，SwiftUI 绘制，支持 OPML 与单页 PNG 导出。|[`Core/NoteMindMap.swift`](../Core/NoteMindMap.swift)|
|电量排查|[Apple PowerManagement](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/pmconfigd/BatteryTimeRemaining.m#L5087-L5104)|核对低精度电量取整逻辑。当前版本移除电量百分比，保留供电和充电头查询。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|

## 已移植的下载模块与格式判断

页面提取采用三个项目的部分逻辑。实际网络请求、格式检查与相册写入都在手机上执行。下方的候选项目没有打包。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|移植公开模块|[parse-video](https://github.com/wujunwei928/parse-video/tree/00e8e118c7c52e287b6b06858639ee86aab0579c/parser)|MIT。将快手、好看视频和央视网的公开作品解析移植到 Swift，核对作品与源地址。|[`Core/ParseVideoExtractor.swift`](../Core/ParseVideoExtractor.swift)|
|移植公开模块|[yt-dlp · Bluesky / Streamable](https://github.com/yt-dlp/yt-dlp/tree/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor)|Unlicense。读取公开帖子的图片与视频。仅处理原帖，不取头像、引用或外链。|[`Core/PublicPostExtractor.swift`](../Core/PublicPostExtractor.swift)|
|移植公开模块|[yt-dlp · Pinterest](https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor/pinterest.py)|公开 Pin 中的原图和视频。跳过封面、外站播放器和不含原图的数据。|[`Core/PinterestExtractor.swift`](../Core/PinterestExtractor.swift)|
|文件类型|[file-type](https://github.com/sindresorhus/file-type/tree/5c400da13d4c03aefa9604f6fccefbd1da6dc689/source)|MIT。移植部分媒体签名及 EBML 类型判断，识别未带品牌标识的 QuickTime 文件。|[`Core/MediaTransfer.swift`](../Core/MediaTransfer.swift)|
|容器格式对照|[FFmpeg · libavformat](https://github.com/FFmpeg/FFmpeg/tree/n6.1.2/libavformat)|对照 avidec、mov、matroskadec 中的数据块和轨道定义。用 FFmpeg 生成离线样本，应用未打包它。|[`Tests/MediaFormatSignatureTests.swift`](../Tests/MediaFormatSignatureTests.swift)|
|历史地址|[FxTwitter · 已更名](https://github.com/FixTweet/FxTwitter)|旧仓库已迁到 FxEmbed/FxEmbed。仅接在线接口，无需运行项目端代码。原件仍由 X 媒体服务器提供。|[`Core/TweetAttachments.swift`](../Core/TweetAttachments.swift)|
|已比较，未接入|[Keraunos](https://github.com/LiLiKazine/Keraunos)|对照 iOS 本机调用 yt-dlp 的完整方案。这里仅移植指定来源的逻辑，未内置 Python。|[`Docs/Downloads.md`](../Docs/Downloads.md)|
|已比较，未接入|[cobalt](https://github.com/imputnet/cobalt)|比较在线解析服务。当前版本不经第三方通用中转站下载媒体。|[`Docs/Downloads.md`](../Docs/Downloads.md)|
|已比较，未接入|[videoPick](https://github.com/mhqamx/videoPick)|比较移动端与 FastAPI 后端的分工。应用没有部署或依赖这一服务。|[`Docs/Downloads.md`](../Docs/Downloads.md)|
|许可与修改|[下载组件声明](../Resources/Legal/NOTICE.txt)|记录上游版本、作者和修改内容。三份对应许可随应用提供。|[`scripts/verify-ipa.py`](../scripts/verify-ipa.py)|

## 新增来源与取用范围

公开样本可以反映当时的表现。站点地区、作品权限、签名时效和编码差异都会影响结果。没有实测完整视频的站点已注明。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|内容来源|[快手](https://www.kuaishou.com/)|公开短视频核对到地址和音视频轨。图集用离线响应验证，不用封面补缺失原图。|[`Core/ParseVideoExtractor.swift`](../Core/ParseVideoExtractor.swift)|
|内容来源|[好看视频](https://haokan.baidu.com/)|视频 ID 与页面数据必须吻合。两段公开样本核对到视频和音频轨。|[`Core/ParseVideoExtractor.swift`](../Core/ParseVideoExtractor.swift)|
|公开点播|[央视网](https://tv.cctv.com/)|公开 VIDE 点播页。读取媒体清单、结束标记，核对首尾分片文件头。|[`Core/ParseVideoExtractor.swift`](../Core/ParseVideoExtractor.swift)|
|内容来源|[Pinterest](https://www.pinterest.com/)|公开长链接和短链均完成 JPEG 原图保存。公开 MP4 核对到音视频轨。|[`Core/PinterestExtractor.swift`](../Core/PinterestExtractor.swift)|
|内容来源|[Bluesky](https://bsky.app/)|公开原图完整保存 WebP。视频检查 HLS 点播清单和首尾分片文件头。|[`Core/PublicPostExtractor.swift`](../Core/PublicPostExtractor.swift)|
|内容来源|[Streamable](https://streamable.com/)|公开短链和嵌入链接。两段样本核对到地址和音视频轨。|[`Core/PublicPostExtractor.swift`](../Core/PublicPostExtractor.swift)|
|实测记录|[逐站下载说明](../Docs/Downloads.md)|区分可确认的原件、仅验到地址和受限来源。文件直链支持八种图片和八种视频封装。|[`App/Downloads/LinkDownloadView.swift`](../App/Downloads/LinkDownloadView.swift)|
|下载验证|[静音 MOV 样本](../Docs/Orbit.mov)|四秒竖屏视频。可用于对比下载前后的字节以及选段转 GIF。|[`App/Media/VideoGIFWorkspace.swift`](../App/Media/VideoGIFWorkspace.swift)|
|下载验证|[字幕画面 MP4](../UITests/Video/ITBCaptions.mp4)|项目自带的静音测试视频，可核对缺少音轨时的提示与画面字幕提取。|[`UITests/DownloadActionsTests.swift`](../UITests/DownloadActionsTests.swift)|
|格式验证|[容器与无效文件](../Tests/MediaFormatSignatureTests.swift)|对照错误后缀、伪装网页、无画面音轨和损坏数据，不把识别到的文件头当成可播放保证。|[`Core/MediaTransfer.swift`](../Core/MediaTransfer.swift)|
|下载验证|[18 条自测链接](../Docs/MediaCheck/README.md)|提供八种图片、八种视频及两组点播。支持本地回放和 HTTPS 下载后复核原件。|[`scripts/check-media.swift`](../scripts/check-media.swift)|

## 公开原件与引用来源

记录接口、上游样本和取舍。单独核对原帖与引用帖，预览和原件分别处理。没有打包搜索脚本或账号。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|流程参考|[muse-skill-scout](https://github.com/HUANG-J-J/muse-skill-scout/blob/9120a16265fd01f2ac7b5678e5f76dc9847eccd3/scout.py)|MIT。借鉴按编号查询公开帖和读取直接引用。不运行 Python、登录搜索或收集整串回复。|[`Core/TweetAttachments.swift`](../Core/TweetAttachments.swift)|
|接口文档|[FxEmbed API](https://docs.fxembed.com/api/introduction/)|查询 X 公开单帖，按媒体类型和码率选择。同一附件的备用 MP4 不会串到别的帖子。|[`Core/MediaResolver.swift`](../Core/MediaResolver.swift)|
|字段对照|[FxEmbed · Twitter 处理器](https://github.com/FxEmbed/FxEmbed/blob/0d4e9a66cacc315e1376e382df1ac79dc5cf5020/packages/atmosphere/src/providers/twitter/processor.ts)|对照转发、引用、不可用标记以及格式列表。Swift 仅处理服务器公开返回的字段。|[`Core/TweetAttachments.swift`](../Core/TweetAttachments.swift)|
|用例来源|[yt-dlp · 引用帖问题](https://github.com/yt-dlp/yt-dlp/issues/14664)|样本含两段不同的视频。下载页分组供选择，笔记转写只读取本帖。|[`Tests/MediaSourceRoutingTests.swift`](../Tests/MediaSourceRoutingTests.swift)|
|测试参考|[gallery-dl · Twitter](https://github.com/mikf/gallery-dl/blob/856b72931b3a51fda276e557fd6ad1d266db9940/test/results/twitter.py)|仅对照公开链接用例，包括已无法访问的引用帖。没有接入下载器或复制程序。|[`Tests/TweetAttachmentsTests.swift`](../Tests/TweetAttachmentsTests.swift)|
|接口文档|[MediaWiki · Imageinfo](https://www.mediawiki.org/wiki/API:Imageinfo/en)|核对维基共享资源的单个文件、原件 URL、大小和格式。只取同一文件的缩略图。|[`Core/CommonsExtractor.swift`](../Core/CommonsExtractor.swift)|
|请求规范|[Wikimedia · User-Agent](https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_User-Agent_Policy/en)|请求声明项目名称、版本和仓库地址，不附设备信息或用户标识。|[`Core/MediaTransfer.swift`](../Core/MediaTransfer.swift)|
|接口文档|[Mastodon · Statuses](https://docs.joinmastodon.org/methods/statuses/#get)|仅接入 mastodon.social 单个本站公开帖，排除敏感、转发和外站内容。|[`Core/MastodonExtractor.swift`](../Core/MastodonExtractor.swift)|
|附件字段|[Mastodon · MediaAttachment](https://docs.joinmastodon.org/entities/MediaAttachment/)|按附件编号匹配原件和预览。图片、视频和 GIFV 分别处理。|[`Core/MastodonExtractor.swift`](../Core/MastodonExtractor.swift)|
|图片样本|[Postiz · 图片显示问题](https://github.com/gitroomhq/postiz-app/issues/412)|核验三张图片的公开帖子，取回一张 2560 × 1440 JPEG 和独立缩略图。|[`Tests/MastodonExtractorTests.swift`](../Tests/MastodonExtractorTests.swift)|
|视频样本|[Mastodon · MP4 与 GIFV](https://github.com/mastodon/mastodon/issues/33006)|核对公开 MP4 附件。另据同仓库第 42115 号问题检查 GIFV。未下载整段视频。|[`Tests/MastodonExtractorTests.swift`](../Tests/MastodonExtractorTests.swift)|

## 原件、点播与临时故障处理

沿用应用的网络请求和合并流程。核对清单与轨道数据，确认有画面且时长足够后再交付。不会跳过丢失的分片。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|路径参考|[MediaWiki · Filepath](https://github.com/wikimedia/mediawiki/blob/a7916a7b1f35a3cae40745e2b692caf9ebff21ad/includes/Specials/SpecialFilepath.php)|核对 Special:FilePath 对文件路径及宽、高的处理。仅查单个文件名。|[`Core/CommonsExtractor.swift`](../Core/CommonsExtractor.swift)|
|参数参考|[MediaWiki · Redirect](https://github.com/wikimedia/mediawiki/blob/a7916a7b1f35a3cae40745e2b692caf9ebff21ad/includes/Specials/SpecialRedirect.php)|核对 Special:Redirect/file 的原件与缩略图差别。两个别名用同一接口复验。|[`Tests/CommonsExtractorTests.swift`](../Tests/CommonsExtractorTests.swift)|
|重试参考|[yt-dlp · 分片下载](https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/downloader/fragment.py)|借鉴先重取单片、后写入的处理顺序。对临时错误最多追加两次请求。|[`Core/MediaResolver.swift`](../Core/MediaResolver.swift)|
|重试参考|[yt-dlp · HTTP](https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/downloader/http.py)|核对下载错误分类。遇到登录限制、访问验证或限流不自动重试。|[`Core/MediaTransfer.swift`](../Core/MediaTransfer.swift)|
|标准|[RFC 9110 · Retry-After](https://www.rfc-editor.org/rfc/rfc9110.html#section-10.2.3)|可处理八秒以内的秒数提示。间隔更长或采用日期时，请用户稍后再试。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|标准|[RFC 8216 · HLS](https://www.rfc-editor.org/rfc/rfc8216.html)|仅处理公开、连续、未加密的点播。拒绝分离音轨、按字节范围取片、直播和缺少初始化段等清单。|[`Core/HLSPlaylist.swift`](../Core/HLSPlaylist.swift)|
|标准|[ITU-T H.222.0](https://www.itu.int/rec/T-REC-H.222.0)|核对 MPEG-TS 包、节目表、视频包和时间戳。文件以小块顺序读取。|[`Core/TransportStream.swift`](../Core/TransportStream.swift)|
|容器格式参考|[FFmpeg · MPEG-TS](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mpegts.c)|参考节目关联、映射表和包处理。纯音轨或只剩节目表的 TS 不当作影片保存。|[`Tests/TransportStreamTests.swift`](../Tests/TransportStreamTests.swift)|
|容器格式参考|[FFmpeg · MOV](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mov.c)|对照 trex、tfhd 和 trun 中的采样信息，核对数据位置和时长。未内置 FFmpeg。|[`Core/HLSFragment.swift`](../Core/HLSFragment.swift)|
|回归检查|[分片合并与失败清理](../Tests/LinkDownloadFlowTests.swift)|测试按片重试、拒绝伪造内容、等待取消、数据缺失不保存等场景。|[`Core/HLSDownloader.swift`](../Core/HLSDownloader.swift)|

## 链接下载、字幕与外部服务

网页格式和服务可能更改。只处理公开且用户有权保存的内容。在线接口、内容平台和项目依赖分开看。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|解析参考|[XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader)|对照小红书图集、视频与媒体地址结构。提取可用原件，不保证源站提供无水印文件。|[`Core/OriginalMedia.swift`](../Core/OriginalMedia.swift)|
|公开样本|[X 动图样本](https://gist.github.com/takke/822125c6cc91d682da225df4b0edbc4e)|该公开样本实测得到 2.4 秒、25 帧的无声 MP4。预览和原件分别读取。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|在线接口|[FxTwitter](https://api.fxtwitter.com/)|默认查询 api.fxtwitter.com/2/status/ 加帖子编号。兼容旧版公开单帖接口。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|内容来源|[X / Twitter](https://x.com/)|识别帖子及部分分享链接，动图可按视频处理，再本地转成 GIF。|[`Core/MediaResolver.swift`](../Core/MediaResolver.swift)|
|链接兼容|[FixupX](https://fixupx.com/)|识别链接中的 X 帖子编号，统一请求 FxTwitter。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|链接兼容|[VxTwitter](https://vxtwitter.com/)|兼容对应分享链接，未把该项目作为本地下载引擎。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|内容来源|[小红书](https://www.xiaohongshu.com/)|尝试公开笔记和 xhslink.com 短链。实测样本跳到访问验证页，未获得可验证的原件。|[`App/Downloads/LinkDownloadView.swift`](../App/Downloads/LinkDownloadView.swift)|
|内容来源|[抖音](https://www.douyin.com/)|识别 v.douyin.com 短链与公开分享页。此次样本仅明确提供带水印的播放源。|[`Core/MediaLink.swift`](../Core/MediaLink.swift)|
|公开字幕|[哔哩哔哩](https://www.bilibili.com/)|识别 b23.tv，使用 api.bilibili.com 的视频信息和播放器接口读取可公开获取的字幕。|[`Core/VideoCaptions.swift`](../Core/VideoCaptions.swift)|
|时间轴|[YouTube](https://www.youtube.com/)|支持在笔记里填写原视频链接，生成跳到对应时间的位置链接。此项仅说明时间戳关联。|[`Core/TimelineNotes.swift`](../Core/TimelineNotes.swift)|
|补充文档|[Apple HLS](https://developer.apple.com/streaming/)|供接手人查阅。当前支持部分公开、未加密的 M3U8 点播列表，直播、加密、分离音轨等不在支持范围。|[`Core/HLSPlaylist.swift`](../Core/HLSPlaylist.swift)|

## 光学数据、截面与面表

用公开格式资料核对含义，随后在本机绘制等比例截面，计算主波长的子午光线。不附带个人文件或 Zemax 软件。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|格式对照|[Optiland · ZMX](https://github.com/optiland/optiland/blob/2c59d3838cf34b7822535d096a08b3d9e2d2eead/optiland/fileio/zemax/reader/parser.py#L512-L529)|对照通光限制、视场以及光线瞄准的字段含义。|[`Core/OpticsDocument.swift`](../Core/OpticsDocument.swift)|
|截面几何|[RayOptics · Elements](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/src/rayoptics/elem/elements.py#L526-L673)|核对前后口径不等的镜片边缘、胶合面和机械外缘。|[`Core/LensSection.swift`](../Core/LensSection.swift)|
|格式对照|[RayOptics · CODE V](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/src/rayoptics/codev/cmdproc.py#L466)|核对顺序处方的孔径命令和限制。|[`Core/OpticsDocument.swift`](../Core/OpticsDocument.swift)|
|离线数据|[refractiveindex.info](https://github.com/polyanskiy/refractiveindex.info-database/tree/e6d15e364f70de1cad8a96a20f75689f2fba8b21/database/data/specs)|CC0 1.0。应用内有六家厂商 1,609 条玻璃色散记录。缺牌号时不随意代换。|[`Core/OpticalGlass.swift`](../Core/OpticalGlass.swift)|
|官方资料|[OpticStudio · 面绘制](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Draw_surface_properties.html)|对照绘制关系、清口径与外缘的处理。|[`App/Professional/LensSectionDrawing.swift`](../App/Professional/LensSectionDrawing.swift)|
|官方资料|[OpticStudio · 视场](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Field_Type.html)|不同视场类型影响物点和入射角。此处为共轴透射镜头的子午截面。|[`Core/LensTrace.swift`](../Core/LensTrace.swift)|
|官方资料|[OpticStudio · 瞄准](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Ray_Aiming.html)|对照光线瞄准定义。当前结果供预览，精密核验请使用原设计软件。|[`Core/LensEntrancePupil.swift`](../Core/LensEntrancePupil.swift)|
|界面规范|[Apple HIG · 表格](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables)|面号、表头、材料与数值等宽居中。点选一行定位到镜面，可在详情拷贝完整数值。|[`App/Professional/LensDataView.swift`](../App/Professional/LensDataView.swift)|
|界面规范|[Apple HIG · 分段控件](https://developer.apple.com/design/human-interface-guidelines/segmented-controls)|横拖切换处方、口径与面型，保留已选面。检测手势方向，松手时提交。|[`Core/TabSlide.swift`](../Core/TabSlide.swift)|
|限制说明|[光学处理说明](../Docs/Optics.md)|对照支持的表面和面表字段。缺失必要数据时解释无法追迹的原因。|[`App/Professional/OpticsView.swift`](../App/Professional/OpticsView.swift)|

## 界面设计网站与原始帖子

以 Apple HIG 和项目内的界面规范为主。其他设计系统用于比较间距和信息布局，不需要引入它们的组件库。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|平台规范|[Apple HIG · Layout](https://developer.apple.com/design/human-interface-guidelines/layout)|安全区、原生导航、系统控件和触控区域。按钮至少 44 × 44 pt，支持动态字体和辅助功能。|[`Docs/Design.md`](../Docs/Design.md)|
|视觉风格|[Stringers · Native](https://stringers.io/styles/?s=native)|系统字级、分组卡片和浅雾背景。浅色强调色 #066E49，深色 #64DCAB，画布 #F6F6F4 与 #0B0B0D。|[`App/UI/ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift)|
|自适应|[Google Material 3](https://m3.material.io/foundations/layout/canonical-examples/overview)|参考空间不足时转为单列的策略。|[`App/UI/ToolsView.swift`](../App/UI/ToolsView.swift)|
|间距|[Microsoft Fluent 2](https://fluent2.microsoft.design/layout)|采用 4 pt 的倍数组织间距，相关字段通常间隔 4 或 8 pt。|[`Docs/Design.md`](../Docs/Design.md)|
|间距|[IBM Carbon](https://carbondesignsystem.com/building-blocks/foundations/spacing/overview)|对照控件组、面板与页面分区的间距层级。|[`Docs/Design.md`](../Docs/Design.md)|
|间距|[Atlassian Design](https://atlassian.design/foundations/spacing/)|对照统一间距规则。控件成组常用 12 pt，页面两侧通常留 16 pt。|[`Docs/Design.md`](../Docs/Design.md)|
|对齐|[Ant Design](https://ant.design/docs/spec/layout/)|参考栅格的对齐关系。iPhone 上按实际可用宽度排版。|[`Docs/Design.md`](../Docs/Design.md)|
|原始帖子|[@iskunzhenbai](https://x.com/iskunzhenbai/status/2135316918789902608)|项目指定的布局与间距参考，收录了本页的六套设计规范。|[`Docs/Design.md`](../Docs/Design.md)|
|原始帖子|[@awe0_io](https://x.com/awe0_io/status/2135306207393132822)|项目指定的交互动效参考。统一使用短反馈，保留「减弱动态效果」设置。|[`Docs/Design.md`](../Docs/Design.md)|
|界面审查|[Apple Design Skill](https://github.com/dickwu/apple-design-skill)|已阅读设计审查资料，用于复核布局、图表、字号和可访问性。没有打包进应用。|[`Docs/Design.md`](../Docs/Design.md)|

## 充电排版、图表与三维操作

按照 Apple 平台规范复核已实现的页面。三维视窗用现有渲染引擎，补充曲线、材质和触控处理。合成图形不包含实际工程数据。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|界面规范|[Apple HIG · 文字](https://developer.apple.com/design/human-interface-guidelines/typography)|使用系统字级和等宽数字。普通字号下充电器摘要占两行，大字号改为纵向显示。|[`App/Power/AdapterSummaryView.swift`](../App/Power/AdapterSummaryView.swift)|
|界面规范|[Apple HIG · 图表](https://developer.apple.com/design/human-interface-guidelines/charting-data)|功率曲线保留单位和时间范围，暂停后标明恢复点。同步查看温度和功率时保留真实时间。|[`App/Power/HardwareView.swift`](../App/Power/HardwareView.swift)|
|界面规范|[Apple HIG · 辅助功能](https://developer.apple.com/design/human-interface-guidelines/accessibility)|测试触控大小、窄栏和辅助字号。关键状态可由文字和 VoiceOver 获取。|[`UITests/AdaptiveLayoutTests.swift`](../UITests/AdaptiveLayoutTests.swift)|
|界面规范|[Apple HIG · 色彩](https://developer.apple.com/design/human-interface-guidelines/color)|按底色选择强调色和小字色。深浅色、增强对比度与降低透明度使用系统环境值。|[`App/UI/ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift)|
|界面规范|[Apple HIG · 动效](https://developer.apple.com/design/human-interface-guidelines/motion)|数值和短过渡尊重减弱动态效果，低电量模式也会停用自定义动态效果。|[`App/UI/Components.swift`](../App/UI/Components.swift)|
|界面规范|[Apple HIG · 手势](https://developer.apple.com/design/human-interface-guidelines/gestures)|视窗里的水平拖动旋转模型。缩放和复位有独立按钮。保留屏幕边缘返回。|[`App/Professional/CADView.swift`](../App/Professional/CADView.swift)|
|手势参考|[Three.js · Trackball](https://github.com/mrdoob/three.js/blob/ef8cc6431ec0caea30aa9326dcf5d55d83f77391/examples/jsm/controls/TrackballControls.js)|参考自由旋转的几何计算。单指按屏幕方向旋转，双指平移、缩放或绕中点扭转。|[`scripts/cad/freeRotation.js`](../scripts/cad/freeRotation.js)|
|工程实现|[STEP 独立曲线](../scripts/cad/stepCurves.js)|按 ISO 10303 文件实例和几何表示读取已有光线及辅助曲线。只把明确命名的光线组作光线处理。|[`scripts/cad/stepCurves.test.mjs`](../scripts/cad/stepCurves.test.mjs)|
|工程实现|[STEP 透明度](../scripts/cad/stepAppearance.js)|表面样式能对应至单个零件时才采用。显示透明度与光学透过率无关。|[`scripts/cad/stepAppearance.test.mjs`](../scripts/cad/stepAppearance.test.mjs)|
|验证样本|[装配与光线](../UITests/CAD/Beam.step)|本项目生成的合成模型。包含两个零件、12 段光线和定位圆，可核对旋转、隐藏及恢复。|[`UITests/ProfessionalTests.swift`](../UITests/ProfessionalTests.swift)|
|系统控件|[SwiftUI · Glass.clear](https://developer.apple.com/documentation/swiftui/glass/clear)|16 处分段选择共用玻璃滑块。旧系统用材料，降低透明度后用实色。|[`App/UI/GlassTabs.swift`](../App/UI/GlassTabs.swift)|

## 交互动效与 Apple 平台

前六项是比较过的交互或组件项目。实际界面为 SwiftUI，只有三维显示区域使用本地 WebKit。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|动效对照|[Open SwiftUI Animations](https://github.com/amosgyamfi/open-swiftui-animations)|对照点按、展开、状态变化等短动效。切换标签页时保留页面位置。|[`Docs/Design.md`](../Docs/Design.md)|
|动效对照|[Pow](https://github.com/EmergeTools/Pow)|研究操作完成后的反馈。尊重减弱动态效果与低电量模式。|[`App/UI/ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift)|
|组件对照|[Reacticx](https://github.com/rit3zh/reacticx)|比较交互和组件组织。当前工程不依赖 React Native。|[`Docs/Design.md`](../Docs/Design.md)|
|组件对照|[HeroUI Native](https://github.com/heroui-inc/heroui-native)|比较原生风格的按钮、面板和操作反馈。|[`Docs/Design.md`](../Docs/Design.md)|
|组件对照|[Voltra](https://github.com/callstackincubator/voltra)|比较系统显示和交互组织。实际用 ActivityKit 与 WidgetKit。|[`Docs/Design.md`](../Docs/Design.md)|
|组件对照|[ShipSwift](https://github.com/signerlabs/ShipSwift)|比较界面组件和页面组织。|[`Docs/Design.md`](../Docs/Design.md)|
|官方资料|[Apple Vision · WWDC25](https://developer.apple.com/videos/play/wwdc2025/272/)|文档结构、批量图片识字和表格提取。旧系统按文字位置估算行列。|[`App/PDF/TableReader.swift`](../App/PDF/TableReader.swift)|
|官方资料|[Vision 前景分割](https://developer.apple.com/documentation/vision/vngenerateforegroundinstancemaskrequest)|抠图和换背景使用前景蒙版与 Core Image 合成。|[`Core/SubjectCutout.swift`](../Core/SubjectCutout.swift)|
|官方资料|[PDFKit · OCR](https://developer.apple.com/documentation/pdfkit/pdfdocumentwriteoption/savetextfromocroption)|核对系统 OCR 写入能力。工程另用 Vision、Core Text 生成文字层，重开检查可搜性。|[`Core/PDFSearch.swift`](../Core/PDFSearch.swift)|
|官方资料|[TranslationSession](https://developer.apple.com/documentation/translation/translationsession)|调用系统语言包，分批生成双语字幕，保持时间轴。|[`App/Notes/BilingualSubtitlePanel.swift`](../App/Notes/BilingualSubtitlePanel.swift)|
|官方资料|[Apple 智能支持条件](https://support.apple.com/zh-cn/127035)|设备与语言受限时，摘要可以退回离线提取原文要点。语音识别和文字摘要是两种能力。|[`App/Notes/NoteResources.swift`](../App/Notes/NoteResources.swift)|

## 工程工具、验证样本与侧载

组件版本以锁文件和构建脚本为准。测试用语音、照片和光学处方不作为模型或算法打包。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|工程生成|[XcodeGen](https://github.com/yonaskolb/XcodeGen/releases/tag/2.49.1)|CI 使用 2.49.1，将 project.yml 等配置生成 Xcode 工程。|[`scripts/install-xcodegen.sh`](../scripts/install-xcodegen.sh)|
|构建工具|[esbuild](https://github.com/evanw/esbuild)|0.25.12。只在构建时将 Three.js 和 viewer.js 打包为本地脚本。|[`scripts/cad/package.json`](../scripts/cad/package.json)|
|包来源|[npm · three](https://registry.npmjs.org/three/0.188.0)|获取 Three.js 固定版本。构建需 Node.js 18 或以上和 npm。|[`scripts/cad/package-lock.json`](../scripts/cad/package-lock.json)|
|包来源|[npm · occt-import-js](https://registry.npmjs.org/occt-import-js/0.0.23)|下载固定发布包并追溯几何引擎的子模块提交。|[`Docs/CAD.md`](../Docs/CAD.md)|
|构建工具|[CMake](https://cmake.org/)|3.25 或更新版本。编译真机及模拟器架构的 whisper.cpp 静态库。|[`scripts/build-whisper.sh`](../scripts/build-whisper.sh)|
|自动构建|[actions/checkout](https://github.com/actions/checkout/tree/v4)|GitHub Actions 在 macOS 构建机检出工程。|[`.github/workflows/dev.yml`](../.github/workflows/dev.yml)|
|自动构建|[actions/upload-artifact](https://github.com/actions/upload-artifact/tree/v4)|分别保存兼容版、独立版、构建日志及模拟器截图。|[`.github/workflows/dev-ui.yml`](../.github/workflows/dev-ui.yml)|
|安装环境|[SideStore](https://github.com/SideStore/SideStore)|与 LiveContainer 组合使用，或对兼容包独立重签。未将 SideStore 代码编入应用。|[`README.md`](../README.md)|
|光学样本|[ray-optics](https://github.com/mjhoptics/ray-optics)|对照 CODE V 与 Zemax 样本中的面数和数据。应用本机用 Swift 解析 ZMX、SEQ 和计算折射。|[`Core/OpticsDocument.swift`](../Core/OpticsDocument.swift)|
|图片样本|[scikit-image](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L339-L358)|相机与咖啡杯 CC0 样片来自 0.25.2，用于前景识别和换底验证。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|语音样本|[SenseVoiceSmall](https://huggingface.co/FunAudioLLM/SenseVoiceSmall/blob/a55fe714873a85f65ef41d6d89072995b95d13b0/example/zh.mp3)|使用公开普通话样音比较 Tiny、Base、Small 的量化版表现。没有接入 SenseVoice 引擎。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|

## 候选项目与已移除功能

下列内容都不需要为当前版本安装。网络页已移除，文件下载和无线 U 盘仍保留。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|未接入|[PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)|评估版面、多语言和文字识别。现用 Apple Vision。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[Tesseract](https://github.com/tesseract-ocr/tesseract)|OCR 候选。当前扫描件处理没有附加这套引擎。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN)|照片超分辨率与修复候选。当前版本没有 AI 高清修复。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[ncnn](https://github.com/Tencent/ncnn)|手机端模型推理候选，未集成。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[MediaPipe](https://github.com/google-ai-edge/mediapipe)|评估人像、头发和身体区域的细分。现用原生前景分割。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[rembg](https://github.com/danielgatis/rembg)|背景移除候选。当前抠图不依赖 Python 或 rembg 服务。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[HivisionIDPhotos](https://github.com/Zeyi-Lin/HivisionIDPhotos)|证件照尺寸和排版候选。现有换底功能不保证符合证件规范。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|
|未接入|[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/master/swift-api-examples)|比较说话人区分、降噪与人声提取。当前转写不含这些模型。|[`Docs/TechnologyOptions.md`](../Docs/TechnologyOptions.md)|

## 旧版的网络监测和出口查询

这些组件只出现在历史实现中。三栏版已移除网络页，保留媒体下载和本地文件传输。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|已移除|[SystemInfoKit](https://github.com/Kyome22/SystemInfoKit/tree/271bd3a558aee756d150fdc7a1bc21489c4560b7)|早期网络接口采样和流量差分。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|
|已移除|[Cloudflare speedtest](https://github.com/cloudflare/speedtest/tree/564a2c113a0e2c014dc6377c13375524c252c3ee)|早期负载延迟与 HTTP 测量方法，见 Git 历史。|[`docs/previous-licenses/Cloudflare-LICENSE.txt`](../docs/previous-licenses/Cloudflare-LICENSE.txt)|
|已移除|[MyIP / IPCheck.ing](https://github.com/jason5ng32/MyIP)|早期 IPv4 与 IPv6 出口查询参考。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|
|已移除|[metacubexd](https://github.com/MetaCubeX/metacubexd)|早期请求超时、顺序重试和防止旧结果覆盖新查询的参考。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|
|旧版服务|[Cloudflare Speed Test](https://speed.cloudflare.com/)|早期测速服务。现已移除独立网络页。|[`docs/previous-licenses/Cloudflare-LICENSE.txt`](../docs/previous-licenses/Cloudflare-LICENSE.txt)|
|旧版服务|[IPinfo](https://ipinfo.io/)|曾用于估算公网出口、运营商和地区。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|
|旧版服务|[IPW.cn](https://ipw.cn/)|曾用作公网出口查询的备选服务。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|
|旧版服务|[ipify](https://www.ipify.org/)|曾用作公网 IPv4、IPv6 的备选查询服务。|[`docs/previous-licenses/NOTICE.txt`](../docs/previous-licenses/NOTICE.txt)|

## 接手开发时可查的官方文档

按应用实际使用的系统框架，补充相关的 Apple 开发文档，便于继续开发和验收。

|类别|项目或网站|对应功能和范围|本项目定位|
|---|---|---|---|
|补充文档|[SwiftUI](https://developer.apple.com/documentation/swiftui)|三栏导航、系统控件、动态字体和页面状态。|[`App/iToolboxApp.swift`](../App/iToolboxApp.swift)|
|补充文档|[SF Symbols](https://developer.apple.com/sf-symbols/)|尽量使用系统图标和文字标签。|[`App/UI/Components.swift`](../App/UI/Components.swift)|
|补充文档|[FileProvider · noSuchItem](https://developer.apple.com/documentation/fileprovider/nsfileprovidererror/nosuchitem)|用于判读系统选取服务未能生成文件授权的错误。区分没有回调、复制失败和解析失败。|[`UITests/FileImportTests.swift`](../UITests/FileImportTests.swift)|
|补充文档|[UIDocumentPicker](https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller)|筛选文件类型，接收系统回调，核对副本内容。容器与独立安装分别测试。|[`App/Media/ImportPicker.swift`](../App/Media/ImportPicker.swift)|
|补充文档|[Speech](https://developer.apple.com/documentation/speech)|系统离线语音包与音视频转写。|[`App/Notes/LocalTranscription.swift`](../App/Notes/LocalTranscription.swift)|
|补充文档|[Foundation Models](https://developer.apple.com/documentation/foundationmodels)|支持的设备用本机模型做摘要，不支持时仍可提取原文要点。|[`App/Notes/NotesSession.swift`](../App/Notes/NotesSession.swift)|
|补充文档|[AVFoundation](https://developer.apple.com/documentation/avfoundation)|提取音轨、视频转码与 GIF 取帧。搭配 Image I/O 编码 GIF。|[`App/Media/MediaVideo.swift`](../App/Media/MediaVideo.swift)|
|补充文档|[Network](https://developer.apple.com/documentation/network)|无线 U 盘由 Swift 编写本地临时服务，使用访问码并由用户主动开启。|[`App/Drive/DriveServer.swift`](../App/Drive/DriveServer.swift)|
|补充文档|[WebKit](https://developer.apple.com/documentation/webkit)|在应用内部运行离线三维视窗，不上传工程文件。|[`App/Professional/CADView.swift`](../App/Professional/CADView.swift)|
