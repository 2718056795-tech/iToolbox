# 第 66 版复核说明（`0.3.46 (66)`）

本轮完成全站 Apple 原生 UI 收口，消除最后残余的二级页面样式断层与未校准状态色，统一高频文档流程页、首屏卡片链接与全站主按钮胶囊语言，实现从首屏到各级弹窗的 100% 视觉一致。

## 1. 高频文档流程页打磨

- **Word 转换结果预览页（[`Preview.swift`](../App/Documents/Preview.swift)）**：
  - 统一接入 `ToolboxBackdrop()` 分组背景；
  - 顶部转换摘要升级为圆角卡片状态条（正常绿勾 `Color.toolboxSuccess` / 警示橙标 `Color.toolboxWarning` + `.primary` 正文 + 灰色 `结构 >`）；
  - 「文档结构」弹窗改用 2×2 紧凑数据指标格（可编辑段落 / 表格 / 图像块 / 矢量图形）+ 统一分组底色；
  - `DocumentNameField` 去除旧式 `.roundedBorder` 细框，统一为带细描边的柔和圆角卡片输入框（预览页底色上使用 `Color.toolboxSurface`、列表内使用 `Color.toolboxWell`），底部「保存副本」「分享或存储到文件」统一为胶囊主按钮。
- **文档处理弹窗（[`Composer.swift`](../App/Documents/Composer.swift)）**：
  - 底部主按钮统一 `.buttonBorderShape(.capsule)` 与半粗字重，保留原生 `.safeAreaInset(edge: .bottom)` 避免 iOS 26 滚动边缘玻璃遮挡末行排序按钮，处理进度条取消按钮扩大至 44pt 触控热区；
  - 弹窗显式设置 `.tint(Color.toolboxTint)`。

## 2. 二级页面全面对齐方案 A

- **「本地副本」快捷工具栏（[`LocalCopiesView.swift`](../App/Documents/LocalCopiesView.swift)）**：`批量重命名`、`压缩为 ZIP`、`解压 ZIP`、`查找重复文件` 从整行绿字升级为 [`CategoryIcon`](../App/UI/ToolsView.swift) 实心圆角方标 + `.primary` 标题 + 副标题 + 灰色右箭头。
- **「工作流」列表页（[`Workflows.swift`](../App/Documents/Workflows.swift)）**：补齐 `.toolboxList()` 分组背景与 `.inline` 标题，为每条工作流配对应首步工具的 [`CategoryIcon`](../App/UI/ToolsView.swift) 实心圆角方标。

## 3. 首屏与工具交互层级优化

- **「充电」首页（[`HistorySection.swift`](../App/History/HistorySection.swift)）**：「备注、事件与报告」与「充电历史与对比」两处卡片链接统一改为彩色图标 + `.primary` 标题 + `.toolboxDetail` 计数 + 灰色半粗箭头，与电源/温度卡片完全齐平。
- **「链接下载」（[`LinkDownloadView.swift`](../App/Downloads/LinkDownloadView.swift)）**：右上角「粘贴」收小为 `.regular` 次级按钮，底部「解析链接」升级为 `.toolboxProminent(active: enabled)` 胶囊主按钮。
- **「无线 U 盘」（[`DriveView.swift`](../App/Drive/DriveView.swift)）**：会话地址与访问码收进清晰圆角 `toolboxWell` 信息框，「开启临时会话」升级为全宽胶囊主按钮。

## 4. 全站主按钮胶囊化与零残余未校准色

- **全站主 CTA 胶囊统一**：为 `Preview`、`Composer`、`DriveView`、`LinkDownloadView`、`BluetoothView`、`PDFPageNumberView`、`PDFStampView`、`PDFPrivacyView`、`PDFDiffView` 补齐 `.buttonBorderShape(.capsule)` 与 `.controlSize(.large)`。
- **全站零未校准前景色**：新增经 8 外观对比度校验的 `Color.toolboxDanger`（[`ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift)），将 [`ImportNotice`](../App/Media/ImportPicker.swift)、[`PDFWorkspace`](../App/PDF/PDFWorkspace.swift)、[`DisplayBridge`](../App/SystemDisplay/DisplayBridge.swift)、[`CutoutOptions`](../App/Media/CutoutOptions.swift)、[`GIFEditor`](../App/Media/GIFEditor.swift)、[`NoteResources`](../App/Notes/NoteResources.swift)、[`WhisperOptions`](../App/Notes/WhisperOptions.swift)、[`TableExtractorView`](../App/PDF/TableExtractorView.swift)、[`Review`](../App/Documents/Review.swift)、[`RedactionOptions`](../App/Documents/RedactionOptions.swift)、[`PrintLayoutOptions`](../App/Documents/PrintLayoutOptions.swift)、[`MediaViews`](../App/Media/MediaViews.swift) 等全部残余 `.orange / .red / .green` 统一收口到校准语义色。
