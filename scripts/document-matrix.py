"""Regenerate the status table without editing the upstream feature list."""
from pathlib import Path
import re
source=Path("Docs/offline100.md").read_text()
rows=re.findall(r"^### (\d+) (.+)\n\n\*\*(.)\*\*　(.+)",source,re.M)
assert [int(i) for i,*_ in rows]==list(range(1,101))
first=set("02 04 05 10 14 15 16 17 18 19 21 22 27 34 36 37 38 40 41 44 45 66 67 68 70 86 89 94 95 96".split())
limits=dict(re.findall(r"^\| (\d+) \| [^|]+ \| (.+) \|$",source,re.M))
status={}
def track(nums, state, method, risk, test, todo, lib="—"):
    for n in nums.split():
        status[n]=(state,method,lib,risk,test,todo)

track("01","部分","PDFKit / Vision + WordDocument 图文混排","复杂页可能退回图片，批注遮挡需先处理","WordLedgerTests、WordClippedLedgerTests、WordClipInkTests、WordClipVisibilityTests、WordVisibilityTests、WordAmountSignTests、WordAlignmentTests、PDFSourceNameTests、FileImportTests、LibreOffice 修改与打印复核","真机 Word / WPS、复杂排版")
track("43","部分","多图合成 + 本机逐页 OCR + WordDocument","工作流导出正文，不复刻原版式","模拟器用例见专项记录","弱光拍摄及段落还原")
track("02 44","扩展","Vision + TableReader + ExcelWorkbook / WordDocument","原图校正、低置信提示、跨度与同表头拼接、30 页上限。Excel 按列宽设置 A4 方向，保留有效数字分组。可选转换前置货币符号和两位小数的金额","TableCSVTests、ExtractedTableTests、ExcelWorkbookTests、TableReviewIntegrationTests、Calc 求和与实际分页、DOCX 复读","真实票据与混合语言验证")
track("04","扩展","PDFImageExport + PDFRaster / ImageIO","多份同名文件与格式切换，重选失败保留原结果","OutputProofTests、FilteredImportTests、PDFTests、MediaHandoffTests、MediaSourceValidationTests","跨应用重开和低内存设备")
track("05 24","已有","PDFPageText + Vision","无文字页、混排和分栏","PDFProcessorTests","阅读顺序与低清扫描件")
track("06","已有基础","DocumentMarkdown","单栏文本优先。笔记默认选中后确认，可设置轻点即打开","FileImportTests、NoteImportCallbackTests、笔记导出与打开方式复核","复杂版面与跨页表格、真实云盘")
track("10","扩展","ImageIO + Core Graphics + 拖排","白底、横向、随图尺寸和大图下采样","MediaHandoffTests、DocumentWorkshopTests","真机内存与打印尺寸")
track("14","扩展","PDFImageExport 逐文件拼接 PNG","每张 1200 像素宽，上限 2400 万像素","OutputProofTests、FilteredImportTests、PDFTests、MediaHandoffTests","分段长图")
track("15","已有","PDFSearch + CoreText + Vision","保留已有文字、重开校验","PDFSearchTests","多栏、低清和倾斜原件")
track("16 17 19 21","扩展","PDFBook + PDFProcessor","500 页、重排与旋转、撤销和临时文件回收","PDFBookTests、PDFProcessorTests、PDFToolIntegrityTests","大文档峰值")
track("20","新增","PrintLayout 按位置插页","按邻页或指定纸张尺寸，输出最多 500 页","PrintLayoutTests、PrintLayoutDocumentTests、OutputProofTests","实体纸张检查")
track("25","已有","PDFPageNumber + Core Graphics","编号起点、六个位置、封面和叠印","PDFToolIntegrityTests、PageNumberBoundsTests","多纸张打印")
track("26","新增","Core Text 页眉与页脚","页数占位符、字号及净空","PrintLayoutTests、PrintLayoutDocumentTests、OutputProofTests","打印裁边")
track("30","新增","PrintLayout 2、4、6、9 合一","末页留空，裁切页按图像输出","PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests","多纸张打印")
track("31","新增","PrintLayout 缩放与留边","A3、A4、A5、Letter、Legal，裁切页按图像输出","PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests","实体比例")
track("32","新增","灰度、二值化","栅格化后原文字不可选，浅色可能消失","PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests","纸张及墨色")
track("33","新增","PrintLayout 奇偶页拆分","单双输出、偶数倒序、单页边界","PrintLayoutTests、PrintLayoutDocumentTests、PrintLayoutReadbackTests、OutputProofTests","双面手动进纸")
track("18","扩展","PDFKit 优化 + 纯图片页 JPEG 多档重采样","保留文字和图纸线条优先，目标可能无法达到","PDFRasterTests、OutputProofs 的扫描件、105 页文字、矢量细线和字节检查","混合文档选择性重采样")
track("22","新增","PDFPage CropBox","等距或分边调整，不可用于涂销","旋转坐标单测、模拟器重开","可拖拽边框")
track("27 70","新增","Core Graphics 旋转重复文字","标记不等于脱敏，含批注 PDF 暂拒绝","模拟器文件校验、待打印","旋转和多页叠印")
track("34","新增","DocumentStep 多输入顺序执行","失败整批停止，保留输入","OfflineDocuments 失败整批清理，真机大批待测","按文件重试和耗时估算")
track("35","已有","Swift 逐页文字差异、Markdown 导出","图片、字体和排版不参与比较","差异算法及模拟器复测","低质量 OCR")
track("36","新增","VisionKit 文稿相机","需设备支持和宿主相机权限","CameraPageTests 容量、分页写入及取消，相机待真机","反光和弱光纸张")
track("37","扩展","VisionKit 相机或 Vision 四角检测 + Core Image 透视校正","多张纸、低对比时需关闭自动校正或重拍","DocumentCornersTests、DocumentPerspectiveTests、相机待真机","折痕及弱光纸张")
track("38 40","新增","Core Image 增强、阈值和背景归一","过浅笔迹可能丢失","模拟器逐滤镜校验，待真机","对照纸张亮度与细笔画")
track("41","新增","双面证件 A4 排版","要求先裁边，默认 85.60 × 53.98 mm","模拟器核对页宽，待打印","100% 打印尺量")
track("45","已有","Vision + 笔记编辑","长图小字与中英混排","原批量识字测试","分块与去重")
track("48","新增","Vision 逐页读码、Core Image QR 和 Swift Code 128","200 页、2048 条、4 MiB 负载，不自动打开链接","BarcodeReportTests、Code128ReaderTests、BarcodeReaderTests、FolderListingTests","反光、低清及多码同页")
track("66","新增","PencilKit 手写，指定页位置","视觉签名，无证书签署","CameraPageTests 旧签名回调、OutputProofs 叠印，手写待真机","直接拖动与多页复用")
track("67","新增","Core Image 背景归一和遮罩","只用于获授权签名","模拟器透明通道核对","真机模糊笔迹")
track("68","新增","Core Image 透明 PNG 与文件保护","需用户主动保存和选用","OutputProofs 签名保存、重开及删除，手写待真机","低对比笔迹与删除确认")
track("73","部分","关键词与手动画框、受影响页栅格化","只清除已覆盖区域，尚需人工逐页核对","RedactionTests、四向像素复读","复杂图层和人工复查")
track("74","部分","PDF 文档属性与批注检查","不清理其他格式、正文或嵌入内容","PDF 隐私副本回读","附件及其他格式")
track("76 79 80 83","已有部分","NoteDigest、NoteMindMap 与本机摘要","系统能力和设备条件不同","原笔记相关测试","按设备验证系统摘要")
track("82","已有","WhisperEngine、SpeechPCM、WhisperStore","本机导入模型后运行","原转写和模型测试","权重授权与真机温升","whisper.cpp")
track("86","扩展","前缀与自定义起始编号","原件和原扩展名保持不变","WorkflowContinuationTests、LibraryRepositoryTests、GeneratedOutputNameTests","真机大批量")
track("87","新增","按需读取 PDF、DOCX、TXT、Markdown 正文","仅本地副本，跳过风险 PDF 页，不自动识字","LibraryFilesTests、LibraryRepositoryTests","复杂文件分词与耗时")
track("88","新增","文件大小、CryptoKit 摘要及分块逐字节确认","仅本地副本，不自动删除","LibraryFilesTests、LibraryRepositoryTests","真机存储压力")
track("89","扩展 ZIP","ZIPFoundation 顺序压缩、按原目录导出","仅 ZIP，拒绝链接与空文件，512 MiB、1000 条","ArchiveDirectoryTests、ArchiveEngineTests、GeneratedOutputNameTests","大归档及系统文件提供方","ZIPFoundation")
track("91","已有","原无线 U 盘服务","仅用户启动后在局域网传输","回环测试、FilteredImportTests 保护接收件","真机局域网权限")
track("93","新增","按文件保存标签、收藏和筛选","标签长度、重名和旧记录迁移","LibraryFilesTests、LibraryRepositoryTests、LibraryRemovalTests","真机大字号与批量筛选")
track("94","扩展","DocumentRecord、最近打开与可选搜索记录","只记录保存的本地副本，默认不记搜索词","LibraryRepositoryTests、DocumentWorkshopTests","跨批次撤销删除")
track("95","扩展","Recipe + DocumentStep 失败步骤重试","只保留本次编辑会话，签名需单独确认","WorkflowContinuationTests、WorkflowStoreTests、MediaHandoffTests、DocumentWorkshopTests","跨进程恢复")
track("96","扩展","ShareLink + 独立版 Receive 扩展","扩展需 App Group，兼容版只向外分享","包结构检查，签名待测","独立签名真机接收")
track("97","新增","App Intents 合并 PDF、PDF 提取文字、图片转 A4","需系统识别独立安装版，大小页数有限制","IntentDocumentTests、待签名真机","快捷指令目录和文件提供方")
track("100","新增","PrintLayout + UIPrintInteractionController","仅 PDF，系统打印服务需可用，低清或无法确认的权限会拦截","PrintActionTests、PDFPrintPolicyTests、PrintLayoutTests、DocumentWorkshopTests","AirPrint 真机打印及比例")
assert first <= set(status)
priority=set("20 25 26 30 31 32 33 48 87 88 93 97 100".split())
assert len(first)==30 and len(priority)==13 and priority<=set(status)

