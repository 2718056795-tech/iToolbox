#if canImport(iToolbox) && os(iOS)
import XCTest

@testable import iToolbox

final class PDFToolSearchTests: XCTestCase {
    @MainActor
    private func results(_ text: String) -> [Tool] {
        Tool.fileRows(matching: text).flatMap(\.tools)
    }

    @MainActor
    func testWordSearchLaunchesEditorWithoutOpeningWorkspace() throws {
        for query in ["DOCX", "  dOcX\n", "PDF 转 DOCX", "PDF to DOCX", "PDF转Word", "图文混排", "质量体检"] {
            let hits = results(query)
            XCTAssertEqual(hits, [.pdfWord], query)
            let result = try XCTUnwrap(hits.first)
            let launch = try XCTUnwrap(result.request)
            XCTAssertEqual(launch.tool, .word)
            XCTAssertEqual(result.info.name, launch.tool.name)
            XCTAssertTrue(launch.files.isEmpty)
            XCTAssertFalse(launch.scan)
            XCTAssertNil(launch.recipe)
        }
        for key in ["PPTX", "PDF转PPT", "PDF→PowerPoint", "幻灯片", "演示文稿"] {
            XCTAssertEqual(results(key), [.pdfSlides], key)
            XCTAssertEqual(results(key).first?.request?.tool, .slides)
        }
        XCTAssertEqual(results("表格转 Word"), [.table])
        XCTAssertEqual(results("PDF 转 Excel"), [.table])
        XCTAssertEqual(results("CSV"), [.table])
        XCTAssertEqual(results("PDF 转 CSV"), [.table])
        XCTAssertEqual(results("PDF 转 XLSX"), [.table])
    }

    @MainActor
    func testBarcodeReportAliasesKeepPlainSpreadsheetQueriesUnambiguous() {
        let reports = ["扫码清单", "条形码转 Excel", "Barcode → Excel", "Barcode2XLSX",
                       "QR→Excel", "QR to Excel", "QR Code → .XLSX", "二维码→.Excel"]
        for term in reports + ["Excel", "XLSX"] {
            let expected: [Tool] = reports.contains(term) ? [.readCodes] : [.table]
            XCTAssertEqual(results(term), expected, term)
            XCTAssertEqual(Tool.toolRows(matching: term).flatMap(\.tools), expected, term)
        }
    }

    @MainActor
    func testSearchUsesTheSameChildrenAsTheWorkspaceGroups() {
        let groups = Tool.pdfGroups
        XCTAssertEqual(groups.map(\.title), ["页面与压缩", "格式转换", "识别与表格", "排版与打印", "标注与签署", "核对与隐私"])
        XCTAssertEqual(groups.map(\.tools), [
            [.pdfPages, .pdfSplit, .pdfCrop, .pdfCompress],
            [.pdfWord, .pdfSlides, .pdfImages, .pdfText, .imagesPDF],
            [.pdfSearchable, .table, .readCodes],
            [.pdfBlank, .pdfTitle, .pdfNUp, .pdfPaper, .pdfMono, .pdfParity],
            [.pdfNumber, .pdfStamp, .pdfWatermark, .pdfSign, .pdfInk],
            [.pdfDiff, .pdfPrivacy, .pdfRedact]
        ])
        let children = groups.flatMap(\.tools)
        XCTAssertEqual(children.count, Set(children).count)
        for group in groups {
            XCTAssertEqual(results(group.title), group.tools)
        }
        for child in children {
            XCTAssertTrue(results(child.info.name).contains(child), child.info.name)
            XCTAssertEqual(Tool.favorites(child.rawValue), [child])
        }
    }

    @MainActor
    func testCompressionListTitlesKeepSearchAliasesAndRoutes() {
        let pdf = Tool.pdfCompress
        let media = Tool.compression
        XCTAssertEqual(pdf.info.name, tr("PDF 指定大小压缩", "Compress PDF"))
        XCTAssertEqual(media.info.name, "图片与视频压缩")
        XCTAssertEqual(pdf.info.listIdentifier, "tool-" + DocumentTool.compress.name)
        XCTAssertEqual(media.info.listIdentifier, "tool-按大小压缩")
        XCTAssertEqual(pdf.request?.tool, .compress)
        XCTAssertNil(media.request)
        XCTAssertEqual(Tool.toolRows.first { $0.title == "媒体与下载" }?.tools, [.download, .compression, .conversion])

        for (tool, queries) in [
            (pdf, ["PDF 指定大小压缩", "指定大小压缩", "压缩 PDF", "PDF 压缩", "Compress PDF"]),
            (media, ["图片与视频压缩", "按大小压缩", "图片压缩", "视频压缩"])
        ] {
            for query in queries {
                XCTAssertEqual(results(query), [tool], query)
                XCTAssertEqual(Tool.toolRows(matching: query).flatMap(\.tools), [tool], query)
            }
        }
    }

