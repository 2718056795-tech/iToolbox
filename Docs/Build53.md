# iToolbox 0.3.33 (53) 验收

在 [PR #1](https://github.com/2718056795-tech/iToolbox/pull/1) 的 `d785b35` 上继续，保留充电、媒体和转写。当前为测试候选，尚未合并到 dev。按[首批 30 项](WorkshopCases.md)、已接入工具和[优先项](FeatureRoadmap.md)检查。[原始编号](offline100.md)与[全部 100 项状态](DocumentMatrix.md)分开保存。

## 与第 52 版的关系

第 52 版 `e3c6d69` 已通过 [macOS 构建](https://github.com/2718056795-tech/iToolbox/actions/runs/52051945276)和[文档测试](https://github.com/2718056795-tech/iToolbox/actions/runs/52047743882)。该轮 macOS 核心 577 项，文档测试 53 项，专项界面 7 项。用独立读者检查 47 份合成产物，复测表内金额修改后打印、原图和页脚。两个包均为未签名 iPhone arm64，版本 0.3.32 (52)。仅独立版含接收和小组件扩展。第 53 版须重新运行下方检查。

[第 52 版导入组](https://github.com/2718056795-tech/iToolbox/actions/runs/52047743860/job/160945653757)在 iOS 26.5 模拟器上有 5 项失败，分别是笔记 TXT 的 3 种选择、笔记 DOCX 和无线 U 盘 DOCX。系统文件服务报告 12 次书签错误，失败时选择器没有返回文件 URL。PDF 直选和从目录打开 TXT 成功。不可将该轮计为全过。

第 53 版让笔记与 PDF 一样，取消后由用户重选时切换系统副本与只读访问。无线 U 盘统一使用可勾选单份或多份的入口。收到 URL 后均只在本机副本上工作。若文件服务始终不交回 URL，仍须使用明确授权的目录或粘贴。

模拟器使用另一独立应用 ITBFiles 在最终地址逐项协调写入 7 份合成文件，校验字节并重启。加入透明 PNG 直选生成 PDF。dev UI 手动输入 imports_only 可仅测导入，publish_folder 改用整目录移动，newer_runtime 让导入组使用标准 macOS 26 运行机。两种造样都要点系统「文件」，验证实际正文或输出。样本和测试标记不进入发行包。

## 按昨天的交接表复核

|项目|通过条件|证据位置|
|---|---|---|
|Word 图片、字号、金额和页脚|直接打开实际导出的 DOCX。原 PDF 和结果可切换，文字和图形不重叠。改金额并重新打印，核对新金额、旧字残影、页数与图块。含不可见文字、批注、裁切、覆盖的合成 PDF 分开验证|WordVisibilityTests、WordAdjacentArtworkTests、OutputProofs、DocumentWorkshopTests 和独立读回|
|文件选择后能打开|从系统文件、按文件夹筛选、粘贴、取消重选和同名文件分别进入。观察首选是否成功，打开正文或实际预览并导出。重开选择器成功要单记|FileImportTests、FilteredImportTests、PDFToolIntegrityTests、OutputProofTests|
|入口与旧收藏|文件页的 PDF 工具按页面与压缩、格式转换、识别与表格、排版与打印、标注与签署、核对与隐私分组。搜 PDF、DOCX、长图、Excel、查重和打印进入对应目的地。勾选页后继续处理不重新选文件|PDFToolSearchTests、OfflineDocuments、DocumentWorkshopTests|
|转换与显示|比较浅色和深色、系统字号和大字号下的截图。切换 PNG、JPG、长图仍使用同一批原件。核对 Word、Excel、PDF 的实际内容，检查真机版本号、架构、扩展和 SHA-256|WorkshopUI、分组 UI、verify-workshop-output.py、verify-ipa.py|

### 路线图优先项

|编号|在哪里用|重点检查|
|---|---|---|
|20、26|PDF 工具 → 排版与打印|在第二页前插空白页。用 `{page}`、`{pages}` 核对页眉页脚。过长文字须提示|
|25|标注与签署 → 页码|沿用已有功能。试跳过封面、更改起始值、不同位置。检查原文仍可选|
|30、31|多页合一、统一页面尺寸|2、4、6、9 页合一。验证最后一张空位、纸张方向、留边和原顺序|
|32、33|黑白化、奇偶页分离|分别生成灰度及二值图。三页文件输出第 1、3 页和第 2 页两份副本。单页单独检查|
|48|文字与表格 → 识别二维码与条码|图片、空白页、Code 128 和二维码混排。导出 UTF-8 文本。不会访问链接|
|87、88|文件管理 → 本地副本|搜索可见文字与标签，点开所在 PDF 页。不同名同内容文件经逐字节比对显示，无自动删除|
|93|在本地副本中长按文件|收藏和标签按文件保存。删除同批某一份后，其他记录和原始输入仍保留|
|97|独立安装版 → 系统快捷指令|合并 PDF、提取 PDF 文字、图片转 PDF。核验返回文件，需另测系统索引和签名环境|
|100|单份 PDF 的结果页或本地副本预览|点打印机。系统确认之前不打印。无服务、打开失败和取消应能返回。实际输出须使用 AirPrint 打印机|

### 原有工具增强

- 多图转 PDF 先生成快速副本，再进入排版页重排、选纸张、改目标和文件名。保存后退出编辑器，检查上一页分享的文件名、页序和实际内容。另测取消、重名、空文件和保存时切换格式。PDF 转图片按页面预览，可单张或整批分享。见 MediaHandoffTests、DocumentWorkshopTests、FilteredImportTests。
- 表格校正保留已识别内容，重复空框不再覆盖已有金额。检测合并范围冲突后停止写出。CSV 逐表命名，失败时清理本次副本，不能覆盖原文件。见 ExtractedTableTests、ExcelWorkbookTests、TableCSVTests。
- 单份副本删除时若中断，下次打开会检查实际文件，恢复或完成删除。工作流配置文件异常或已被其他窗口修改时暂停保存，保留磁盘版本和当前草稿。见 LibraryRemovalTests、WorkflowStoreTests。
- 页码预览使用真实页面。排版检查每页数字顺序、金额所属分格及缩略图采样结果。无法按格读取时回退整页金额核对。多行条码转义后仍可按一条一行解析。见 PageNumberBoundsTests、PrintLayoutReadbackTests、PrintLayoutTests、BarcodeReportTests。
- 批量重命名可选择起始号。自定义前缀仅用于副本。解压 ZIP 后选择按目录导出或逐个保存。测试重复路径、符号链接、加密、损坏、取消和空间不足。
- 本地副本的最近打开可以清除，搜索记录默认关闭。全文按需读取，不另建正文索引。仅查已有本地副本，不扫描系统文件夹。PDF 搜索依赖已有可复制文字，跳过风险页。表格或 OCR 的内容需要保存后再查。
- 工作流失败时保留本次会话已生成的中间结果，从失败步骤调整重试。取消时不发布半批结果。旧工作流仍可读取，重试不改写保存的模板。退出本次处理后需要重跑。
- 保留页码、矢量印章、水印、文字差异、涂黑和隐私体检。清除 PDF 属性不等于去除正文隐私。移除批注限于无外观的链接和空白处的墨迹、文本字段。发现遮挡风险时停止导出。文字对比不检查图片。涂黑只处理已选区域，仍要逐页核对。复杂版面、扫描页可能保留为图片。无法确认原文可见性时可能拒绝转换或退回图片。
- 裁切页打印排版及黑白化按图像输出，原文字不可选。含表单、签名、批注或附件等复杂 PDF 可能拒绝排版。拒绝时原件保留。快捷指令限制和替代入口见应用内的工作流说明。

## 运行与判定

1. Linux 或 macOS 运行 `swift test`、`bash scripts/check-word.sh`。执行 `python3 scripts/document-matrix.py` 后，检查矩阵与仓库完全一致。
2. macOS 使用仓库的 XcodeGen、iPhone 15 Pro Max 模拟器，运行 `bash scripts/test-workshop.sh`。从 `dist/screens` 查看页面和合成文件。再按 `.github/workflows/documents.yml` 安装独立读取工具，用 `python3 scripts/verify-workshop-output.py dist/screens/proof` 复读。不得把真实私人材料用作 CI 输入。
3. 核对同一 SHA 的导航、布局、文档、导入、媒体五组界面测试，区分成功、失败、跳过和仅重试后成功。另看首次打开标记。排队超时或模拟器崩溃须重新核实。
4. PR 构建验证兼容和独立目标。手动在同一测试分支运行已有 dev 构建才有可下载测试附件。下载后再次执行 `python3 scripts/verify-ipa.py 文件.ipa compatible` 或 `standalone`，对比同一次打包的哈希。不同任务重编可能产生不同哈希。
5. 真机验收单独记录 iOS 版本、签名、宿主和设备。特别复测 iOS 27、LiveContainer、相机、Apple Pencil 或手写、iCloud 及第三方文件提供者、系统分享接收、快捷指令、物理打印比例、断网首启、VoiceOver 和存储压力。模拟器成功不能替代这些项目。

安装包只有在版本、构建、文件检查均对齐时才可标记为测试候选。未签名包需兼容容器或自行签名，独立版需为主程序和扩展配置相同的 App Group。
