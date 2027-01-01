# 第 70 版复核说明（`0.3.50 (70)`）

本轮完成三项重点升级：
1. **静默忽略独立版无 App Group 时的分享收件箱弹窗**
2. **升级为离线多格式「万能解压专家」（ZIP / 7Z / RAR / RAR5 / TAR / GZ / BZ2 / XZ / LZMA / LZ4）**
3. **重整「文件」首页与「本地副本」分类结构**

## 变更明细

- **分享收件箱静默降级（不再弹窗）**：
  - [`Inbox.swift`](../App/Documents/Inbox.swift)：独立扩展版访问收件箱时依次尝试 `SharedGroup` 与重签后的 `group.<当前 Bundle ID>`；若当前签名环境无 App Group 权限，直接静默返回空列表，不再每次进入「本地副本」弹出「无法访问分享收件箱」报错框。
- **万能解压引擎（集成 3 个成熟开源 Swift 包）**：
  - [`project.yml`](../project.yml) 固定版本引入 [`mtgto/SevenZip.swift`](https://github.com/mtgto/SevenZip.swift)（`0.5.0`，7-Zip LZMA C SDK）、[`mtgto/Unrar.swift`](https://github.com/mtgto/Unrar.swift)（`0.6.0`，RARLAB UnRAR C++，支持 RAR4/RAR5 与加密密码）与 [`tsolomko/SWCompression`](https://github.com/tsolomko/SWCompression)（`4.9.1`，TAR / GZ / TGZ / BZ2 / TBZ2 / XZ / TXZ / LZMA / LZ4），许可文本已随包收录于 [`Resources/Legal/`](../Resources/Legal/NOTICE.txt)。
  - 新增 [`UniversalArchive.swift`](../App/Documents/UniversalArchive.swift) 并接入 [`ArchiveEngine.swift`](../App/Documents/ArchiveEngine.swift)、[`Engine.swift`](../App/Documents/Engine.swift)、[`ImportFormat.swift`](../Core/ImportFormat.swift) 与 [`Composer.swift`](../App/Documents/Composer.swift)：支持文件魔数自动识别、可选解压密码输入、Windows 中文 GBK/GB18030 文件名防乱码，以及全格式统一的路径穿越与软链接安全校验、1,000 条目与 512 MiB 上限保护。
- **「解压专家」独立分组与「本地副本」减负**：
  - [`ToolsView.swift`](../App/UI/ToolsView.swift) 在「文件」页新增与「文档处理」「扫描与归档」并列的 **「解压专家」** 分组（包含「万能解压」与「压缩为 ZIP」），支持搜索 `7z`、`RAR`、`TAR`、`GZ`、`解压专家` 直达。
  - [`LocalCopiesView.swift`](../App/Documents/LocalCopiesView.swift) 移除原内嵌的压缩/解压行，将内页整理为清晰的 **「副本整理」**（`批量重命名` + `查找重复文件`）与 **「处理记录」**。
- **回归测试**：更新 [`PDFToolSearchTests.swift`](../DocumentTests/PDFToolSearchTests.swift)，并在 [`ArchiveEngineTests.swift`](../DocumentTests/ArchiveEngineTests.swift) 新增 TAR / TAR.GZ / GZ / 魔数识别与路径安全单元测试。
