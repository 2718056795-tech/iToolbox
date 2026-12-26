# 文档工坊 · 0.3.24（42）验收

应用源代码 [61058af](https://github.com/2718056795-tech/iToolbox/commit/61058af5a398f59894f9b604fdfa9b49ff959843) · [设备构建记录](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331283) · [常规 UI](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331248) · [工坊专项](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331192)

[30 项复测步骤](WorkshopCases.md) · [合成检查包](WorkshopCheck.zip) · [操作说明](Workshop.md)

## 设备构建与分发

Xcode 26.3 (17C529)，iPhoneOS 26.2 SDK。两份 IPA 均为 iPhone arm64、最低 iOS 17.0，均未签名。设备包构建成功不等同真机运行通过。

|包|字节|SHA-256|
|---|---:|---|
|[兼容版固定直链](https://raw.githubusercontent.com/2718056795-tech/iToolbox/1838a9cd5e76c87f41831279e69123aab233fa78/Downloads/iToolbox-compatible.ipa)|9,000,404|3d02cf4bdbf62d4b8f431da4393f73c08e6300fd360d0e4848d01ed2a87e72bc|
|[独立版，需 GitHub 登录下载外层 ZIP](https://github.com/2718056795-tech/iToolbox/actions/runs/51921331283/artifacts/17901429028)|9,174,766|fa33b8086e47f377e52508d1336e9b29441dff922a4bc933640bf74e80ffc56d|

下载 Actions 包后重新运行 scripts/verify-ipa.py。两版均通过 ZIP 校验、版本、权限文案、许可、资源、生产包排除测试入口和扩展差异检查。另核对 Mach-O 标头及 Info.plist。兼容版无扩展，独立版有 Receive 和 ToolboxWidget，三份 SharedGroup 一致。固定直链与 dev 直链分别匿名重下，SHA-256 与 Actions 一致。正式签名、独立版的 App Group 读写和 LiveContainer 运行仍待实机。

## 已运行检查

- 在 Linux 上使用 Swift 6.3.1 执行 swift test，450 项通过。早先 Swift 6.1.2 编译原有 PowerReading 的可选布尔分支时报穷举检查错误，升级验证工具链后通过，未改动充电逻辑。
- macOS 的 swift test 运行 499 项，0 失败。与 Linux 有重叠，不相加。另通过无线 U 盘本机回环检查。
- 用 scripts/check-workbook.sh 编译实际导出器，由 openpyxl 和 Python CSV 独立读取。合并表头、人工补录、长编号、前导零、负小数、百分比、科学计数法、空格位及类公式文本检查通过。未用桌面 Excel 手工打开。
- Linux 隔离运行 ArchiveEngine 和固定版本 ZIPFoundation，正常往返、多目录同名平铺、取消、无效输入、撞名和无效名称检查通过。此项使用独立测试环境的进度适配，不覆盖 iOS 文件提供方。
- [合成检查包](WorkshopCheck.zip) 包含 20 个条目，生成时核对 ZIP 完整性、有效 PDF 页数、加密样本口令和无文字层样本。另用 Poppler pdftotext 复核中英文标题、105 页末页及扫描件无文字。负例是故意损坏或为空的输入。样本可用不代表每个样本已经在 iPhone 上验证。
- 第一次设备编译和布局任务都在水印表单的 Section 声明报错。后续按 Xcode 诊断修正，在上方应用提交重建。

## 第 42 版模拟器结果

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
