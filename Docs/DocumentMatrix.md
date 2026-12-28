# iToolbox 100 项功能矩阵

按[原文件](offline100.md)编号。★ 标记首版 30 项。状态依据第 61 版源码。测试列列出用例或此前验证范围，运行结果以对应提交的 CI 为准。规划项的库及最低系统为候选方案。SDK 指 Apple 系统条款。详见[验收清单](Build60.md)。

编号|功能|状态|方式|离线|库|iOS|难点|商用许可|测试|下一步
---|---|---|---|---|---|---|---|---|---|---
01|PDF 转 Word，保留排版|部分|PDFKit / Vision + WordDocument 图文混排|可本地|—|17+|复杂页可能退回图片，批注遮挡需先处理|SDK|WordLedgerTests、WordClippedLedgerTests、WordClipInkTests、WordClipVisibilityTests、WordVisibilityTests、WordAmountSignTests、WordAlignmentTests、PDFSourceNameTests、FileImportTests、LibreOffice 修改与打印复核|真机 Word / WPS、复杂排版
02 ★|PDF 转 Excel|扩展|Vision + TableReader + ExcelWorkbook / WordDocument|可本地|—|17+ / 26 结构|原图校正、低置信提示、跨度与同表头拼接、30 页上限。Excel 按列宽设置 A4 方向，保留有效数字分组。可选转换前置货币符号和两位小数的金额|SDK|TableCSVTests、ExtractedTableTests、ExcelWorkbookTests、TableReviewIntegrationTests、Calc 求和与实际分页、DOCX 复读|真实票据与混合语言验证
03|PDF 转 PPT|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|难恢复独立对象。可选整页图像并说明无法逐元素编辑|候选待审|未测|原型验证
04 ★|PDF 转 JPG/PNG|扩展|PDFImageExport + PDFRaster / ImageIO|可本地|—|17+|多份同名文件与格式切换，重选失败保留原结果|SDK|OutputProofTests、FilteredImportTests、PDFTests、MediaHandoffTests、MediaSourceValidationTests|跨应用重开和低内存设备
05 ★|PDF 转 TXT|已有|PDFPageText + Vision|可本地|—|17+|无文字页、混排和分栏|SDK|PDFProcessorTests|阅读顺序与低清扫描件
06|PDF 转 Markdown|已有基础|DocumentMarkdown|可本地|—|17+|单栏文本优先。笔记默认选中后确认，可设置轻点即打开|SDK|FileImportTests、NoteImportCallbackTests、笔记导出与打开方式复核|复杂版面与跨页表格、真实云盘
07|Word 转 PDF|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|字体、页眉和分页会变化。先验证指定模板|候选待审|未测|原型验证
08|Excel 转 PDF|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|需处理打印区域、缩放和公式结果。先支持选区|候选待审|未测|原型验证
09|PPT 转 PDF|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|母版、字体与图形渲染。先验证静态页|候选待审|未测|原型验证
10 ★|多图片合成 PDF|扩展|ImageIO + Core Graphics + 拖排|可本地|—|17+|白底、横向、随图尺寸和大图下采样|SDK|MediaHandoffTests、DocumentWorkshopTests|真机内存与打印尺寸
11|网页转 PDF|规划|WKWebView.createPDF 处理本地 HTML|仅本地 HTML|—|17+|远程网页首次加载依赖网络|SDK|未测|样本验证与断网回归
12|Markdown 转 PDF|规划|Ink 把 Markdown 转成本地 HTML，再用 WebKit 或原生排版导出|可本地|Ink|17+|TXT 直接排版即可|候选待审|未测|样本验证与断网回归
13|TXT 转 PDF|规划|Ink 把 Markdown 转成本地 HTML，再用 WebKit 或原生排版导出|可本地|Ink|17+|TXT 直接排版即可|候选待审|未测|样本验证与断网回归
14 ★|PDF 转长图|扩展|PDFImageExport 逐文件拼接 PNG|可本地|—|17+|每张 1200 像素宽，上限 2400 万像素|SDK|OutputProofTests、FilteredImportTests、PDFTests、MediaHandoffTests|分段长图
15 ★|扫描版 PDF 转可搜索 PDF|已有|PDFSearch + CoreText + Vision|可本地|—|17+|保留已有文字、重开校验|SDK|PDFSearchTests|多栏、低清和倾斜原件
16 ★|PDF 合并|扩展|PDFBook + PDFProcessor|可本地|—|17+|500 页、重排与旋转、撤销和临时文件回收|SDK|PDFBookTests、PDFProcessorTests、PDFToolIntegrityTests|大文档峰值
17 ★|PDF 拆分|扩展|PDFBook + PDFProcessor|可本地|—|17+|500 页、重排与旋转、撤销和临时文件回收|SDK|PDFBookTests、PDFProcessorTests、PDFToolIntegrityTests|大文档峰值
18 ★|指定大小压缩，如压至 2 MB|扩展|PDFKit 优化 + 纯图片页 JPEG 多档重采样|可本地|—|17+|保留文字和图纸线条优先，目标可能无法达到|SDK|PDFRasterTests、OutputProofs 的扫描件、105 页文字、矢量细线和字节检查|混合文档选择性重采样
19 ★|页面删除、旋转、排序|扩展|PDFBook + PDFProcessor|可本地|—|17+|500 页、重排与旋转、撤销和临时文件回收|SDK|PDFBookTests、PDFProcessorTests、PDFToolIntegrityTests|大文档峰值
20|PDF 插入空白页|新增|PrintLayout 按位置插页|可本地|—|17+|按邻页或指定纸张尺寸，输出最多 500 页|SDK|PrintLayoutTests、PrintLayoutDocumentTests、OutputProofTests|实体纸张检查
21 ★|PDF 提取指定页面|扩展|PDFBook + PDFProcessor|可本地|—|17+|500 页、重排与旋转、撤销和临时文件回收|SDK|PDFBookTests、PDFProcessorTests、PDFToolIntegrityTests|大文档峰值
22 ★|PDF 页面裁剪|新增|PDFPage CropBox|可本地|—|17+|等距或分边调整，不可用于涂销|SDK|旋转坐标单测、模拟器重开|可拖拽边框
23|PDF 提取全部图片|规划|原始嵌入图片需要解析 PDF 对象、遮罩和滤镜|待验证|—|17+|要解析嵌套资源、遮罩与滤镜。页面截图不能替代原图|SDK|未测|原型验证
24|PDF 提取全部文字|已有|PDFPageText + Vision|可本地|—|17+|无文字页、混排和分栏|SDK|PDFProcessorTests|阅读顺序与低清扫描件
25|PDF 添加页码|已有|PDFPageNumber + Core Graphics|可本地|—|17+|编号起点、六个位置、封面和叠印|SDK|PDFToolIntegrityTests、PageNumberBoundsTests|多纸张打印
26|PDF 添加页眉页脚|新增|Core Text 页眉与页脚|可本地|—|17+|页数占位符、字号及净空|SDK|PrintLayoutTests、PrintLayoutDocumentTests、OutputProofTests|打印裁边
27 ★|PDF 添加水印|新增|Core Graphics 旋转重复文字|可本地|—|17+|标记不等于脱敏，含批注 PDF 暂拒绝|SDK|模拟器文件校验、待打印|旋转和多页叠印
28|PDF 加密及密码管理|规划|PDFKit 写入密码选项和 PDFOutline|可本地|—|17+|密码存 Keychain，可见目录页需自己绘制|SDK|未测|样本验证与断网回归
29|PDF 添加书签和目录|规划|PDFKit 写入密码选项和 PDFOutline|可本地|—|17+|密码存 Keychain，可见目录页需自己绘制|SDK|未测|样本验证与断网回归
30|PDF 两页合一、多页合一|新增|PrintLayout 2、4、6、9 合一|可本地|—|17+|末页留空，裁切页按图像输出|SDK|PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests|多纸张打印
31|PDF 统一页面尺寸|新增|PrintLayout 缩放与留边|可本地|—|17+|A3、A4、A5、Letter、Legal，裁切页按图像输出|SDK|PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests|实体比例
32|PDF 黑白化|新增|灰度、二值化|可本地|—|17+|栅格化后原文字不可选，浅色可能消失|SDK|PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests|纸张及墨色
33|PDF 奇偶页分离|新增|PrintLayout 奇偶页拆分|可本地|—|17+|单双输出、偶数倒序、单页边界|SDK|PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests|双面手动进纸
34 ★|PDF 批量处理|新增|DocumentStep 多输入顺序执行|可本地|—|17+|失败整批停止，保留输入|SDK|OfflineDocuments 失败整批清理，真机大批待测|按文件重试和耗时估算
35|PDF 两个版本差异对比|已有|Swift 逐页文字差异、Markdown 导出|可本地|—|17+|图片、字体和排版不参与比较|SDK|差异算法及模拟器复测|低质量 OCR
36 ★|文档自动扫描|新增|VisionKit 文稿相机|可本地|—|17+|需设备支持和宿主相机权限|SDK|CameraPageTests 容量、分页写入及取消，相机待真机|反光和弱光纸张
37 ★|自动识别边缘并矫正|扩展|VisionKit 相机或 Vision 四角检测 + Core Image 透视校正|可本地|—|17+|多张纸、低对比时需关闭自动校正或重拍|SDK|DocumentCornersTests、DocumentPerspectiveTests、相机待真机|折痕及弱光纸张
38 ★|去阴影、去灰底|新增|Core Image 增强、阈值和背景归一|可本地|—|17+|过浅笔迹可能丢失|SDK|模拟器逐滤镜校验，待真机|对照纸张亮度与细笔画
39|去除手写笔迹，恢复空白试卷|规划|需要专用笔迹分离或公式识别模型|待验证|—|17+|避免误删印刷体，保留原件并允许前后对照|SDK|未测|原型验证
40 ★|黑白、增强、原色扫描|新增|Core Image 增强、阈值和背景归一|可本地|—|17+|过浅笔迹可能丢失|SDK|模拟器逐滤镜校验，待真机|对照纸张亮度与细笔画
41 ★|身份证正反面自动排版|新增|双面证件 A4 排版|可本地|—|17+|要求先裁边，默认 85.60 × 53.98 mm|SDK|模拟器核对页宽，待打印|100% 打印尺量
42|银行卡、证件识别|规划|Vision OCR + 字段规则与校验 + 可编辑确认|可本地|ExcelJS|17+|发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险|候选待审|未测|样本验证与断网回归
43|图片转可编辑 Word|部分|多图合成 + 本机逐页 OCR + WordDocument|可本地|—|17+|工作流导出正文，不复刻原版式|SDK|模拟器用例见专项记录|弱光拍摄及段落还原
44 ★|图片表格转 Excel|扩展|Vision + TableReader + ExcelWorkbook / WordDocument|可本地|—|17+ / 26 结构|原图校正、低置信提示、跨度与同表头拼接、30 页上限。Excel 按列宽设置 A4 方向，保留有效数字分组。可选转换前置货币符号和两位小数的金额|SDK|TableCSVTests、ExtractedTableTests、ExcelWorkbookTests、TableReviewIntegrationTests、Calc 求和与实际分页、DOCX 复读|真实票据与混合语言验证
45 ★|多图片批量识别文字|已有|Vision + 笔记编辑|可本地|—|17+|长图小字与中英混排|SDK|原批量识字测试|分块与去重
46|手写文字识别|规划|可先用样本验证系统 OCR 对目标语种的手写识别效果，不能承诺通用准确率|待验证|—|17+|中文连笔误识别。按语言和字迹分别测试|SDK|未测|原型验证
47|数学公式识别转 LaTeX|规划|需要专用笔迹分离或公式识别模型|待验证|—|17+|分数、上下标、矩阵需结构识别和公式回显校对|SDK|未测|原型验证
48|二维码及条形码识别|新增|Vision 逐页读码、Core Image QR 和 Swift Code 128|可本地|—|17+|200 页、2048 条、4 MiB 负载，不自动打开链接|SDK|BarcodeReportTests、Code128ReaderTests、BarcodeReaderTests、FolderListingTests|反光、低清及多码同页
49|长截图文字提取|规划|Vision 批量识字，长截图分块后去重|可本地|—|17+|Vision 批量识字，长截图分块后去重|SDK|未测|样本验证与断网回归
50|发票识别及自动汇总|规划|Vision OCR + 字段规则与校验 + 可编辑确认|可本地|ExcelJS|17+|发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险|候选待审|未测|样本验证与断网回归
51|Word 文档阅读与编辑|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|往返保存可能损坏样式。先支持只读和新建|候选待审|未测|原型验证
52|Word 提取全部图片|规划|ZIPFoundation 解包 DOCX、PPTX，按关系文件取图片与文字|可本地|ZIPFoundation|17+|旧版 DOC、PPT 不适用|MIT|未测|样本验证与断网回归
53|Word 批量查找替换|规划|Mammoth 提取文字后统计|可本地|Mammoth|17+|保留格式替换需处理跨 XML 节点的文字|候选待审|未测|样本验证与断网回归
54|Word 字数统计|规划|Mammoth 提取文字后统计|可本地|Mammoth|17+|保留格式替换需处理跨 XML 节点的文字|候选待审|未测|样本验证与断网回归
55|Word 文档差异对比|规划|jsdiff 对比提取的文字或单元格，OpenCV 可辅助图像对齐|可本地|jsdiff, OpenCV|17+|保留修改痕迹和复杂版式另做|候选待审|未测|样本验证与断网回归
56|Excel 表格阅读与编辑|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
57|Excel 公式计算|规划|ExcelJS 可写公式但不负责求值|待验证|ExcelJS|17+|需依赖图、重算及函数兼容。首版标明缓存值|候选待审|未测|原型验证
58|Excel 筛选与排序|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
59|Excel 多表合并|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
60|Excel 按列拆分文件|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
61|两份 Excel 数据差异对比|规划|jsdiff 对比提取的文字或单元格，OpenCV 可辅助图像对齐|可本地|jsdiff, OpenCV|17+|保留修改痕迹和复杂版式另做|候选待审|未测|样本验证与断网回归
62|Excel 重复数据清理|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
63|CSV 与 Excel 互转|规划|ExcelJS 读写 XLSX，Papa Parse 处理 CSV|可本地|ExcelJS|17+|合并、分组、去重、排序及触摸编辑界面自行实现|候选待审|未测|样本验证与断网回归
64|PPT 阅读与图片导出|规划|没有核实到能直接保真往返的高星 iOS 库|待验证|docx, PptxGenJS, Mammoth|17+|复杂母版可能失真。限制已验证的格式与效果|候选待审|未测|原型验证
65|PPT 提取全部图片及文字|规划|ZIPFoundation 解包 DOCX、PPTX，按关系文件取图片与文字|可本地|ZIPFoundation|17+|旧版 DOC、PPT 不适用|MIT|未测|样本验证与断网回归
66 ★|手写电子签名|新增|PencilKit 手写，指定页位置|可本地|—|17+|视觉签名，无证书签署|SDK|CameraPageTests 旧签名回调、OutputProofs 叠印，手写待真机|直接拖动与多页复用
67 ★|拍照提取本人签名并透明化|新增|Core Image 背景归一和遮罩|可本地|—|17+|只用于获授权签名|SDK|模拟器透明通道核对|真机模糊笔迹
68 ★|保存常用签名|新增|Core Image 透明 PNG 与文件保护|可本地|—|17+|需用户主动保存和选用|SDK|OutputProofs 签名保存、重开及删除，手写待真机|低对比笔迹与删除确认
69|PDF 填写表单|规划|pdf-lib 填写常见 AcroForm 字段，需桥接，中文需嵌入字体|可本地|pdf-lib|17+|加密文件与 XFA 不在此方案内|候选待审|未测|样本验证与断网回归
70 ★|身份证添加用途水印|新增|Core Graphics 旋转重复文字|可本地|—|17+|标记不等于脱敏，含批注 PDF 暂拒绝|SDK|模拟器文件校验、待打印|旋转和多页叠印
71|自动识别身份证号并打码|规划|Vision OCR + 字段规则与校验 + 可编辑确认|可本地|ExcelJS|17+|发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险|候选待审|未测|样本验证与断网回归
72|手机号、银行卡号自动脱敏|规划|Vision OCR + 字段规则与校验 + 可编辑确认|可本地|ExcelJS|17+|发票汇总可用 ExcelJS。敏感字段自动检测有漏识别风险|候选待审|未测|样本验证与断网回归
73|PDF 敏感内容永久涂销|部分|关键词与手动画框、受影响页栅格化|待验证|—|17+|只清除已覆盖区域，尚需人工逐页核对|SDK|RedactionTests、四向像素复读|复杂图层和人工复查
74|清除文档作者及元数据|部分|PDF 文档属性与批注检查|待验证|—|17+|不清理其他格式、正文或嵌入内容|SDK|PDF 隐私副本回读|附件及其他格式
75|Face ID 私密文件夹|规划|LocalAuthentication + 文件保护 + Keychain|可本地|—|17+|需要同时处理缓存、缩略图和导出副本|SDK|未测|样本验证与断网回归
76|长文档自动总结|已有部分|NoteDigest、NoteMindMap 与本机摘要|需本机资源|—|17+|系统能力和设备条件不同|SDK|原笔记相关测试|按设备验证系统摘要
77|针对 PDF 内容进行问答|规划|PDFKit + GRDB 全文索引 + llama.cpp，自己做分段、检索及页码引用|需本机资源|GRDB, llama.cpp|17+|PDFKit + GRDB 全文索引 + llama.cpp，自己做分段、检索及页码引用|候选待审|未测|样本验证与断网回归
78|PDF 中英文双语对照翻译|规划|系统 Translation + 已安装语言包，提取文字与双栏重排需自行实现|需本机资源|—|18+|原版面回填难度高|SDK|未测|样本验证与断网回归
79|文档自动生成思维导图|已有部分|NoteDigest、NoteMindMap 与本机摘要|需本机资源|—|17+|系统能力和设备条件不同|SDK|原笔记相关测试|按设备验证系统摘要
80|文档自动生成大纲|已有部分|NoteDigest、NoteMindMap 与本机摘要|需本机资源|—|17+|系统能力和设备条件不同|SDK|原笔记相关测试|按设备验证系统摘要
81|合同关键条款提取|规划|llama.cpp + 本地模型，分段汇总与校对|需本机资源|llama.cpp|17+|会议纪要前置转写，合同字段应保留原文位置|候选待审|未测|样本验证与断网回归
82|会议录音转文字|已有|WhisperEngine、SpeechPCM、WhisperStore|需本机资源|whisper.cpp|17+|本机导入模型后运行|MIT，模型另审|原转写和模型测试|权重授权与真机温升
83|自动生成会议纪要|已有部分|NoteDigest、NoteMindMap 与本机摘要|需本机资源|—|17+|系统能力和设备条件不同|SDK|原笔记相关测试|按设备验证系统摘要
84|文档错别字及语病检查|规划|llama.cpp + 本地模型，分段汇总与校对|需本机资源|llama.cpp|17+|会议纪要前置转写，合同字段应保留原文位置|候选待审|未测|样本验证与断网回归
85|多份文档内容汇总|规划|llama.cpp + 本地模型，分段汇总与校对|需本机资源|llama.cpp|17+|会议纪要前置转写，合同字段应保留原文位置|候选待审|未测|样本验证与断网回归
86 ★|文件批量重命名|扩展|前缀与自定义起始编号|可本地|—|17+|原件和原扩展名保持不变|SDK|WorkflowContinuationTests、LibraryRepositoryTests、GeneratedOutputNameTests|真机大批量
87|文件全文搜索|新增|按需读取 PDF、DOCX、TXT、Markdown 正文|可本地|—|17+|仅本地副本，跳过风险 PDF 页，不自动识字|SDK|LibraryFilesTests、LibraryRepositoryTests|复杂文件分词与耗时
88|重复文件检测|新增|文件大小、CryptoKit 摘要及分块逐字节确认|可本地|—|17+|仅本地副本，不自动删除|SDK|LibraryFilesTests、LibraryRepositoryTests|真机存储压力
89 ★|ZIP、7Z 等压缩与解压|扩展 ZIP|ZIPFoundation 顺序压缩、按原目录导出|可本地|ZIPFoundation|17+|仅 ZIP，拒绝链接与空文件，512 MiB、1000 条|MIT|ArchiveDirectoryTests、ArchiveEngineTests、GeneratedOutputNameTests|大归档及系统文件提供方
90|文件夹整体生成 PDF|规划|PDFKit 与 Core Graphics 拆合、渲染、绘制|可本地|pdf-lib|17+|长图需限制像素，文件夹合并限可读取格式。pdf-lib 可替代部分页面操作|候选待审|未测|样本验证与断网回归
91|Wi-Fi 无线 U 盘|已有|原无线 U 盘服务|否，局域网|—|17+|仅用户启动后在局域网传输|SDK|回环测试、FilteredImportTests 保护接收件|真机局域网权限
92|iCloud 文件同步|未接入|iCloud 跨设备同步需要苹果云服务，严格离线版只能保留本地文件管理|否，云|—|17+|iCloud 跨设备同步需要苹果云服务，严格离线版只能保留本地文件管理|SDK|未测|仅用户选取系统文件
93|文件标签与收藏|新增|按文件保存标签、收藏和筛选|可本地|—|17+|标签长度、重名和旧记录迁移|SDK|LibraryFilesTests、LibraryRepositoryTests、LibraryRemovalTests|真机大字号与批量筛选
94 ★|最近打开与处理历史|扩展|DocumentRecord、最近打开与可选搜索记录|可本地|—|17+|只记录保存的本地副本，默认不记搜索词|SDK|LibraryRepositoryTests、DocumentWorkshopTests|跨批次撤销删除
95 ★|自定义批处理工作流|扩展|Recipe + DocumentStep 失败步骤重试|可本地|—|17+|只保留本次编辑会话，签名需单独确认|SDK|WorkflowContinuationTests、WorkflowStoreTests、MediaHandoffTests、DocumentWorkshopTests|跨进程恢复
96 ★|系统分享菜单直接处理|扩展|ShareLink + 独立版 Receive 扩展|可本地|—|17+|扩展需 App Group，兼容版只向外分享|SDK|包结构检查，签名待测|独立签名真机接收
97|快捷指令集成|新增|App Intents 合并 PDF、PDF 提取文字、图片转 A4|可本地|—|17+|需系统识别独立安装版，大小页数有限制|SDK|IntentDocumentTests、待签名真机|快捷指令目录和文件提供方
98|剪贴板内容生成文档|规划|Share Extension、App Intents、UIPasteboard、UIPrintInteractionController|可本地|—|17+|实际打印需要可用打印机|SDK|未测|样本验证与断网回归
99|文件格式及编码检测|规划|UTType 判断声明类型，结合文件头和文本解码试探|可本地|—|17+|遇到歧义允许手动选编码|SDK|未测|样本验证与断网回归
100|文档打印预览与排版|新增|PrintLayout + UIPrintInteractionController|排版本地，打印需设备|—|17+|仅 PDF，系统打印服务需可用，低清或无法确认的权限会拦截|SDK|PrintActionTests、PDFPrintPolicyTests、PrintLayoutTests、DocumentWorkshopTests|AirPrint 真机打印及比例
