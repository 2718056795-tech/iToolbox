# 从链接保存图片和视频

在「文件 → 链接下载」粘贴网址或分享文案。点「解析链接」后，结果会在原输入框下展开。每次处理第一条网址，最多列出 100 项。单项默认选中，图集按原顺序排列。点缩略图勾选，点「预览」可左右翻看并调整选择。预览图和视频封面仅供挑选。

**保存到相册**会先下载所选原件，收到系统写入确认才计数。成功的条目会保留保存状态，重试时跳过。系统禁止添加照片、容器缺少权限说明，或所选视频只能作为文件保留时，用**存储到文件或分享所选**。保存前请保持应用在前台，替换链接或离开前导出需要的内容。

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
| X | 帖子图片、视频、动图 | 通过 FxTwitter 按帖子编号解析。动图原件为无声 MP4，可另存 GIF |
| 小红书、抖音 | 公开分享页中的图片、图集和视频 | 需要登录或访问验证时无法获取源文件。会跳过能识别的水印版本，无法清除画面内标识 |
| 其他网页 | 页面直接声明的媒体文件 | 只解析公开的 HTML 媒体标签、Open Graph 和结构化媒体数据。不会执行网页脚本或提取播放器内部资源 |
| HTTPS 直链 | 可识别的图片、视频和未加密点播 | 文件头需要与实际媒体匹配。需要登录、授权会话或超出限制的资源不可下载 |

哔哩哔哩在「笔记与转写 → 链接」中可尝试读取公开字幕。此功能不包含 B 站视频下载。此次未验证可稳定匿名下载的微博、B 站等页面不列入支持清单。

## 文件能存在哪里

| 输入 | 可用操作 |
|---|---|
| JPEG、PNG、GIF、WebP、HEIC、AVIF、TIFF、BMP | 校验内容后保留原件。可存入“文件”，相册接收能力以系统为准 |
| MP4、MOV、M4V、3GP、3G2 | 保存文件。系统能解码时可继续处理，语音转写和提取音频还需要音轨 |
| AVI、MKV、WebM | 通过系统分享保存原文件，使用兼容播放器打开。未内置额外解码器 |
| M3U8 | 合并连续、未加密的 TS 或带初始化段的 fMP4 点播。优先输出 MP4，系统无法转封装时可保留完整 TS 文件 |

每个原件限制为 512 MB。M3U8 最多 3000 段，单段不超过 32 MB。暂不处理直播、加密或受保护播放、分离音轨、时间轴不连续和按字节范围读取的清单。原件、转码副本和相册副本都可能占用本机空间。

## 这次实际核对了什么

以下是开发时的匿名样本结果。网站、地区、链接有效期和设备编码支持会影响结果。一条成功记录不能证明整个平台始终可用。

- **完整保存**　使用项目的 Swift 下载器，Pinterest 长链和短链分别保存 JPEG，Bluesky 保存 WebP。两份仓库自有的无声 MOV、MP4 经公开直链下载后逐字节相同。
- **公开播放地址与文件头**　快手 1 条、好看视频 2 条、Pinterest 1 条和 Streamable 2 条。6 个地址都返回 HTTP 206，检查到 ISO 媒体文件头，其中 5 个标为 isom，1 个为 M4V。只检查文件头，没有下载这些完整视频。
- **点播清单**　央视网两份清单有 9 和 13 段，Bluesky 一份有 5 段。均有结束标记，首尾分片均返回 TS 文件头。只检查公开清单和首尾文件头。另用两个本地生成的 4 秒无声样本，完整验证 TS 和 fMP4 分片合并与复读。
- **原有平台复测**　X 原图请求返回 JPEG 文件头。抖音样本只明确给出水印播放地址。小红书短链跳转到访问验证。本轮没有验证这两站的无水印原件。
- **离线格式回归**　以真实文件字节作为测试输入，16 种图片和视频格式均正确识别，导出文件与输入逐字节一致。5 个只有音轨的文件被拒绝，17 个有画面的视频通过容器检查，含视频轨排在音轨之后的样本。另有针对错误后缀、截断容器、失效作品、外站伪装地址、封面误取和受保护清单的测试。快手图集只使用构造响应测试。
- **设备边界**　从公开网站取回文件、在 iOS 模拟器使用合成响应写入测试相册、在 LiveContainer 真机完成整段操作是三种不同的验证。尚未在用户真机逐站验证。

## 实现依据

将这些已有项目的选定模块移植到 Swift，保留应用原有的 URLSession、文件和相册流程。无第三方下载中转站或通用 Python 运行时。可在「设置」查看[许可及改动](../Resources/Legal/NOTICE.txt)。

| 上游版本 | 所用部分 | 本地实现 |
|---|---|---|
| [wujunwei928/parse-video](https://github.com/wujunwei928/parse-video/tree/00e8e118c7c52e287b6b06858639ee86aab0579c/parser) · MIT | kuaishou.go、haokan.go、cctv.go 中的公开作品和媒体字段 | [ParseVideoExtractor.swift](../Core/ParseVideoExtractor.swift) |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp/tree/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor) · Unlicense | pinterest.py、streamable.py、bluesky.py 的公开数据请求和媒体选择 | [PinterestExtractor.swift](../Core/PinterestExtractor.swift)、[PublicPostExtractor.swift](../Core/PublicPostExtractor.swift) |
| [file-type](https://github.com/sindresorhus/file-type/tree/5c400da13d4c03aefa9604f6fccefbd1da6dc689/source) · MIT | index.js 与 detectors/ebml.js 的文件签名和容器判断，包括没有 ftyp 的旧式 QuickTime 文件 | [MediaTransfer.swift](../Core/MediaTransfer.swift) |
| FFmpeg n6.1.2 的 [AVI](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/avidec.c)、[MOV](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/mov.c) 和 [Matroska](https://github.com/FFmpeg/FFmpeg/blob/n6.1.2/libavformat/matroskadec.c) | 对照轨道类型和数据块的格式定义，检查原件是否包含视频。未打包 FFmpeg | [MediaTransfer.swift](../Core/MediaTransfer.swift) |
| [FxTwitter](https://github.com/FixTweet/FxTwitter) | 只给第三方公开接口发送 X 帖子编号 | [MediaLink.swift](../Core/MediaLink.swift) |

解析只在用户主动操作后发起。分享页、跳转服务、公开接口和媒体服务器可以看到相应请求与出口地址。应用不读取登录 Cookie，不向这些网站发送本机文件，不尝试绕过登录、验证码或受保护播放。请只保存有权使用的内容。
