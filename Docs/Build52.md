# 第 52 版复核入口

开发版 0.3.32，沿用三标签页，保留原有非文档工具。第 51 版的测试数据只适用于原提交。以当前提交的 Actions 日志为准。

## 使用和限制

- 文件 → PDF 工具。页面与压缩、格式转换、识别与表格、标注与签署、核对与隐私分组。文件页搜索 DOCX 直达图文混排入口。
- 混排 Word 用系统渲染结果分离图像与可编辑文字。透明度、旋转、裁切与 Form 资源作用域由 Quartz 处理，图像按页面分辨率取样，最长边上限 2400 像素。无法可靠分离时保留整页图像。保存前可预览 Word。结构计数不能代替逐页核对。
- PDF 差异只比较文字。无文字页提示先做 OCR。超长差异退到整行对比。隐私体检只检查列出的文档属性和批注，不承诺去除正文、内嵌图像或附件中的个人信息。检查清理结果后再分享。
- 涂黑先核对关键词命中和框选位置。超限或漏项停止导出。标记页变为图片，务必逐页检查可见结果。页码与印章遇到批注、链接或表单时需要先提供已扁平化副本。

## 开发验证

所有仓库样本均为合成文件。禁止加入个人文件或日志。构建默认不合并、不发布 PR 产物。

1. Linux 运行 `swift test -j 3` 和 `bash scripts/check-word.sh`。打印检查需要 LibreOffice、Python 3、PyMuPDF、Pillow、python-docx 和中日韩字体。
2. macOS 运行 `bash scripts/test-workshop.sh` 后下载 workshop-results。对解压出的 screens/proof 运行 `python3 scripts/verify-workshop-output.py screens/proof` 及 `python3 scripts/check-rendered-word.py screens/proof printed`。检查 mixed.png 和 revised.png。确认金额修改前后无旧数字，裁切图片无隐藏像素，图标、曲线、圆完整。
3. iPhone 真机、LiveContainer 与独立安装版分别验证首次导入、取消后重选、同名替换、本机与云盘、横竖页、水印和分享重开。检查大字号、浅色和深色。Microsoft Word 和 WPS 的版式仍需独立验证。
