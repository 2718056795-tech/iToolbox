# iToolbox 0.3.29（49）配色与验证

[兼容版固定下载](https://raw.githubusercontent.com/2718056795-tech/iToolbox/725804ced97a5d8316728f7aca162dc4ebefbada/Downloads/iToolbox-compatible.ipa) · [应用代码](https://github.com/2718056795-tech/iToolbox/tree/747e76f41fb20ef7cd43ad2b05ef0e705821960e) · [配色规范](Design.md#颜色和材质) · [第 48 版的对比及问题](Colors48.md)

## 配色依据

- Apple 的[颜色指南](https://developer.apple.com/design/human-interface-guidelines/color/)建议在不同页面为同一用途使用一致的颜色。我们选蓝色表示操作和选择，绿色表示供电、功率曲线或成功状态。蓝色是产品选择，Apple 允许自定义强调色。
- 参照「文件」与「预览」的分组和阅读体验，浅色外观用灰白层级，深色外观用黑色、深灰和较亮的链接。按[材质指南](https://developer.apple.com/design/human-interface-guidelines/materials)将玻璃集中在导航、工具栏和操作控件。去掉背景光晕、彩色图标底和面板高光。
- 根据[辅助功能指南](https://developer.apple.com/design/human-interface-guidelines/accessibility)，小字按至少 4.5∶1 检查。选中项、待核对单元格仍有勾号、滑块、文字或警示符号。颜色变化与原文件处理分离，保留原有光学绘图的镜片与光线配色。

## 与 Apple-design 的对照

第 49 版应用提交后，对照 [Fanch-hui/Apple-design 第 7 章](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/references/materials-motion.md)及 [Motion 的 SwiftUI 设计系统](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/examples/Motion/Sources/DesignSystem.swift)、[浅色与深色预览](https://github.com/Fanch-hui/Apple-design/tree/03daa34380dd327c21e09db83fbade9920182dee/examples/Motion/Preview)复核。以下为第三方建议及本项目取舍。

| 复核项 | iToolbox 的做法 |
|---|---|
| 一页一个主要强调色 | 文件与工具页用蓝色标记可点入口。充电曲线作为数据单独保留绿色 |
| 文件管理图标尽量克制 | 保留蓝色轮廓来表示导航，移除每项不同的彩色底板。分类由文字标题和留白承担 |
| 页面和内容的层级 | 与 Motion 一样，使用 systemGroupedBackground 和 secondarySystemGroupedBackground。预览槽再深一层，静态面板不加光晕 |
| 实心操作要成对检查前景和背景 | 仓库的深色示例用浅蓝底配深色字，本项目选择深蓝底配白字，单独检查截图。示例色值属于作者建议 |

## 验证方法

颜色有两层检查。[PaletteTests](../DocumentTests/PaletteTests.swift) 先验证八种外观组合中的动态颜色。[AdaptiveLayoutTests](../UITests/AdaptiveLayoutTests.swift) 再读取实际按钮截图的 sRGB 像素，检查「选择 PDF」和「存到文件或分享」。第 48 版的深色分享页曾把链接色用作按钮背景，白字对比度仅 2.00∶1。第 49 版改为由一个[共用样式](../App/UI/ToolboxStyle.swift)同时指定前景和背景。

截图检查只用于白字、实心的主按钮。取按钮中央 60% 宽度、50% 高度，计算亮度中位数和第 99 百分位的比值（亮度均加 0.05），避开圆角、外侧阴影与极少数亮点。它能检测整块底色过亮，无法代表全部系统玻璃、停用按钮和背景上的可读性。

## 构建与验证范围

[GitHub Actions 设备构建](https://github.com/2718056795-tech/iToolbox/actions/runs/51964842494)用 Xcode 26.3 和 iOS 26.2 SDK，最低系统 iOS 17。Mac 核心测试 526 项和无线 U 盘本机回环通过，Linux 核心测试 475 项通过。两套测试有重叠。已解包检查主程序 arm64、版本、最低系统、扩展和测试夹具，兼容版还从固定下载地址重新下载并逐字节比较。

| 未签名构建 | 字节 | SHA-256 |
|---|---:|---|
| 兼容版，不带扩展 | 9,117,584 | `943876327533513e364098611f14eb74e40e72ea4d99d81c51698b5d3d734134` |
| 独立版，含小组件扩展 | 9,289,141 | `d58e9e91cc61c93750f40815e45c8ce60d312bd788e99389f5ebfda457a56f97` |

[原始界面测试](https://github.com/2718056795-tech/iToolbox/actions/runs/51964842535)的文件导入组获得运行机。[文档专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51964842490)和其余三个界面组因 GitHub 托管 Mac 容量限制，在运行前被取消。后续在标准 Intel Mac 上补跑[文档与配色](https://github.com/2718056795-tech/iToolbox/actions/runs/51966979036)和[布局、导航、媒体](https://github.com/2718056795-tech/iToolbox/actions/runs/51967377748)。补跑时未修改应用和测试用例。

待验证范围包括 iOS 17 和 iOS 27 真机显示、LiveContainer 安装、物理充电器、桌面小组件、不同显示设置及「降低透明度」的实机表现。

### 文件选择与笔记

[文件组](https://github.com/2718056795-tech/iToolbox/actions/runs/51964842535/job/160666132348)使用独立来源应用在各自目标地址写入合成样本，再从系统「文件」选取。第 49 版 12 项导入全部通过。另有 2 项摘要检查通过，1 项因系统模型不可用跳过。复核了[笔记读取 PDF](Screens/Colors49/Files-Notes-01-Pages-Imported.png)、[Word](Screens/Colors49/Files-Notes-03-Word-Imported.png)、[TXT](Screens/Colors49/Files-Notes-04-Windows-Imported.png)及[取消再选 TXT](Screens/Colors49/Files-Notes-Reopen-04-Windows-Imported.png)的正文。

使用 [check-note-handoff.py](../scripts/check-note-handoff.py) 的 47 版回调规则（选择及取消后均请求副本，沿用至第 49 版）复查。五条笔记路径均收到选择器回调，进入副本处理、正文提取并显示结果。未靠改走文件夹路径通过直选断言。第 48 版[三次直选失败](Colors48.md#后续截图发现的问题)仍保留，配色更新未修改选择器传输逻辑。模拟器复测无法证明系统文件提供方在所有设备和容器上稳定。若点击「打开」后停在原处，退出选择器，使用「按文件夹筛选」。

### 颜色与文档验证

[第 49 版文档回归](https://github.com/2718056795-tech/iToolbox/actions/runs/51966979036/job/160672899488)中，36 项单元测试通过，6 项 UI 测试中 5 项通过。八组颜色环境下，链接最低 5.26∶1，说明文字最低 6.24∶1，按钮色与白字最低 5.34∶1，曲线最低 5.03∶1。深色模式下，两个按钮的实际截图均测得 5.33∶1。前一版分享按钮在深色下仅约 2∶1。

| 浅色文件 | 深色文件 | 深色工具 |
|---|---|---|
| [![文件](Screens/Colors49/Workshop-Home.png)](Screens/Colors49/Workshop-Home.png) | [![深色文件](Screens/Colors49/Dark-Files.png)](Screens/Colors49/Dark-Files.png) | [![工具](Screens/Colors49/Dark-Tools.png)](Screens/Colors49/Dark-Tools.png) |

| PDF 浅色 | PDF 深色 | 分享按钮修复后 |
|---|---|---|
| [![PDF 浅色](Screens/Colors49/Workshop-PDF.png)](Screens/Colors49/Workshop-PDF.png) | [![PDF 深色](Screens/Colors49/Dark-PDFTools.png)](Screens/Colors49/Dark-PDFTools.png) | [![分享](Screens/Colors49/Dark-Share.png)](Screens/Colors49/Dark-Share.png) |

[表格与 Word](Screens/Colors49/Table-Word.png) · [PDF 转图片](Screens/Colors49/FilteredFiles-PDFToImages.png)

第 49 版有一次界面测试超时。在 PDF 转图片页，已确认两页分别保存，随后点「长图」，等待旧分享按钮消失的 5 秒断言超时。对此次模拟器实际输出运行独立校验，12 组均通过。输出内容正确不能代替切换后界面的验证。第 50 版另测。
