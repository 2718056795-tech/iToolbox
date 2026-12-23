# iToolbox 界面规范

这份约定适用于充电、文件、工具及它们打开的二级页面。界面采用 SwiftUI、系统字体和 SF Symbols。原始参考见[布局与间距](https://x.com/iskunzhenbai/status/2135316918789902608)和[交互动效](https://x.com/awe0_io/status/2135306207393132822)。

## 先确定入口和操作

| 位置 | 用户在这里做什么 | 新功能放在哪里 |
|---|---|---|
| 充电 | 看手机端输入、温度与本次监测 | 上方显示供电状态，功率与电压电流同排。点充电头展开握手信息，诊断和历史按需进入 |
| 文件 | 获取、整理、转换和导出文件 | PDF 的新导出放到已打开文件的「更多」。时间轴笔记复用原编辑页。跨设备传输沿用无线 U 盘 |
| 工具 | 处理照片、实况、视频和附近设备 | 视频转 GIF、图片转码和主体抠图归入媒体转换。文档转换入口保留在文件页 |

切换底栏保持原来的导航栈、列表位置和已选内容。链接解析后，在输入区下方展开结果和保存操作。原地能完成的选择不另开一整屏。只有系统选择器、权限、分享、预览或独立设置使用独立面板。

## 信息与排版

- 页面优先服从 iPhone 安全区。新增布局按 4 pt 的倍数组织间距。相关字段间用 4 或 8 pt，成组控件用 12 pt，页面左右通常留 16 pt，独立分区用 16 或 24 pt。沿用已有面板内边距和系统列表留白。
- 标题、主要读数、单位和辅助信息用系统字级区分。功率等实时数字用等宽数字。文件名允许换行或从中间截断，中文任务名、权限提示和错误要完整可读。
- 常用动作使用统一的薄荷绿色。工具图标可以用不同颜色帮助分组。保留系统警告色、危险操作红色和文字说明。背景色选择同时标出颜色名称和勾号，避免仅凭色相判断。
- iOS 26 及以上的玻璃效果集中在导航、工具栏和交互控件。内容面板保持稳定对比度，兼容 iOS 17 及以上的系统材料。深色、浅色、增强对比度及降低透明度均需可读。
- 使用原生分段控件、列表和按钮。常用按钮目标至少 44 × 44 pt。横排放不下时用单列或自动换行，底部保存、取消和进度条避开系统标签栏、键盘与 Home 指示条。

## 动作和反馈

| 时机 | 反馈 |
|---|---|
| 点按入口或展开详情 | 轻弹或短距离过渡，保留滚动位置 |
| 新的有效读数到达 | 只切换数值。连续样本才插值。恢复点标明间断，不补造暂停期间的读数 |
| 截取视频 | 起点可拖动、输入或按 0.1 秒微调，预览显示实际首帧。调整时长时显示最后一帧。生成后在同页播放结果并提供保存和分享 |
| 处理文件 | 按实际阶段报告进度，能取消时提供取消。部分完成时保留成果，指出出错的文件或时段 |
| 导出 | 只展示有数据支持的格式。SRT 保留导入或识别得到的字幕，单独说明它与编辑后的笔记有何区别 |
| 保存完成 | 成功写入后才给出确认或轻触感。系统分享面板打开仅代表已准备好文件 |

尊重「减弱动态效果」和低电量模式。持续滚动的数字和动效要有静态替代，不以动画或颜色代替说明。VoiceOver 朗读完整数字、单位、选中状态和近似标记。权限按需申请，缺数据用「—」并解释原因。

## 新页面的验收

1. 验证首次使用、已有内容、取消、重试、权限被拒和无可用结果。没有时间轴时不显示字幕导出。
2. 覆盖常规字号与辅助功能大字号、深浅色、窄屏和底栏返回。检查长文件名与错误换行、可点击范围、键盘和系统分享面板。
3. 查看模拟器实际截图，确认布局。用受控样本检查导出文件，用真机检查硬件、语音模型和系统权限。明确区分这三种证据。

## 参考资料如何使用

- [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/layout) 决定安全区、交互控件和平台行为。[Material 3](https://m3.material.io/foundations/layout/canonical-examples/overview) 用于判断空间不足时何时改为单列。
- [Fluent 2](https://fluent2.microsoft.design/layout)、[Carbon](https://carbondesignsystem.com/building-blocks/foundations/spacing/overview) 与 [Atlassian](https://atlassian.design/foundations/spacing/) 用于统一间距层级。[Ant Design](https://ant.design/docs/spec/layout/) 用于理解栅格的对齐关系。手机布局优先使用系统尺寸和可用宽度。
- [Open SwiftUI Animations](https://github.com/amosgyamfi/open-swiftui-animations) 与 [Pow](https://github.com/EmergeTools/Pow) 用于研究短反馈。[Reacticx](https://github.com/rit3zh/reacticx)、[HeroUI Native](https://github.com/heroui-inc/heroui-native)、[Voltra](https://github.com/callstackincubator/voltra) 和 [ShipSwift](https://github.com/signerlabs/ShipSwift) 用于比较交互与组件组织。应用本身使用 SwiftUI 和 WidgetKit。
