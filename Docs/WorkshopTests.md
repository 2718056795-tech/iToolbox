# 文件页文档工具 · 分版本验证

## 第 53 版复核入口

见[第 53 版](Build53.md)及同一提交的 Actions 任务。第 52 版的结果对应 `e3c6d69`，详见[双 IPA](https://github.com/2718056795-tech/iToolbox/actions/runs/52051945276)、[模拟器与独立读回](https://github.com/2718056795-tech/iToolbox/actions/runs/52047743882)、[分组界面测试](https://github.com/2718056795-tech/iToolbox/actions/runs/52047743860)。

[实际操作](Workshop.md) · [30 项复测步骤](WorkshopCases.md) · [合成检查包](WorkshopCheck.zip) · [功能清单](DocumentMatrix.md)

## 第 47 版 · 0.3.27

[应用版本 0d4ad2f](https://github.com/2718056795-tech/iToolbox/commit/0d4ad2f900b129ab520bbaf11daa896be919a0f2) · [iPhone 构建和日志](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986537) · [常规回归](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986502) · [文档专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51953349584)

- Linux Swift 6.3.1 运行 475 项、macOS Xcode 26.3 运行 526 项，各自全部通过。两套有重叠，不合计。无线 U 盘单独完成本机回环。
- 两种未签名包均以 iPhoneOS 26.2 SDK 编译。下载后重做 ZIP 完整性、扩展布局、系统版本、arm64 可执行文件和 Word 写入器检查。均未发现夹带样本文档。包检查不能证明真机安装成功。
- iPhone 15 Pro Max、iOS 26.2 模拟器。布局 13 项通过。检查文件页、PDF 工具、笔记、转图、多图转 PDF 及深色大字号表格页。长页底部项目可滚动。
- [导航与处理记录](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986502/job/160613205902) 23 项，22 通过，缺少系统语音资源跳过 1 项。通过的用例包括正常 PDF 与坏文件同批导入、识别扫描件、Word 转笔记、按文件夹选择 PDF 转 Word 再保存、两页转图并写入相册、切换格式撤下旧结果。表格核对页实际修改单元格后，分别走到 Word、Excel 和 CSV 的系统分享界面。这里验证的是系统面板出现，不代表其他应用已接收文件。
- [系统文件初测](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986502/job/160613205425) 15 项中 12 通过、1 项设备摘要跳过、2 项失败。系统「文件」中的 PDF 和 DOCX 都读到了笔记正文。两次 TXT 操作（首次、先取消再选）勾选后点「打开」，界面仍停留在系统选择器。两次都出现 `NSFileProviderErrorDomain -1005`，均无 `picked` 标记。相同 TXT 通过系统文件夹授权和模拟宿主直接选择都读到了中文及页码。这支持使用备用路径，不足以把直接选择判为稳定。
- [媒体初测](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986502/job/160613206022) 8 项通过 7 项。已验证的 Whisper 样本未在 15 秒内出现可选择行。补充失败截图及调用位置后在独立模拟器[重测全部 8 项](https://github.com/2718056795-tech/iToolbox/actions/runs/51954478143)，均通过，包括本机导入、英文音视频转写和模型移除。应用与时限未改，初次超时原因未定。
- [首次专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986488)因 Apple Silicon 运行机容量取消。补测提交 aa1e88d 只改调度，应用、用例及断言与 0d4ad2f 相同。

### 系统文件的独立对照

[同一应用的另一轮导入](https://github.com/2718056795-tech/iToolbox/actions/runs/51957514951)使用 d7d1ebd，Xcode 26.3，iPhone 15 Pro Max 模拟器，iOS 26.2。独立应用 ITBFiles 通过协调写入逐个在最终目录生成文件。原样本发布方式先在临时目录准备完，再移动整个目录。两次都验证同样六份文件的实际字节、终止来源应用、重启模拟器。从系统「文件」进入的点击步骤、确认次数、超时与正文断言不变。

- 12 项文件导入全部通过。另有 3 项设备摘要，2 项通过、1 项跳过。
- [TXT 直选](Screens/Files47/Files-Notes-04-Windows-Imported.png)及[取消后再选](Screens/Files47/Files-Notes-Reopen-04-Windows-Imported.png)都显示预期中文正文。另用 `scripts/check-note-handoff.py` 核对 PDF、DOCX、TXT、模拟宿主直接选择和先取消后选择五条路径。每条均交回 URL，实际完成复制、转换和正文加载，无额外点击或文件夹替代。
- 两轮并非在同一运行机、同一时刻进行。以上只能确认不同条件下的观测结果，不能断定目录移动一定导致错误。普通回归继续测试整目录移动。测试分支提交说明含 `[ui-imports] [individual-files]` 可重做逐文件生成对照，两个造样方式均不进 IPA。
- 真实使用时若选中后不返回，请先确保原件已下载，在系统面板点取消，回到本工具使用「按文件夹筛选」或在系统「文件」拷贝后粘贴。不要反复操作仍停在前台的同一个「打开」按钮。

### 文档专项与独立复读

Intel 上的 iPhone 15 Pro Max 模拟器、iOS 26.2、Xcode 26.3。34 项处理与导入测试、4 项界面测试全部通过。12 个导入用例覆盖临时副本消失、后缀恢复、临时文件夹、读入前替换、同长度改写、分批冲突和部分失败清理。另测同名 PDF 拆分再压缩，解包后两页均可读，标题顺序正确。界面测试包括按目录选择 PDF 转 Word 并保存，图片排序、预览与保存，转图写入相册并撤下旧结果，以及修改表格后打开 Word 分享。这些测试与导航组有重复，不相加。

[取回模拟器生成文件](https://github.com/2718056795-tech/iToolbox/actions/runs/51953349584/artifacts/17915876843)，使用 `python3 scripts/verify-workshop-output.py dist/screens/proof` 完成 12 组外部检查。5 份 DOCX 用 LibreOffice 重开。正文、整页图片、扫描和照片各两页，表格一页。原图和 PDF 各识别一张 4 行 3 列合成表，去除重复表头、修改一格后导出，Word 表格与 CSV 的 21 个单元格逐一相同。独立修改单元格为 `001.75`，保存和重开后仍为该文本。此项仅说明合成样本的结果。

独立核对了 PDF 选页、旋转、合并与标记，图像格式、透明笔迹、证件尺寸、搜索层、表格、重命名、归档和实际写入相册的两张 PNG。1,580,074 字节的基准文件分别生成 400,136 字节的合成 PDF 和 365,262 字节的重压缩 PDF，目标为 500,000 字节。文字提取保留源 PDF 里的 U+2EDA「⻚」，按 U+9875「页」精确搜索可能漏掉。更多检查口径见第 44 版说明。

|构建|字节|SHA-256|
|---|---:|---|
|[兼容版](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986537/artifacts/17913785558)|9,122,433|`8a4682cf0afc8836af4247866335be60b23cd60f429f41adf2c2009e85555f9d`|
|[独立版](https://github.com/2718056795-tech/iToolbox/actions/runs/51947986537/artifacts/17913088491)|9,292,304|`5c8c20971ba6d4839c17836f7c95b794472a04d88bb4194fabb60eee7060ec44`|

[文件页](Screens/Files47/FileTools.png) · [PDF 工具](Screens/Files47/PDFTools.png) · [笔记](Screens/Files47/Notes.png) · [PDF 转图片](Screens/Files47/PDFToImages.png) · [多图转 PDF](Screens/Files47/PhotosToPDF.png) · [深色大字号](Screens/Files47/Table-Large.png)

以上不覆盖实际 iPhone、iOS 27、LiveContainer、个人云盘、文件权限变更、低磁盘、真实相机取景和畸变矫正、手写触控、打印比例或分享扩展跨应用收发。iOS 17 是部署下限，未跑该系统的模拟器。OCR 和复杂原稿仍需对照原件。Word 写出测试与 PDF 识别精度分开评估。

[表格转 Word](Screens/Files47/Table-Word.png) · [PDF 导出后](Screens/Files47/Workshop-Word.png) · [笔记读取 DOCX](Screens/Files47/FilteredFiles-Notes-Word.png) · [同批跳过损坏文件](Screens/Files47/FilteredFiles-PDF-Partial.png) · [工作流](Screens/Files47/Workshop-Flows.png)

[笔记读取 PDF](Screens/Files47/Files-Notes-01-Pages-Imported.png) · [笔记读取 Word](Screens/Files47/Files-Notes-03-Word-Imported.png) · [TXT 直选未交回](Screens/Files47/Files-Notes-04-Windows-Failure.png) · [同一 TXT 改走文件夹成功](Screens/Files47/Files-Folder-04-Windows-Imported.png)

## Word 独立检查

在装有 Swift、python-docx、Pillow、PyMuPDF、LibreOffice 与中日韩字体的机器运行 `bash scripts/check-word.sh`。使用合成内容编译发行版 Swift 写入器，再以独立库读取并修改。检查 DOCX 内部关系、每页方向、图片字节、文字顺序、表格结构和另存结果。没有安装 LibreOffice 时渲染步骤会明确跳过。

Linux 已运行并通过下列项目。没有实际运行 Microsoft Word 或 Pages 客户端。

- 三页正文保持空行、前导零、制表符、特殊符号和多语文字。修改后仍为三页。
- 四页横竖混排，每页内嵌一幅图，无额外空白页。手动缩小一页图片后，LibreOffice 可能在页内靠上显示。
- 两张独立的 Word 表格，第一张保留跨两行两列的合并，第二张在被覆盖的格子中补录文字并拆开该合并。校正值、数字文本、换行和制表符可读回。另保存一份修改后的 DOCX，两份在 LibreOffice 均为一页。

从第 47 版起，`scripts/verify-workshop-output.py` 也对模拟器导出的 Word 表格逐格比对 CSV。对 45、46 版的旧样本请加 `--before-table-word`，第 44 版加 `--before-word`。

## 第 45 版及第 46 版的修复依据

[第 45 版构建](https://github.com/2718056795-tech/iToolbox/actions/runs/51942968954)完成，macOS 核心 507 项通过。[常规回归](https://github.com/2718056795-tech/iToolbox/actions/runs/51942968957)布局通过 13 项，导入 15 项中通过 12 项、跳过 1 项、失败 2 项。笔记打开 PDF 与 TXT 时出现系统文件提供器的书签错误，点过「打开」后仍未收到文件回调。无证据证明是解码故障，也不能把宿主模拟当成在 LiveContainer 实测。另两组未获得运行机。第 46 版保留明确确认，并将笔记首次传输改回请求副本。

[第 45 版补测](https://github.com/2718056795-tech/iToolbox/actions/runs/51946034743)在 Intel 运行机、Xcode 26.3、iOS 26.2、iPhone 15 Pro Max 模拟器完成。20 项处理测试、3 项界面测试通过。核对了 9 张截图，包括[实际保存的 DOCX](Screens/Files45/Word.png)。PDF 转 Word 的界面用例在应用内从合成目录选择、处理、保存到本地副本并检查分享入口。系统「文件」单文件直选由另一组测试负责。

取回[合成输出](https://github.com/2718056795-tech/iToolbox/actions/runs/51946034743/artifacts/17912489260)，11 组独立检查通过。用 LibreOffice 打开 4 份由模拟器导出的 Word。正文、扫描、图片识字各两页，两个可见文字标记按原顺序出现。整页图片文档两页，分别是竖版和横版。常用签名保存、重新读取和移除使用合成笔画。另查了两张系统相册图片、压缩、版面、文字层、表格与压缩包。第 44 版所述的「页」字码位差异仍存在。

[第 46 版 UI](https://github.com/2718056795-tech/iToolbox/actions/runs/51947018379)布局 13 项、媒体 8 项通过，导航 22 项中 21 通过、1 项系统语音资源测试跳过。包括同批导入正常与损坏 PDF、从文件夹导入图片与 PDF、转图后切换格式移除旧输出、表格编辑和导出 CSV 与 Excel、Whisper 本地模型转写。Intel 导入组运行到 50 分钟时被中断，不能判为通过。[部分日志](https://github.com/2718056795-tech/iToolbox/actions/runs/51947018379/artifacts/17913603784)中笔记 TXT、取消重选、模拟宿主、目录、DOCX 已过，PDF 直选超时。此时选择器条目已不再可见，尚未验证到正文。与第 45 版两次仍停留在系统选择器的现象不同。打包和文档专项被第 47 版接替，未发第 46 版安装包。

### 核对系统文件回调

在导入任务中下载 imports-log（旧版 import-log），解压后运行 `python3 scripts/check-note-handoff.py navigation.log 47`，版本参数也支持 45 和 46。检查五种笔记直选路径的点击次数、临时副本与只读请求、系统交回、复制、解码和正文就绪事件。脚本另检查正常取消只发生在指定用例内。未执行、重复、出现额外重选、事件缺失或时序不符均返回非零，需再读原日志。原 XCTest 检查正文标记与选择器关闭。该脚本对 45 版运行确实报告 PDF、TXT 两处失败。

## 第 44 版补测与第 45 版改动依据

[常规回归首次运行](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713064/attempts/1) 57 项中 52 通过、2 跳过、3 失败。PDF 转图片漏点文件夹多选的确认按钮，修正用例后原应用在文档专项中通过。笔记 TXT 直选有一次点击后没有收到系统回调，失败截图仍停留在文件面板。另有视频字幕用例在系统界面查询超时。旧版常规复跑已停止，由第 45 版运行覆盖改动后的选择流程。

[补测运行](https://github.com/2718056795-tech/iToolbox/actions/runs/51941952814)使用 7cc4eb5，应用处理代码与第 44 版相同。iPhone 15 Pro Max 模拟器，16 项处理测试、2 项界面测试通过。另取回 [workshop-results](https://github.com/2718056795-tech/iToolbox/actions/runs/51941952814/artifacts/17910431926) 的合成产物做 10 组外部核对。外部检查的数量不与 XCTest 数量相加。

- 04、10、14、16、17、22、27、34 用两张有不同颜色和文字的输入反序合成，检查 PNG、JPG 和长图上下顺序。再拆分、反向合并、水印与批量输出。裁边后两页宽高均为原先的 90%。系统相册的两个新增 PNG 分别为 1260 × 1680，Tesseract 独立读到了两个不同页标记。
- 05、19、21 用 105 页中英混合 PDF 取第 1、52、105 页。另删除其他页面、旋转第 52 页再移动，读取结果为 105、1、52，末页旋转 90°。独立读取器与 TXT 的文本按空白分隔后完全一致。合成输入中的「页」被系统字体编码为 U+2EDA「⻚」，两者均保留这个偏旁字符。精确检索 U+9875 可能漏掉。测试先检查原始码位一致，再仅针对这个字核对预期页标。
- 18 用固定噪声与可读标记构成 1,580,069 字节的基准 PDF。目标为 500,000 字节，直接合成得 400,146 字节，已有 PDF 压缩得 365,265 字节。两个结果渲染后均能读到原标记。此样本的结果不外推到其他文件。
- 02、44 用同一张 4 行 3 列合成表分别输入 PDF 与光栅图，Vision 返回的两张表和预期 24 个单元格逐一相同。合并去重表头、校正一格，复读 CSV 和 XLSX 为 7 行 3 列，另修改工作簿再读回。合并单元格与长编号另用写入器夹具验证，不代表复杂表格 OCR 已通过。
- 15、45 检查双图 OCR 的顺序，并在生成的可搜索 PDF 中按页搜索标记。38、40、66、67 对比四种扫描模式的像素，校验透明背景、保留笔画及第二页签名区域。合成笔迹不等同于真人手写。
- 41、70 核对 A4、正反位置和每面 85.60 × 53.98 mm 的版面尺寸，容差 0.45 mm。两个证件区域都有水印，外部没有新增像素。尚未打印尺量。
- 86、89、94、95 检查重命名结果、ZIP 内字节、保存后查询和删除记录，运行五个序列化后重载的模板。核对和对外分享由用户完成。
- 36、37 的相机和边界校正、66 的实际手写、68 的真机使用、96 的跨应用收发，以及 iOS 27、LiveContainer、存储不足和真实云盘均未在这次模拟器测试中验收。

[多选确认截图](Screens/Files44/PDFToImages-Selected.png) · [实际写入相册后的界面](Screens/Files44/PDFToImages.png)

### 重做独立检查

从对应专项下载 workshop-results，解压到临时目录。安装测试机所需的 PyMuPDF、Pillow、NumPy、python-docx、openpyxl 和 Tesseract 英文数据。执行下行命令时将最后的路径替换为解压出的合成目录。第 44 版才需要加上 `--before-word`。

```bash
python3 scripts/verify-workshop-output.py dist/screens/proof
```

## 第 44 版 · 入口合并

[应用代码 acda113](https://github.com/2718056795-tech/iToolbox/commit/acda113b3508e8d215ab7ef60d458e4273c26797) · [设备构建](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713068) · [模拟器专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713133) · [常规回归](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713064)

[未签名兼容版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/6ab310d0d2fbc3a08de56676ce5fcdc22f915282/Downloads/iToolbox-compatible.ipa) 为 iPhone arm64、iOS 17.0 起，Xcode 26.3（17C529）及 iPhoneOS 26.2 SDK。9,072,209 字节，SHA-256 为 `7292fdf8d4b127e23ac7f3c8f434bc36e1bfff6c020a9ab3398b19afad8df2e9`。完成包内检查、Mach-O 和版本核对，固定链接与 dev 链接分别重下后和 Actions 产物逐字节相同。

[独立版，登录 GitHub 后下载并解开外层 ZIP](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713068/artifacts/17907094348) 为 9,242,762 字节，SHA-256 为 `217cdc1c4b648e449d4ef9dde5ed05366e00731a987641e7b54c1485efd0e200`。同一 SDK，iPhone arm64，未签名。重下后核对了版本、架构和包内结构。独立版带接收扩展与小组件，需自行配置签名和 App Group。

[Mac 构建与验证](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713068/job/160571537745)成功。503 项核心测试及无线 U 盘本机回环通过。[排版组](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713064/job/160571538089) 13 项通过。其他常规回归组的最新结果见上方 Actions 链接。

Linux Swift 6.3.1 核心测试 454 项通过。另提取本版文件页分组、处理动作归属、搜索、收藏转换逻辑，在隔离环境中模拟开启与隐藏无线 U 盘两种配置，各 22 种文档处理动作均匹配唯一的主入口。文件页分别显示 12 或 11 个工具，旧收藏去重检查通过。此项只核对逻辑，未加载 SwiftUI。

Xcode 26.6，iPhone 15 Pro Max 模拟器，iOS 26.5。[文档专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51934713133/job/160571537678)通过 8 项应用内测试及 1 项界面测试。检查了 22 个动作的归属、收藏映射、损坏输入与取消、批次副本、证件与滤镜、裁剪、排序和字节目标、转换和签名、ZIP 和工作流。界面测试还明确检查「本机处理」「文档工坊」与 PDF 空白页的两个重复转换入口没有出现。

以下是此次模拟器测试的六张原图。文件页上半部保留原有分组，PDF 页面提供压缩、裁边、水印、签名。向下滚动可达文件管理。原有「多图转 PDF」可以打开排版页。将第 2 张移到最前，预览第一页和保存后均显示第 2 张的测试内容。最后从文件页直接进入工作流。固定截图只展示当时的可见区域。尚未真机验收相机、系统签名、分享接收、文件提供方、LiveContainer 或 iOS 27。

|文件|PDF 工具|调整顺序|
|:---:|:---:|:---:|
|[![文件](Screens/Files44/Home.png)](Screens/Files44/Home.png)|[![PDF 工具](Screens/Files44/PDF.png)](Screens/Files44/PDF.png)|[![调整顺序](Screens/Files44/Order.png)](Screens/Files44/Order.png)|
|预览|保存后|工作流|
|[![预览](Screens/Files44/Preview.png)](Screens/Files44/Preview.png)|[![已保存](Screens/Files44/Saved.png)](Screens/Files44/Saved.png)|[![工作流](Screens/Files44/Flows.png)](Screens/Files44/Flows.png)|

## 第 43 版

[应用代码 60de602](https://github.com/2718056795-tech/iToolbox/commit/60de602fb7b13b2eba6839465e82b624eb62bfc3) · [设备构建](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987137) · [常规 UI](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087) · [工坊专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987055)

[未签名兼容版](https://raw.githubusercontent.com/2718056795-tech/iToolbox/0c00f665d3a53e66eeb0895e7795d963df625eb2/Downloads/iToolbox-compatible.ipa) 为 iPhone arm64、iOS 17.0 起，Xcode 26.3（17C529）、iPhoneOS 26.2 SDK。9,020,452 字节，SHA-256 为 `b5fd386b28608f53c07fc5aef5ef1e1874b183a8222afd3e41d7159c2d7a8a48`。完成包内检查、Mach-O 和版本核对。dev 与固定直链分别下载，比对结果与 Actions 产物逐字节一致。

[独立版，登录 GitHub 下载并解开外层 ZIP](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987137/artifacts/17903538821) 为 9,196,282 字节，SHA-256 为 `aae8f0d9bf001ce547f297420288163cfc71673f4e8eced0e0b0d4d268aa91c0`。同一 SDK 构建，iPhone arm64，未签名。下载后通过脚本、包版本和架构检查，包含 Receive 和 ToolboxWidget，主应用与扩展的 SharedGroup 一致。真机需另行配置签名与 App Group。

- [设备打包与测试](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987137/job/160540827307)完成。macOS 核心测试 503 项通过，0 失败，另通过无线 U 盘本机回环测试。核心测试在各平台有重叠，不把 Linux 和 Mac 项数相加。
- Linux Swift 6.3.1 调试配置 454 项通过。新增旋转页和已有裁边、大小不变及小于 0.1% 的差异、表格跨页标记和整行拆分标记。重新用 openpyxl 和 CSV 独立读取器检查输出，原数值和前导零保留。
- Xcode 26.6，iOS 26.5，iPhone 15 Pro Max 模拟器。工坊 7 项处理测试和 1 项界面测试全部通过。新增同一工作流处理两份 PDF，核对左边 25%、上边 10% 的裁边结果和未修改的源文件。
- 界面测试重新生成两页 PDF。原图中 Page 2 已移至第一项，预览顶部只显示 68 KB，保存后出现系统分享按钮。对比第 42 版的「−0%」已消失。核对以下 5 张截图的主要内容、顺序和主操作。相机、真实票据与跨应用收发仍待真机验证。

### 常规回归

[GitHub Actions 实时结果](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087) · [导航复测](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160565240403) · [排版复测](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160565240117)

- iOS 26.2 的[媒体组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160540827105) 8 项通过。[导入与摘要组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160540827154) 14 项通过，包括全部 12 项文件导入。系统未生成设备摘要，跳过 1 项，已验证本机摘录和恢复原文。
- 首次调度的导航和排版任务因 macOS 托管机器容量不足被取消，未开始测试。换用 iOS 26.5 的[导航组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160554524149) 19 项通过、1 项跳过、1 项失败。工坊排序、预览、保存和工作流通过。系统英语语音包不可用，跳过语音用例。笔记思维导图的折叠按钮存在，但滑动后仍不可点击。
- 同轮[排版组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160554523845) 11 项通过、2 项失败。3D 图层恢复「全部显示」等待超时，下一项启动系统文件选择器前未能终止上一进程。不能据此确认是运行环境还是应用问题。上述两组用同一应用提交在另一批机器复测，最终状态见上方实时结果。未修改这三条测试或对应的原有功能。

- 同一份第 43 版代码在 iOS 26.2 复测。[排版组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160565240117) 13 项通过，包括 3D 图层与文件选取。[导航组](https://github.com/2718056795-tech/iToolbox/actions/runs/51924987087/job/160565240403) 20 项通过，包括思维导图展开和收起，跳过系统英语语音包 1 项。按各组最终结果共 55 项通过、2 项跳过、0 失败。此次通过不能排除 iOS 26.5 的兼容问题。

### 工坊专项原始画面

|文档工坊|顺序和纸型|预览|
|:---:|:---:|:---:|
|[![文档工坊](Screens/Workshop43/Home.png)](Screens/Workshop43/Home.png)|[![顺序和纸型](Screens/Workshop43/Order.png)](Screens/Workshop43/Order.png)|[![预览](Screens/Workshop43/Preview.png)](Screens/Workshop43/Preview.png)|
|保存后|工作流| |
|[![保存后](Screens/Workshop43/Saved.png)](Screens/Workshop43/Saved.png)|[![工作流](Screens/Workshop43/Flows.png)](Screens/Workshop43/Flows.png)| |

## 第 42 版

应用源代码 [61058af](https://github.com/2718056795-tech/iToolbox/commit/61058af5a398f59894f9b604fdfa9b49ff959843) · [设备构建记录](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331283) · [常规 UI](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248) · [工坊专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331192)

[30 项复测步骤](WorkshopCases.md) · [合成检查包](WorkshopCheck.zip) · [操作说明](Workshop.md)

### 设备构建与分发

Xcode 26.3 (17C529)，iPhoneOS 26.2 SDK。两份 IPA 均为 iPhone arm64、最低 iOS 17.0，均未签名。设备包构建成功不等同真机运行通过。

|包|字节|SHA-256|
|---|---:|---|
|[兼容版固定直链](https://raw.githubusercontent.com/2718056795-tech/iToolbox/1838a9cd5e76c87f41831279e69123aab233fa78/Downloads/iToolbox-compatible.ipa)|9,000,404|3d02cf4bdbf62d4b8f431da4393f73c08e6300fd360d0e4848d01ed2a87e72bc|
|[独立版，需 GitHub 登录下载外层 ZIP](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331283/artifacts/17901429028)|9,174,766|fa33b8086e47f377e52508d1336e9b29441dff922a4bc933640bf74e80ffc56d|

下载 Actions 包后重新运行 scripts/verify-ipa.py。两版均通过 ZIP 校验、版本、权限文案、许可、资源、生产包排除测试入口和扩展差异检查。另核对 Mach-O 标头及 Info.plist。兼容版无扩展，独立版有 Receive 和 ToolboxWidget，三份 SharedGroup 一致。固定直链与 dev 直链分别匿名重下，SHA-256 与 Actions 一致。正式签名、独立版的 App Group 读写和 LiveContainer 运行仍待实机。

### 已运行检查

- 在 Linux 上使用 Swift 6.3.1 执行 swift test，450 项通过。早先 Swift 6.1.2 编译原有 PowerReading 的可选布尔分支时报穷举检查错误，升级验证工具链后通过，未改动充电逻辑。
- macOS 的 swift test 运行 499 项，0 失败。与 Linux 有重叠，不相加。另通过无线 U 盘本机回环检查。
- 用 scripts/check-workbook.sh 编译实际导出器，由 openpyxl 和 Python CSV 独立读取。合并表头、人工补录、长编号、前导零、负小数、百分比、科学计数法、空格位及类公式文本检查通过。未用桌面 Excel 手工打开。
- Linux 隔离运行 ArchiveEngine 和固定版本 ZIPFoundation，正常往返、多目录同名平铺、取消、无效输入、撞名和无效名称检查通过。此项使用独立测试环境的进度适配，不覆盖 iOS 文件提供方。
- [合成检查包](WorkshopCheck.zip) 包含 20 个条目，生成时核对 ZIP 完整性、有效 PDF 页数、加密样本口令和无文字层样本。另用 Poppler pdftotext 复核中英文标题、105 页末页及扫描件无文字。负例是故意损坏或为空的输入。样本可用不代表每个样本已经在 iPhone 上验证。
- 第一次设备编译和布局任务都在水印表单的 Section 声明报错。后续按 Xcode 诊断修正，在上方应用提交重建。

### 第 42 版模拟器结果

- Xcode 26.3，iPhone 15 Pro Max 模拟器，iOS 26.2。[导航](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248/job/160529012250) 20 项通过、1 项跳过，[导入](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248/job/160529012569) 14 项通过、1 项跳过，[排版](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248/job/160529012522) 13 项通过，[媒体](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248/job/160529012464) 8 项通过。合计 55 项通过，2 项跳过，0 失败。跳过原因分别为系统英语语音包不可用和未生成系统摘要。
- Xcode 26.6，iPhone 15 Pro Max 模拟器，iOS 26.5。[工坊专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331192) 的 6 项处理测试和 1 项界面测试通过。处理测试包含排序与字节目标、未达标、原件完整性、文件转换、图章、透明通道、证件纸型、滤镜、工作流、ZIP、错误、取消、批量存取和删除。界面用例也在导航组执行，两个系统的结果分开记录。
- 在模拟器用两张仅供测试的 PNG 完成入口、上移、生成、预览、保存、显示分享入口与打开模板列表。未将显示分享按钮计作其他 App 收到文件。截图中的发票字样均由测试代码生成，实际 PDF 第一页显示了上移后的第 2 张图。预览及已保存的主按钮可见，工具列表可在悬浮底栏下继续滚动。截图暴露出同一份文件显示「−0%」的问题，第 43 版修正。此处保留原图。

|文档工坊|调整顺序|预览|
|:---:|:---:|:---:|
|[![文档工坊](Screens/Workshop42/Home.png)](Screens/Workshop42/Home.png)|[![调整顺序](Screens/Workshop42/Order.png)](Screens/Workshop42/Order.png)|[![预览](Screens/Workshop42/Preview.png)](Screens/Workshop42/Preview.png)|
|保存后分享|工作流|已有的多图入口|
|[![保存后分享](Screens/Workshop42/Saved.png)](Screens/Workshop42/Saved.png)|[![工作流](Screens/Workshop42/Flows.png)](Screens/Workshop42/Flows.png)|[![多图转 PDF](Screens/Workshop42/ImagesToPDF.png)](Screens/Workshop42/ImagesToPDF.png)|

## 尚需真机

iPhone 15 Pro Max、iOS 27 及以上的相机校边、暗光去阴影、宿主照片与相机权限、分享接收、实际打印比例、VoiceOver、低存储中断、峰值内存、耗电和首次断网运行均待核对。项目沿用 iToolbox 的 iPhone 目标和原硬件功能，本次未做上架或 iPad 验收。