out=["# iToolbox 100 项功能矩阵","","按[原文件](offline100.md)编号。★ 标记首版 30 项。状态依据第 61 版源码。测试列列出用例或此前验证范围，运行结果以对应提交的 CI 为准。规划项的库及最低系统为候选方案。SDK 指 Apple 系统条款。详见[验收清单](Build60.md)。","","编号|功能|状态|方式|离线|库|iOS|难点|商用许可|测试|下一步","---|---|---|---|---|---|---|---|---|---|---"]
for n,title,kind,body in rows:
    parts=body.split("。")
    method=parts[0]
    challenge=limits.get(n) or "。".join(parts[1:]).strip("。") or method
    lib=", ".join(l for l in "docx PptxGenJS Mammoth Ink ExcelJS jsdiff OpenCV ZIPFoundation GRDB signature_pad pdf-lib whisper.cpp llama.cpp markmap ZXing".split() if l in body) or "—"
    state="待开发" if n in first else "规划"
    test="未测"
    nextstep="原型验证" if kind=="难" else "样本验证与断网回归"
    if n=="92": state,nextstep="未接入","仅用户选取系统文件"
    if n in status: state,method,lib,challenge,test,nextstep=status[n]
    license="SDK" if lib=="—" else {"iToolbox":"Apache-2.0","ZIPFoundation":"MIT","whisper.cpp":"MIT，模型另审"}.get(lib,"候选待审")
    offline={"01":"可本地","43":"可本地","91":"否，局域网","92":"否，云","11":"仅本地 HTML"}.get(n,"需本机资源" if 76<=int(n)<=85 else "待验证" if kind=="难" else "可本地")
    if n=="100": offline="排版本地，打印需设备"
    out.append("|".join([n+(" ★" if n in first else ""),title.replace("⭐ ",""),state,method,offline,lib,{"78":"18+","02":"17+ / 26 结构","44":"17+ / 26 结构"}.get(n,"17+"),challenge,license,test,nextstep]))
assert all(len(line.split("|"))==11 for line in out[4:])
Path("Docs/DocumentMatrix.md").write_text("\n".join(out)+"\n")
