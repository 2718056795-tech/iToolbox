# 从链接保存图片和视频

在「文件 → 链接下载」粘贴网址或分享文案。点「解析链接」后，结果会在原输入框下展开。每次处理第一条网址，最多列出 100 项。单项默认选中，引用帖附件除外。图集按原顺序排列。点缩略图勾选，点「预览」可左右翻看并调整选择。预览图和视频封面仅供挑选。

**保存到相册**会先下载所选原件，收到系统写入确认才计数。成功的条目会保留保存状态，重试时跳过。系统禁止添加照片、容器缺少权限说明，或所选视频只能作为文件保留时，用**存储到文件或分享所选**。保存前请保持应用在前台，替换链接或离开前导出需要的内容。

如果一条 X 帖子和它引用的帖子各有一个附件，常规字号下会并排显示，左边是本帖，右边是引用帖。两个来源都要手动勾选。使用辅助字号时会分开排列。预览顶部显示来源，左右轻扫不会改变已选项目。只想保存引用帖时，勾选引用帖的缩略图，确认显示「已选 1 / 2」后保存。

## 哪些链接值得试

可以先用[18 条无账号测试链接](MediaCheck/README.md)验证本机流程，含图片、动图、视频与两种 M3U8 清单。

| 来源 | 可尝试的公开内容 | 限制 |
|---|---|---|
| 快手 | 分享页、短视频页中的播放源与原图列表 | 只取当前作品。图集优先于配乐视频，不能把封面当成原图 |
| 好看视频 | 带有 vid 的视频播放页 | 仅使用与当前 ID 一致的 MP4，已下架的内容会报错 |
| 央视网 | tv.cctv.com 的 VIDE 视频点播页 | 只读取公开的 hls_url，后续遵守 M3U8 限制 |
| Pinterest | 公开 Pin 及 pin.it 短链中的本站原图和 MP4 | 不下载看板、站外嵌入和没有原图的缩略图。部分故事和轮播不支持 |
| Bluesky | 原帖图片、公开 HLS 视频 | 不跟进引用帖、外链卡片和头像 |
| Streamable | 公开短链接和嵌入链接 | 优先选择高分辨率可下载视频，内容须已处理完成 |
| X | 主帖和直接引用的一层公开附件，可分别选择 | 通过 FxTwitter 按帖号查询。动图原件为无声 MP4，可另存 GIF |
| 维基共享资源 | 电脑或移动版 `File:` 文件页以及原件链接 `Special:FilePath`、`Special:Redirect/file` | 只取本地存放的原文件。核对标题、类型、字节数。分类页、画廊和 SVG 不在范围内 |
| mastodon.social | 本站公开原帖的图片、视频和 GIFV | 跳过跨站附件、转嘟、敏感内容和非公开帖。其他实例未接入 |
| 小红书、抖音 | 公开分享页中的图片、图集和视频 | 需要登录或访问验证时无法获取源文件。会跳过能识别的水印版本，无法清除画面内标识 |
| 其他网页 | 页面直接声明的媒体文件 | 只解析公开的 HTML 媒体标签、Open Graph 和结构化媒体数据。不会执行网页脚本或提取播放器内部资源 |
| HTTPS 直链 | 可识别的图片、视频和未加密点播 | 文件头需要与实际媒体匹配。需要登录、授权会话或超出限制的资源不可下载 |

哔哩哔哩在「笔记与转写 → 链接」中可尝试读取公开字幕。此功能不包含 B 站视频下载。此次未验证可稳定匿名下载的微博、B 站等页面不列入支持清单。

## 如何挑选需要的内容

