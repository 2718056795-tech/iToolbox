# iToolbox 界面规范

这份约定适用于充电、文件、工具及它们打开的二级页面。界面采用 SwiftUI、系统字体和 SF Symbols。原始参考见[布局与间距](https://x.com/iskunzhenbai/status/2135316918789902608)和[交互动效](https://x.com/awe0_io/status/2135306207393132822)。

## 先确定入口和操作

| 位置 | 用户在这里做什么 | 新功能放在哪里 |
|---|---|---|
| 充电 | 看手机端输入、温度与本次监测 | 上方显示实时输入，下方直接给出充电器和协商档位。轻点展开握手，诊断和历史按需进入 |
| 文件 | 获取、整理、转换和导出文件 | PDF 的新导出放到已打开文件的「更多」。时间轴笔记复用原编辑页。跨设备传输沿用无线 U 盘 |
| 工具 | 处理照片、实况、视频和附近设备 | 视频转 GIF、图片转码和主体抠图归入媒体转换。「3D 与光学」放在附近设备下方。PDF 转换统一放在文件页的 PDF 工具中 |

一个入口只做一件事。选择文件直接打开系统选择器，筛选文件夹由独立入口发起。容器中沿用已授权目录的能力只用于筛选。帮助说明按需打开。

切换底栏保持原来的导航栈、列表位置和已选内容。链接解析后，在输入区下方展开结果和保存操作。原地能完成的选择不另开一整屏。只有系统选择器、权限、分享、预览或独立设置使用独立面板。

### 充电首页

1. **现在充得多快**　把手机端功率和计算它的电压、电流放在同一行。功率数字用等宽数字，单位降低一级。下方留给五分钟曲线。电量看系统状态栏。
2. **接了什么充电器**　把摘要放在曲线下，同一块面板内用分隔线区分输入与协商。第一行依次尝试系统名称、产品描述和厂商或型号。只有接口名时，跳过该名称并保留连接方式。第二行显示手机端连接方式与协商电压、电流。右侧给出协商上限。如果只读到了 Watts，标为「上报功率」。缺少身份时保留「充电头识别」标题，能读取的档位仍可见。序列号只在展开后的握手信息中显示。
3. **是否发热**　电池温度和系统热状态并排，辅助字号自动换行。已识别的芯片与核心数放在对比入口右侧。展开后拖动滑块查看同一时刻的温度与功率，范围限于已有样本。暂停期间不生成样本。
4. **这次充了多少**　监测时长与标题同排，平均输入、峰值输入和输入能量组成一组。有效时长与总时长不同时单独说明。对比页按指标对照两次记录。报告先显示随字号缩放的文字，分享前可切换到脱敏图片。

展开按钮保留状态，VoiceOver 可读出身份、连接方式、协商档位、数值和当前展开状态。序列号不进摘要。长名称可缩写为制造商和型号，完整值留在握手信息中。辅助字号采用纵向排列。

### 文件与工具的操作顺序

- 文件页按用途分组，每个文档动作只有一个主要归属。长按工具可收藏，已有星标合并到对应工具。选好图片后可以直接换位或拖排。压缩结果区域显示字节，分段控件在原版和结果之间切换，保存时使用独立副本。
- 跨页表格仅在显式开启时拼接。表头或列数不一致时禁止合并，保留分表导出。工作流把需要人工核对的操作放在最后。
- 「下载与传输」之后是「文档处理」。「批量识字」和「提取表格」保留在「文字与表格」，其后为「扫描与证件」的扫描文稿、证件排版和「文件管理」的本地副本、工作流。图片互转放入 PDF 工作区的「格式转换」，已打开的 PDF 可直接处理选页。大字号改为单列，阅读顺序不变。
- 不支持的系统扩展、NFC 和缺少必要权限声明的入口不展示。隐藏无线 U 盘后使用「下载」分组，蓝牙与 NFC 均无法使用时隐藏「附近设备」。用户可以在系统设置恢复的权限被拒绝时，显示恢复操作。可用文件导出的结果始终保留分享入口。
- 「链接下载」始终保留输入框。「预览」支持轻扫、左右按钮和直接勾选，与缩略图共用同一组选中项。视频只预览封面。「保存到相册」是主操作，「继续处理所选」只显示适合当前选择的操作。图片较多时操作区停在底栏上方。使用辅助字号、可用高度不足或正在编辑链接时，操作区跟随已选数量一起滚动。
- 上传到「无线 U 盘」的文件标明临时状态。系统确认保存后才添加「已保存副本」。丢弃前列出文件名和可恢复性。浏览器端沿用相同的主操作颜色，支持系统深色外观和键盘焦点。
- 「提取画面字幕」从「笔记与转写」的「字幕」进入。和语音转写一样，识别结果回到笔记编辑页。有时间轴时，在结果下方展开「双语字幕」，原文、译文和导出放在一起。
- 打开 PDF 后，用「更多」对所选页提取表格，保留页码。点单元格修改，核对完选择 Excel 或 CSV。批量识字复用笔记编辑、复制、摘要和导出操作。
- 笔记下方展开思维导图。节点改名不覆盖原文，导出前区分完整结构和当前页图片。
- 笔记一次只接收一份文档。首次轻点文件即可导入。如果系统没返回文件，取消后重新选择时提供勾选与「打开」确认。切换到原位读取时仍在本机编辑副本。短文本按内容增高，长文本限制编辑区高度。
- 预览 PDF 时，页码放在导航栏，点文件名可查看和复制完整名称。表格在辅助字号下逐行核对。Excel 和 CSV 两种说明按较长的内容预留空间，切换时导出格式的位置保持不变。
- 图片和视频的压缩操作各自保留原件、目标大小、单位和结果。处理中先完成或取消再换类型。GIF 编辑器在小高度或辅助字号时把操作放入页面滚动区域，避免遮住预览。NFC 可用时先展示读取摘要，长记录点开看全文。
- 3D 文件的主按钮直接打开系统选择器，每次选择一个模型。取消更换或新文件复制失败时保留原来的模型和所选零件。旋转、缩放和双指平移只作用于模型视窗。水平右滑在视窗内优先旋转，边缘保留系统返回操作。左下角的坐标轴帮助识别轴对称零件的朝向。
- 图层面板按文件实际内容提供开关。光线可在主界面直接开关，也能在面板内按组显示。显隐不重置观察角度。一次至少保留一项可见，隐藏后提供「全部显示」。点选零件会临时单独查看，返回装配时恢复原先选择。
- 光学导入用分段切换 Zemax 和 CODE V，主按钮标明 ZMX 或 SEQ，并直接打开系统「文件」。独立安装和 LiveContainer 都使用相同入口，每次选择一份处方，按当前格式核对所选文件。
- 光学结果上方显示 2D 截面，下方保留全部已解析面的 Lens Data 表格。默认从第一片玻璃开始等比例取景，「镜组」和「全范围」一键切换。点图中镜面可将面表滚到对应行，点表格行高亮通光边缘。
- Lens Data 参考 Apple 的[列表与表格](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables)和[分段控件](https://developer.apple.com/design/human-interface-guidelines/segmented-controls)指引。面号与各数据列等分可用宽度。表头、数字、材料、无穷大符号和空值在各自列内居中。物面、光阑、像面在面号下标注。常规竖屏按完整行展示，表头留在上方。空间不足时允许横向移动整张表，表头与各行共用一组列宽。选中行用底色和边条同时标明，完整数值可在面详情中拷贝。
- 截面支持双击、捏合与放大后平移。手势之外保留放大与复位按钮。点「光线」在系统面板切换视场和查看计算条件。单个视场可独立显示，打开系统「不依靠颜色来区分」时加入线型区分。[操作说明](Optics.md) · [Apple 手势指南](https://developer.apple.com/design/human-interface-guidelines/gestures/) · [Apple 辅助功能指南](https://developer.apple.com/design/human-interface-guidelines/accessibility/)
- 文件类型受限的工具优先使用系统格式筛选，收到文件后按当前工具校验格式。无线 U 盘可以传输支持的普通文件。

## 页内分段切换

- 同一页的互斥选项使用 [GlassTabs](../App/UI/GlassTabs.swift)，底栏继续使用系统 TabView。每个选项用原生按钮，触控区至少 44 × 44 pt，支持直接点按。字太大或宽度不足时改用系统菜单，完整展示选项名称。
- 横向拖动时，选中底片跟着手指移动。松手后才提交选择，取消手势则保留原来的值。纵向手势留给页面滚动。在画面字幕、笔记、GIF 和表格等页面中，路过中间选项不会触发额外处理。切换「处方」「口径」「面型」时仍保留选中面。
- iOS 26 起，选中项在中性灰轨道上使用一层常规 [UIGlassEffect](https://developer.apple.com/documentation/uikit/uiglasseffect)。旧系统、停用状态、「降低透明度」或「增强对比度」下改用实色。选中项保留轮廓与系统选中语义，开启「减弱动态效果」或低电量模式时取消回弹和缩放。
- 手指按住滑块时轻微放大。拖动时保持按下的相对位置，文字固定字重、随滑块位置逐渐变色。慢拖松开时就近停靠，快速甩动仅在靠近分界时考虑速度，避免短距离抖动切错项。

## 信息与排版

- 页面优先服从 iPhone 安全区。新增布局按 4 pt 的倍数组织间距。相关字段间用 4 或 8 pt，成组控件用 12 pt，页面左右通常留 16 pt，独立分区用 16 或 24 pt。沿用已有面板内边距和系统列表留白。
- 标题、主要读数、单位和辅助信息用系统字级区分。功率等实时数字用等宽数字。文件名允许换行或从中间截断，中文任务名、权限提示和错误要完整可读。
- 链接、工具入口和选中标记统一使用蓝色。功率曲线与供电标志使用绿色。保留系统警告色、危险操作红色和文字说明。选中项有勾号、滑块或轮廓，表格识别置信度低时有三角标志和辅助功能提示。
- iOS 26 及以上的玻璃效果集中在导航、工具栏和交互控件。内容面板保持稳定对比度，兼容 iOS 17 及以上的系统材料。深色、浅色、增强对比度及降低透明度均需可读。
- 使用原生分段控件、列表和按钮。常用按钮目标至少 44 × 44 pt。横排放不下时用单列或自动换行，底部保存、取消和进度条避开系统标签栏、键盘与 Home 指示条。

## 颜色和材质

参照「文件」的分组和「预览」的阅读区，把注意力留给文件内容。Apple 建议让颜色含义保持一致，交互控件和导航可以使用玻璃。蓝色是 iToolbox 选用的操作色。实际颜色由 [ToolboxPalette](../App/UI/ToolboxStyle.swift) 随系统外观和对比度解析。

| 使用位置 | 颜色与处理 |
|---|---|
| 页面、内容面板、内嵌预览槽 | 依次使用系统分组背景的三个层级。取掉整页渐变、外发光和面板高光，提高对比度时增加轮廓 |
| 文件与工具入口 | 单色 SF Symbols 和文字并列。分区用标题与留白区分 |
| 链接、标签栏、实心主按钮 | 从系统蓝分别得到前景和实心底色。深色模式提亮链接，主按钮维持白字与深蓝底 |
| 功率与提示 | 曲线终点采用有轮廓的实心圆。温度、警告、成功提示保留各自的图标和名称 |
| 用户文件与专业数据 | 照片、PDF、签名与导出内容沿用原色。光学截面的镜片颜色与界面操作色分开，避免和蓝色光线混淆 |

[色彩测试](../DocumentTests/PaletteTests.swift) 在浅色和深色、普通和增强对比度、基础和浮层环境的八种组合中检查辅助文字、链接与白字按钮的对比度至少为 4.5∶1，功率线对面板至少为 3∶1。所有实心主按钮使用同一处 toolboxProminent 样式。另由[实际截图用例](../UITests/AdaptiveLayoutTests.swift)检查深色 PDF 导入与分享按钮，防止把适合链接的浅色用作白字背景。控件玻璃、禁用态和滚动边缘仍须查看模拟器截图与真机。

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

## 第 51 版信息架构

本轮不重做视觉样式。文件页仍按用途分组，PDF 相关动作留在 PDF 工具内。搜索补上「图文混排」「DOCX」等旧称。已打开 PDF 后，「更多」可按当前选页转 JPG 或长图，避免再次选择文件。系统分组背景、蓝色操作色、44 pt 点击区和 iOS 26 Liquid Glass 保持原样。设计对照使用 [apple-style-ui-design](https://github.com/2718056795-tech/apple-style-ui-design) 的通用指南与语义角色，不导入其中的旧主题色板。

## 参考资料如何使用

- 在第 49 版代码提交后，按 [Fanch-hui/Apple-design 的 iOS 设计技能](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/SKILL.md) 复核配色。[第 7 章](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/references/materials-motion.md)区分语义颜色、背景层次与玻璃材质。[第 6 章](https://github.com/Fanch-hui/Apple-design/blob/03daa34380dd327c21e09db83fbade9920182dee/ios-design/references/icons-writing.md)用于复核工具入口的轮廓和标签。参考 [Motion 示例](https://github.com/Fanch-hui/Apple-design/tree/03daa34380dd327c21e09db83fbade9920182dee/examples/Motion)的分组背景与主操作层级。项目保留蓝色可点入口，未套用示例的橙色或逐类彩色底块。该仓库是第三方设计参考，未复制代码、图片或安装依赖。

- 参照 [Apple Design Skill](https://github.com/dickwu/apple-design-skill) 中的 Apple 指南摘录，按[视觉层级](https://developer.apple.com/design/human-interface-guidelines/layout)、[动态字体](https://developer.apple.com/design/human-interface-guidelines/typography)、[数据图表](https://developer.apple.com/design/human-interface-guidelines/charting-data)与[辅助功能](https://developer.apple.com/design/human-interface-guidelines/accessibility)复核。布局章节的 “Group related items to clearly express related information or functions.” 用于判断哪些数据应同组。此仓库只用作审查参考。
- [Stringers Native](https://stringers.io/styles/?s=native) 用于对照系统字级和读数分组。页面颜色按 Apple 的[颜色](https://developer.apple.com/design/human-interface-guidelines/color/)、[材质](https://developer.apple.com/design/human-interface-guidelines/materials)和[辅助功能](https://developer.apple.com/design/human-interface-guidelines/accessibility)指南审查。
- [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/layout) 决定安全区、交互控件和平台行为。[Material 3](https://m3.material.io/foundations/layout/canonical-examples/overview) 用于判断空间不足时何时改为单列。
- [Fluent 2](https://fluent2.microsoft.design/layout)、[Carbon](https://carbondesignsystem.com/building-blocks/foundations/spacing/overview) 与 [Atlassian](https://atlassian.design/foundations/spacing/) 用于统一间距层级。[Ant Design](https://ant.design/docs/spec/layout/) 用于理解栅格的对齐关系。手机布局优先使用系统尺寸和可用宽度。
- [Open SwiftUI Animations](https://github.com/amosgyamfi/open-swiftui-animations) 与 [Pow](https://github.com/EmergeTools/Pow) 用于研究短反馈。[Reacticx](https://github.com/rit3zh/reacticx)、[HeroUI Native](https://github.com/heroui-inc/heroui-native)、[Voltra](https://github.com/callstackincubator/voltra) 和 [ShipSwift](https://github.com/signerlabs/ShipSwift) 用于比较交互与组件组织。应用本身使用 SwiftUI 和 WidgetKit。