    @MainActor
    func testSearchAndFavoritesUseTheSameEditor() {
        let editors: [(Tool, DocumentTool)] = [
            (.pdfSplit, .split), (.pdfCrop, .crop), (.pdfCompress, .compress), (.pdfWord, .word),
            (.pdfSlides, .slides), (.pdfText, .extractText), (.pdfSearchable, .searchable), (.pdfWatermark, .watermark),
            (.pdfSign, .sign), (.pdfInk, .ink), (.pdfRedact, .redact),
            (.pdfBlank, .insertBlank), (.pdfTitle, .runningTitle), (.pdfNUp, .nUp), (.pdfPaper, .uniformPaper),
            (.pdfMono, .monochrome), (.pdfParity, .oddEven), (.readCodes, .barcodes)
        ]
        for (tool, editor) in editors {
            XCTAssertEqual(results(editor.name).first?.request?.tool, editor)
            XCTAssertEqual(Tool.favorites(tool.rawValue).first?.request?.tool, editor)
        }
        XCTAssertEqual(Tool.favorites("word,pdfWord,pdfWord,pdfStamp,notes"), [.pdf, .pdfWord, .pdfStamp, .notes])
        XCTAssertTrue(Tool.scan.request?.scan == true)
        XCTAssertEqual(Tool.cards.request?.tool, .cards)
    }

    @MainActor
    func testSpecificQueriesKeepTheirDestinationAndBroadQueriesKeepAllHits() {
        let cases: [(String, Tool)] = [
            ("合并 PDF", .pdfPages), ("页面排序", .pdfPages), ("旋转", .pdfPages), ("提取页", .pdfPages),
            ("逐页拆分", .pdfSplit), ("裁剪", .pdfCrop), ("压缩 PDF", .pdfCompress),
            ("PDF 转 JPEG", .pdfImages), ("PDF 转长图", .pdfImages), ("图片转 PDF", .imagesPDF),
            ("TXT", .pdfText), ("可搜索 PDF", .pdfSearchable), ("page number", .pdfNumber),
            ("签章", .pdfStamp), ("watermark", .pdfWatermark), ("手写签名", .pdfSign),
            ("提取签名", .pdfInk), ("合同对比", .pdfDiff), ("metadata", .pdfPrivacy), ("脱敏", .pdfRedact),
            ("插页", .pdfBlank), ("页眉页脚", .pdfTitle), ("两页合一", .pdfNUp), ("打印预览", .pdfPaper), ("Print Preview", .pdfPaper),
            ("奇数页", .pdfParity), ("灰度", .pdfMono), ("二维码", .readCodes), ("条形码", .readCodes),
            ("全文搜索", .copySearch), ("重复文件", .copyDuplicates), ("文件收藏", .copyFavorites),
            ("文件标签", .copyTags), ("最近打开", .copyRecent), ("文件重命名", .copyRename),
            ("解压缩", .copyUnzip), ("7z", .copyUnzip), ("RAR", .copyUnzip), ("TAR", .copyUnzip),
            ("PDF", .pdf), ("快捷指令", .flows)
        ]
        for (text, tool) in cases {
            XCTAssertEqual(results(text), [tool], text)
        }
        XCTAssertEqual(results("ZIP"), [.copyUnzip, .copyZip])
        XCTAssertEqual(results("解压专家"), [.copyUnzip, .copyZip])
        for item in Tool.copyTools {
            XCTAssertEqual(Tool.favorites(item.rawValue), [item])
            XCTAssertTrue(item.canPin)
            XCTAssertEqual(results(item.info.name), [item])
        }
        XCTAssertEqual(results("体检"), [.pdfWord, .pdfPrivacy])
        XCTAssertEqual(results("PDF 转"), [.pdfWord, .pdfSlides, .pdfImages, .pdfText, .table])
        XCTAssertEqual(results("PDF 工具"), [.pdf])
        XCTAssertEqual(results(" \n "), Tool.files)
        XCTAssertEqual(results("文档处理"), [.pdf, .notes, .table])
        XCTAssertEqual(results("文档识字"), [.notes])
        XCTAssertEqual(results("图片识字"), [.imageText])
        XCTAssertTrue(results("no such tool").isEmpty)

        func toolResults(_ text: String) -> [Tool] {
            Tool.toolRows(matching: text).flatMap(\.tools)
        }
        XCTAssertEqual(toolResults(" \n "), Tool.utilities)
        XCTAssertEqual(toolResults("链接下载"), [.download])
        XCTAssertEqual(toolResults("抠图"), [.conversion])
        XCTAssertEqual(toolResults("STEP"), [.cad])
        XCTAssertEqual(toolResults("Zemax"), [.optics])
        XCTAssertEqual(toolResults("PDF 转 Word"), [.pdfWord])
        for item in Tool.utilities {
            XCTAssertTrue(item.canPin, item.rawValue)
            XCTAssertEqual(Tool.favorites(item.rawValue), [item])
        }
    }
}
#endif