- **引用帖**　粘贴 X 帖子链接后，附件按「本帖附件」「引用帖附件」区分。预览中也能核对来源。仅有引用附件时仍需手动勾选。点「全选」会包括引用附件。程序不递归展开后续引用或回复。「笔记与转写 → 链接」不取用引用附件。在下载页主动选择引用视频后，仍可把支持的文件送去转写。
- **视频清晰度**　同一条 X 视频显示一次。优先使用高码率 MP4，原地址失效时尝试该视频的其他可用清晰度。封面不参与候选。
- **图片尺寸**　X 优先请求原图，如接口另给出可用的非缩略图地址，原图失败时会尝试该地址。维基共享资源按文件页给出的字节数验收原件。不要复制网页里的小图地址，可复制[这个示例文件页](https://commons.wikimedia.org/wiki/File:PNG_transparency_demonstration_1.png)试用。
- **动图**　X 和 Mastodon 常用循环视频保存动图。可以保留原件，也可使用应用里的 GIF 转换。系统不支持解码该视频时请用「存储到文件」。

### 如何避免存成预览图

在 X 复制的图片地址有时带有 `?name=large` 或 `:large`。这里的 large 是显示尺寸。应用将它用于预览，并单独请求 `name=orig`。如果取不到原件，不会把已知的缩放地址当作原件重试。未指定尺寸的来源仍可作为同一附件的备用地址。缩略图跳转到其他附件或站点时停止预览，防止本帖和引用帖错配。

优先粘贴原帖或文件页地址。应用会拦截能确认是预览的链接，例如 Pinterest 的 `236x`、`474x`、`736x`、Bluesky 的 `feed_thumbnail`、Mastodon 的 `small` 和维基的 `thumb`。即使从原件地址跳到这些预览，也不会把小图存成原件。此检查不影响在界面内看缩略图。

维基共享资源的[原件链接](https://commons.wikimedia.org/wiki/Special:FilePath/Example.jpg)和[文件页](https://commons.wikimedia.org/wiki/File:Example.jpg)指向同一张图片。若原件链接带有 `width` 或 `height` 等参数，请改用文件页。两种别名都只用文件名查询接口。

## 文件能存在哪里

| 输入 | 可用操作 |
|---|---|
| JPEG、PNG、GIF、WebP、HEIC、AVIF、TIFF、BMP | 校验内容后保留原件。可存入“文件”，相册接收能力以系统为准 |
| MP4、MOV、M4V、3GP、3G2 | 保存文件。系统能解码时可继续处理，语音转写和提取音频还需要音轨 |
| AVI、MKV、WebM | 通过系统分享保存原文件，使用兼容播放器打开。未内置额外解码器 |
| M3U8 | 合并连续、未加密的 TS 或带初始化段的 fMP4 点播。优先输出 MP4，系统无法转封装时可保留完整 TS 文件 |

网页、清单或某个分片在连接中断或返回 HTTP 500、502、503、504 时，最多自动重试两次。若服务器给出 8 秒内的重试间隔会按要求等待。更长的等待、限流、登录和验证页交由用户稍后再试。已完成的分片保留到本次任务结束。不会跳过缺失的分片。原件整批下载失败时会保留选择以便重试。

每个原件限制为 512 MB。M3U8 最多 3000 段，单段不超过 32 MB。暂不处理直播、加密或受保护播放、分离音轨、时间轴不连续和按字节范围读取的清单。原件、转码副本和相册副本都可能占用本机空间。

## 这次实际核对了什么

以下是开发时的匿名样本结果。网站、地区、链接有效期和设备编码支持会影响结果。一条成功记录不能证明整个平台始终可用。

- **完整保存**　使用项目的 Swift 下载器，Pinterest 长链和短链分别保存 JPEG，Bluesky 保存 WebP。X 原图取回 2502 × 1162 的 JPEG，[公开 GIF 样本](https://gist.github.com/takke/822125c6cc91d682da225df4b0edbc4e)取回 2.4 秒、25 帧的无声 MP4。维基共享资源的 [Example.jpg](https://commons.wikimedia.org/wiki/File:Example.jpg) 为 9,022 字节，透明 PNG 为 224,566 字节，后者的预览为 63,291 字节。mastodon.social 三图样本中的第一张为 2560 × 1440 的 JPEG，496,579 字节，预览只有 41,834 字节。合计完整取回七张图片和一个无声动图视频。
- **X 尺寸对照**　同一张公开图片的 large 预览是 2048 × 951、180,659 字节。粘贴两种 large 链接均保存为 2502 × 1162、239,103 字节，与从原帖取得的 JPEG 逐字节一致。两次复测使用相同内容，未重复计入上面的样本数量。
- **附件与清晰度**　[公开引用示例](https://github.com/yt-dlp/yt-dlp/issues/14664)的主帖和引用帖各解析出一个视频，各有三个 MP4 地址。「笔记与转写 → 链接」只取主帖。mastodon.social 另核对了视频与 GIFV 的原件和预览地址，跨站转发样本被拒绝。这些检查止于解析，没有把视频元数据计作已下载文件。
- **第 38 版复测**　[FilePath 样本](https://commons.wikimedia.org/wiki/Special:FilePath/Example.jpg)和[Redirect 样本](https://commons.wikimedia.org/wiki/Special:Redirect/file/PNG_transparency_demonstration_1.png)分别保存 JPEG 与透明 PNG，和文件页获得的两个原件逐字节一致。另用构造的 Pinterest 和 Bluesky 响应检查正常预览、直接粘贴缩略图以及原件重定向到缩略图。18 个自有样本的本地与 HTTPS 复测均通过。
- **公开播放地址与轨道**　快手 1 条、好看视频 2 条、Pinterest 1 条和 Streamable 2 条。6 个地址都返回 HTTP 206。分段读取文件头和 MP4 的电影元数据（`moov`），确认每个样本都有 H.264 画面轨和 AAC 音轨。画面时长为 9.35 至 83.48 秒，包含横屏与竖屏。未下载这 6 段完整视频，不能据此判断整段能否解码或写入相册。
- **点播清单**　央视网两份清单有 9 和 13 段，Bluesky 一份有 5 段。均有结束标记，首尾分片均返回 TS 文件头。只检查公开清单和首尾文件头。另用两个本地生成的 4 秒无声样本，完整验证 TS 和 fMP4 分片合并与复读。
- **短片与尾帧**　TS 用实际视频包的显示时间戳核对时长。帧顺序重排且解码时钟规律时，再用解码时间戳交叉检查。完整的 1 秒 10 帧样片可保留，缺少最后两个 B 帧的对照样片会被拒绝。系统转封装成 MP4 后再检查输出画面轨时长，失败时保留已通过检查的 TS。最后一帧只有部分图像数据损坏、时间戳仍完整且视频包未声明长度时，结构检查可能无法识别。
- **受限平台**　抖音样本只明确给出水印播放地址。小红书短链跳转到访问验证。本轮没有验证这两站的无水印原件。
- **公开直链复测**　[同一批 18 条合成样本](https://github.com/2718056795-tech/iToolbox/tree/e72705e65035018eed4d43faeeec530d6cbd542a/Docs/MediaCheck)全部经 HTTPS 下载。在 Linux 上，16 份原件与输入逐字节相同。两种点播的结果与各自的原分片按序合并后逐字节相同。可运行 `bash scripts/check-media.sh --live e72705e65035018eed4d43faeeec530d6cbd542a` 复验。
- **断网与数据损坏**　测试时曾两次遇到公开样本服务器返回 503。第 37 版离线复测通过 18 项，首次在线复测 16 项通过，TIFF 和 MP4 暂时不可用。保持代码和链接不变再次运行，18 项全部通过。用确定的错误响应检查只重取失败分片、尊重服务器要求的间隔、不重试权限拒绝和取消、连续失败不发布残片。另用本地样本验证纯音频、只有节目表、截到一帧、丢失视频续包、第二段无画面，以及空白和零填充的视频数据块都被拒绝。用音轨在前的 4 秒测试视频分别合并 TS 和 fMP4，两份均复读到 40 帧画面和静音音轨。容器和时长校验不能代替逐帧解码。
- **离线格式回归**　以真实文件字节作为测试输入，16 种图片和视频格式均正确识别，导出文件与输入逐字节一致。5 个只有音轨的文件被拒绝，17 个有画面的视频通过容器检查，含视频轨排在音轨之后的样本。另有针对错误后缀、截断容器、失效作品、外站伪装地址、封面误取和受保护清单的测试。快手图集只使用构造响应测试。
- **设备边界**　从公开网站取回文件、在 iOS 模拟器使用合成响应写入测试相册、在 LiveContainer 真机完成整段操作是三种不同的验证。尚未在用户真机逐站验证。

## 实现依据

将 parse-video、yt-dlp 和 file-type 的部分解析、格式判断逻辑移植到 Swift。下表也列出了使用的在线接口、协议和仅供参考的项目。应用通过 URLSession 获取原件，使用系统文件与相册接口保存。无需部署下载中转站或安装 Python。可在「设置」查看[许可及改动](../Resources/Legal/NOTICE.txt)。

| 上游版本 | 所用部分 | 本地实现 |
|---|---|---|
| [wujunwei928/parse-video](https://github.com/wujunwei928/parse-video/tree/00e8e118c7c52e287b6b06858639ee86aab0579c/parser) · MIT | kuaishou.go、haokan.go、cctv.go 中的公开作品和媒体字段 | [ParseVideoExtractor.swift](../Core/ParseVideoExtractor.swift) |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp/tree/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor) · Unlicense | pinterest.py、streamable.py、bluesky.py 的公开数据请求和媒体选择 | [PinterestExtractor.swift](../Core/PinterestExtractor.swift)、[PublicPostExtractor.swift](../Core/PublicPostExtractor.swift) |
| [file-type](https://github.com/sindresorhus/file-type/tree/5c400da13d4c03aefa9604f6fccefbd1da6dc689/source) · MIT | index.js 与 detectors/ebml.js 的文件签名和容器判断，包括没有 ftyp 的旧式 QuickTime 文件 | [MediaTransfer.swift](../Core/MediaTransfer.swift) |
| FFmpeg n6.1.2 的 [AVI](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/avidec.c)、[MOV](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mov.c) 和 [Matroska](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/matroskadec.c) | 对照轨道类型和数据块的格式定义，检查原件是否包含视频。未打包 FFmpeg | [MediaTransfer.swift](../Core/MediaTransfer.swift) |
| [yt-dlp 的 fragment.py 与 http.py](https://github.com/yt-dlp/yt-dlp/tree/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/downloader) · Unlicense | 参考按分片重试的处理方式。只重试特定临时故障，无法恢复时放弃本次合并 | [MediaResolver.swift](../Core/MediaResolver.swift) |
| [RFC 8216](https://www.rfc-editor.org/rfc/rfc8216.html)、[H.222.0](https://www.itu.int/rec/T-REC-H.222.0) 与 FFmpeg 的 [MPEG-TS](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mpegts.c)、[MOV](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mov.c) | 核对节目表、视频包、时间戳和样本表字段含义。本机用 Swift 检查 TS 与 fMP4 结构和清单时长 | [TransportStream.swift](../Core/TransportStream.swift) · [HLSFragment.swift](../Core/HLSFragment.swift) |
| [muse-skill-scout](https://github.com/HUANG-J-J/muse-skill-scout/blob/9120a16265fd01f2ac7b5678e5f76dc9847eccd3/scout.py) · MIT | 借鉴按帖号查询 X 和辨认引用帖的流程。没有打包脚本、搜索代理或 API 密钥 | [MediaResolver.swift](../Core/MediaResolver.swift) |
| [FxEmbed](https://github.com/FxEmbed/FxEmbed/blob/0d4e9a66cacc315e1376e382df1ac79dc5cf5020/packages/atmosphere/src/providers/twitter/processor.ts) | 对照原帖、转发、引用和清晰度字段。只给 FxTwitter 接口发送帖号 | [TweetAttachments.swift](../Core/TweetAttachments.swift) |
| [MediaWiki Filepath](https://github.com/wikimedia/mediawiki/blob/a7916a7b1f35a3cae40745e2b692caf9ebff21ad/includes/Specials/SpecialFilepath.php) 和 [Redirect](https://github.com/wikimedia/mediawiki/blob/a7916a7b1f35a3cae40745e2b692caf9ebff21ad/includes/Specials/SpecialRedirect.php) | 对照原件路径和缩略图参数，使用文件名查询，不执行上游代码 | [CommonsExtractor.swift](../Core/CommonsExtractor.swift) |
| [MediaWiki Imageinfo](https://www.mediawiki.org/wiki/API:Imageinfo/en) | 通过官方文件信息接口查询标题、原件、大小和预览图 | [CommonsExtractor.swift](../Core/CommonsExtractor.swift) |
| [Mastodon Statuses](https://docs.joinmastodon.org/methods/statuses/#get) | 通过本站公开状态接口匹配附件和来源 | [MastodonExtractor.swift](../Core/MastodonExtractor.swift) |

解析只在用户主动操作后发起。分享页、跳转服务、公开接口和媒体服务器可以看到相应请求与出口地址。应用不读取登录 Cookie，不向这些网站发送本机文件，不尝试绕过登录、验证码或受保护播放。请只保存有权使用的内容。
