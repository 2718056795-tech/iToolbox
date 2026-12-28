# 第 57 版验收清单

版本 0.3.37（57）。在 [PR #1](https://github.com/2718056795-tech/iToolbox/pull/1) 上复核。下载时请核对运行页的源提交和两份 Info.plist。旧版 Downloads 和 dev-latest 都无法证明本次构建结果。

## 本轮复核

| 路径 | 操作与验收标准 | 对应证据 |
| --- | --- | --- |
| 笔记与转写 → 文件 | 单击 PDF、Word、文本，首次就应读到正文。单独验证取消再选、首次临时副本被同名文件替换、空文件和地址失效。系统未交付地址也要记一次失败，禁止用重选计入首次成功。 | FileImportTests、NoteImportCallbackTests、InPlaceImportVersionTests、check-note-handoff.py 57 |
| 光学文件 | 核对 Zemax、CODE V 切换后按钮分别指明 ZMX、SEQ。选择匹配文件，核对实际读出的光学数据。 | FileImportTests |
| PDF → Word → 图文混排 | 透明图标、分数页宽、中文及裁剪装饰应共存。表内八笔金额、负号、小数点和前导零可编辑。改值后图像资源字节不变。重印后仍为一页，清空金额不残留旧数字。 | WordClippedLedgerTests、check-rendered-word.py |
| PDF → Word → 异常字符 | 两份合成 PDF 分别让 48.27 的小数点、-63.80 的首个数字映射为私用字符。不能变成 4827、-3.80 或 3.80。无法确认时保留整笔金额原图。逐字复核其重印笔画，其余七笔必须保留在对应编号的可编辑表格中。 | WordLayoutTests、WordClippedLedgerTests、check-rendered-word.py |
| 工具 → 3D 文件 | 打开装配、隔离镜片、取消换文件、恢复装配。拖至另一分段松手，再反向拖动，点按两次。对照实际视口的实体、线框和恢复画面。快速甩动需另做设备检查。 | CADAndOpticsTests |
| 在非苹果设备打开图文 Word | 缺少 Helvetica Neue 或苹方时，提供无衬线字体族和 Arial、Microsoft YaHei 候选名称。无网络或字体文件依赖，实际替代字形由阅读器决定。 | WordLayoutTests、check-word.sh、check-rendered-word.py |
| PDF 隐藏内容 | 页面坐标下逐字比较去裁剪对照件和去文字对照件，阻止恢复裁去、遮盖或缺乏独立可见笔画的文字。对照失败时用原页图像。仅在内存中构造对照件，保留原图形的裁剪。 | WordClipInkTests、WordClipVisibilityTests |
| 链接下载 → 批量识字 | 改动笔记后阻止误滑返回，点返回能取消或放弃。撤回改动后可正常返回，保留下载选择。处理菜单可收起、展开。 | DownloadActionsTests |
| 无线 U 盘、媒体 | 未另存接收件、活动会话和临时结果须确认清除，取消应保留。已保存的文件可重新选择或继续操作。 | FilteredImportTests、MediaOperationTests |

## 复现

编译及模拟器检查需要 iOS SDK 26 或更新版本，应用最低运行系统仍为 iOS 17。托管的 Intel 和 Apple 芯片机器都先检测目标 SDK。优先使用 Xcode 26.3，缺失时检查系统默认与其他已安装的稳定版。可运行 `python3 -B scripts/test_ci_xcode.py` 复现默认 Xcode 16.4、目标 SDK 缺失和候选版本回退等情形。

1. 本地运行 `swift test`、`python3 -B scripts/test_check_note_handoff.py`、`bash scripts/check-word.sh`、`CHECK_WORKBOOK_CALC=1 bash scripts/check-workbook.sh` 和 `bash scripts/check-media.sh`。后两项办公文档复读需要 LibreOffice 等测试依赖，参见工作流。
2. 在同一源提交核对编译、document tests、dev UI 的五个组。用 `python3 scripts/check-note-handoff.py navigation.log 57` 复核 imports 组原始日志。普通笔记单选后的首次「打开」也算多余确认。主动取消后再选与允许多选的工具单列。区分 GitHub 等待机器被取消、模拟器断言失败和二次选择成功。
3. 解开 workshop-results。执行 `python3 scripts/verify-workshop-output.py screens/proof` 及 `python3 scripts/check-rendered-word.py screens/proof printed`。渲染每份合成 PDF 的全部页面，复读每一份 DOCX 和 XLSX 的关系、嵌图与内容。单独检查退出或清除之后保留的原件。
4. 用同一分支手动生成两种测试附件，各执行 `python3 scripts/verify-ipa.py 路径 构建类型`，构建类型为 `compatible` 或 `standalone`。正式签名、iOS 27 真机、LiveContainer、相机、云端文件提供器、局域网权限及实物打印仍需单列验证。

首批 30 项见[操作用例](WorkshopCases.md)，其他项目见[原始编号矩阵](DocumentMatrix.md)。本页列出验收条件。每项通过情况以对应提交的实际运行结果为准。只用合成样本进仓库和 CI。
