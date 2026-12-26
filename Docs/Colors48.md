# 第 48 版配色与验证

[应用代码 84de104](https://github.com/2718056795-tech/iToolbox/tree/84de1044fb06067f3e1c6d2a5bb5867925623cde) · [界面规范](Design.md#颜色和材质) · [iPhone 构建](https://github.com/2718056795-tech/iToolbox/actions/runs/51960512956) · [颜色与文档专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51960512926) · [导航、媒体与文件](https://github.com/2718056795-tech/iToolbox/actions/runs/51960513111)

## 改版前后

以下是 iPhone 15 Pro Max 模拟器原始截图。第 47 版来自 iOS 26.2，第 48 版下列浅色截图来自 iOS 26.5。所有识别内容均为合成测试文档。

| 页面 | 原配色 · 47 | 新配色 · 48 |
|---|---|---|
| 文件 | [![旧版文件](Screens/Files47/FileTools.png)](Screens/Files47/FileTools.png) | [![新版文件](Screens/Colors48/Workshop-Home.png)](Screens/Colors48/Workshop-Home.png) |
| PDF | [![旧版 PDF](Screens/Files47/PDFTools.png)](Screens/Files47/PDFTools.png) | [![新版 PDF](Screens/Colors48/Workshop-PDF.png)](Screens/Colors48/Workshop-PDF.png) |
| 提取表格 | [![旧版表格](Screens/Files47/Table-Word.png)](Screens/Files47/Table-Word.png) | [![新版表格](Screens/Colors48/Table-Word.png)](Screens/Colors48/Table-Word.png) |
| 工作流 | [![旧版工作流](Screens/Files47/Workshop-Flows.png)](Screens/Files47/Workshop-Flows.png) | [![新版工作流](Screens/Colors48/Workshop-Flows.png)](Screens/Colors48/Workshop-Flows.png) |

- 文件页的分区标题和图标在纯色背景上保持清楚，去掉右上角的绿色光晕和每个图标背后的色块。底栏继续使用系统玻璃，列表最后几行可滚动查看。
- PDF 的蓝底白字主操作和下方的次要链接分出层级。截图中右侧的「粘贴」处于系统禁用态。
- 表格保留三角标志和辅助功能提示，只淡化单元格底色。分段栏用滑块和文字表示当前选择。工作流保留逐项运行按钮。

## 对比度

Xcode 26.6、iOS 26.5 模拟器。按 [Apple 辅助功能指南](https://developer.apple.com/design/human-interface-guidelines/accessibility)设置检查目标。[测试代码](../DocumentTests/PaletteTests.swift)解析系统色，在浅色或深色、基础或浮层、普通或增强对比度的八种组合中，先将半透明文字和背景合成，再按 sRGB 相对亮度计算。下列最小值取自该版本日志，保留两位小数。

| 前景 | 背景 | 检查目标 | 最低实测 |
|---|---|---|---|
| 操作链接 | 三级分组背景分别计算 | 4.5∶1 | 5.26∶1 |
| 辅助说明 | 三级分组背景分别计算 | 4.5∶1 | 6.24∶1 |
| 白色文字 | 主按钮实心底 | 4.5∶1 | 5.34∶1 |
| 充电曲线 | 内容面板 | 3∶1 | 5.03∶1 |

另从上方新版 PDF 的 1290 × 2796 sRGB 截图抽取「选择 PDF」按钮内部像素。实心蓝底为 #0066BF，白字内部为 #FFFFFF，计算约 5.75∶1。取样色仅用于复核这张图，界面跟随当前系统颜色。未将系统材质、抗锯齿边缘和停用控件纳入此数值。

## 回归范围

- 本地 Swift 核心测试 475 项通过。文档专项 36 项通过，包含两项新增配色与图标用例。另有 4 项文档界面用例通过。
- 用 [独立校验程序](../scripts/verify-workshop-output.py) 复读本次模拟器输出，12 组通过，包括图片顺序、PDF 压缩、签名、证件、OCR、表格、Word 与保存到相册。样本 PDF 和 TXT 中的「页」字形均使用兼容码位 U+2EDA，普通汉字精确匹配仍有差异。
- 未验证 iOS 17、iOS 27、实体 iPhone、LiveContainer、桌面小组件的实际显示及开启「降低透明度」后的实机效果。截图和配色测试没有覆盖所有背景下的系统控件。

## 后续截图发现的问题

[第 48 版界面回归首轮](https://github.com/2718056795-tech/iToolbox/actions/runs/51960513111/attempts/1)使用 iOS 26.2 模拟器。导航组 22 项通过，缺少语音资源的 1 项跳过。布局、媒体组没有获得 GitHub 托管运行机。两次补测提交仍在排队时，改由含修复的第 49 版重跑。

[PDF 分享弹窗原图](Screens/Colors48/Dark-Share.png)中，「存到文件或分享」的按钮底色继承了深色模式下较亮的链接色。白字 #FFFFFF 对 #6BBFFF 的对比度仅 2.00∶1。上面的 5.34∶1 只适用于正确选用主按钮色的地方。第 49 版统一实心按钮的前景和底色，增加实际按钮截图检查。

文件导入组的 12 项中 9 项通过。笔记工作区有 3 项未收到文件回调，依次为 [PDF](Screens/Colors48/Files-Notes-01-Pages-Failure.png)、[TXT](Screens/Colors48/Files-Notes-04-Windows-Failure.png)和[取消后再选 TXT](Screens/Colors48/Files-Notes-Reopen-04-Windows-Failure.png)。两次 TXT 日志有文件提供方的 NSFileProviderErrorDomain -1005 事件，尚不能确定唯一原因。同一 TXT 通过[按文件夹筛选](Screens/Colors48/Files-Folder-04-Windows-Imported.png)读取到预期中文，专用 PDF 工具也读取到两页。另有 2 项摘要测试通过、1 项设备模型测试跳过。保留本次结果，后续版本单列验证。
