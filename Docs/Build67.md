# 第 67 版复核说明（`0.3.47 (67)`）

本轮将首页一级标签页与页内搜索全面对齐苹果原生 iOS 导航与 `.searchable` 规范，根治搜索栏滑动断层与大屏机型滑走后下拉锁死问题。

## 修复与改进

1. **首页一级标签页回归苹果原生大标题（[`iToolboxApp.swift`](../App/iToolboxApp.swift)）**
   - 「充电」「文件」「工具」三个根标签页统一使用 `.navigationBarTitleDisplayMode(.large)`（与系统「设置 / 文件 / 备忘录」一致），底栏 3 Tab 结构保持不变，二级子页继续保持 `.inline`。
   - 抽离可复用容器 `ToolboxScrollPage`，将 `ScrollView` 下沉到各标签页视图内部，便于 `.searchable` 正确挂在 `ScrollView` 外部。
2. **修复搜索栏错位塌陷与“滑走后回不去”死锁（[`ToolsView.swift`](../App/UI/ToolsView.swift)、[`PDFWorkspace.swift`](../App/PDF/PDFWorkspace.swift)）**
   - **修复层级错位**：[`FileToolsView`](../App/UI/ToolsView.swift) 与 [`ToolsView`](../App/UI/ToolsView.swift) 的 `.searchable` 从 `ScrollView` 内层 `VStack` 移到 `ToolboxScrollPage`（`ScrollView` 外层），并移除强制旧式 `placement: .navigationBarDrawer(...)`，使用系统默认 `.searchable(text:prompt:)` 让 iOS 17–26 原生驱动搜索条伸缩与 Liquid Glass 过渡，消除滑动中文字图标消失变空灰条的问题。
   - **修复下拉死锁**：将根标签页与 [`PDFWorkspace`](../App/PDF/PDFWorkspace.swift) 的竖向滚动回弹统一设为 `.scrollBounceBehavior(.always, axes: .vertical)`，取代原 `.basedOnSize`，避免搜索栏收起后剩余卡片刚好一屏放得下而禁掉下拉回弹、导致搜索栏无法拉回。
