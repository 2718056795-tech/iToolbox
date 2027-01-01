# iToolbox 0.3.42（62）分类重构、苹果多色视觉与 PDF 转 Word 复核

## 1. 「文件」与「工具」信息架构重构

- **文件页**聚焦本地文件资产、局域网传输、办公文档与扫描归档：
  - `文件与传输`（首屏双列焦点卡）：`本地副本`、`无线 U 盘`
  - `文档处理`：`PDF 工具`、`笔记与转写`、`提取表格`
  - `扫描与归档`：`扫描文稿`、`证件排版`、`工作流`
- **工具页**聚焦在线媒体、图像识别、附近硬件与专业查看：
  - `媒体与下载`（首屏 1+2 Bento 焦点卡，窄屏或大字号自动折叠为单列）：`链接下载`、`按大小压缩`、`媒体转换`
  - `图像识别`：`批量识字`、`识别二维码与条码`（PDF 工具内保留快捷入口）
  - `附近设备`：`蓝牙扫描`、`NFC 标签`（仅硬件与安装环境可用时显示）
  - `3D 与光学`：`3D 文件`、`光学文件`
- 两页均支持导航栏检索（含跨页兜底结果）与左上角「常用工具」星标菜单，所有入口均可长按收藏置顶。

## 2. 苹果风格多语义分类色与对比度审计

- 参照 [`2718056795-tech/apple-style-ui-design`](https://github.com/2718056795-tech/apple-style-ui-design) 与 Apple HIG：
  - 底栏「工具」图标更新为 `wrench.and.screwdriver.fill`，卡片与图标采用同心圆角（`22 / 10 / 9 pt`），图标外框与符号字号均随 Dynamic Type 缩放并设上限。
  - 引入 8 组动态语义分类色（[`ToolboxCategory`](../App/UI/ToolboxStyle.swift)），相邻与并排入口避免重复单色，兼顾视觉辨识度与分组克制。
  - 统一排查并替换多处原生态低对比度 `.teal` / `.orange` / `.purple` / `.green` 文本（本地副本快捷项、媒体转换、温度功率对比、历史与预览警示、PDF 差异对比），改用经 8 种外观/对比度组合验证（≥ 4.5∶1）的语义角色。
  - 「设置 → 关于 iToolbox」新增版本号与构建号展示，便于真机/LiveContainer 安装后直接核对版本。

## 3. PDF 转 Word（图文混排）修复与增强

- **伪粗体描边 CJK 字符不再退化为整页图**：针对同时包含单元格裁剪（`re W n`）与同色细描边 CJK 轮廓（`0.2–0.31 pt` `S`）的 PDF，[`PDFClipOperators.variants`](../Core/PDFClipOperators.swift) 在 `withoutText` 对照流中抑制与邻近已绘制正文同色的细描边字形轮廓，保留异色伪造描边、直线与独立矢量图形，不削弱隐藏文字与裁剪安全门禁。
- **命名色彩空间与细实线矢量提升**：[`PDFWordVectors`](../App/Documents/PDFWordVectors.swift) 修复分词器转义括号/注释处理及 `/Cs1`、`/Cs2` 单/三/四分量色彩空间解析；[`PDFWordArtwork`](../App/Documents/PDFWordArtwork.swift) 支持将坐标落在亚像素边界上的细实线（如 `1.8 pt` 蓝灰分隔横线）提升为清晰可编辑的 DrawingML 矢量图形并清理抗锯齿残边。

## 4. 开源与参考项目长期记忆

- 完整收录第 61 版梳理的 125 个关联 GitHub 仓库（实际采用、设计参考、构建验证与候选对比），沉淀至 [GitHub 项目来源与参考总目](GitHubReferences.md)。

## 5. 复验命令与范围

1. Linux / macOS 核心测试：`swift test`（涵盖 `PDFClipOperatorTests` 与 `WordLayoutTests`）。
2. iOS 模拟器文档与色彩专项：`bash scripts/test-workshop.sh`（涵盖 `PaletteTests` 8 色 × 8 外观对比度、`WordClipVisibilityTests` 伪粗体 CJK 回归、`WordOcclusionTests` 细实线矢量提升、`PDFToolSearchTests` 与 `OfflineDocuments`）。
3. iOS 模拟器界面测试与构建校验：`.github/workflows/dev-ui.yml` 与 `.github/workflows/dev.yml`（含 `scripts/verify-ipa.py` 校验 `compatible` 与 `standalone` 双 IPA）。
4. 真机待复核：LiveContainer / SideStore 实机导入、真实双语 PDF 转 Word 导出对照、物理充电器与 NFC/蓝牙。
