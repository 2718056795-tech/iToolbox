# 下载自测

用仓库里的合成样片测试，不用提供个人照片或平台账号。在 iPhone 上长按下表链接，复制网址，再粘贴到「文件 → 链接下载」。完成后到相册或“文件”打开副本，确认图片、时长和画面。

## 先试这四条

| 复制链接 | 查看结果 |
|---|---|
| [GIF 动图](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.gif) | 保存到相册，点开可看到白点绕圆周移动 |
| [无声 MP4](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/UITests/Video/ITBCaptions.mp4) | 可提取画面字幕，先后显示 OCEAN GARDEN、SUMMER LIGHT。没有声音可提取 |
| [WebM 视频](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.webm) | 点分享按钮存到“文件”，由兼容播放器打开。时长 4 秒 |
| [M3U8 点播](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/frag/playlist.m3u8) | 合并初始化段和 4 个视频片段，得到 4 秒无声 MP4 |

## 其余格式

| 类型 | 复制链接 |
|---|---|
| 静态图片 | [JPEG](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.jpg) · [PNG](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.png) · [WebP](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.webp) · [HEIC 纯红色卡](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/solid.heic) · [AVIF](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.avif) · [TIFF](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.tif) · [BMP](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.bmp) |
| 视频文件 | [MOV](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/Orbit.mov) · [M4V](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.m4v) · [3GP](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.3gp) · [3G2](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.3g2) |
| 保存为文件 | [AVI](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.avi) · [MKV](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/orbit.mkv) |
| TS 点播 | [M3U8 清单](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/MediaCheck/ts/playlist.m3u8) · 4 段共 4 秒。系统无法转封装时，保存原始 TS 到“文件” |

直接下载与平台分享页解析是两步不同的检查。上述链接由 GitHub 提供，网络需要能访问 raw.githubusercontent.com。某个分享页单独失败时，请核对公开权限和[可用范围](../Downloads.md)。

## 怎样核对成品

| 样本 | 应看到的结果 |
|---|---|
| GIF | 90 × 120，24 帧 |
| HEIC | 128 × 96，纯红色 |
| 其余 6 张静态图片 | 120 × 160 |
| MP4 字幕样片 | 960 × 540，2 秒、16 帧，无音轨 |
| AVI | 120 × 160，4 秒、40 帧 |
| MOV、M4V、3GP、3G2、MKV、WebM 和两份点播 | 240 × 320，4 秒、40 帧 |

下载器按原件字节核验。本轮还用 ImageMagick 单独读取了图片，用 FFmpeg 解码了每份测试视频和两份合并结果。iPhone 的相册接收能力和原生播放能力要分别检查。

## 复验方法

样本均为本项目的测试数据。轨道样片由 FFmpeg 7.1.5 从 [Orbit.mov](../Orbit.mov) 转换，其余是纯色图和[无声字幕视频](../../UITests/Video/ITBCaptions.mp4)。不随 IPA 打包。

仓库根目录运行 `bash scripts/check-media.sh` 可用当前 Swift 下载器离线检查 18 项。用 `bash scripts/check-media.sh --live <含样本的完整提交号>` 则通过 HTTPS 读取同版本的公开样本。两种模式都逐字节比对 16 种原件，核对点播片段与顺序。macOS 若将 TS 转成 MP4，会改为检查结果的视频轨和时长。需要 Swift 6.2 或兼容版本的编译器。
