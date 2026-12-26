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

track("01","部分","PDFKit / Vision + WordDocument","正文、整页图与可编辑表格分别导出，复杂原版式不保真","Swift 读回、LibreOffice 文字、表格及横竖版面检查","图文融合、段落及多栏阅读顺序")
track("43","部分","多图合成 + 本机逐页 OCR + WordDocument","工作流导出正文，不复刻原版式","模拟器用例见专项记录","弱光拍摄及段落还原")
track("02 44","扩展","Vision + TableReader + ExcelWorkbook / WordDocument","原图校正、低置信提示、跨度与同表头拼接、30 页上限","XLSX / CSV 复读及 DOCX 单元格复读","真实票据与混合语言验证")
track("04","扩展","PDFRaster 及 JPG 转码","旋转、裁框和透明底","模拟器重开 JPG、PNG","补 JPG 画质与跨应用验证")
track("05 24","已有","PDFPageText + Vision","无文字页、混排和分栏","PDFProcessorTests","阅读顺序与低清扫描件")
track("06","已有基础","DocumentMarkdown","单栏文本优先","核心测试","复杂版面与跨页表格")
track("10","扩展","ImageIO + Core Graphics + 拖排","白底、横向、随图尺寸和大图下采样","含界面测试","真机内存与打印尺寸")
track("14","新增","逐页渲染拼接 PNG","上限 2400 万像素","模拟器重开 PNG","分段长图")
track("15","已有","PDFSearch + CoreText + Vision","保留已有文字、重开校验","PDFSearchTests","多栏、低清和倾斜原件")
track("16 17 19 21","已有","PDFBook + PDFProcessor","500 页、重排与旋转","PDFBookTests、PDFProcessorTests","大文档峰值")
track("18","扩展","PDFKit 优化 + JPEG 多档重采样","电子文档保文字优先，目标可能无法达到","保留文字、文件字节、未达标测试","混合文档选择性重采样")
track("22","新增","PDFPage CropBox","等距或分边调整，不可用于涂销","旋转坐标单测、模拟器重开","可拖拽边框")
track("27 70","新增","Core Graphics 旋转重复文字","标记不等于脱敏，含批注 PDF 暂拒绝","模拟器文件校验、待打印","旋转和多页叠印")
track("34","新增","DocumentStep 多输入顺序执行","失败整批停止，保留输入","模拟器验收、真机大批待测","按文件重试和耗时估算")
track("36 37","新增","VisionKit 文稿相机","需设备支持和宿主相机权限","待真机","反光和弱光纸张")
track("38 40","新增","Core Image 增强、阈值和背景归一","过浅笔迹可能丢失","模拟器逐滤镜校验，待真机","对照纸张亮度与细笔画")
track("41","新增","双面证件 A4 排版","要求先裁边，默认 85.60 × 53.98 mm","模拟器核对页宽，待打印","100% 打印尺量")
track("45","已有","Vision + 笔记编辑","长图小字与中英混排","原批量识字测试","分块与去重")
track("66","新增","PencilKit 手写，指定页位置","视觉签名，无证书签署","模拟器叠印，手写待真机","直接拖动与多页复用")
track("67","新增","Core Image 背景归一和遮罩","只用于获授权签名","模拟器透明通道核对","真机模糊笔迹")
track("68","新增","Core Image 透明 PNG 与文件保护","需用户主动保存和选用","待真机","低对比笔迹与删除确认")
track("76 79 80 83","已有部分","NoteDigest、NoteMindMap 与本机摘要","系统能力和设备条件不同","原笔记相关测试","按设备验证系统摘要")
track("82","已有","WhisperEngine、SpeechPCM、WhisperStore","本机导入模型后运行","原转写和模型测试","权重授权与真机温升","whisper.cpp")
track("86","扩展","保存副本时按前缀和编号命名","原件和原扩展名保持不变","模拟器批量命名和原件校验","自定义起始编号")
track("89","新增 ZIP","ZIPFoundation 顺序压缩和展开","仅 ZIP，平铺，拒绝链接与空文件，512 MiB、1000 条","模拟器往返，Linux 取消与重名","大归档检查与错误提示","ZIPFoundation")
track("91","已有","原无线 U 盘服务","仅用户启动后在局域网传输","原回环测试","真机局域网权限")
track("94","新增部分","DocumentRecord + 受保护批次目录","仅记录主动保存的本地副本","模拟器保存、列出、删除","跨工具最近打开与撤销删除")
track("95","新增基础","Recipe + DocumentStep","末步交互核对与手动分享，签名需单独确认","模拟器运行模板与无效顺序测试","更多参数、分支、重试")
track("96","扩展","ShareLink + 独立版 Receive 扩展","扩展需 App Group，兼容版只向外分享","包结构检查，签名待测","独立签名真机接收")
assert first <= set(status)

out=["# iToolbox 100 项功能矩阵","","按 [原文件](offline100.md) 编号。★ 为本次指定的 30 项。离线与系统列是技术目标，真机验收另计。库列列出当前实现或评估候选，未发布项均需复审。状态依据第 47 版代码，验证范围见[测试报告](WorkshopTests.md)。SDK 表示 Apple 系统条款。","","编号|功能|状态|方式|离线|库|iOS|难点|商用许可|测试|下一步","---|---|---|---|---|---|---|---|---|---|---"]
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
    out.append("|".join([n+(" ★" if n in first else ""),title.replace("⭐ ",""),state,method,offline,lib,{"78":"18+","02":"17+ / 26 结构","44":"17+ / 26 结构"}.get(n,"17+"),challenge,license,test,nextstep]))
Path("Docs/DocumentMatrix.md").write_text("\n".join(out)+"\n")
