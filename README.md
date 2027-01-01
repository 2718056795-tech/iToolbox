# Bench · iToolbox iPhone 开发版

第 74 版为工作流的「核对表格」补充当前输出格式的辅助功能值。详见[第 73 版实测记录和第 74 版复核项](Docs/Build73.md#第-73-版首次构建与复查)。

**[第 73 版 · 改动范围与操作说明](Docs/Build73.md)**　保留原来的分类图标配色和 PDF 转 Word 引擎。单份 PDF 在预览里点「继续处理」，可以直接压缩、加水印、手写签名、制作可搜索 PDF，或转为 Word、图片式 PPTX、JPG。

「文件 → 提取表格」可直接打开 CSV、TSV 和普通 XLSX，核对后另存。需要保留编号前导零时，优先选择文本列 XLSX。相机、图片或 PDF 扫码结果也可以导出 Excel。笔记新增 A4 PDF 导出。

误删本地副本后，先看「本地副本 → 更多 → 回收站」。回收站仍占空间，永久删除无法撤销。批量手写签名前请核对份数和每份文件的目标页。

第 72 版在 PDF 导入区保留两个独立的文字按钮「选择 PDF」和「按文件夹筛选」，窄屏或大字号可分行。

[第 71 版改动和验收要点](Docs/Build71.md)　「工具 → 图像识别 → 识别二维码与条码 → 相机扫码」可直接识别。单份 PDF 结果可以直接分享或继续压缩。

在「文件 → 笔记与转写 → 文档」点「选择文档」。选中一份，确认勾选后点系统「打开」。如果希望点文件就打开，可以在「设置 → 笔记与转写 → 打开文档」选「轻点即打开」。该设置只影响笔记的文档入口。

工作流中选择「表格核对与导出」后可直接编辑单元格。先看 CSV 预览再返回，继续核对时应保留刚改过的值和所选格式。预览不会自动保存，确认内容后再点「保存副本」。

在「文件」中选择「PDF 工具 → PDF 转图片」，导出多页 JPG 或 PNG 后可直接填写文件名前缀。首个文件的完整预览会跟随输入更新。留空保留原名。保存本地副本和分享使用相同编号。

本轮重点核对首次导入、图文 Word、表格金额、扫描页和工作流。Excel 默认保留带货币符号的金额、百分比和科学计数法原文。要参与计算，可在核对页打开数值开关。支持前置常用货币符号和两位小数，原币种不换算。预览后返回可以继续修改。

按文件夹筛选时，如果文件夹响应较慢，可继续等待或点「重新读取」。重新读取沿用当前授权，不会导入或删除文件。

Excel 导出时，每张表分别设置 A4 打印方向。普通宽表尽量把最右侧金额列和同一行的其他列一起打印。长表可以向下分页，极宽表可以横向分多页。含小数点且分组正确的金额会按本机区域显示千位分隔符。

**[第 70 版解压专家多格式解压与本地副本重构](Docs/Build70.md)** · [第 69 版更名为 Bench 并更换纯矢量三态图标](Docs/Build69.md) · [第 68 版修复跟随系统外观实时切换](Docs/Build68.md) · [第 67 版苹果原生大标题与搜索栏修复](Docs/Build67.md) · [第 66 版全站原生 UI 收口与对比度统一](Docs/Build66.md) · [第 65 版原生 UI 细节打磨与 PDF 工具检索](Docs/Build65.md) · [第 64 版高兼容度直出式 PDF 转 Word 引擎](Docs/Build64.md) · [第 63 版苹果原生实心方标配色](Docs/Build63.md) · [第 62 版分类重构与复核](Docs/Build62.md) · [GitHub 125 项参考总目](Docs/GitHubReferences.md) · [第 61 版 Word 与 Excel](Docs/Build61.md) · [第 60 版文档选取](Docs/Build60.md) · [第 59 版文件夹读取](Docs/Build59.md) · [接手清单](HANDOFF.md) · [开发记录](Docs/AI_REVIEW_LOG.md) · PR #1 中的改动尚未合入 dev。下方旧下载链接对应各自标出的版本。

**PDF 转 Word**　在「文件 → PDF 工具 → 格式转换」选择「图文混排」。默认使用高兼容度离线直出引擎直接重建中/日/英可编辑文字、表格、矢量线条与图标；如需启用逐像素防隐字校验，可在转换前打开「严格防隐字校验」。导出后可切回原 PDF 对照标题、图案、金额与页脚。纯扫描件或仅含不可见 OCR 文字层时会自动提示，可改用「整页识字」。

**核对打印效果**　图文混排会尽量保留栏头留白、页脚白字和文字附近的插图。数量和金额分别排入对应列。遇到可能改变金额正负的图形或无法确认哪些字可见的裁剪区域，会保留相关画面。请对照原件核对数字与符号。在「排版与打印 → 统一页面尺寸」打开一份 PDF，点「直接打印当前 PDF」即可使用原纸型。需要调整尺寸时，先生成副本再打印。

**多图交付**　在「文件 → PDF 工具 → 多图转 PDF」选图，再点「调整顺序、纸张与大小」。预览时可以改名，点「保存副本」后分享。返回上一级也可分享同一份文件。「PDF 转图片」支持预览每张图、单独分享或按同一前缀保存整批。

**扫描和表格**　针对斜拍的单张纸，可以开启「自动校正纸张边缘」。多页 TIFF 按原页序处理。提取表格时可以查看其他候选金额，先解除冲突合并，再导出可编辑的表格。

**更换文件**　文件夹内勾选的原件被同名文件替换后，请重新选择。图片或视频换入失败时，先前的结果仍可打开或分享。想沿用旧图，请点「继续使用上次的原件」。改名或改压缩目标不会自动同意重新处理旧图。

**批量压缩**　每个 PDF 独立计算目标。结果中可查文件名、字节数和超限情况。纯扫描件会尝试不同分辨率和质量。原件中只有一小块是票据或二维码时，保留原有细节，避免整页降采样。

适用于 **iOS 17.0 及以上的 iPhone**。用 Swift、SwiftUI、Swift Charts 与 SF Symbols 实现。iOS 26 起使用系统 Liquid Glass，旧系统使用原生导航和控件。免费、无广告、无需应用账号。目标设备为 iPhone 15 Pro Max，**iOS 27.3 及具体充电器仍待真机验证**。

[下载 dev 开发构建](https://github.com/2718056795-tech/iToolbox/actions/workflows/dev.yml?query=branch%3Adev) · [模拟器测试](https://github.com/2718056795-tech/iToolbox/actions/workflows/dev-ui.yml?query=branch%3Adev) · [43 项进度和限制](FEATURES.md) · [界面规范](Docs/Design.md) · [手机指南](Docs/Guide.pdf) · [开源功能取舍和样本测试](Docs/TechnologyOptions.md) · [GitHub 125 项参考总目](Docs/GitHubReferences.md) · [历史参考清单](Docs/References.md) · [开源许可与改动](Resources/Legal/NOTICE.txt)

**第 50 版文件导入**　「选择 PDF」「选择文档」直接打开系统「文件」。需要先看符合格式的文件时，点「按文件夹筛选」。从系统拷贝的文件可用「粘贴」。[操作和实测](Docs/Import50.md)

**保留压缩包目录**　在「文件 → 工作流」里把解压和压缩相邻放置，子目录与空目录随文件一并保留。只想展开到「文件」可在解压完成后点「按原目录导出到文件」。

**第 63 版苹果原生实心方标配色**　保留纯净系统分组表面、蓝色主操作与 iOS 26 Liquid Glass，去除卡片渐变与彩色描边；统一全部工具入口为 iOS 设置风 6 组明快苹果实心圆角方标（保留全部原有 SF Symbols），并确保浅/深/增强对比度下文本与图标均满足 WCAG 规范。右上角「设置」可切换浅色、深色或跟随系统并查看当前版本号。[第 63 版复核](Docs/Build63.md) · [第 62 版复核](Docs/Build62.md) · [第 49 版历史配色记录](Docs/Colors49.md)

**文档工具**　「文件 → PDF 工具 → PDF 转 Word」默认使用图文混排，也可选择仅文字、整页识字或整页图片。已导入文档时也可以从导出菜单处理选页。照片在「工具 → 批量识字」或「文件 → 工作流 → 图片识字转 Word」处理。需要改表格里的数字时，点「文件 → 提取表格 → Word」，对照原图逐格核对再导出。整页图片不能逐字编辑。[转换与 GitHub 调研](Docs/ConversionResearch.md) · [更多原生候选](Docs/NativeConversionCandidates.md)

**文件与工具页**　文件页分为「文件与传输」（本地副本、无线 U 盘）、「文档处理」（PDF 工具、笔记与转写、提取表格）与「扫描与归档」（扫描文稿、证件排版、工作流）；工具页承接「媒体与下载」「图像识别」「附近设备」与「3D 与光学」。两页均支持跨页检索与长按收藏。[操作与限制](Docs/Workshop.md) · [100 项矩阵](Docs/DocumentMatrix.md) · [本机测试样本](Docs/WorkshopCheck.zip) · [测试记录](Docs/WorkshopTests.md)

[竞品与交互依据](Docs/CompetitorAnalysis.md) · [文档需求](Docs/ProductRequirements.md) · [后续工作](Docs/FeatureRoadmap.md) · [依赖许可](Docs/Dependencies.md)

底栏有三个入口，各自保留页面位置和导航记录。右上角齿轮可设置外观。

| 充电 | 文件 | 工具 |
|---|---|---|
| 输入功率、充电头、温度与热状态、充电历史和报告 | 本地副本、无线 U 盘、PDF 工具（含图片互转）、笔记与转写、提取表格、扫描文稿、证件排版、工作流 | 链接下载、按大小压缩、视频转 GIF/抠图等媒体转换、批量识字、识别二维码与条码、蓝牙扫描、NFC 标签、3D 文件、光学文件 |

充电页的曲线图下直接显示充电器摘要，日常查看无需点开。第一行优先显示有效名称或产品描述，也可显示厂商、型号。下一行显示连接方式和协商档位，例如「USB-C · 9 V × 3 A」。右侧标出「协商上限 27 W」，上方大数字仍是手机端的实际输入。缺少身份时，只展示能读到的连接信息和档位。没有协商档位时，仅将设备返回的 Watts 标为「上报功率」。点摘要可原地展开握手详情，再点一次收起。

展开「温度与功率对比」可查看两条同步曲线。滑块只覆盖已有样本。「本次监测」按平均输入、峰值输入和输入能量排列。点「备注、事件与报告」查看完整统计。报告可切换文字与图片，分享时发送脱敏图片。

无线 U 盘离页后会停止传输，蓝牙扫描也会在离页时停止。兼容版隐藏 NFC 和系统扩展入口。蓝牙及无线 U 盘需要安装环境提供相应的权限说明。

界面采用系统字体与分组背景，参照 Apple 的[颜色](https://developer.apple.com/design/human-interface-guidelines/color/)与[材质](https://developer.apple.com/design/human-interface-guidelines/materials)指南。文件页与工具页在大字号下改用单列，文档处理和批量保存的操作栏避开系统底栏。深色模式适配暗色表面，保留系统导航和玻璃控件。功率数字随读数滚动，接通电源时闪电图标轻弹。曲线只在连续采样时平滑更新。点充电头卡片可以原地展开和收起握手信息。底栏切换时保持页面原位，按下卡片、完成转换或保存时有轻量反馈。开启系统「减弱动态效果」或低电量模式、应用不在前台时，会停用这些自定义动效。

## 通过链接导入 LiveContainer

在 LiveContainer 的应用列表点「＋」，选择从链接导入，粘贴下面的完整地址。无需登录 GitHub 或解压。

`dev` 每次推送并完成打包校验后，会更新滚动预发布。下面两个地址不用登录，可直接复制到 LiveContainer、SideStore 或 AltStore：

```text
https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-compatible.ipa
https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-standalone.ipa
```

同一次构建还会留下 `dev-b<构建号>-<短提交>` 预发布，便于回看某一版。校验文件是同一发布里的 `SHA256SUMS.txt`。指向 `dev` 的拉取请求只跑测试，不发布安装包。

仓库里仍保留旧的固定文件地址，便于对照历史版本：

```text
https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Downloads/iToolbox-compatible.ipa
```

这是 [0.3.29（49）兼容版开发构建（747e76f）](https://github.com/2718056795-tech/iToolbox/actions/runs/51964842494)，未签名、无扩展，需先配置好 LiveContainer。文件大小为 9,117,584 字节，SHA-256 为 `943876327533513e364098611f14eb74e40e72ea4d99d81c51698b5d3d734134`。

**测试范围**　已核对安装包结构与版本。iOS 27 真机与 LiveContainer 仍待验证。「笔记与转写」里选择 TXT 或 PDF 后若停在系统「文件」，请退出选择器，改用「按文件夹筛选」。[详情和失败截图](Docs/Colors48.md#后续截图发现的问题)

上方地址随 dev 版本更新。也可以复制 [0.3.29（49）固定地址](https://raw.githubusercontent.com/2718056795-tech/iToolbox/725804ced97a5d8316728f7aca162dc4ebefbada/Downloads/iToolbox-compatible.ipa)。如需回退，可用 [0.3.27（47）固定地址](https://raw.githubusercontent.com/2718056795-tech/iToolbox/b3d0f0370f34ec8037ac262bd69119449f45e177/Downloads/iToolbox-compatible.ipa)。此前构建有 [第 44 版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/6ab310d0d2fbc3a08de56676ce5fcdc22f915282/Downloads/iToolbox-compatible.ipa)、[第 43 版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/0c00f665d3a53e66eeb0895e7795d963df625eb2/Downloads/iToolbox-compatible.ipa)、[第 42 版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/1838a9cd5e76c87f41831279e69123aab233fa78/Downloads/iToolbox-compatible.ipa)、[第 41 版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/b1916565d0edadd91efedc503ef765c206a4acb6/Downloads/iToolbox-compatible.ipa)和[第 40 版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/e73c7956d6ebf88bf4acea163feea57e6a7b2032/Downloads/iToolbox-compatible.ipa)。

在「工具 → 光学文件」选 Zemax 只导入 `.zmx`，选 CODE V 只导入 `.seq`。光学与 3D 文件均直接调用系统「文件」，每次选择一份。查看[导入与筛选步骤](#导入文件与筛选格式)，或用[五份混合样本](Docs/Check0312.zip)试用[专业工具与文档导出](#试用专业工具与文档导出)。[验收记录](FEATURES.md) · [回退到 0.3.22](https://raw.githubusercontent.com/2718056795-tech/iToolbox/aaf9140357c0dfa5db7f0430830211b868c63384/Downloads/iToolbox-compatible.ipa)

## 界面预览

**第 48 版文件页**　iPhone 15 Pro Max 模拟器，iOS 26.5。更多操作在下方，滚动可见。[新旧配色原图与对比度实测](Docs/Colors48.md)

|文件|PDF 工具|表格导出 Word|
|:---:|:---:|:---:|
|[![文件](Docs/Screens/Colors48/Workshop-Home.png)](Docs/Screens/Colors48/Workshop-Home.png)|[![PDF 工具](Docs/Screens/Colors48/Workshop-PDF.png)](Docs/Screens/Colors48/Workshop-PDF.png)|[![表格导出 Word](Docs/Screens/Colors48/Table-Word.png)](Docs/Screens/Colors48/Table-Word.png)|

<details>
<summary>第 43 版界面存档，旧入口已合并</summary>

**第 43 版界面存档**　iPhone 15 Pro Max 模拟器，iOS 26.5。按阅读方向分别调整四边，表格用三角符号标出低置信度结果，文件大小未变时省去重复对比。[查看原图及测试结果](Docs/WorkshopTests.md)。

| 文档工坊 | 调整图片顺序 | 工作流 |
|:---:|:---:|:---:|
| [![文档工坊](Docs/Screens/Workshop43/Home.png)](Docs/Screens/Workshop43/Home.png) | [![调整图片顺序](Docs/Screens/Workshop43/Order.png)](Docs/Screens/Workshop43/Order.png) | [![工作流](Docs/Screens/Workshop43/Flows.png)](Docs/Screens/Workshop43/Flows.png) |

</details>

**第 41 版的页内切换**　按住「实体」往「线框」滑，文字会随滑块逐渐变色，松手才切换显示方式。也可以直接轻点选项。Lens Data、笔记和视频转 GIF 等页面使用同一控件。iOS 26 起采用系统透明玻璃。开启「降低透明度」或「增强对比度」时改用实色，开启「减弱动态效果」或低电量模式时关闭回弹和缩放。

| 实体 · 向左拖回 | 线框 · 向右拖动 | 视频转 GIF · 浅色 |
|:---:|:---:|:---:|
| [![实体](Docs/Screens/CADGlassSolid.png)](Docs/Screens/CADGlassSolid.png) | [![线框](Docs/Screens/CADGlassWireframe.png)](Docs/Screens/CADGlassWireframe.png) | [![每秒帧数](Docs/Screens/GIFGlass.png)](Docs/Screens/GIFGlass.png) |

以上为 iPhone 15 Pro Max 模拟器上的松手后画面。也可对照 Lens Data 同一「面型」选项的[第 40 版](Docs/Screens/GlassShape.png)和[第 41 版](Docs/Screens/LensGlass41.png)。

### 第 40 版界面存档

下图是 [0.3.23（40）模拟器实测](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769) 中的原始画面，来自 iPhone 15 Pro Max 模拟器的[充电与专业工具](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769/job/160474042483)、[文件与工具导航](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769/job/160474042182)、[文件导入](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769/job/160474042462)和[媒体处理](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769/job/160491370894)。测试使用示例文件与合成图集，安装包不含这些演示数据。充电器、功率曲线和报告为模拟器合成测试数据，仅用于验证排版与操作。实际设备缺少读数时留空。点图片可查看原图。

| 充电 | 文件 | 工具 |
|:---:|:---:|:---:|
| [![充电](Docs/Screens/AdapterShort.png)](Docs/Screens/AdapterShort.png) | [![文件](Docs/Screens/FileTools.png)](Docs/Screens/FileTools.png) | [![工具](Docs/Screens/Tools.png)](Docs/Screens/Tools.png) |

<details>
<summary>展开握手、未知充电器、窄屏、辅助字号与报告</summary>

| 未返回充电器名称 | 辅助字号 | 320 点内容宽度 |
|:---:|:---:|:---:|
| [![未返回充电器名称](Docs/Screens/Charge.png)](Docs/Screens/Charge.png) | [![辅助字号](Docs/Screens/ChargeLarge.png)](Docs/Screens/ChargeLarge.png) | [![320 点内容宽度](Docs/Screens/ChargeNarrow.png)](Docs/Screens/ChargeNarrow.png) |

| 展开握手信息 | 没有充电读数 | 脱敏报告图片 |
|:---:|:---:|:---:|
| [![展开握手信息](Docs/Screens/AdapterDetails.png)](Docs/Screens/AdapterDetails.png) | [![没有充电读数](Docs/Screens/ChargeNoInput.png)](Docs/Screens/ChargeNoInput.png) | [![脱敏报告图片](Docs/Screens/Report.png)](Docs/Screens/Report.png) |

</details>

<details>
<summary>三维旋转、光线、图层与 Lens Data</summary>

| STEP 与光线 | 水平拖动后 | 图层选择 |
|:---:|:---:|:---:|
| [![STEP 与光线](Docs/Screens/CADBeam.png)](Docs/Screens/CADBeam.png) | [![水平拖动后](Docs/Screens/CADTurn.png)](Docs/Screens/CADTurn.png) | [![图层选择](Docs/Screens/CADLayers.png)](Docs/Screens/CADLayers.png) |

| 只看光线 | 3D 装配 | 单独查看零件 |
|:---:|:---:|:---:|
| [![只看光线](Docs/Screens/CADRays.png)](Docs/Screens/CADRays.png) | [![3D 装配](Docs/Screens/CAD.png)](Docs/Screens/CAD.png) | [![单独查看零件](Docs/Screens/CADLens.png)](Docs/Screens/CADLens.png) |

| 2D 截面与面表 | 通光与机械半径 | 选中面详情 |
|:---:|:---:|:---:|
| [![2D 截面与面表](Docs/Screens/Optics.png)](Docs/Screens/Optics.png) | [![通光与机械半径](Docs/Screens/OpticsAperture.png)](Docs/Screens/OpticsAperture.png) | [![选中面详情](Docs/Screens/OpticsDetail.png)](Docs/Screens/OpticsDetail.png) |

| 处方 · 等宽居中 | 口径 · 保留已选面 | 面型 · 深色 |
|:---:|:---:|:---:|
| [![处方 · 等宽居中](Docs/Screens/GlassPrescription.png)](Docs/Screens/GlassPrescription.png) | [![口径 · 保留已选面](Docs/Screens/GlassAperture.png)](Docs/Screens/GlassAperture.png) | [![面型 · 深色](Docs/Screens/GlassShape.png)](Docs/Screens/GlassShape.png) |

| 镜组与全范围 | 选择光线视场 |
|:---:|:---:|
| [![镜组与全范围](Docs/Screens/OpticsFull.png)](Docs/Screens/OpticsFull.png) | [![选择光线视场](Docs/Screens/OpticsFields.png)](Docs/Screens/OpticsFields.png) |

| Zemax 截面 | CODE V 截面 |
|:---:|:---:|
| [![Zemax 截面](Docs/Screens/ZemaxResult.png)](Docs/Screens/ZemaxResult.png) | [![CODE V 截面](Docs/Screens/CodeVResult.png)](Docs/Screens/CodeVResult.png) |

</details>

<details>
<summary>文件下载、转写与媒体处理</summary>

| 勾选原图 | 预览图片 | 提取画面字幕 |
|:---:|:---:|:---:|
| [![勾选原图](Docs/Screens/Gallery.png)](Docs/Screens/Gallery.png) | [![预览图片](Docs/Screens/GalleryPreview.png)](Docs/Screens/GalleryPreview.png) | [![提取画面字幕](Docs/Screens/ScreenCaptions.png)](Docs/Screens/ScreenCaptions.png) |

| 选择引用帖附件 | 预览来源 | 仅保存所选附件 |
|:---:|:---:|:---:|
| [![选择引用帖附件](Docs/Screens/DownloadQuote.png)](Docs/Screens/DownloadQuote.png) | [![预览来源](Docs/Screens/QuotePreview.png)](Docs/Screens/QuotePreview.png) | [![仅保存所选附件](Docs/Screens/QuoteSaved.png)](Docs/Screens/QuoteSaved.png) |

| 选取视频片段 | 预览 GIF | 保存到相册 |
|:---:|:---:|:---:|
| [![选取视频片段](Docs/Screens/GIFEditor.png)](Docs/Screens/GIFEditor.png) | [![预览 GIF](Docs/Screens/GIFResult.png)](Docs/Screens/GIFResult.png) | [![保存到相册](Docs/Screens/GIFSaved.png)](Docs/Screens/GIFSaved.png) |

| 无线 U 盘选取结果 | 提取表格为 Excel | 思维导图 |
|:---:|:---:|:---:|
| [![无线 U 盘选取结果](Docs/Screens/DriveSelection.png)](Docs/Screens/DriveSelection.png) | [![提取表格为 Excel](Docs/Screens/Excel.png)](Docs/Screens/Excel.png) | [![思维导图](Docs/Screens/MindMap.png)](Docs/Screens/MindMap.png) |

| 整理 PDF | 可搜索 PDF | 时间轴笔记 |
|:---:|:---:|:---:|
| [![整理 PDF](Docs/Screens/PDF.png)](Docs/Screens/PDF.png) | [![可搜索 PDF](Docs/Screens/SearchablePDF.png)](Docs/Screens/SearchablePDF.png) | [![时间轴笔记](Docs/Screens/Timeline.png)](Docs/Screens/Timeline.png) |

| Whisper 模型 | 本机录音转写 | 视频右声道转写 |
|:---:|:---:|:---:|
| [![Whisper 模型](Docs/Screens/WhisperInstalled.png)](Docs/Screens/WhisperInstalled.png) | [![本机录音转写](Docs/Screens/WhisperRecording.png)](Docs/Screens/WhisperRecording.png) | [![视频右声道转写](Docs/Screens/WhisperMovie.png)](Docs/Screens/WhisperMovie.png) |

| 抠图和换背景 | 核对 CSV 导出 |
|:---:|:---:|
| [![抠图和换背景](Docs/Screens/Cutout.png)](Docs/Screens/Cutout.png) | [![核对 CSV 导出](Docs/Screens/CSV.png)](Docs/Screens/CSV.png) |

</details>

## 用 Windows 下载并侧载

1. 在浏览器登录 GitHub，打开上面的开发构建，选中 dev 分支对应提交的成功任务。在页面下方的 Artifacts 下载所需 ZIP。构建有保留期，过期后需要重新构建。应用本身无需 GitHub 账号。
2. 在 Windows 解压外层 ZIP，保留里面的 .ipa 文件。若要校验，在 PowerShell 运行 `Get-FileHash .\iToolbox-compatible.ipa -Algorithm SHA256`，与该次任务 build-logs 中 compatible.log 末尾的 SHA-256 对照。
3. 通过 iCloud Drive 等自选方式把 IPA 放进 iPhone 的“文件”。未签名 IPA 不能直接点击安装。
4. **LiveContainer + SideStore 合体版建议选 iToolbox-compatible**。在 LiveContainer 的应用列表点添加，选择 IPA，按当前版本的签名或运行配置导入，启动 iToolbox。无需另装扩展。容器共享宿主权限，私有传感器、蓝牙或局域网可能受限。可用同一兼容包在 SideStore 内通过“我的 App”添加并独立重签，用来区分容器限制与系统限制。
5. **独立安装并保留系统显示选 iToolbox-standalone**。主应用、小组件和分享扩展都要签名，签名器必须保留扩展、正确改写标识，并能匹配下文的 App Group 和 NFC 权限。若提示移除扩展、描述文件不匹配或当前账号不支持这些能力，请改用兼容版。按系统提示处理开发者模式和信任，使用个人签名时注意有效期和刷新。

| 能力 | compatible | standalone |
|---|---|---|
|文档工具与本地副本|支持向外分享，扫描取决于宿主相机权限|额外支持通过系统分享扩展接收图片、PDF、ZIP|
|前台监测、历史、媒体和局域网传输、BLE|支持，受系统/容器权限影响|支持，受系统权限影响|
|充电头、输入电流和电池温度|取决于系统暴露的私有数据|同样无法保证|
|NFC NDEF 读写|不显示入口|需真机、兼容标签和 NFC 签名权限|
|锁屏、灵动岛、桌面小组件|无扩展|需保留 WidgetKit 扩展，灵动岛还需要支持的机型|

## 从分享链接保存视频和图片

第一次使用时，可长按复制[GIF 直链](https://raw.githubusercontent.com/2718056795-tech/iToolbox/e72705e65035018eed4d43faeeec530d6cbd542a/Docs/MediaCheck/orbit.gif)或[四秒 M3U8 点播](https://raw.githubusercontent.com/2718056795-tech/iToolbox/e72705e65035018eed4d43faeeec530d6cbd542a/Docs/MediaCheck/frag/playlist.m3u8)试用。[全部 18 条测试链接](Docs/MediaCheck/README.md)

1. 打开「文件 → 链接下载」，输入网址或粘贴整段分享文案。仅处理第一条网址。可尝试 X、维基共享资源、mastodon.social、快手、好看视频、央视网、Pinterest、Bluesky、Streamable、小红书和抖音的公开链接，也可粘贴媒体直链或明确提供媒体地址的网页。[逐站支持范围和本轮实测](Docs/Downloads.md)
2. 点「解析链接」。输入框始终保留，结果在下方展开。只有一项时自动勾选，引用帖附件除外。图集可点缩略图勾选或全选。点「预览」或长按缩略图，左右轻扫看完整构图，点「选择此项」同步勾选。视频预览显示封面。一次最多列出 100 项。预览和原件分开获取，没有封面或加载失败时仍可选择。换链接后，在新结果出现前可点「恢复上一条」找回之前的选择。
3. 点「保存到相册」，允许添加照片后会自动下载所选原件并保存。也可点分享按钮存到「文件」。相册权限被拒绝时可打开系统设置。如果使用容器，请检查宿主的照片权限。重复保存时跳过已成功添加的项目。下载时请保持应用在前台，返回上一级前保存需要的文件。单个文件最多 512 MB。
4. 勾选后点「继续处理所选」。待处理的原件只在本页下载一次，可以跳过「保存到相册」。点返回可继续处理同一批内容。

| 选择 | 可继续做什么 |
|---|---|
| 一段视频 | 截取 GIF、转写语音、提取画面字幕或提取音频。确认没有音轨后隐藏语音、音频操作。X 动图不提供语音选项。仅能导出原件的格式可存到「文件」或传给电脑 |
| 一张或多张图片 | 批量识字、合成 PDF。合并时按原帖顺序排列 |
| 视频、图片或混合内容 | 发送到无线 U 盘。核对文件后另点「开启临时会话」才会对局域网开放。最多 32 项、单项 64 MiB、合计 256 MiB |

小红书、抖音优先取无平台水印的原图和播放源，忽略已知带水印的分享版本。预览图不用于导出。平台可能不提供原件或动态变更地址，无法保证每条链接都无水印。作者已经嵌入画面的署名或标识会保留。

仅保存你有权下载的公开内容。下载工具只请求 HTTPS 公网域名，HTTP 链接会尝试升级到 HTTPS。需要登录、链接过期、网站限制访问或页面结构变化时可能无法解析。受保护播放的内容不支持下载。

- **X 引用帖**　主帖和直接引用的公开附件分组显示。可在预览中核对来源，再勾选需要的内容。「笔记与转写 → 链接」不会自动取用引用帖的视频。
- **维基共享资源**　粘贴文件页，如 [Example.jpg](https://commons.wikimedia.org/wiki/File:Example.jpg)。下载时核对原件大小。
- **Mastodon**　支持 `mastodon.social` 本站公开原帖的图片、视频和动图。不处理跨站附件、转嘟或敏感帖。
- **X 动图**通常以循环播放的 MP4 提供。下载后可直接保存 MP4，也可点「另存为 GIF」并单独分享或存入相册。转换会按完整时长抽取最多 80 帧，缩小分辨率并移除声音，保留 MP4 原件。
- **M3U8** 可直接粘贴公开、未加密的 HLS 点播清单。自动选择带有音视频的高画质版本，支持 MPEG-TS 和带独立初始化段的 fMP4。最多 3000 个分片，每段不超过 32 MB。遇到部分临时网络故障时只重试当前分片，最多两次。会检查视频轨、数据长度和时长，缺片时停止。合并后尝试输出 MP4，系统无法转封装时保留经检查的原始 TS，可存储到「文件」用兼容播放器打开。暂不支持直播、加密或 DRM、分离音轨、按字节范围取片及分片不连续的清单。
- **媒体直链** 支持 JPG、PNG、GIF、WebP、HEIC、AVIF、TIFF、BMP，以及 MP4、MOV、M4V、3GP、3G2。AVI、MKV、WebM 以及系统无法解码但容器可校验的视频，可保留原件并通过分享菜单存到「文件」。

**本轮实测**　18 个自有测试链接在本地和 HTTPS 下均逐个完成校验。另完整保存了 Pinterest 和维基共享资源各两张原图、Bluesky、X 和 mastodon.social 各一张原图，以及一个 X 动图的无声 MP4。X 引用样本识别出主帖、引用帖各一条视频，核对了媒体地址和清晰度列表。快手、好看视频、Pinterest、Streamable 的 6 个外部视频核验到 H.264 画面轨和 AAC 音轨，央视网与 Bluesky 的 3 个点播验证到清单和首尾分片文件头。小红书样本遇到访问验证，抖音样本未确认无水印原件。逐站证据及开源依据见[下载说明](Docs/Downloads.md)。

### 试用五项新功能

在 iPhone 的「文件」中解压[五份小样本](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/Check0311.zip)。样本为合成数据，无需使用个人文件。下面列出可核对的内容，实际文字识别与翻译会随设备和语言包而变化。

| 入口 | 操作与预期结果 |
|---|---|
| 链接下载 | 粘贴[无声视频直链](https://raw.githubusercontent.com/2718056795-tech/iToolbox/2a7d0d356e6ccbca32dffe95a21a2f81d861b4b3/UITests/Video/ITBCaptions.mp4)，点「解析链接 → 继续处理所选 → 提取画面字幕」。返回后原输入和勾选应保留 |
| 笔记与转写 → 字幕 → 提取画面字幕 | 选「下方」并打开 01 视频。前一秒为 OCEAN GARDEN，后一秒为 SUMMER LIGHT，可另存 SRT |
| 笔记与转写 → 字幕 → 选择字幕 | 打开 02 英文字幕，展开下方「双语字幕」，选英语译为简体中文。导出两条双语字幕，核对原文与时间 |
| 提取表格 | 从 PDF 打开 03。两页各有一张 4 行 3 列的表，第一页 Coffee 行价格 36.50。点单元格修改，导出 CSV 后在 Excel 或 Numbers 打开 |
| 批量识字 | 多选 04 和 05 两张 PNG。核对两段文字分别含 Coffee 和 Apples，再复制或导出 TXT |

## 导入文件与筛选格式

**选中文件点「打开」后仍没有返回**

先把云端文件下载到本机。在「笔记与转写」或「PDF 工具」退出系统选择器，点「按文件夹筛选」，授权目标文件所在的目录，在应用里选择文件。也可以在系统「文件」长按文件并拷贝，回来点「粘贴」。在 LiveContainer 中再次按文件夹筛选时，可以沿用本页已选的目录，也可以点「换文件夹」。第 47 版的模拟器曾有两次 TXT 直选停在系统面板，没有收到 URL。同一份 TXT 通过目录授权读到了正文。换成逐文件写入的来源后，12 项文件导入均通过，真实宿主和云盘仍需单测。[测试截图与说明](Docs/WorkshopTests.md)

**直接导入 TXT 或 Word**

打开「文件 → 笔记与转写 → 文档」。点「选择文档」，选中一份 TXT、DOCX 或 PDF，再点「打开」。一次只接收一份文档。应用只编辑副本。旧版 DOC 请先用 Word 另存为 DOCX。

首次选取请求系统提供副本。如果系统停在选取页，取消后点「重新选择文档」。应用会改用只读授权获取你再次选择的文档，仍会建立本机副本。这次即使启用了「轻点即打开」，也要点「打开」确认。文件源和宿主可能改变系统选择器的样式。

**直接选择 3D 文件**

打开「工具 → 专业工具 → 3D 文件」，点「选择 3D 文件」。独立安装和 LiveContainer 都会直达系统「文件」，每次选择一个 STEP、IGES、STL 或 OBJ 文件。点右上角「更换文件」可直接选取下一份。取消、复制失败或文件格式筛选未通过时保留当前模型。通过校验后才释放旧视图并解析新模型。

**直接选择光学文件**

1. 打开「工具 → 专业工具 → 光学文件」。读取 `.zmx` 时选 Zemax，点「选择 ZMX 文件」。读取 `.seq` 时选 CODE V，点「选择 SEQ 文件」。
2. 独立安装和 LiveContainer 都会直达系统「文件」。选中一份处方后，iToolbox 核对文件格式并读取镜头截面与 Lens Data 面表。
3. 点「光线」查看全部视场、单个视场或隐藏光线。点图上的曲面或光阑端点定位面表，点表格行核对轮廓。双击或双指捏合放大，点右上角复位。
4. 在 Lens Data 上方点按或左右拖动「处方」「口径」「面型」，松手后切换，已选镜面保持不变。面号、数据和表头等宽居中。点面表右上角的面详情可查看并拷贝完整数值。字号很大时可横滑面表。
5. 点「重新选择」可以更换文件或格式。点「取消」回到上一份处方。[口径含义、追迹条件与适用范围](Docs/Optics.md)

独立安装时，系统可能仍显示灰色的其他文件。LiveContainer 可能放宽系统选择器显示的类型，应用会按当前模式检查选回的文件，并在格式不符时提示重新选择。[LiveContainer 的选择器](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/TweakLoader/DocumentPicker.m#L9-L50)

下图来自[0.3.23（40）的文件导入测试](https://github.com/2718056795-tech/iToolbox/actions/runs/51904080769/job/160474042462)。Zemax 和 CODE V 都从系统「文件」选择单个文件。CODE V 测试模拟了宿主环境的类型筛选，不代表已在 LiveContainer 真机验证。

| 系统「文件」中选择 ZMX | Zemax 导入结果 | CODE V 导入结果 |
|:---:|:---:|:---:|
| [![系统「文件」中选择 ZMX](Docs/Screens/ZemaxFiles.png)](Docs/Screens/ZemaxFiles.png) | [![Zemax 导入结果](Docs/Screens/ZemaxResult.png)](Docs/Screens/ZemaxResult.png) | [![CODE V 导入结果](Docs/Screens/CodeVResult.png)](Docs/Screens/CodeVResult.png) |

### 笔记直选历史记录

在「文件」里分别点选 GBK 中文 TXT、DOCX 和两页 PDF，验证编辑器中的正文。另测了取消后重选一份 TXT 并确认「打开」的流程。该旧版记录的 12 项文件导入测试通过。第 44 版回归出现 TXT 直选超时，最新状态见[测试记录](Docs/WorkshopTests.md)。此前系统「文件」曾在点选后没有交回文件，第三方云盘或 LiveContainer 中仍需实机检查。

| TXT 选取前 | TXT 正文 | DOCX 选取前 | DOCX 正文 |
|:---:|:---:|:---:|:---:|
| [![TXT 选取前](Docs/Screens/NotesTextSelection.png)](Docs/Screens/NotesTextSelection.png) | [![TXT 正文](Docs/Screens/NotesTextResult.png)](Docs/Screens/NotesTextResult.png) | [![DOCX 选取前](Docs/Screens/NotesWordSelection.png)](Docs/Screens/NotesWordSelection.png) | [![DOCX 正文](Docs/Screens/NotesWordResult.png)](Docs/Screens/NotesWordResult.png) |

| 模拟容器布局直选 TXT | 取消后重选 TXT | 按文件夹导入 GBK 文本 |
|:---:|:---:|:---:|
| [![模拟容器布局直选 TXT](Docs/Screens/HostedNotesTextResult.png)](Docs/Screens/HostedNotesTextResult.png) | [![取消后重选 TXT](Docs/Screens/RecoveredText.png)](Docs/Screens/RecoveredText.png) | [![按文件夹导入 GBK 文本](Docs/Screens/ImportedText.png)](Docs/Screens/ImportedText.png) |

| 笔记直选 PDF 正文 | 按文件夹筛选 PDF | PDF 工具打开两页 PDF |
|:---:|:---:|:---:|
| [![笔记直选 PDF 正文](Docs/Screens/NotesPDFResult.png)](Docs/Screens/NotesPDFResult.png) | [![按文件夹筛选 PDF](Docs/Screens/PDFFilter.png)](Docs/Screens/PDFFilter.png) | [![PDF 工具打开两页 PDF](Docs/Screens/ImportedPDF.png)](Docs/Screens/ImportedPDF.png) |

可以用这份[离线导入测试包](https://raw.githubusercontent.com/2718056795-tech/iToolbox/dev/Docs/ImportCheck.zip)检查安装环境，无需提供自己的文件。在 iPhone「文件」里点一下 ZIP 解压，再到 iToolbox 的「文件」或「工具」标签打开相应功能，按上述方式选中解压后的文件夹。测试文件不在 IPA 里。

| 入口 | 应显示的样本 | 预期结果 |
|---|---|---|
| PDF 工具 | 01、02 两个 PDF | 01 有两页，02 有一页，按顺序勾选后共有三页 |
| 笔记与转写 → 文档 | 01、02、03、04、06 | 01 有可复制的正文，02 是无文字层的图片，应标记本机识别。03 是 Word 文档「海岸观察记录」，04 是 GBK 中文文本，06 转成表格 |
| 笔记与转写 → 字幕 | 05 的 SRT | 时间轴包含 00:02 和 01:26。选「字幕 SRT」导出后，两条字幕的结束时间是 00:05 和 01:29 |
| 笔记与转写 → 音视频 | 07 的 M4A | 选英语，用可用的系统语音包或已安装的 Whisper 转写约 4 秒的合成语音 |
| 工具 → 媒体转换 → 主体抠图 | 08、09 两张 PNG | 选透明或彩色底并生成副本，核对相机和咖啡杯边缘。结果取决于系统前景识别 |

两张照片来自 scikit-image 0.25.2，均按 CC0 提供。相机由 [Lav Varshney](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L339-L358) 拍摄，咖啡杯由 [Rachel Michetti](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/_fetchers.py#L912-L926) 拍摄，鸣谢 Pikolo Espresso Bar。

PDF、笔记与转写、文档转换、媒体处理和无线 U 盘共用文件选择与读取逻辑。PDF 工具、字幕、3D 模型、光学文件和无线 U 盘默认请求系统先准备副本。笔记文档、大型媒体和文件夹使用临时访问权限。收到选择后按当前工具核对格式，在后台创建临时工作副本。多选 PDF 遇到损坏、受限或超出页数的文件时，会保留其余可用的文件，在页面上提示未导入的原因。在 PDF 和笔记页点导入按钮下方的问号可查看排查方法。无线 U 盘用「从文件夹选择」添加要共享的普通文件，不会共享整个文件夹。

若已选中的文件只剩临时后缀，例如 `笔记.docx.tmp`，会尝试恢复原来的扩展名。对于缺少扩展名或仅有 `.tmp`、`.temp` 的文件，只有 PDF 工具和文档模式会检查 PDF 文件头，再由 PDFKit 确认页数及权限。不会为了识别文件类型而打开目录中的其他文件。

- **只看支持的格式**　授权一个文件夹后，列表只显示该层中符合格式的普通文件，可以搜索和排序。PDF 工具只列 PDF，「笔记与转写」的文档、字幕和音视频模式分别筛选。不搜索子目录，也不保存长期授权。多选按勾选顺序导入。
- **选完没反应**　先确认原件已下载。可取消后重选一次，笔记会尝试由系统传递副本，PDF 和无线 U 盘会尝试只读访问再生成副本。还未返回时，可从所在文件夹选择，或在「文件」长按文件并点「拷贝」，回到工具里点「粘贴」。来源需要提供文件内容，只有链接时不能粘贴导入。应用不会主动读取剪贴板。
- **LiveContainer**　若点「打开」无反应，请在 LiveContainer 的 iToolbox 单独设置里打开[「修复文件导入」](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/Resources/Localizable.xcstrings#L6927)后重新启动 iToolbox。该开关处理选取后的文件交接，系统格式限制仍受容器影响。

导入流程对照了 [LiveContainer](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/LiveContainerSwiftUI/Utilities/ViewExtensions.swift#L77-L134) 和 [AltStore](https://github.com/altstoreio/AltStore/blob/56854e66fef2eac32dad88dcbad1dc131d430e60/AltStore/My%20Apps/MyAppsViewController.swift#L933-L938) 的系统副本选择器。按扩展名查询可用的类型标识，ZMX 与 SEQ 在两种安装包中分别声明。选取后结合文件类型和实际内容做检查，参考 [BentoPDF](https://github.com/alam00000/bentopdf/blob/6436bf48791fd260d28735ed357ca5aed1d4aba5/src/js/logic/organize-pdf-page.ts#L156-L189) 与 [MarkItDown](https://github.com/microsoft/markitdown/blob/3ad018d01cdd2227f8e0942c18b199df547503b5/packages/markitdown/src/markitdown/_markitdown.py#L805-L895)。这些流程以系统框架独立实现，文件不上传转换服务。

## 文档转换和媒体转换

「文件 → PDF 工具 → 格式转换」提供两个图片转换入口，直接使用原件的本机副本。

- **多图转 PDF**　从相册或「文件」选图，按选择顺序合成一份 PDF，每张图片占一页。点「调整顺序、纸张与大小」可以拖排、选纸型、定目标大小并预览。快速生成后也可以点「保存或分享全部」。
- **PDF 转图片**　选择一份或多份允许复制的 PDF，按页输出 PNG 或 JPG，也可将每份 PDF 拼成长图。预览结果后可保存到相册、命名、保存副本或分享。切换格式保留输入，先保存需要的输出，再切换格式。
- **只转换部分页面**　在「文件 → PDF 工具」打开原件，选页和调整顺序后点「更多 → PDF 转图片」。按当前顺序和旋转角度导出选中页。没有勾选时导出全部页面，无需重新选择文件。

### 视频转 GIF

打开「工具 → 媒体转换 → 视频转 GIF」，从相册或「文件」选一个视频。也可先下载 [4 秒竖屏 MOV 测试样片](Docs/Orbit.mov)。

1. 拖动起点或时长。按「＋」「−」微调 0.1 秒，也可点铅笔输入起点，例如 1:23.5。更改起点时显示首帧，调整时长时显示片段的最后一帧。
2. 选择每秒 6、10 或 15 帧。默认截前 5 秒，短视频选取全片。单段最长 12 秒。单帧长边最多 720 像素，片段越长或帧数越多，尺寸上限会相应降低。
3. 点「生成 GIF」检查无声循环动图。可暂停预览，点「保存到相册」或「保存到文件或分享」。点「调整片段」会保留上次的起点、时长和帧率，请先保存动图。

### 图片、实况与音轨

「工具 → 媒体转换」还提供图片转 JPG 或 PNG（含 HEIC）、批量重命名图片、实况照片转视频或 GIF、视频提取 M4A。JPG、PNG 和 GIF 结果都能直接存入相册。只有主动点「保存到相册」才申请添加权限，拒绝后仍可存到「文件」。

在「媒体转换」点「主体抠图」，选透明、白色、蓝色或红色背景，再从相册或文件选择一张或多张静态图片。生成的 PNG 可单独分享或批量保存。单张失败时保留其他已完成的图片。取消或整批失败也会保留之前的结果。再次整批成功后会替换旧结果。采用系统 Vision 前景识别，适合主体明确、轮廓清晰的照片。单张原图最多 1 亿像素，输出长边最多 4096 像素、总计不超过 1200 万像素。换底后请检查边缘，证件照尺寸与构图需另外校对。

## 无线 U 盘

1. 打开「文件 → 无线 U 盘」，在「允许浏览器下载」下点「选择文件」。勾选一份或多份文件，再点「打开」确认。
2. 等待「已选」数量和文件名出现。选取会准备临时副本，多个文件分别处理，失败项在本区显示原因。单个文件最多 64 MiB，每方向最多 32 个、共 256 MiB。
3. 确认列表再点「开启临时会话」。把电脑和手机连到同一受信任的 Wi-Fi，在浏览器打开手机显示的地址并输入访问码。只下载列表内的文件。切换标签、离开此页或进入后台会停止共享。
4. 从电脑发送时，确认浏览器中所选文件的数量和总大小。iPhone 收到的是临时文件，请点「保存」选择保存位置，看到「已保存副本」后再离开。丢弃临时文件前会二次确认。浏览器提示断线时，先核对手机端已收文件再重试。

如果系统选完没有返回文件，可点「从文件夹选择」再勾选目标文件，或在 iPhone 的「文件」里长按原件点「拷贝」，回到本页点「粘贴」。LiveContainer 用户也可以长按 iToolbox，在该应用的设置中打开「修复文件导入」并重启 iToolbox。

在「工具 → 按大小压缩」切换「图片」和「视频」时，两个模式分别保留原件、目标大小和导出结果。离开工具前请保存所需文件。

## 专业工具

打开「工具」，在「专业工具」中选择 3D 或光学文件。按[文件筛选步骤](#导入文件与筛选格式)选择原件。文件在本机只读处理。iCloud 文件首次取回需要网络。

- **3D 文件**　支持 STEP／STP、IGES／IGS、STL、OBJ。单指沿任意方向旋转，双指缩放、平移或扭转。可切换六个标准视图、实体和线框。轻点零件单独查看，点「返回装配」恢复原有图层。STEP 已写入的光线、辅助曲线和零件可分别开关，保留观察角度。单文件不超过 24 MiB。请查看[图层、透明度和格式限制](Docs/CAD.md)。
- **光学文件**　支持 UTF-8 或 UTF-16 编码、8 MiB 以内的 Zemax 顺序模式 ZMX 和 CODE V 镜头 SEQ。ZOS、ZAR 和 LEN 请先导出对应文本。截面默认从第一片玻璃开始，点「镜组」切到「全范围」。Lens Data 分组显示曲率半径、厚度、材料、口径、面型和备注。口径列均为半径，自动推算的外缘只用于绘图。
- **本机光线追迹**　支持共轴透射镜头的子午截面，按参考波长、可用的折射率和光阑条件计算。点「光线」切换视场。缺少可信数据或遇到不支持的反射、偏心、复杂口径时，仍可查阅面表与可绘制的轮廓。仅供抽样预览，精密设计请在原软件核对。[查看计算方式和开源参考](Docs/Optics.md)

### 试用专业工具与文档导出

[直接下载 Beam.step](https://raw.githubusercontent.com/2718056795-tech/iToolbox/6272fb77500ff83a41c9448015bd0cf7278bebad/UITests/CAD/Beam.step) 可检查两个零件、12 段光线和一个定位圆。用「只看光线」和「全部显示」核对图层。

下载并解压[五份示例](Docs/Check0312.zip)。全部为合成数据，无需提供实际工作文件。

| 文件 | 操作与核对 |
|---|---|
| 01-Mount.step | 在「3D 文件」打开支架，查看约 76 × 46 × 60 mm 的外形尺寸。在 3 个零件中选 Lens ring，单独查看镜圈，再返回总装 |
| 02-Coast.zmx、03-Coast.seq | 在「光学文件」选 Zemax 打开 ZMX，再点「重新选择」，切换到 CODE V 打开 SEQ。上方截面显示 1 片镜片，下方面表有 4 个面。点选光阑 S1 定位轮廓，并核对半径 52 mm、厚度 4 mm、材料 N-BK7 |
| 04-Orders.pdf | 在「文件 → 提取表格」选择 PDF。核对两页的表格，修改 Coffee 的价格，选 Excel 导出到一个工作簿。分别打开两个工作表检查数据 |
| 05-Review.md | 在「文件 → 笔记与转写 → 文档」打开，展开「思维导图」。检查装配和光学两条主分支，修改一个节点，导出 OPML 并核对原笔记仍然保留 |

## 文字与表格

- **批量识字**　打开「文件 → 批量识字」，从相册选取最多 50 张图片，或从「文件」多选。相册支持按点选顺序逐张读取，动图只读首帧。可以关闭图片序号。结果汇总成可编辑笔记，可复制文字、提取要点、导出 TXT 或 Markdown。识别失败会列出对应序号，取消会保留已完成的文字。返回前请先保存。
- **提取表格**　从「文件 → 提取表格」选择票据、截图或 PDF，支持同类文件批量导入，总计最多 30 页。可展开「原图对照」双击放大，核对带有三角标记的单元格。更长的文档可在「PDF 工具」中勾选所需页，点底部「更多 → 提取表格」。横向滚动查看列，点单元格修正。默认导出 Excel（.xlsx）。可单独导出当前表，或把多张表存入同一个工作簿，默认每张表对应一个工作表。同列数且首行完全一致时可开启「合并同表头，去掉重复首行」。也能切换到 CSV，每张表单独保存为 UTF-8 文件。
- **识别限制**　两项均在本机处理。iOS 26 起优先使用 Vision 表格识别，低版本或没有识别到完整表格时会根据文字位置估计行列。请核对金额、表头、日期和列对齐。XLSX 保留可识别的合并范围，遇到覆盖格补录时取消合并。CSV 不保留版式。Excel 普通数字可参与计算，前导零编号、超过 15 位的数字和疑似公式按文本保存。CSV 的疑似公式会在开头加单引号，长编号宜按文本列导入。

## 在手机上整理 PDF

打开「文件 → PDF 工具」，点「选择 PDF」导入一份或多份文件。可继续添加，最多整理 500 页。同一页的「格式转换」提供「多图转 PDF」和「PDF 转图片」。目标压缩、裁剪、水印与签名可从「PDF 工具」直接开始，也能在选页后使用底部「更多」。

- **选页与预览**　点缩略图勾选，或点「按页码」输入 `1,3-6,9`。页码按当前排列计算。只选一页时可直接点「预览」。也可长按页面放大预览或前后移动，预览支持双击和双指缩放。
- **整理**　拖动调整顺序，底部可旋转、复制、移除所选页，右上角可全部倒序或撤销。保留最近 20 步页面编辑。原文件不会被改写。
- **可搜索 PDF**　选定需要的页面后点底部「更多 → 可搜索 PDF」。已有文字层的页保留原文，没有文字的页面在本机识别。导出时会重新打开文件，逐页检查搜索结果。扫描页还会核对已识别的文字行和重复次数。识别本身可能有漏字和错字，请保留原件核对。空白页保留原位。只处理空白页或整份都没有可搜索文字时会提示。可用导入包里的 02-Scan.pdf 试用。
- **合并与提取**　不勾选时，点「导出全部」按当前顺序合并。勾选后点「导出所选」将选中页合为一份新 PDF。导出按钮旁的菜单还可逐页拆分、转图片、压缩 PDF 或提取文本。生成后点「存到文件或分享」，关闭结果页前请先保存。

参考 [BentoPDF](https://github.com/alam00000/bentopdf) 的多合一页面整理功能，用 SwiftUI、PDFKit 和 Core Graphics 独立实现。文件在本机处理，未引入网页、项目源代码或在线转换服务。仅支持未加密且允许复制、组装和修改的 PDF。导出文字时优先读取文字层。对没有文字层的页面，应用使用 Apple Vision 逐页在本机识别，并标出识别来源或缺失页。模糊图片、手写、复杂表格及仅局部带文字层的页面可能漏字或排序不准，请与原件核对。压缩可能降低图片质量，整份未编辑文件未能压小时保留原件副本。重组页面可能无法保留书签、表单、数字签名等文档级信息，预览不运行交互内容。请保留原件并在分享前复核。

## 笔记与转写

「文件 → 笔记与转写」参考 [MarkItDown](https://github.com/microsoft/markitdown) 的文档转换和 [BiliNote](https://github.com/JefferyHcool/BiliNote) 的视频时间轴，文档与时间轴使用 Swift 和 Apple 系统框架实现，另可选择 whisper.cpp 离线转写，无需 Python 服务、模型密钥或账号。

- **文档**　导入系统能打开且允许复制的 PDF（128 MB、500 页以内）、常规 DOCX（32 MB 以内）、CSV、TSV、TXT、JSON 或 Markdown（4 MB 以内）。转换结果最多 2 MB。DOCX 读取正文和基本格式，不保留插图与复杂版式。旧版 DOC 需先另存为 DOCX。CSV 和 TSV 首行作为表头。文本支持 UTF-8 和带 BOM 的 UTF-16，中文 TXT、CSV 和 TSV 还会尝试识别可无损转换的 GB18030／GBK。没有文字层的 PDF 页面会自动在本机识别，识别文字会加提示。
- **字幕**　导入 SRT 或 WebVTT（4 MB、2 万条以内）。可选填哔哩哔哩或 YouTube 原视频地址，将时间戳变为跳转链接。长链接只保留视频编号和分 P，短链接的时间参数可能无法透传。
- **音视频**　从「文件」或相册选择最长 30 分钟的本机音视频。按不超过 45 秒的片段在本机转写，时间戳相对原视频计算。iOS 26 优先用已安装的语音包，将每段解码为识别器支持的 PCM 格式。自动模式在系统缺包、中断或未产出文字时尝试已安装的 Whisper。未装 Whisper 或选「系统」时，缺包或中断可尝试系统离线听写，只有系统离线听写按需请求语音识别权限。不使用麦克风，不将音频送到转写服务器。设备或容器不支持时可改为导入字幕。
- **链接**　主动读取哔哩哔哩公开字幕，或通过现有下载器获取第一个可用的公开视频再在本机转写。跳过图片和标记为动图的无声视频。参见上方链接下载的联网与隐私说明。B 站会限制匿名访问，开发环境的公开样本返回 HTTP 412，无法保证每条链接都能生成笔记。需要登录、没有公开字幕或受限时请导入本地文件。

转写中断时会列出未完成时段，保留已识别的内容。在本页点「重试未完成片段」复用同一份临时音视频，跳过已完成片段。重试使用首次选定的语言，空结果不会清除上次确认的文字。连续三段失败会暂停，下一次重试优先处理后面的片段，再回到前面失败的位置。也可以点「保留已有内容并编辑」，在原文前标明缺失时段后释放临时文件。离开页面后不会保留临时音视频。分段边界的词句及时间戳请与原音核对。

编辑时选择「Markdown」或「纯文本 TXT」再导出。前者原样保留编辑框的内容，后者移除常用排版标记，保留正文、时间戳和已填写的原视频链接，用制表符分隔表格列。新建笔记后清空上次填写的链接。复杂嵌套的 Markdown 可能保留部分标记。两种格式均在本机写入临时 UTF-8 文件，回读核对后才显示分享面板。返回前请先保存，笔记不会自动存档。

导入字幕或转写后，编辑框下方还可选「字幕 SRT」并点「导出 SRT」。字幕使用导入或识别时的时间轴，保留重复台词和原有结束时间。后续在笔记里改写的文字、摘要及原视频链接不写入 SRT。只有部分片段完成时，文件名会标明「部分字幕」，缺失时段留空。

### 思维导图

在笔记结果下方展开「思维导图」，按当前文稿的标题、列表和时间轴生成分支。点箭头折叠，点节点查看或改名。导图修改与笔记原文分别保留在当前页面。改过正文后可重新生成，返回列表前请先保存。OPML 导出所有节点，PNG 仅保存当前页，长文字会缩略。最多 4 MB、4,000 个节点、12 层。

### 画面字幕与双语字幕

视频已有屏幕文字时，进入「文件 → 笔记与转写 → 字幕 → 提取画面字幕」，先选下方、中部或整个画面。相册或文件里的无声视频也可以用。最多 30 分钟，每 0.5 秒采样一次，相邻相同的字幕合并。短句可能漏识，台标等其他文字也可能被读入。中途取消时，已取得的字幕可以保留。可用[两秒无声样本](UITests/Video/ITBCaptions.mp4)检查两句英文字幕的切换。

在含有时间轴的笔记下方展开「双语字幕」，核对原文与译文语言。iOS 18 及以上使用系统翻译，首次安装对应语言包需要联网。安装后在设备上翻译，不依赖 Apple 智能或听写语音包。每条字幕保留原时间，原文在上、译文在下，另存双语 SRT。切换底栏会暂停系统翻译。回到本页可继续翻译，也可只导出已完成的部分。切换语言前请保存需要的译文。系统能提供的语言组合和语言包以真机为准。

### 摘要与语音包

本机 PDF 整理、文档转 Markdown、扫描页识别、字幕时间轴和导出可以断网使用，无需开启 Apple 智能或下载语音包。iCloud 等云盘上的原件需先下载。进入「文件 → 笔记与转写」，点「摘要与语音包」。编辑笔记时可从右上角芯片图标进入。离线摘要和语音转写各自独立。

- **生成本机摘要**　选择文档、导入字幕或点「输入或粘贴文字」，在编辑框下方点「生成本机摘要」。即使系统未提供 Apple 智能，仍能离线摘录原文。无需登录、联网或语音包。原文保留在摘要下方，「恢复生成前的原文」会移除摘要及随后的编辑。
- **离线摘要**　抽取最多 5 条原文要点，按原文顺序排列，保留时间戳。优先选择结论、待办和包含数字的内容，过滤口头禅、重复字幕和部分元数据。离线摘录跳过文档标题、表头、页码、代码块和纯 JSON，表格中的行按原顺序提取。长句会截短，正文上限 2 MB。提取结果标为「原文要点」，没有用生成式 AI 改写。编辑时也能从「摘要与语音包」直接提取。
- **Apple 智能**　iOS 26 起检查系统模型和简体中文支持。模型可用时优先在设备端分段生成「本机 AI 摘要」，失败或超过 48,000 个字符或 160 KB 时自动改用离线摘要。取消时保留原文。系统未提供模型时，可在「设置 → Apple 智能与 Siri」检查，参考 [Apple 的说明](https://support.apple.com/zh-cn/127035)。应用无法替用户开启系统模型，安装语音包只影响转写。
- **离线语音包**　可选择普通话、粤语、英语或日语。iOS 26 起，系统有可用包时才显示「下载语音包」，点按后通过 Apple 系统服务联网下载。应用不会在打开文档时下载模型。安装过程中会刷新状态，也可点「重新检查」。未提供下载时可到「设置 → 通用 → 键盘」检查听写语言。可用语言、资源空间和容器权限都可能影响转写。

- **Whisper 离线转写**　在「音视频」或「链接」里点「Whisper 离线转写」。可主动从 Hugging Face 下载 Small 多语种模型，约 190 MB，也可在电脑[下载指定模型](https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin)，传到 iPhone 后点「从文件夹导入」。校验通过才会安装，可随时在同一面板删除。安装后点「转写方式」选「自动」「系统」或「Whisper」。Whisper 支持普通话、英语和日语，粤语使用系统引擎。转写在本机进行，无需 Apple 智能。处理长录音时可能耗电发热，请保持前台。

## 真机优先检查

- 功率卡只列输入功率、供电状态、电压和电流。新版本不读取剩余电量。历史记录、对比、分享报告和系统显示都已移除百分比及变化量。旧记录仍可读取，旧版掉电事件仅保留在本机归档。

- 点功率曲线下的充电器摘要原地展开握手信息，再点一次收起。点「充电头详情与诊断」进入详情，再展开「读取诊断」。用有线 PD 充电头记录能看到的字段名、来源和单位。**输入功率**来自同一时刻手机接口电压与电流，**协商上限**来自当前协商，**最高公布档**只取本端口提供的档位。三者可以不同，不能据此推出整机额定功率或品牌。
- 充电头页参照 MiniWatts，依次显示输入与上限、握手、档位、实时输入电源轨及线材连接信息。上报功率仅读 Watts 字段。握手信息包括名称、制造商、型号、序列号、功率等级、协商档位与连接方式。连接方式按已确认的输入显示无线或手机端接口（如 USB-C、Lightning）。没有传感器读数时，可参考本次有效的 USB PD 档位判断有线连接。「读取诊断」列出判断依据。充电头序列号仅在卡片展开或详情页处于前台时显示，不存入历史或分享。线路电阻为整体路径估算，电流至少 0.15 A 时可用单次压降粗估，稳定后至少 24 个不同的连续有效样本、电流跨度至少 0.25 A 才尝试拟合。
- 更换充电头、反复拔插、改用无线供电，留意身份和手动备注是否清空。缺字段显示“—”。名称、厂商和型号均缺失时，详情提示“未识别品牌与型号”，可读的档位仍保留。无系统断连事件、档位相同且身份均缺失的快速更换可能无法区分。电池温度取可识别电池探头的中位数。
- 连续保持前台，观察输入曲线和有效时长。应用因熄屏或切后台暂停后，旧段应归档。回到前台后曲线从上次位置续画，用虚线标记暂停，不填入后台读数。使用两个不同备注做充电器对比，或固定充电头并给不同线材标注名称和使用负载。报告分享前可预览，默认隐藏充电时间、身份、线材和备注。
- 用受信任的 Wi-Fi 将 Windows 与 iPhone 连到同一 IPv4 子网。在无线 U 盘页选文件、开启会话，在浏览器输入手机显示的完整 HTTP 地址和 8 位码。双向传一份测试文件并核对，手机接收的副本要在离页前手动保存。停止会话后确认旧码不能再用。
- 用自己的公开分享链接测试单个视频、图集多选、取消和重试。导出后从「文件」打开，核对照片数量和视频能否播放。拒绝相册权限时检查能否正常导出到「文件」。
- 用非敏感样本检查压缩上限、转换格式和原件是否保留。检查蓝牙拒绝授权、允许授权及离页停止。独立版仅用自己的可写 NDEF 标签测试，覆盖前核对确认页，写入后重新读取。
- 在「充电」「文件」「工具」之间切换，检查首行位置、下载选择与文档编辑内容。接通电源后在后台停留几分钟再返回，检查顶部曲线能否续接、虚线位置与下方对比是否一致，确认断电后不再显示旧功率。在设置中切换深浅色，重新打开验证。独立版按需打开实时活动、开启组件更新后再从桌面添加小组件。切后台查看暂停状态。反馈故障时请不要上传 IP、访问码、凭据、序列号、个人备注或未经检查的截图。

## 数据、权限与采样边界

- 默认本地处理，无分析 SDK。约每秒前台采样，进入后台停止，超过 3 秒的间断不积分。功率以梯形法积分，平均值按有效时长加权。仅保留最近 100 段监测，自动检查点约 30 秒一次，意外退出可能损失末段。
- 充电页的顶部功率曲线和温度对比共用最近五分钟的有效监测记录，最多 301 个样本，约每 30 秒及进入后台时保存到本机缓存。暂停后从上次位置续接，虚线标记恢复点，拖动可查实际采样时间。没有补算后台读数。明确断电、更换充电头或某项数据缺失时，对应曲线仍会留空。系统清除缓存后重新开始。充电时长和历史统计使用真实时间，暂停间隔不计入能量。
- 私有 IOKit/IOHID 符号动态加载并隔离在 App/Power，未授予额外系统权限。系统升级或容器限制可能导致数据缺失、数值异常甚至无法运行。仅供侧载测试，不适合 App Store 上架。
- 无线 U 盘按需使用本地网络权限。HTTP 明文，仅在可信网络使用。每次会话 10 分钟，离页、后台、手动停止或 8 次错码即停止。每方向最多 32 个、合计 256 MiB，单个最多 64 MiB。接收文件分目录存放，不自动覆盖或再次分享。
- 链接下载仅在主动操作时联网，不自动读取剪贴板，不使用账号、登录 Cookie 或保存的凭据。小红书、抖音等公开网页由本机解析。查询 X 帖子时，只把帖子编号发给 FxTwitter（`api.fxtwitter.com`），不附带分享文案和原链接参数。维基共享资源使用文件标题查询官方接口，mastodon.social 使用本站帖号。来源网站、跳转服务、公开接口和媒体服务器可看到各自收到的请求及网络出口地址。仅在点「保存到相册」或「保存 GIF 到相册」时申请相册添加权限。
- 文件和照片通过系统选择器获取，按用户操作保存输出。iCloud 原件可能由系统下载。重命名、未超上限的原件副本及实况视频等可能保留元数据，分享前自行检查。图片转码长边最多 6144 像素，PDF 转 PNG 长边最多 2400 像素，实况需要能读取配对视频。目标过小、编码不支持或空间不足时可能无法导出。
- 仅开始扫描后申请蓝牙权限。信号强度与环境有关，无法准确推算距离。NFC 仅读写 NDEF，网址不会自动打开。独立版组件快照和实时活动默认关闭，开启后会在系统界面显示输入功率和采样时间。系统决定实际刷新时机，应用不在后台连续采样。

## 复现构建

发往 dev 的 PR 会编译两种 IPA 并检查内容。若需下载候选版，请在同一源分支手动运行 iToolbox dev，在运行页下载测试附件。只有推送到 dev 并通过同一提交的编译、文档、导出复读和界面检查后，才会发布开发版预发布包。

构建机优先选择 Xcode 26.3。编译前按目标检查 iPhone 或模拟器 SDK，要求 SDK 26 及以上。工具链使用 Swift 5 语言模式，最低运行系统仍为 iOS 17。工程由 XcodeGen 生成（CI 校验并使用 2.49.1 版），本机语音引擎静态链接 [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990)。首次构建从 GitHub 获取固定版本源码，核对 SHA-256 再用 CMake 编译。IPA 不包含模型。

```bash
# 复现第 58 版候选请选 PR #1 的源分支。已合入的版本可改用 dev。
git clone --branch cursor/v51-layout-import-audit-4a78 --single-branch https://github.com/2718056795-tech/iToolbox.git
cd iToolbox
# macOS，先选好 Xcode 26.3 或兼容的新版本
brew install xcodegen cmake node
swift test
./scripts/test-drive.sh
./scripts/build.sh compatible
./scripts/build.sh standalone
./scripts/navigation.sh
```

开发构建和模拟器测试分别运行。打包任务先运行核心测试，兼容版通过校验后即可下载。若 GitHub 因 Mac 容量不足取消打包，重试可选用另一种标准 Mac 构建机，不必等待模拟器。模拟器结果请在同一提交的 iToolbox dev UI 中核对。

模拟器测试分为五组。运行 `./scripts/navigation.sh layout` 验证充电首页、动态字体、三维视窗、镜头面表、本机摘要、PDF 阅读与可搜索 PDF。其余各组分别是系统文件选择（imports）、下载与音视频（media）、文档转换与文件夹筛选（documents）、收藏跳转、笔记、表格及其他操作（navigation）。不带参数时执行全部用例。

IPA 和日志保存在 dist。构建脚本还会检查 ZIP、资源、签名材料缺失、最低版本和扩展结构。无线 U 盘联调脚本只在 Mac 的回环接口传输合成文件。导航测试需要 Xcode 已安装可用的 iOS 模拟器。脚本创建并清理独立模拟器，只为其中的测试应用授权相册添加权限，使用合成文件。系统选取测试从另一应用 ITBFiles 的本地文件夹选择 PDF、DOCX、GBK 文本、ZMX 和 SEQ。普通应用和开发版 IPA 不会开放 Documents 目录。测试不会主动安装系统语音包。媒体测试在临时模拟器里校验并导入 Whisper 模型，使用一段单声道录音和一段只有右声道说话的双声道视频，检查转写内容及时间戳。模型删除和中断清理在核心测试里单独核对。模型站点暂时不可达时会单独标记跳过。Linux 可用 `swift test` 验证核心逻辑和下载流程，不能构建 iOS 应用。不要提交个人签名、描述文件或密钥。

如需自行签名，先运行 `bash scripts/build-whisper.sh iphoneos` 和 `bash scripts/build-cad.sh`，然后运行 `xcodegen generate --spec standalone.yml`，在 Xcode 打开生成的 iToolbox.xcodeproj。将项目级 BASE_ID 改为自己的唯一标识，为三个 target 选择同一开发团队。主应用使用 BASE_ID，小组件使用 BASE_ID 加 .widget，分享扩展使用 BASE_ID 加 .receive。三者加入同一 group.前缀加 BASE_ID 的 App Group，主应用开启 NFC Tag Reading，签名描述文件需包含 TAG。若通过其他侧载工具改写标识，也要确保三份 Info.plist 中的 SharedGroup 与实际授权一致。签名能力受开发账号和工具限制。

## 许可

本项目使用 [Apache License 2.0](LICENSE)。3D 文件功能使用 Open CASCADE Technology 和 Three.js，参阅[版本、源码与替换方法](Docs/CAD.md)。[第三方组件的归属与改动](Resources/Legal/NOTICE.txt)及对应许可随应用打包，可在设置中查看。

光学工具的文件解析、曲面几何和折射计算采用独立 Swift 实现，参考 Optiland 与 RayOptics，离线玻璃系数来自 CC0 数据库 refractiveindex.info。[项目、版本与许可](Docs/Optics.md#参考项目与数据)

下载工具将 [parse-video](https://github.com/wujunwei928/parse-video)、[yt-dlp](https://github.com/yt-dlp/yt-dlp) 的部分公开媒体解析逻辑及 [file-type](https://github.com/sindresorhus/file-type) 的部分文件识别逻辑移植到 Swift。小红书的数据结构另参考 [XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader)。[版本、用到的模块和本地代码](Docs/Downloads.md) · [许可与改动说明](Resources/Legal/NOTICE.txt)
