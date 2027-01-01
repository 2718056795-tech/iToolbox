# iToolbox 0.3.38（58）验收清单

[PR #1](https://github.com/2718056795-tech/iToolbox/pull/1) 指向 `dev`。沿用[第 57 版清单](Build57.md)和[首版 30 项用例](WorkshopCases.md)。保留充电、媒体、语音转写和其他工具。安装包和验收结果须核对同一提交。这里只记录复现方法，不能据此判定设备通过。

## 01　从系统「文件」转成 Word

在「文件 → PDF 工具 → PDF 转 Word」点「浏览文件」，从[合成样本](ImportCheck.zip)选择 `01-Pages.pdf`，如系统要求，点一次「打开」。确认「图文混排」后点「处理并预览」。核对 DOCX 第一页的 NORTH COAST、第二页的 LIGHTHOUSE。保存副本，使用另一款阅读器重开并检查原 PDF 未改动。

- `FileImportTests.testPDFToWordThroughFiles` 使用独立文件提供器，首次选取后验证文件名，并用 Vision 从实际 Word 预览区读取第一页标记。检查附件 `Files-Word-01-Pages-WordPreview`。这条测试不能验证第二页或替代实体打印。
- `DocumentWorkshopTests` 另走文件夹筛选，核对保存前后的 Word 和原 PDF。金额重印、缺字保护和清空后无旧数字沿用[图文测试](Build57.md)。
- 在导入组日志上执行 `python3 scripts/check-note-handoff.py navigation.log 58`。13 个直选用例中 2 个先主动取消再选择，3 个文件夹或粘贴用例另计。打开文档失败后取消再选即使能读到正文，首次仍记失败。若界面持续无结果，保留 WaitingForReturn 截图。旧提交的日志继续用原版本号核对。

## 02、44　将带货币符号的金额写为可计算的 Excel 单元格

从「提取表格」或工作流的「核对表格」进入 Excel。先逐项核对识别值。默认保留带货币符号的原文。要参与计算，开启「金额、百分比和科学计数法转为数值」。此选项只影响 XLSX，CSV 和 Word 不随开关改变。

| 核对内容 | 预期 |
| --- | --- |
| 合成金额 `$1,200.50`、`−$12.25`、`$-25.25` 和 `8.00` | 前三个保留货币符号，四个都是数值，合计 1171.00 |
| `¥ 75.30`、`€1.40` | 可单独计算。按原符号显示，不进行汇率换算。不同币种应分别求和 |
| `$001.00`、`$1,23.00`、`$1.00+2`、`￥-0.00` | 保留文本，避免改写编号、歧义、表达式和负零 |
| 混合表格、跨页重复样式 | 各工作表复用格式，合并范围和空位不变，百分比和科学计数法继续按既有规则处理 |

目前识别前置 ¥、￥、$、€、£、₩、₹、₽、₺、₫、฿、₱ 和紧随其后的可选单个普通空格。要求半角数字、小数点和两位小数，可使用规范的英文千分位与单个负号。超过 15 位的数字、含前导零的编号、货币缩写、后置符号、其他精度及存在歧义的金额保留为文本。计算前请按币种核对数值单元格数量。

## 复现检查

```bash
swift test
python3 -B scripts/test_check_note_handoff.py
CHECK_WORKBOOK_CALC=1 bash scripts/check-workbook.sh
```

- Swift 用例覆盖默认文本、主动启用、跨表复用、负号位置、不规范输入、公式样式字符串及不同币种。检查脚本用独立阅读器重开，再在临时副本中用 LibreOffice 实算 SUM 和 COUNT。正式导出的 XLSX 不写公式或外部链接。
- iOS 处理用例 `testCurrencyExportFromReviewAndWorkflowUsesTheSameNumberFormats` 比对独立工具和工作流的单元格类型与样式。界面用例 `testReadTableEditAndShareExcel` 单击开关，核对旧保存状态已清除，再继续编辑和分享。
- 笔记来源切换后先核对选中项及对应操作，再打开文件夹。PDF 旋转后转图片只点一次菜单。保留首次失败、复测和未分配执行机的取消记录。
- iOS 27 真机、LiveContainer、真实云盘、微软 Word、Excel、WPS 及 AirPrint 仍需分别核对。仅使用合成样本做公开 CI，不上传个人文件。
