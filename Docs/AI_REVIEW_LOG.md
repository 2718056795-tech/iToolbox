# 第 51 版 AI 审核改动日志

面向下一轮代码与架构审核。开发只在 `dev` 进行，不改 `main`。本轮优先改排版引擎、导入链路和信息架构，界面保持现有 Apple 原生 SwiftUI / Liquid Glass 语言。

审核入口：[HANDOFF.md](../HANDOFF.md) · [界面规范](Design.md) · 设计参考 [apple-style-ui-design](https://github.com/2718056795-tech/apple-style-ui-design)

## 版本与历史链接索引

工作分支 `cursor/v51-layout-import-audit-4a78`，PR [https://github.com/2718056795-tech/iToolbox/pull/1](https://github.com/2718056795-tech/iToolbox/pull/1)，base 为 `dev`。不改写已推送提交。

| 轮次 | 版本 | 分支 | 提交 | PR | 摘要 |
|---|---|---|---|---|---|
| 1 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [b8a2ec7e080dba08b166d3d379f9b641b2a76efb](https://github.com/2718056795-tech/iToolbox/commit/b8a2ec7e080dba08b166d3d379f9b641b2a76efb) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 审核上一版分行与字号，修正导入取样、搜索归类和审核记录 |
| 2 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [920c8f15dc829ebcc6e256179bdc2883d09207a9](https://github.com/2718056795-tech/iToolbox/commit/920c8f15dc829ebcc6e256179bdc2883d09207a9) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 保留 PDF 嵌入图和软掩模，按原坐标锚定，限制图文混排不跨页 |
| 3 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [47747378bf034e5350641e8a84837568798dbde0](https://github.com/2718056795-tech/iToolbox/commit/47747378bf034e5350641e8a84837568798dbde0) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 色带改为 DrawingML，折行合并，指向 dev 的 PR 跑测试但不发布产物 |
| 4 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [78e24daf20309e398de9e2c38013e3d28a9a3471](https://github.com/2718056795-tech/iToolbox/commit/78e24daf20309e398de9e2c38013e3d28a9a3471) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 修模拟器测试卡点，Word 表格字体与质量体检，dev 推送后发布 IPA 预发布直链 |
| 4 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [0155d29f51ebab6fb745a089c4cf86d7d2d72e0d](https://github.com/2718056795-tech/iToolbox/commit/0155d29f51ebab6fb745a089c4cf86d7d2d72e0d) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 写入第 4 轮根因、实测和历史链接索引 |
| 4 索引 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [8d32cf440671582f8f8923409a0abf01452469a7](https://github.com/2718056795-tech/iToolbox/commit/8d32cf440671582f8f8923409a0abf01452469a7) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 把审核记录提交补进索引 |
| 5 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [6bdb62ec7268f00a011b521810eccb8b21e62f6e](https://github.com/2718056795-tech/iToolbox/commit/6bdb62ec7268f00a011b521810eccb8b21e62f6e) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 文字加粗、斜体和颜色，细线按源线宽，新增涂黑脱敏 |
| 6 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [d9e0eea7008ff745539de9fc8bb13c1bba186d0e](https://github.com/2718056795-tech/iToolbox/commit/d9e0eea7008ff745539de9fc8bb13c1bba186d0e) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 修复深底白字被提前清除、DOCX 搜索误入表格，页脚改为独立 footer |
| 6 媒体 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [6d7f6dd9aacdc506c3cd00ec77274f95a1a2b60c](https://github.com/2718056795-tech/iToolbox/commit/6d7f6dd9aacdc506c3cd00ec77274f95a1a2b60c) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 下载后的处理动作默认展开，提取音频按钮保持可见 |
| 7 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [e41c96cf9d99986ea1957165ed31a16c77b68877](https://github.com/2718056795-tech/iToolbox/commit/e41c96cf9d99986ea1957165ed31a16c77b68877) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 离线 PDF 差异对比，表格标题跨列合并 |
| 7 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [ee0b53cc114a1df04fb96a5095d0773ff9b9de7f](https://github.com/2718056795-tech/iToolbox/commit/ee0b53cc114a1df04fb96a5095d0773ff9b9de7f) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 写入第 7 轮记录与提交索引 |
| 8 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [4fde8ee69ed3c0f82bd8e2019d261f0bf65fb991](https://github.com/2718056795-tech/iToolbox/commit/4fde8ee69ed3c0f82bd8e2019d261f0bf65fb991) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 修复图文混排丢字，并加入 PDF 隐私体检 |
| 8 导入 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [02c142e202b891721ba1886b51caeb34555f24c5](https://github.com/2718056795-tech/iToolbox/commit/02c142e202b891721ba1886b51caeb34555f24c5) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 文件夹列表出现后再绑定文件行，避免等待绑到空的 Other 元素 |
| 8 媒体 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [0ec4550a2b4df3aa13f704a8bc6e33f6c0d8a081](https://github.com/2718056795-tech/iToolbox/commit/0ec4550a2b4df3aa13f704a8bc6e33f6c0d8a081) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 下载处理按钮滚进可见区域后再点按 |
| 9 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [734716215f14de2d2ee367d3daef02155172c570](https://github.com/2718056795-tech/iToolbox/commit/734716215f14de2d2ee367d3daef02155172c570) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 合并被小数点拆开的金额，并补上防盗水印 |
| 10 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [1fa57f2b41d0fa304a0b57a9762ee2065e1eb2bf](https://github.com/2718056795-tech/iToolbox/commit/1fa57f2b41d0fa304a0b57a9762ee2065e1eb2bf) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 水印画进 PDF 上下文，笔记输入等到全文 |
| 10 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [1b25d6431efa15177084083b976e854588a9fb9c](https://github.com/2718056795-tech/iToolbox/commit/1b25d6431efa15177084083b976e854588a9fb9c) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 写入第 10 轮记录与提交索引 |
| 11 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [06afd7418d79f72e060c294429263cd67178921b](https://github.com/2718056795-tech/iToolbox/commit/06afd7418d79f72e060c294429263cd67178921b) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 单页页脚边距与 PDF 专业页码 |
| 11 记录 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [d8266caf46a06d8004954e258fda5eba24838579](https://github.com/2718056795-tech/iToolbox/commit/d8266caf46a06d8004954e258fda5eba24838579) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | 写入第 11 轮记录与提交索引 |
| 12 | 0.3.31 (51) | `cursor/v51-layout-import-audit-4a78` | [4dda630923a931fd208798e21dd2c2dde822ee63](https://github.com/2718056795-tech/iToolbox/commit/4dda630923a931fd208798e21dd2c2dde822ee63) | [#1](https://github.com/2718056795-tech/iToolbox/pull/1) | PDF 矢量印章与主按钮层级 |

## 1. 上一版 Grok 改动审计

基线提交：`4a7939d`（`dev`）。上一版实际代码改动只有 `59997fc` 对 `Core/WordLayout.swift` 的两处调整，外加 HANDOFF / CHANGELOG 记录。

| 项目 | 结论 | 处理 |
|---|---|---|
| 行分组容差 `0.55` → `0.35` | 方向对，但过粗。只收紧中心距，同列双语标签和跨列金额仍可能并成一行；同一行不同字号也可能被拆开。没有回归样本。 | **修正**。改为 `WordLine.sharesBand`：跨列仍用 `0.55` 容纳基线抖动；同列叠行只有几乎共线才合并。 |
| `halfPoints` 改为优先原字号、极窄行温和缩小 | 比原来的 `height/11` 更可读，但公式随意，且未按 Word 半磅与 twip 的换算来判断“能否放进当前行”。没有测试。 | **修正**。能放进当前行就保留原字号；放不下时不低于原字号的 75%。 |
| HANDOFF 写“已改进”“合成样本待补” | 记录超前。当时没有新增测试，也没有跑 Linux 核心测试。 | **修正记录**。本轮补了合成样本，并写明实测结果。 |
| HANDOFF 错别字“跐行” | 应为“执行”。 | **已改**。 |
| 文件打不开、分类、CI 路径 | 上一版未改。HANDOFF 仍把这些列为待办，判断正确。 | 本轮继续做。 |

保留：图文混排默认入口、仅文字 / 整页识字 / 整页图片、PDF 工具归类、第 50 版直达系统文件。没有回退这些能力。

## 2. 本轮方案选择

原则：先改决定结果的引擎和链路，界面只补缺失入口和搜索词，不重做配色或卡片。

### 2.1 PDF 转 Word 排版

**选了什么**

- 把“是否同一行”收成 `WordLine.sharesBand`，`WordLayout` 与 `PDFWordLines.ordered` 共用。避免两处阈值各改各的。
- 同列文字（双语标签上下两行）不再因为中间金额的中心距接近而被并进同一行。
- 字号按 `height / 10` 半磅判断能否放进 exact 行高，而不是继续用经验除数。
- 单独落在页面右半边的金额也右对齐。双语行拆开后，金额不再跟左侧标签同一行，旧条件 `left > 0` 会让它掉回左对齐。

**为什么不选别的**

- 继续只用 `0.35`：实现快，但会拆开带上下标或不同字号的同一行，表格阅读顺序会坏。
- 立刻做跨行合并（`vMerge`）：更接近原 PDF 的双语单元格，但要改表格网格、空单元格和编辑回读，风险大于本轮可验证范围。
- 改成 `atLeast` 行距：字号更好保，但整页定位会漂，页脚更容易被挤出。

**下一轮更优解**

1. 双语标签做成跨两行的单元格，金额垂直居中，字号不再为挤进行高而缩小。
2. 用 PDF 基线而不是 `midY` 分行。当前 `WordLine` 只有矩形。
3. 页脚日文要在真实 PDFKit 渲染后核对，Linux 合成矩形不能代替字形裁切。

### 2.2 文件导入

**选了什么**

- 选择器在窗口未就绪、或上一个面板还在关闭时重试呈现，而不是立刻报“请等当前窗口关闭”。这是取消后马上重选时的真实失败路径。
- 路径中带 `Inbox` 的宿主副本立即取样。LiveContainer 会改写 Inbox 位置，只认沙盒根目录会漏掉。
- `NSFileCoordinator` 失败后，用已持有的安全范围 URL 再读一次。部分宿主给出可读 URL，但协调锁失败。

**为什么不选别的**

- 所有文件都改成立即打开：iCloud 未下载文件需要协调读取才能取回，不能一刀切。
- 失败后自动改 `asCopy` 再弹一次选择器：用户会看到第二次系统面板，且可能读到另一份文件。第 50 版已经用“下一次手动重选才改传输模式”。

**下一轮更优解**

1. 真机 / LiveContainer 区分“选择器没交回 URL”和“交回后复制失败”。
2. 对第三方网盘记录失败阶段，但不要把用户文件名写进仓库日志。
3. iOS 27 文件提供者若不再使用 Inbox，再收紧瞬时路径判断。

### 2.3 功能归类与信息架构

**选了什么**

- 不新增一级入口，不删现有工具。
- 搜索补上「图文混排」「DOCX」「文档识字」「文件重命名」，避免用户用旧称找不到归属。
- 已打开 PDF 后，「更多」可直接转 JPG 或长图，沿用当前选页，不必退回再选文件。原来的「PDF 转图片」仍走原来的 PNG 导出，避免打断已有测试和操作。
- 「提取表格」同时留在文件页和 PDF 工具内：前者收图片和 PDF，后者处理已选页。这是不同输入，不是重复入口。
- 「批量识字」与「笔记与转写」、「批量重命名图片」与「本地副本」重命名、「按大小压缩」与「PDF 压缩」能力不同，全部保留。
- 工作流继续不加「手写签名」和「导入文件」：签名要本人确认，导入不是处理步骤。

**界面**

对照了 `apple-style-ui-design` 的 DESIGN.md、SKILL.md、semantic-roles.json。`tokens.json` 是旧主题，README 写明新设计从通用指南开始。iToolbox 继续用系统分组背景、蓝色操作色、44 pt 点击区和 iOS 26 Liquid Glass，不把旧示例里的雾灰底、钴蓝卡片或电量百分比搬进来。

**下一轮更优解**

1. 把「更多 → PDF 转图片」收成与空态相同的 PNG / JPG / 长图选择页，并同步改 `PDFTests`。
2. 搜索「Word」会同时命中 PDF 转 Word 和表格转 Word。若以后要只显示一个结果，应按输入类型再分流，而不是删掉其中一个能力。

### 2.4 Linux 测试环境

- `PowerReading` 的 `Bool?` 分支改成 `.some(true/false)` / `.none`，行为不变，只为当前 Swift 6.0.3 能编译。
- Linux 上 `String(data:encoding: GB18030)` 会失败。解码改在 Apple 路径失败后走 `iconv`，仍做无损往返校验。iOS 仍走原来的 Foundation 路径。

## 3. 改动文件

| 路径 | 原因 | 核心逻辑 | 风险 | 回滚 |
|---|---|---|---|---|
| `Core/WordPage.swift` | 统一分行与金额识别 | `sharesBand`、`looksLikeAmount` | 同列阈值过严会拆行 | 恢复仅按 midY 分组 |
| `Core/WordLayout.swift` | 上一版阈值和字号公式不完整 | 共用分行；字号按行高适配 | 极窄行仍可能小于原字号 | 回到 `59997fc` 或交接稿 |
| `Core/WordDocument.swift` | 拆行后金额失去右对齐 | 右半页数字右对齐 | 右侧编号可能被当成金额 | 恢复 `left > 0 && last.isNumber` |
| `App/Documents/PDFWordLines.swift` | 与排版引擎阈值不一致 | 改用 `sharesBand` | 需 iOS PDFKit 验证 | 恢复 `0.55` |
| `Core/ImportItem.swift` | 宿主 Inbox 与协调失败 | Inbox 立即取样；协调失败后直读 | 直读可能碰到尚未下载完的云文件 | 删回退与 Inbox 判断 |
| `App/Media/ImportPicker.swift` | 关闭动画期间再次点选会失败 | 最多约 2 秒重试呈现 | 极端情况下提示变慢 | 恢复立即报错 |
| `App/UI/ToolsView.swift` | 旧称搜索不到归属 | 只加别名 | 一个词命中多个工具 | 删新增别名 |
| `App/PDF/PDFWorkspace.swift` | 导入后转 JPG / 长图要重新选文件 | 「更多」增加两项，走现有 `prepare` | 需模拟器点一次菜单 | 删两项菜单 |
| `Core/DocumentMarkdown.swift` | Linux 无法解码 GBK 样本 | Apple 失败后 iconv 往返 | 仅 Linux 测试路径 | 删 iconv 分支 |
| `Core/PowerReading.swift` | Swift 6 无法编译 `Bool?` switch | 显式 optional case | 无行为变化 | 可留可回 |
| `Tests/WordLayoutTests.swift` | 上一版无回归样本 | 双语、金额、前导零、页脚、同行抖动 | 合成矩形 ≠ PDFKit | 删新测试 |
| `Tests/ImportItemTests.swift` | 宿主 Inbox 副本 | 删除源文件后仍能读到捕获内容 | Linux 无 UTI，此用例可能不跑 | 删测试 |
| `scripts/check-word.sh` | 独立复读 mixed.docx | 生成并检查双语、金额、页脚、图片 | 无 soffice 时不做 PDF 渲染 | 恢复旧脚本 |
| `scripts/verify-workshop-output.py` | 防止金额被缩到一半 | `17.25` 字号至少 10 pt | 需 workshop 产物 | 删字号断言 |
| `.github/workflows/documents.yml` | 改 Word / 导航 / 导入时未触发文档 CI | 补路径 | 文档任务会更常跑 | 恢复旧 paths |
| `UITests/FileImportTests.swift` | PDF 取消后重选 | 复用已有取消流程 | 需模拟器 | 删新用例 |
| `DocumentTests/OfflineDocuments.swift` | 搜索回归 | 断言图文混排、DOCX、文档识字 | 需 macOS | 删新断言 |
| `HANDOFF.md` `CHANGELOG.md` `FEATURES.md` `Docs/Design.md` | 交接与审核 | 只更新事实与链接 | 无运行风险 | 按 git 恢复 |

未改：`Composer.swift`、`Review.swift`、`Workflows.swift`、`WordExport.swift` 的默认「图文混排」和旧工作流缺省文字模式。这些入口本轮审核后保持原样。

## 4. 实际验证

环境：Linux x86_64，Swift 6.0.3，Python 3。无 Xcode、无 iOS Simulator、无 soffice。

| 命令 | 结果 |
|---|---|
| `swift test` | **通过**。`Executed 482 tests, with 0 failures`。含新增 `testBilingualLabelsKeepReadableSizeAmountsAndFooter`、`testSameRowJitterStillGroupsTableHeaders`。 |
| `bash scripts/check-word.sh` | **通过** tables / editable / layout / mixed。末尾：`SKIP PDF rendering (soffice not found)`。 |
| `python3 -m py_compile scripts/verify-workshop-output.py scripts/verify-ipa.py` | **通过**。 |
| `bash -n scripts/check-word.sh` `bash -n scripts/test-workshop.sh` | **通过**。 |
| `python3 scripts/verify-ipa.py Downloads/iToolbox-compatible.ipa compatible` | **通过结构校验**。该 IPA 是仓库里的旧包 **0.3.29 (49)**，不是第 51 版。 |
| `python3 scripts/verify-workshop-output.py dist/screens/proof` | **未跑**。没有 workshop 产物。 |
| `bash scripts/test-workshop.sh` | **未跑**。没有 `xcodebuild`。 |
| `UITests/*`、Xcode 编译、两种 IPA | **未跑**。 |

第一次 `swift test` 曾失败：482 项里 6 处失败。其中 1 处是本轮金额右对齐断言，已修；3 处是 Linux GBK 解码，已修；PowerReading 在更早的编译阶段失败，已修。最终以第二次全绿为准。

`ImportItemTests.testGuestInboxCopyIsCapturedBeforeTheProviderUnlinksIt` 包在 `UniformTypeIdentifiers` 里，本机 Linux 测试日志未出现该用例名，**不能算已在 Linux 跑过**。macOS `swift test` 需要补跑。

## 5. 待 macOS CI / 真机验证

每项都要留下命令、提交号和失败原文。不要用 Linux 合成 DOCX 代替 PDFKit 端到端结果。

1. **Xcode 编译**  
   `swift test`（macOS）以及 `./scripts/build.sh compatible`、`./scripts/build.sh standalone`。  
   验收：编译通过；`scripts/verify-ipa.py` 报告版本 `0.3.31` / `51`。

2. **文档工坊**  
   `bash scripts/test-workshop.sh`  
   `python3 scripts/verify-workshop-output.py dist/screens/proof`  
   验收：`mixed.docx` 有独立标志、蓝条、`17.25` 且字号 ≥ 10 pt、`A001` 可改成 `B002` 再打开。

3. **PDF 转 Word 真渲染**  
   用合成 PDF 覆盖：独立图片、深底白字、双语两行标签夹金额、前导零、右对齐、页脚日文、横竖混排、空白页、扫描件、旋转裁边。  
   验收：可编辑文字不与原字图层重叠；金额和前导零仍在；页脚日文不被裁掉。

4. **文件导入**  
   跑 `UITests/FileImportTests`，并在真机 / LiveContainer 复测：系统文件、文件夹、粘贴、取消后重选、同名、iCloud 或第三方网盘。  
   验收：打开后能看到正文或页数；失败时有明确原因；取消不会读入文件。

5. **导航与搜索**  
   文件页搜索「图文混排」「DOCX」「PDF 转图片」「多图转 PDF」。打开 PDF 后在「更多」看到 JPG 和长图。  
   验收：无重复一级入口；返回层级正确；旧收藏仍进 PDF 工具。

6. **外观**  
   浅色 / 深色、大字号、降低透明度。  
   验收：主按钮对比度、44 pt 点击区、底栏位置与第 50 版一致。本轮没有改视觉样式。

## 6. 对照样例的差距诊断（已脱敏）

本地只读取了用户提供的 1 页 A4 对照 PDF / DOCX，没有把原件、图片、姓名、账号或原文写入仓库、测试或本日志。合成回归只复现结构：A4、带透明通道的标志、色带与细线、多列表格与数字右对齐、页脚、中英混排、单页不溢出。

当前引擎与打印 1:1 的主要差距：

1. **图片被整页重采样**。`PDFRaster.png` 用不透明白底绘制页面，`PDFWordArtwork` 再裁切剩余墨迹。带软掩模的嵌入图会先被压到白底上，透明背景丢失，分辨率也变成页面栅格，而不是原图像素。
2. **标志位置依赖墨迹分割**。标志底边与下方色带只隔大约 4.7 pt，分割阈值是 4.5 pt，栅格取整后可能粘连或切边。
3. **矢量线变成薄 PNG**。PDF 里的色带和分隔线是填充路径。当前做法能保住可见外观，但不是原始矢量，打印时依赖栅格分辨率。
4. **页脚在正文流里**。对照 DOCX 使用独立页脚和较大下边距。本引擎按 PDF 坐标把页脚写成正文行，更接近原页位置；若最后一行越过页面底边，Word 会打出第二页。
5. **页面尺寸本身可以对上**。A4 的 `595.276 × 841.89` pt 写成 `11906 × 16838` twip，与对照 DOCX 的 `w:pgSz` 一致。当前混合模式页边距为 0，靠绝对定位还原 PDF 坐标。对照 DOCX 则使用约 23 pt 左右边距和独立页脚，那是另一种可编辑结构，不是原 PDF 的坐标模型。

## 7. 本轮采用的更优方案

- 新增 `App/Documents/PDFWordImages.swift`：从页面 XObject 取出嵌入图，把 SMask 写成 PNG alpha，再按内容流里的 `cm` + `Do` 还原显示矩形。
- `PDFWordArtwork.compose` 先放入这些原图，再用纸色盖住对应栅格区域，避免同一标志出现两份。色带、细线和未能提取的图仍走原来的墨迹裁切。
- `WordDocument` 原样写入 PNG 字节，透明通道不会在打包时被丢掉。图片继续用相对页面的锚点，保证位置和尺寸按 PDF 点计算。
- `WordLayout` 把最后一行限制在页内；写出时不再补一段会顶出页边的空白。页脚仍留在原坐标，不改成会重排的 Word 页脚。
- 合成测试 `testA4PageKeepsTransparentLogoTableNumbersAndFooterOnOnePage` 检查 A4 twip、零边距、透明 PNG 原字节、图锚点、金额右对齐和页脚文字。`scripts/check-word.sh` 的 mixed 样本改为同样的 A4 结构。

没有采用的方案：

- 继续只靠整页栅格裁切：实现简单，但透明图和分辨率达不到 1:1。
- 把对照 DOCX 的独立页脚和表格边距整页搬过来：更像 Word 文档，但会偏离原 PDF 的绝对位置。
- 把每条矢量线重绘成 DrawingML：打印更锐，但要完整解析路径，超出本轮可验证范围。

下一轮：在 macOS 上用脱敏合成 PDF 跑 PDFKit 端到端，确认软掩模图、色带和页脚都在一页内；再考虑矢量线重绘和双语跨行单元格。

## 8. 本轮追加验证

- `swift test`：**483 项通过，0 失败**。
- `bash scripts/check-word.sh`：mixed 样本改为 A4 后再次通过；仍跳过 soffice PDF 渲染。
- 未跑：PDFKit 提取原图、iOS 编译、打印对照。Linux 不能执行 `PDFWordImages`。

## 9. 第 3 轮迭代记录

对照样例仍只在本地阅读。本轮确认：页面内容流里有填充矩形和大量字形描边；只有填充矩形和细长色带适合改写成 DrawingML。字形描边继续留在文字层，避免把每个字画成小方框。

### 改动文件

- `Core/WordPage.swift`：新增 `WordShape`。
- `Core/WordDocument.swift`：用 `wps:wsp` + `prstGeom rect` 写出填充色和线宽；图片关系 ID 仍只对应 PNG。
- `Core/WordLayout.swift`：同列、非金额的自然折行合并成一段，中间插入换行。
- `App/Documents/PDFWordVectors.swift`：解析 `re` / `f` / `f*` 等矩形，忽略过小的字形块。
- `App/Documents/PDFWordImages.swift`：递归读取 Form XObject，软掩模缺省按灰度处理，并允许掩模尺寸与原图不同。
- `App/Documents/PDFWordArtwork.swift`、`WordExport.swift`：矢量矩形写入页面，并从残余栅格中遮掉。
- `.github/workflows/documents.yml`、`dev.yml`、`dev-ui.yml`：指向 `dev` 的 PR 触发测试和构建校验，不上传 IPA、截图或日志。
- `Tests/WordLayoutTests.swift`、`scripts/check-word.sh`：脱敏样本检查 DrawingML、透明 PNG、折行合并和单页。

### 方案取舍

- 选 DrawingML 矩形，不选继续裁薄 PNG：打印更清晰，对照页的色带正好是轴对齐填充。
- 不把全部路径转成自定义几何：曲线和字形描边数量大，容易把文字再画一遍。
- 折行合并只作用于单列非金额行：表格行和右对齐数字保持原结构。
- PR CI 只做校验，不上传产物，避免把未发布构建当成可下载版本。

### 实测

- `swift test`：**484 项通过，0 失败**。
- `bash scripts/check-word.sh`：mixed 样本通过，含 DrawingML 与透明 PNG；仍跳过 soffice。
- `python3 -m py_compile` 校验脚本通过。`verify-ipa.py` 仍只验证到旧包 0.3.29 (49)。
- `verify-workshop-output.py` 未跑，没有 workshop 产物。
- PDFKit 矢量/图片提取要等本 PR 的 macOS CI。

### 下一轮

1. 根据 PR CI 修 macOS 编译或 PDFKit 提取失败。
2. 表格列边界改用各列左右边缘的中位数，减少金额列漂移。
3. 有 workshop 产物后复读 mixed.docx 的图、色带和页脚。

## 11. 第 4 轮迭代记录

私人对照 PDF / DOCX 仍只在本地看结构，没有把原件、姓名、账号或原文写入仓库。

### 11.1 四个模拟器测试卡点

| 失败 | 根因 | 修复 |
|---|---|---|
| `FilteredImportTests` 在转图并保存后等待「保存或分享全部」消失超时。巡检记录里的 5 秒等待对应当时测试里切换长图后的旧结果。 | 分段控件改到「长图」后，结果列表要等 `onChange` 才清空。保存完成后界面仍留着旧按钮，查询又走整棵无障碍树。 | 格式绑定在同一轮里调用 `resetResults()`。结果行查询先看按钮和静态文字。 |
| `testDownloadSilentVideoReadItsCaptionsAndReturnToSelection` 点「提取音频」时 hit point 无效。日志里按钮框是 `{{90, 674.7}, {250, 42}}`。 | 「继续处理所选」用系统 `Menu`。菜单项高度 42 pt，靠近底栏时激活点经常算不出来。第一次点按后菜单收起，重试仍然没有有效落点。 | 保留 `link-continue` 和 `link-open-提取音频`。点开后改成整行按钮，高度至少 44 pt。再次点「继续处理所选」只展开，不收起，避免测试第二次打开时把列表关掉。 |
| `WhisperTests.testImportModelAndTranscribeEnglishRecording` 在模型已安装、已切到 Whisper 后，英文录音 105 秒内没有出现编辑器。 | `WhisperModelFile.check` 在调用方执行器上同步哈希约 190 MB，中间不让出。笔记会话在主线程启动转写，校验期间界面和无障碍查询都会停住。每次转写还要重新装模型。 | 哈希每读 1 MB 让出一次。同一文件大小和修改时间在本进程内不重复哈希。选中 Whisper 后预载模型。导出的 PCM 放到后台任务。没有靠加长超时。 |
| navigation 组里 `testConvertImagesFromFileTabToPDF`、`SearchablePDFTests.testExportAndShareImageOnlyPDF` 报 `Timed out while evaluating UI query`，随后整组撞上 70 分钟上限。document tests 约 39 分钟。 | 文档转换、文件夹导入和表格测试与笔记、图库挤在同一台模拟器上。失败查询使用 `descendants(.any)`，页面结果出来后整树快照超时。单条用例本身就要 1 到 4 分钟。 | 新增 `documents` 组，单独跑 `DocumentWorkshopTests`、`FilteredImportTests`、`SearchablePDFTests`、`PDFTests`、`TableExtractorTests`。navigation 不再重复这些类。查询改走更窄的元素类型。 |

这些 UI 结论来自 `dev` 上已完成的 macOS 日志。本 Linux 环境不能重跑模拟器，修完后的通过情况要等本 PR 的 macOS CI。

### 11.2 PDF 转 Word

- 表格继续用 PDF 列间隙算出的 `gridCol` 宽度。页面上有细横线时，表格才画细边框；没有格线的对账单不会凭空加上网格。
- 色带盖住单元格大半面积时写入 `w:shd`。DrawingML 色带仍保留，打印不依赖阅读器是否显示底纹。
- 西文用 Helvetica Neue，东亚文字用 PingFang SC。字宽仍按原有估算，避免长句挤进下一行。
- 新增 `WordQualityReport`：页数、原图数、矢量数、可编辑段落、表格数、无文字页、溢出警告。结果页显示体检卡片，并在只有一份源 PDF 时给出原 PDF 对照。对照的是原件，不是把 DOCX 再渲染成打印稿。

### 11.3 新功能取舍

盘点 `ToolsView` 后，PDF 工具已经能拖动排序、旋转、删页、拆分和压缩。再做一套页面整理会重复现有入口。本轮把「转换质量体检与原样对照」放进 PDF 转 Word 的结果页：用户转完就能看到保留了什么、哪一页需要识字，并翻回原 PDF。界面沿用分组底、44 pt 行高和现有结果页，不新开一级工具。没有引入第三方转换库。

### 11.4 安装包直链

`.github/workflows/dev.yml` 的发布任务只在 `push` 且 `refs/heads/dev` 时运行，权限是该任务自己的 `contents: write`。拉取请求仍是只读，不发布。打包脚本和发布脚本都会跑 `verify-ipa.py`。

- 滚动地址：`https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-compatible.ipa`
- 独立版：`https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-standalone.ipa`
- 归档标签：`dev-b<构建号>-<短提交>`

`dev-latest` 只覆盖上传产物，不强制移动已有标签，避免改写发布历史。这两个直链要等改动进入 `dev` 并且该次 push 的打包任务成功后才会出现。本 PR 不会创建它们。

### 11.5 实测

- `swift test`：**485 项通过，0 失败**。
- `bash scripts/check-word.sh`：tables / editable / layout / mixed 通过。mixed 现检查 PingFang SC 与 Helvetica Neue。仍跳过 soffice。
- Python 校验脚本 `py_compile` 通过。
- 未跑：模拟器 UI、workshop、第 51 版 IPA、`dev-latest` 发布。

### 11.6 下一轮

1. 看本 PR 的 documents / media / navigation 模拟器结果，确认四个卡点不再复现。
2. 用合成 PDF 在 macOS 上核对表格底纹、字体回退和体检数字是否与 PDFKit 提取一致。
3. 合并进 `dev` 后，匿名下载 `dev-latest` 两个 IPA，核对 SHA-256 与构建产物一致。
4. 真机看结果页体检卡片、原 PDF 对照，以及下载页展开后的处理按钮。

## 12. 第 5 轮迭代记录

本地只统计了对照 PDF 的样式，没有把文字、颜色对应的原文或图片写入仓库。统计结果：1 页 A4，文字有加粗，颜色有黑、白和一种蓝，细线宽度大约 0.21 到 0.31 pt，颜色操作是 `cs`/`sc`，页面上有 1 张图。

### 12.1 打印细节

- `PDFWordLines` 以前只看字体的 bold trait。子集字体常常不带这个 trait，加粗会丢。现在同时看字体名里的 Bold、Italic、Oblique。灰色用 `getWhite` 读取，避免 `getRed` 失败后退回黑色。
- `WordDocument` 写出 `<w:b/>`、`<w:i/>` 和原来的 `w:color`。
- 对照页的填充和描边不走 `rg`/`RG`。`PDFWordVectors` 现在识别 `cs`/`sc`、`CS`/`SC` 和 CMYK。水平和垂直的 `m`/`l`/`S` 细线按源线宽写成矩形，不再抬到 0.25 pt，也不再沿用默认 1 pt。
- 斜线不转成外接矩形，避免盖住旁边的字。

没有采用的方案：把全部路径转成自定义几何。曲线数量大，容易把字形再画一遍。

### 12.2 新功能：涂黑脱敏

盘点后，水印已经能调角度、密度和透明度，压缩和页面整理也在 PDF 工作台里。缺的是真正去掉文字。裁剪说明里写明裁边不能用于涂销。黑色批注仍能复制原文，所以没有采用批注方案。

现在「PDF 工具 → 涂黑脱敏」可以按行输入要去掉的文字，也可以加一块手动区域。匹配页会栅格化并涂黑，导出后再检索一次，原文还能搜到就停止。未涂黑的页保持原来的 PDF 页。搜索可找到「涂黑」「脱敏」。没有引入第三方库。

被涂黑的页会变成图片，文件可能变大，这些页上的其他文字也不能再直接编辑。这是去掉原文的代价。

### 12.3 实测

- `swift test`：**487 项通过，0 失败**。
- `bash scripts/check-word.sh`：mixed 现检查 `<w:b/>`、`<w:i/>`、白色和蓝色文字、0.28 pt 线宽对应的 `a:ln w="3556"`，以及透明 PNG。仍跳过 soffice。
- Python 校验脚本语法检查通过。
- 未跑：PDFKit 实机提取、涂黑导出、模拟器和第 51 版 IPA。

### 12.4 下一轮

1. 在 macOS 上用合成 PDF 核对加粗、白字和 0.2 pt 细线是否从 PDFKit 进入 DOCX。
2. 涂黑一份带可检索文字的合成 PDF，确认导出后搜不到原文，未涂黑页仍可复制。
3. 继续看 PR 的模拟器结果。

## 13. Round 6 记录

对照样例仍只做本地统计，没有写入原文。本轮统计：1 页 A4，25 处加粗，0 处斜体，3 种文字颜色，1 张图，底部区域内 1 处文字。

### 13.1 macOS DocumentTests 的两个失败

`testWordGraphicsAndEditableCells` 在 `4774737` 和 `f356fd7` 上都失败，断言没有改。合成 PDF 的蓝条上有白字 `REPORT`。第 2 轮起，`PDFWordArtwork.compose` 会先把识别出的色带和原图涂成白色，再判断文字墨色。白字和白底没有对比，墨色采样失败。失败的行超过三分之一后，整页退回图片，所以 `<w:tbl>`、`REPORT`、`A001`、`17.25` 一起消失，PNG 关系也变少。

修复：先在原页面上测量文字，再清除色带和原图，最后擦掉已经写成可编辑文字的墨迹。`WordPageAssembly` 用 Linux 测试锁住这个顺序：深底白字在清除前可见，清除后不可见。

`testFilesRoutesAndLegacyPins` 要求搜索 `DOCX` 只进入 PDF 工具。表格别名里有「表格转 DOCX」，子串匹配把表格工具也算进去。已去掉这条别名。搜「表格转 Word」仍进入提取表格。

### 13.2 页脚

靠近页底 36 pt 内的文字写入 `word/footer1.xml`，节属性引用该页脚，并留出底边距。正文不再把页脚排在最后一行。`check-word.sh` 会同时读正文和页脚。

没有做 `vMerge`。双语标签仍是上下两行，合并单元格要改表格网格，这轮没有动。

### 13.3 实测

- `swift test`：**489 项通过，0 失败**。
- `bash scripts/check-word.sh`：tables / editable / layout / mixed 通过。mixed 的页脚在 footer 中。仍跳过 soffice。
- Python 校验脚本语法检查通过。
- 修复后的 macOS DocumentTests 要等本提交的 CI。Linux 不能跑 PDFKit。

### 13.4 media 任务

`2debf50` 的 media 任务失败：`testDownloadSilentVideoReadItsCaptionsAndReturnToSelection` 点了「继续处理所选」之后，找不到「提取音频」。第 4 轮把系统菜单改成展开按钮，但默认是收起的。点按没有把动作露出来，按钮就不在界面上。现在处理动作默认展开，再点「继续处理所选」也保持展开，按钮仍是整行、至少 44 pt。

### 13.5 下一轮

1. 确认 documents 任务里这两条测试通过。
2. 用合成 PDF 在模拟器上再转一次带白字蓝条的页面。
3. 双语标签的纵向合并单元格。

## 14. Round 7 记录

对照样例仍只统计结构：1 页，3 行是单段且宽度超过页宽三分之一。没有写入原文。

### 14.1 PDF 差异对比

`Core/PDFDiff.swift` 按页对齐，用 Myers 算法比较规范化后的行。相邻的删除和新增合成修改，并再做词级差异。报告包含新增、删除、修改计数，变动页，以及 Markdown。

PDF 工具增加「PDF 差异对比」。可选原版和新版，忽略多余空白，只看变动或全部页面，复制或导出报告。搜索可找到「对比」「差异」「比对」「合同对比」「diff」。没有新增 `DOCX` 别名，避免再次让 `DOCX` 命中多个工具。

没有引入第三方 diff 库。

### 14.2 表格标题

紧挨表格、并且居中或宽于半页的单行，会并入表格并用 `w:gridSpan` 跨列。左对齐的普通标题仍留在正文，避免把发票标题卷进表格。居中的跨列标题使用居中对齐。金额仍右对齐并保留原来的右缩进。

### 14.3 实测

- `swift test`：**494 项通过，0 失败**。
- `bash scripts/check-word.sh`：tables / editable / layout / mixed 通过。仍跳过 soffice。
- Python 校验脚本语法检查通过。
- PDF 差异界面和 PDFKit 取字要在模拟器或真机上看。

### 14.4 下一轮

1. 看 document tests 与 dev UI 是否通过 Round 6 的修复。
2. 用两份合成 PDF 在模拟器上走一遍差异对比。
3. 双语标签的纵向合并单元格。

## 15. Round 8 记录

对照样例仍只统计结构：PDF 含字体和图像标记，DOCX 有 29 个表格、1 个媒体文件和页脚。没有写入原文。Linux 不能重跑 PDFKit 转换。

### 15.1 Word 图文混排丢字

`ee0b53cc` 的 documents 任务里，`testFilesRoutesAndLegacyPins` 已通过。`testWordGraphicsAndEditableCells` 仍失败：`mixed.docx` 没有 `<w:tbl>`、`REPORT`、`A001`、`17.25`，PNG 关系数是 3。

在 iOS 27.2 模拟器上复现了同一组断言。第 1 页 PDFKit 字符串是 `REPORT` / `Item Total` / `A001 17.25`，共 28 个字符。`PDFWordLines.read` 返回 nil，因为 `17.25` 的最后两个字形框是 `(0,0,0,0)`。`Layout.bounds` 在并集为空时失败，整页被丢掉。`WordExport` 把 nil 当成没有文字，合成只留下两张原生 logo。所以表格和可编辑文字一起消失。`<wp:anchor` 和 `landscape` 仍然成立。

同一次测量里还有两个坏框：`Item` 的 `m` 宽 287 pt；`Total` 的 `l` 落在 `A001` 那一行。矢量提取为 0，是因为 UIKit 用 `m`/`l`/`h`/`f` 画蓝条，内容流里没有 `re`。

修复：
- 空框、过宽框、离开基线的框，以及词内突然跳到另一列的框，都改用前一个可靠字形后面的估计框，并保留字符。
- 空格之后仍用实测框，列间距继续拆行。
- 四段横平竖直的填充路径按矩形导出。

同一模拟器上，修正后的 `testWordGraphicsAndEditableCells` 通过。`A001` 连续出现，`<w:tbl>` 存在，PNG 为 6 张。Linux 用同一组 `REPORT` / `A001` / `17.25` 结构做了回归。

### 15.2 导入界面

`ee0b53cc` 的 documents 任务里，`testConvertPDFToImagesFromFileTabAndSaveBoth` 和 `testHostedFolderFilterOpensListAndReusesOnlyFolderRequests` 失败。前两次同一分支的 documents 运行里这两条是通过的。失败时文件夹列表里的文件行没有出现。第 1 轮的选择器重试仍是窗口未就绪时再试，没有改成失败即放弃。这一轮没有改导入代码。下一轮 documents CI 再看这两条是否复现。

`1f0e114` 的 UI documents 任务复现了同一类失败，共 4 条：`testConvertPDFToImagesFromFileTabAndSaveBoth`、`testHostedFolderFilterOpensListAndReusesOnlyFolderRequests`、`testMarkdownFolderShowsDocumentsAndReadsWord` 在列表加载前调用 `row()`，等待绑到不存在的 `Other` 元素。同一任务里，列表已经出现时，`ITBPickerPages.pdf` 是按钮。`testDriveShareListOnlyContainsSelectedFiles` 找到了文件并完成导入，随后仍用导入前的按钮或静态文本查询，文件名在共享列表里换了元素类型。修复只改测试：列表出现后再解析元素，共享列表按当前类型重新查找。导入实现没有改。

### 15.3 PDF 隐私体检

`Core/PDFPrivacyAudit.swift` 根据作者、标题、主题、关键词、创建软件、修改软件、创建时间、修改时间、批注、外链和表单字段计算风险和中文清单，并比较清除前后少了几项。

PDF 工具增加「PDF 隐私体检」。可查看清单，清除元数据，并可选同时移除批注、链接和表单，然后导出副本并复检。搜索可找到「隐私」「元数据」「清除元数据」「metadata」「体检」。没有新增 `DOCX` 别名。

### 15.4 实测

- `swift test`：**503 项通过，0 失败**。导入测试和媒体测试修正后复跑仍是 503 项通过。
- `bash scripts/check-word.sh`：tables / editable / layout / mixed 通过。仍跳过 soffice。媒体测试修正后复跑同样通过。
- iOS 27.2 模拟器：`testWordGraphicsAndEditableCells` 在修正后通过。这不是 GitHub macOS CI。
- 隐私体检界面和 PDFKit 清除要在本提交的 CI 或真机上看。

### 15.5 `fe85766` 的 media 任务

`fe85766` 的 UI media 任务失败 2 条。

`testDownloadSilentVideoReadItsCaptionsAndReturnToSelection`：点了「继续处理所选」之后，`link-open-提取音频` 已经在无障碍树里，但 8 秒内没有变成可点按。随后按钮框不在屏幕内，测试报菜单项已不可见。处理动作默认展开，按钮在预览下方，可能落在底栏后面。测试改为先把按钮滚进屏幕再点。下载界面没有改。

`testImportModelAndTranscribeEnglishRecording`：模型已写入模拟器 Documents，但 15 秒内文件列表没有出现 `ggml-small-q5_1.bin` 按钮。`1f0e114` 的同一条测试通过。测试改为先确认模型列表打开，再查找文件行。

`iToolbox document tests / documents` 和 UI `layout` 因 macOS runner 未分配而取消。

### 15.6 下一轮

1. 看本提交的 documents CI 是否通过图文混排和导入界面，以及 media CI 是否点到提取音频。
2. 用合成 PDF 走一遍隐私体检和清除。
3. 双语标签的纵向合并单元格。

## 16. Round 9 记录

`75f5439` 的 document tests 在 Xcode 26.6 / iOS 26.5 上只失败 `testWordGraphicsAndEditableCells` 的 `17.25`。`<w:tbl>`、`REPORT`、`A001` 已通过。失败的 pull request 没有上传 `mixed.docx`，因为产物步骤排除了 pull request。

根因在写入，不在断言。小数点又矮又贴基线。`PDFWordLines` 用字形自身高度判断是否换行，点的中线低于数字中线时，`17.25` 被拆成相邻片段。表格段落把每个片段写成单独的 `<w:r><w:t>`，中间还可能插入空格。原始 XML 因此不含连续的 `17.25`，页面上仍可能看得到这个金额。逐段取色也可能让点和数字的颜色差几个色阶，进一步阻止合并。

修复：
- 同一金额 token 内不因小数点的矮框或样式抖动拆行，并保留数字的样式。
- 矮框按字号判断是否同一行。
- 写入 OOXML 前合并相邻、颜色接近的金额片段，使 `17.25` 落在同一个 `<w:t>`。
- 单独的小数点按字号向上取样，避免细点采不到墨迹后被丢掉。
- `documents.yml` 在失败和 pull request 上也上传 workshop 产物。

`fe85766` 的 imports 任务里，笔记导入点了「打开」后没有 `picked`，同时 Files 报 `bookmark/NSFileProviderErrorDomain:-1005`。托管 PDF 的文件单元格激活点无效。测试改为按缩略图坐标点选，并在选择器仍打开时重选一次。正文断言未放宽。

添加水印保留原来的斜向平铺，并增加页眉、页脚、字号和实时预览。搜索可找到「防盗印」「防盗水印」「watermark」。

实测：Linux `swift test` 507 项通过。`bash scripts/check-word.sh` 通过。本机没有 iOS 模拟器，图文混排和导入界面要等本提交的 macOS CI。私有样本只核对了 PDF 头、页标记和图像标记，没有写入原文。

## 17. Round 10 记录

`9bc9d12` 的 CI 已结束。`iToolbox dev` 成功。document tests 里 `testWordGraphicsAndEditableCells` 通过，用时 0.878 秒。`mixed.docx` 含连续的 `17.25`，以及 `REPORT` 和 `A001`。

同一运行里，`testWatermarkKeepsTextAndDrawsInk` 失败：红色像素计数是 0，门槛仍是大于 40。页数和原文断言已经通过。透明度 0.35 的红字叠在白纸上会变成浅红，绿色和蓝色通道高于原来的 120，所以即使画上了水印，计数也是 0。另外，`NSString.draw` 画进当前 UIKit 上下文；PDF 渲染器持有的上下文不一定是当前上下文。修复：绘制前把 PDF 上下文推成当前上下文。测试仍要求红色墨迹多于 40，并多于未加水印的原页。计数改为识别明显偏红的像素，门槛没有降低。

`navigation` 只失败 `testTypePlainTextAndSummarizeWithoutAppleIntelligence`。日志显示向 `notes-editor` 输入了整句，编辑器值停在 `We agreed to `。编辑器已关闭自动改正，正文绑定也没有截断。`fe85766` 和 `1f0e114` 上这条测试通过。这是模拟器输入中断，不是产品丢字。测试改为在值不等于整句时删掉重输，并等到整句出现。期望句子没有缩短，测试没有跳过。

UI 的 documents、imports、layout 在排队时被取消，没有运行。`FileImportTests` 在这个 head 上仍未验证。media 通过。

Linux `swift test` 507 项通过。`bash scripts/check-word.sh` 通过。本机没有 iOS 模拟器。

## 18. Round 10 的 macOS CI

`1b25d64` 的 CI 已结束。已跑完的项全部通过。

- `iToolbox dev / test-build` 成功。
- `iToolbox document tests / documents` 成功。38 项 DocumentTests 通过。`testWordGraphicsAndEditableCells` 用时 0.598 秒。`testWatermarkKeepsTextAndDrawsInk` 用时 0.050 秒。WorkshopUI 通过。
- `iToolbox dev UI / navigation` 成功。`testTypePlainTextAndSummarizeWithoutAppleIntelligence` 通过，用时 72.434 秒。
- `iToolbox dev UI / documents` 成功。
- `iToolbox dev UI / imports` 成功。14 条 `FileImportTests` 通过。
- `iToolbox dev UI / media` 成功。
- `iToolbox dev UI / layout` 被取消。原因是 GitHub runner 排队超时，不是断言失败。layout 在这个 head 上没有跑完。

## 19. Round 11 记录

单页打印：页脚从正文拿掉以后，Word 仍留 560 twips 的底边距。正文行若排到页脚边距里，或末尾空段越过可用高度，打印会多出一页空白。有页脚时，最后一行和末尾空段停在这条边距之上。没有页脚时，仍只保留原来的 20 twips。

金额列表头若和金额共用右缘，改为右对齐。跨列表头仍居中。`PDFWordImages` 和 `PDFWordVectors` 只负责取图和矢量，不决定分页，这一轮没有改。

PDF 工具新增「PDF 专业页码」。格式有 `1 / N`、`第 1 页 / 共 N 页`、`第 1 页`、`Page 1 of N`。位置有顶部和底部的左、中、右。可跳过封面、改起始页码、字号和浅灰或深灰。预览随选项更新。绘制前把 PDF 上下文设为当前上下文。导出的是副本，原文件不改。搜索可找到「页码」「编号」「page number」。`DOCX` 仍只进入 PDF 转 Word。

实测：Linux `swift test` 510 项通过。`bash scripts/check-word.sh` 通过。本机没有 iOS 模拟器。页码墨迹、跳过封面和 DocumentTests 要等 `06afd74` 的 macOS CI。私有样本只核对了 PDF 头、页标记和图像标记，没有写入原文。新增测试只用合成文字。

## 20. Round 11 的 macOS CI

`d8266ca` 上已结束的检查：

- `iToolbox dev / test-build`（run 52030999188）成功。核心测试、两种 IPA、verify-ipa 和 loopback 通过。PR 不发布安装包，`publish` 跳过。
- `iToolbox document tests / documents`（run 52030999230）成功。日志里 `testPageNumbersKeepTextSkipCoverAndDrawInk` 通过，用时 0.031 秒。DocumentTests 39 项，0 失败。WorkshopUI 随后完成并上传了产物。
- `iToolbox dev UI`（run 52030999180）的 `navigation`、`documents`、`media` 被取消。注解写明 hosted runner 多次尝试后仍未分配，不是断言失败。
- 写这段记录时，`layout` 和 `imports` 仍在运行，没有结论。

## 21. Round 12 记录

PDF 工具新增「PDF 矢量印章」。预设有「已审核」「机密」「原件一致」「仅限复印」「作废」「草稿」，也可输入自定义文案。可附加日期、选择印泥红、商务蓝或炭黑，位置有右上、右下、居中、左上、左下，角度为 -15°、0°、+15°，范围是全部页、仅首页或仅末页。预览随选项更新。几何在 `Core/PDFStamp.swift`。绘制前把 PDF 上下文设为当前上下文。导出的是副本，原文件不改。搜索可找到「印章」「盖章」「签章」「stamp」。`DOCX` 仍只进入 PDF 转 Word。

差异对比、隐私体检和专业页码的主按钮改用已有的实心操作样式。按钮文案和 accessibilityIdentifier 没有改。涂黑脱敏和防盗水印仍走原来的工坊页。

实测：Linux `swift test` 512 项通过。`bash scripts/check-word.sh` 通过。本机没有 iOS 模拟器。印章墨迹和仅首页模式要等 `4dda630` 的 macOS CI。新增测试只用合成文字。

## 第 54 版

对照一份单页图文 PDF、一份可编辑 Word 和一份整页图片 Word。源 PDF 含可选文字、一张嵌入图和表格线。可编辑样本保留正文和表格。问题样本只有一张整页图，没有正文或表格。导出在裁剪证明失败后不再读取文字，整页落成图片。

本版在普通填色、不透明且非表单外观的页面上，按文字抑制后的墨迹收回可见行。不可见文字模式仍只保留图片。无法映射的单个字符留在图中，不再放弃整页。

文件、工具和 PDF 工具入口改为分类色图标。页内分段控件改用系统 `Picker`。已载入文件的 PDF 工具、3D、光学、表格和笔记，返回先回到选择页。右上角红色垃圾桶清除当前文件或所选页面。媒体工作和单项 PDF 工具在已选文件时也提供同一垃圾桶。

新增回归只用合成 PDF。私人样本不写入仓库。

Linux `swift test` 691 项通过。`bash scripts/check-word.sh` 通过，其中 PDF 渲染因本机没有 soffice 而跳过。本机没有 iOS 模拟器，文档测试和界面测试未在此运行。

## 第 55 版

按同一套返回、垃圾桶、分段控件和图标规则复查了其余工具页。

| 页面 | 载入后返回 | 右上角垃圾桶 | 分段控件 | 图标 |
|---|---|---|---|---|
| 扫描文稿、证件排版、条码、PDF 子工具工坊 | 已选文件时先回到选择页 | 清除已选文件 | 扫描输出已是系统分段控件 | 沿用分类色 |
| 链接下载 | 有结果时先清空本页结果 | 清除下载结果 | 无自定义分段 | 链接图标保持强调色 |
| 无线 U 盘 | 有文件或会话时先回到空会话 | 清除本次传输 | 无 | 保持系统列表 |
| 视频转 GIF | 已选视频时先回到选择页 | 清除当前视频 | 帧率已是系统分段控件 | 保持系统控件 |
| 本地副本 | 重复文件页先回到副本列表 | 有副本时清除本地副本，仍需确认 | 筛选已是系统分段控件 | 操作行改为青绿 |
| 蓝牙扫描 | 扫描页本身是入口，返回仍回工具页 | 清除本次扫描结果 | 无 | 保持系统列表 |
| 按大小压缩、媒体转换 | 选择控件仍在同一页，返回上一级 | 已选文件时清除 | 原件类型和单位已是系统分段控件 | 媒体子项改为紫色 |
| 单项 PDF 工具 | 选择控件仍在同一页 | 已选 PDF 时清除 | 已有系统分段控件保持不变 | PDF 工具列表已用分类色 |
| 充电、设置 | 单层页面，返回仍回上一级 | 无已载入文件 | 外观已是系统分段控件 | 温度对比改为橙色 |

Linux `swift test` 691 项通过。`bash scripts/check-word.sh` 通过，PDF 渲染因本机没有 soffice 而跳过。本机没有 iOS 模拟器，界面测试需在 macOS 上重跑。

`ab83307` 的媒体界面测试失败两处：转写页去掉了「新建」，下载后的字幕页返回没有回到链接结果。已恢复「新建」。从链接下载进入的笔记、GIF 和无线 U 盘保留系统返回，回到下载结果。

`4a9c408` 的文档测试没有编过。`WordVisibleRecoveryTests` 的合成 PDF 数组少了一个逗号。已补上。

`e8d3dfd` 仍未编过。测试里的内容流变量名叫 `stream`，后面又把它当成函数调用。已改成单独的构造函数。

## 第 56 版

真机上，PDF 工具右上角垃圾桶弹出的确认贴在屏幕底部，盖住底栏。全应用的 `.confirmationDialog` 都改成居中的 `.alert`，破坏性按钮和取消按钮保留原文案。涉及 PDF 工具清空、笔记新建、表格清除、链接下载清空、扫描页放弃、本地副本删除、无线 U 盘丢弃、抠图结果清除、工作流删除、Whisper 模型删除、导图替换和字幕语言更换。

PDF 工具右上角原先常驻 `arrow.uturn.backward`，看起来像返回。撤销改到更多菜单，标识仍是 `pdf-undo`。页面整理里的撤销留在列表工具行，不在导航栏。

真机把同一份带文字层的单页 PDF 转成 Word 后仍是 0 段可编辑文字。页面预览因可见性检查隐藏了缩略图。图文导出在裁剪证明失败后读取文字行；PDFKit 的页面尺寸和文件 URL 只要有细小差别，`PDFWordLines.read` 或恢复路径就放弃整页。现已放宽页面尺寸比较，样式对不齐时仍保留文字，并用解析后的路径核对源文件。回归样本只用合成页面，不含用户文件内容。

Linux 检查见提交后的记录。

## 第 57 版

第 56 版首次 UI 运行中，笔记导入 PDF 时文件服务未交付地址，另一例点按 CODE V 后按钮仍显示 Zemax。笔记首次选择改为请求本地副本，二次原位读取须用户主动重开。光学导入用例增加格式和扩展名核对，保留结果内容断言。

混排恢复层原先用 Word 行框去交叉比对 PDF 字符框。现在以同一 PDF 裁剪区逐带比对像素，要求每个非空字符在原件内有独立可见笔画。合成 A4 例另验被裁去的装饰不会跑到输出中。下载笔记、传输和媒体结果增加离开或清除确认。

首个候选 `5bac546` 的 macOS 核心测试 748 项通过。模拟器文档 304 项中 2 项仍断言旧的笔记导入顺序，未通过。文档专项交互 15 项通过。本地用该提交的模拟器附件独立复读 29 项、重印 8 项。[扩展交互](https://github.com/2718056795-tech/iToolbox/actions/runs/52194955271)文档 30 项、媒体 10 项通过。iOS 26.2 首次直选 12/12，重选 0，文件夹与粘贴 3/3，系统未生成智能摘要的一项跳过。导航与布局均未分到机器。以上为中间结果。

随后同步了两处传输模式断言，进一步验证首次单击、失效后确认重选、再次选择的复位行为，保留对错误、原件与副本的断言。新增系统回收临时 PDF 并用同名文件替换后的笔记读取测试。图文 Word 提供无衬线备选字体名称，避免一些桌面阅读器把标题和数字默认换成衬线字体。重印测试覆盖八笔金额整列改写、删除和原图字节核对。Linux 的 Swift 6.2.4、6.3.1 对同一组 692 项各通过一次。模拟器、重印和设备验收须区分记录，见[验证清单](Build57.md)。

第二个候选 `78f8612` 的 [macOS 核心测试](https://github.com/2718056795-tech/iToolbox/actions/runs/52202928926) 749 项通过，另一次手动构建的两份 IPA 均通过版本、结构和 SHA-256 校验。[文档测试](https://github.com/2718056795-tech/iToolbox/actions/runs/52202928903) 首次未分配到机器，第二次在 Apple 芯片的 macOS 15 上选到默认 Xcode 16.4，编译时缺少 SpeechTranscriber。先前只有 Intel 机器显式选择了工具链。已将三个工作流的选择逻辑统一为按目标检测 SDK。文档用例须在修复后重新验证。

第三个候选 `64ff41f` 的[编译](https://github.com/2718056795-tech/iToolbox/actions/runs/52207173534)通过。[文档任务](https://github.com/2718056795-tech/iToolbox/actions/runs/52207173544)两次没有分配到机器。[布局用例](https://github.com/2718056795-tech/iToolbox/actions/runs/52207173545/job/161442264802)出现一次真实超时，3D 装配隔离后短促滑动未选中线框。新用例使用与光学分段一致的拖至目标、短暂停留后松手的动作。除选中状态外，还比较 WebKit 画面中央的非空稳定帧，检查隔离、切换、反向恢复和点按。保留系统控件，快速滑动与真机行为另记。

用合成金额复现了小数点映射为私用字符后，左右两段文本被拼为错误金额的情形。图文混排现在按相邻字框标记相关数字，保留原始笔画，不允许带标记的残段写入文档。无法定位字符时保留整页图像。新增丢失小数点、负号、中间数字、相邻列的四项核心测试。两版 Swift 的 Linux 调试构建各通过 696 项。用本地 Swift 排版代码和独立 PDF 渲染器生成异常小数点样本，重印保留原值和另外七笔可编辑金额。对照件故意擦去句点后被检查程序拒绝。该本地验证不代替模拟器的 PDFKit 测试。

普通笔记单选日志现在把首次「打开」也计为额外确认。按该标准复查 `5bac546` 和 `78f8612` 的两份模拟器记录，均为首次直选 12/12，文件夹或粘贴 3/3。已调整常规托管构建机的重试顺序，并共用模拟器系统选择规则。新提交各项结果只以本次运行的附件为准。

对候选 `0056428` 做扩展复核，在八笔金额和八个前导零编号的 94 个字符位置分别注入三类不可解码字符。282 个组合中有 6 个在负号后缺第一位数字时退回整页图像。测到负号和保留区重叠了一个像素。原因是缺字宽度超过了分栏阈值。现在按缺字占用区域之外的空白判断是否分栏，原有的重叠保护仍生效。

用同一套本地 Swift 文字与排版代码和 PyMuPDF 坐标复测，282 个组合都保留了其余数字，没有输出错误金额或数字残段。对 16 个代表件另做 LibreOffice 重印，均保留单页。小数点和负号各做一份局部去除的对照件，两者都被逐字检查拒绝。新增两份使用 ToUnicode 映射的合成 PDF，要求模拟器导出的其余七笔金额仍可在对应编号的表格格子里编辑。上述本地测试与 PDFKit 模拟器结果分开统计。第三个候选的笔记、光学等直选复核同样为 12/12，重选 0 次，文件夹或粘贴 3/3，不计入最终构建。

新增批量复读检查，覆盖验收目录中的所有 PDF 页面、DOCX 和 XLSX。单独检查 OOXML 的内部关系、图像解码与引用。对历史合成附件试跑时，48 份 PDF 的 192 页、31 份 DOCX 和一份 XLSX 都能打开。另构造丢失图片、无效图片引用、损坏图片、丢失工作表和错误外部关系五种对照，检查程序均已拒绝。实际交付数量须在同一提交重新统计。

### 界面二次复核与后续改动

候选 `72efd3f` 的文档专项在 iOS 26.2 上通过了 307 个用例和 15 项交互，导出复读 31 项，Word 重印 10 项。Linux 另用 LibreOffice 打开模拟器生成的 33 份 DOCX、1 份 XLSX，合计 39 页，逐页核对非空及分节、分页。50 份 PDF 合计 194 页，PyMuPDF 渲染和 Poppler 页数一致。以上是上一次候选的证据。

同一提交的 [PR 导航](https://github.com/2718056795-tech/iToolbox/actions/runs/52214871913/job/161467009311) 和[独立文档运行](https://github.com/2718056795-tech/iToolbox/actions/runs/52221319985/job/161487682819) 各出现两项失败。[独立导航](https://github.com/2718056795-tech/iToolbox/actions/runs/52221319985/job/161487683180) 和 [PR 文档运行](https://github.com/2718056795-tech/iToolbox/actions/runs/52214871913/job/161467009730) 的对应操作均通过。首次点按条码图片后未勾选，截图保留。保存 JPG 前在输入结束后立即读到不完整前缀。没有证据可以断定是测试机还是应用独立导致的。

扩大文件行可点区域，辅助功能可读选中状态和顺序。批量命名会在首字符输入前后显示第一份文件的完整名称，复用保存和分享的编号规则。测试观察控件位置稳定后只操作一次，先核对完整输入再提交，同时检查编号预览、保存回执和两份图片的名称。新旧运行逐份记录。操作和预期截图名见 [Build57](Build57.md)。

### 表格核对的输入与标记

候选 `2beccce` 的[文档专项](https://github.com/2718056795-tech/iToolbox/actions/runs/52227859418/job/161508564340)有 308 项处理和 14 项交互通过。另 1 项交互在键入 99 后立即读取失败。检查该测试录屏，画面先后显示 Coffee、Coffee9 和 Coffee99。第一位数字使待核对标记消失，文字随之左移。现将标记放在尾部，仍由辅助功能读出待核对状态。单元格用例只发送一次按键序列，等待完整输入，并核对原文、文字起点和提交后的值。工作流还要复核预览中的实际 CSV 文件和返回后的值。旧结果和新测试结果分别记录。

旧候选的处理附件单独复读，31 项输出与 10 项 Word 重印通过，50 份 PDF 共 194 页，33 份 Word 和 1 份 Excel 共重印 39 页。这些复读没有覆盖失败点之后未执行的工作流交互。

### 笔记重选和首次选择分开验收

`2beccce` 在 [iOS 26.2](https://github.com/2718056795-tech/iToolbox/actions/runs/52227859460/job/161522399121) 首次点 TXT 后，系统「文件」仍在前台。应用收到取消，重选后才收到文件地址。12 项直选有 11 项一次成功。两次 iOS 26.5 文档界面检查各通过 30 项，均不能替代这次系统导入检查。

保留首次单选方式。用户取消时，笔记作废旧请求，根据下一次的选择方式决定是否显示点「打开」的提示。预判不消耗下一次读取方式，不自动申请访问。测试在稳定可见的位置按一次，核验选取、额外确认与正文。需要重选时即使成功读到正文，XCTest 和独立日志检查也须报告首次失败。明确取消重开的用例还要保存提示截图。

### 选取提示与实际读取状态

在候选 `d68a2ac` 上，对照笔记选择状态与下一次真正采用的读取方式。取消选取后切换来源、新建、清空、地址交付后失效及旧读取延迟报错时，界面可能没有提示，下一次选取却要求点「打开」。这是本地 Swift 状态检查复现的问题，不能用来推断此前系统未返回地址的原因。

让笔记页面和系统选取器读取同一份传递记录。记录中只保存读取方式和结果标记，单次回调与连续选取分开失效。取消后保留下一次的读取方式，更换笔记或来源时丢弃旧记录。NoteImportCallbackTests 使用选取器实际收到的记录，核对临时文件丢失、换源、迟到回调、连续取消与新建笔记。真机文件提供器仍需实测。

## 10. 历史优先级（当前状态以矩阵及本版验收为准）

1. P0：macOS 跑通 workshop 与导入 UI 测试，并用脱敏合成 PDF 验证原图提取和单页打印。
2. P0：双语标签跨行单元格，减少为保行高而缩小字号。
3. P1：矢量色带和分隔线改为 DrawingML，减少栅格发虚。
4. P1：「更多 → PDF 转图片」与空态格式选择页合并。
5. P1：真机记录导入失败阶段，区分选择器无 URL 与复制失败。
6. P2：旋转页、隐藏文字与批注的泄露检查。
