# 第 68 版复核说明（`0.3.48 (68)`）

本轮修复外观设置从「浅色 / 深色」切回「跟随系统」时，当前页面与设置弹窗未立即随系统切换的 Bug。

## 根因与修复

- **根因**：此前 [`iToolboxApp.swift`](../App/iToolboxApp.swift) 与 [`SettingsView.swift`](../App/UI/SettingsView.swift) 使用 SwiftUI `.preferredColorScheme(nil)` 表达「跟随系统」。在 iOS 上，当 `.preferredColorScheme` 从非空值（`.light` / `.dark`）切换为 `nil` 时，SwiftUI 不会清除底层 `UIWindow` 及已弹出 `UIViewController` 上残余的 `overrideUserInterfaceStyle`，导致设置页与底层页面继续卡在旧外观。
- **修复**：
  - 在 [`ToolboxStyle.swift`](../App/UI/ToolboxStyle.swift) 新增 `AppAppearance` 与 `View.toolboxAppearance(_:)`，通过轻量 `UIViewRepresentable` 桥接器直接将 `UIWindow.overrideUserInterfaceStyle` 同步为 `.unspecified`（跟随系统）/ `.light` / `.dark`，并清除根控制器与已弹出弹窗（如设置页）上的陈旧控制器级覆写（保留签字白纸等子视图的独立设置）。
  - 在 [`iToolboxApp.swift`](../App/iToolboxApp.swift) 与 [`SettingsView.swift`](../App/UI/SettingsView.swift) 统一替换为 `.toolboxAppearance(...)`，实现任意外观项之间的实时双向切换。
  - 在 [`PaletteTests.swift`](../DocumentTests/PaletteTests.swift) 新增 `testAppearanceApplyResetsWindowAndControllerBackToSystem` 回归测试。
