# 第 69 版复核说明（`0.3.49 (69)`）

本轮将应用显示名称更新为 **`Bench`**，并更换为手写纯矢量博朗极简风格图标（V4：暖白底 + 哑光黑大圆角模块 + 国际橙圆点），同时完整适配 iOS 18/26 默认、深色与着色三种主屏幕图标外观。

## 变更明细

- **全新纯矢量图标集（无 AI 生图痕迹）**：
  - 替换 [`Resources/Assets.xcassets/AppIcon.appiconset`](../Resources/Assets.xcassets/AppIcon.appiconset/Contents.json)，新增 3 套 `1024×1024` 无损 RGB PNG：`Bench.png`（默认暖白底）、`Bench-Dark.png`（深色模式炭黑底）、`Bench-Tinted.png`（系统着色/透明玻璃灰阶层次），移除旧版 `iToolbox.png`。
- **显示名称统一为 `Bench`（保留原 Bundle ID 无损覆盖升级）**：
  - 更新 [`App.plist`](../Config/App.plist)、[`Standalone.plist`](../Config/Standalone.plist)、[`Receive.plist`](../Config/Receive.plist)、[`Widget.plist`](../Config/Widget.plist) 中的 `CFBundleDisplayName` 为 `Bench`。
  - 同步更新应用内展示文案：[`SettingsView.swift`](../App/UI/SettingsView.swift)（「关于 Bench」）、[`DrivePortal.swift`](../App/Drive/DrivePortal.swift)、[`ReportPreview.swift`](../App/History/ReportPreview.swift)、[`DisplayBridge.swift`](../App/SystemDisplay/DisplayBridge.swift)、[`DocumentIntents.swift`](../App/Documents/DocumentIntents.swift)、[`ImportPicker.swift`](../App/Media/ImportPicker.swift)、[`ToolboxWidgets.swift`](../Widget/ToolboxWidgets.swift) 与 [`Receiver.swift`](../Share/Receiver.swift)。
  - 保持 `CFBundleIdentifier`（`tech.itoolbox.dev`）与 `PRODUCT_NAME` 不变，确保已有安装覆盖升级不丢失本地副本与历史记录。
