import Foundation
import XCTest
@testable import ToolboxCore

final class PDFRedactionTests: XCTestCase {
    func testPDFKitSearchUsesOnlySpellingsPresentAndStopsOnVariantOverflow() throws {
        var input = SearchIdeographs.Spellings(["第52页", "⾦额", "ABC", "车牌"], budget: 3)
        XCTAssertTrue(try input.collect(in: "🧾 第52⻚ 第52页 金额 第 52 页 abc ⻋牌"))
        XCTAssertTrue(try input.collect(in: "第52⻚ 第52页"))
        XCTAssertEqual(input.variants, [["第52页", "第52⻚"], ["⾦额", "金额"], ["ABC"], ["车牌", "⻋牌"]])
        var limited = SearchIdeographs.Spellings(["日期"], budget: 0)
        XCTAssertTrue(try limited.collect(in: "时间 日期"))
        XCTAssertFalse(try limited.collect(in: "⽇期"))
        XCTAssertEqual(limited.variants, [["日期"]])
    }

    func testPostflightRecognizesRadicalsInCJKWordsWithoutReplacingOtherSymbols() {
        let check = PDFRedaction.KeywordCheck(["签署日期", "金额17.25", "第52页", "车牌", "号①"])
        for text in ["签署⽇期", "⾦ 额17.25", "第 52 ⻚", "⻋牌"] {
            XCTAssertFalse(check.permits(text, allowEmpty: true), text)
        }
        for text in ["金额1725", "第53页", "号1", "车辆"] {
            XCTAssertTrue(check.permits(text, allowEmpty: false), text)
        }
    }

    func testRetainedPageMustPassAnIndependentKeywordRead() {
        let check = PDFRedaction.KeywordCheck(["Confidential", "账户 123.45"])
        XCTAssertFalse(check.permits("header\nCONFI\u{200B}DEN TIAL", allowEmpty: false))
        XCTAssertFalse(check.permits("其他 账户１２３.４５", allowEmpty: true))
        XCTAssertFalse(check.permits("  \n\u{200B} ", allowEmpty: false))
        XCTAssertTrue(check.permits("", allowEmpty: true))
        XCTAssertTrue(check.permits("账户 12345", allowEmpty: false))
        XCTAssertTrue(PDFRedaction.KeywordCheck([]).permits("", allowEmpty: false))
    }

    func testPhrasesRejectEntireRequestOnOverflow() throws {
        let keys = (1...20).map { String(format: "KEY-%02d", $0) }.joined(separator: "\n")
        let phrases = try PDFRedaction.phrases(in: "  KEY-01 \n\n" + keys)
        XCTAssertEqual(phrases.first, "KEY-01")
        XCTAssertEqual(phrases.last, "KEY-20")
        XCTAssertEqual(phrases.count, PDFRedaction.phrasesLimit)
        XCTAssertThrowsError(try PDFRedaction.phrases(in: keys + "\nKEY-21")) {
            XCTAssertEqual($0 as? PDFRedaction.InputError, .tooMany)
        }
        let long = String(repeating: "账", count: 80)
        XCTAssertEqual(try PDFRedaction.phrases(in: long), [long])
        XCTAssertThrowsError(try PDFRedaction.phrases(in: "备注\n\n" + long + "号")) {
            XCTAssertEqual($0 as? PDFRedaction.InputError, .tooLong(line: 3))
        }
    }

    func testSelectionOnOffsetCropAtEveryRotation() throws {
        let crop = CGRect(x: 15, y: -20, width: 600, height: 800)
        let box = CGRect(x: 75, y: 640, width: 90, height: 12)
        let expected = [
            CGRect(x: 60, y: 128, width: 90, height: 12),
            CGRect(x: 660, y: 60, width: 12, height: 90),
            CGRect(x: 450, y: 660, width: 90, height: 12),
            CGRect(x: 128, y: 450, width: 12, height: 90),
        ]
        for angle in [-90, 0, 90, 180, 270, 360] {
            let layout = try XCTUnwrap(PDFRedaction.Layout(media: crop, crop: crop, rotation: angle))
            let display = expected[(angle / 90 + 4) % 4]
            XCTAssertEqual(layout.displayBox(box), display)
            let pixels = try XCTUnwrap(layout.mark(box))
            XCTAssertTrue(pixels.contains(CGRect(x: 3 * display.minX, y: 3 * display.minY,
                                                 width: 3 * display.width, height: 3 * display.height)))
            XCTAssertNil(layout.mark(.null))
            XCTAssertNil(layout.mark(CGRect(x: 0, y: 0, width: 5, height: 8)))
        }
        XCTAssertNil(PDFRedaction.Layout(media: crop, crop: crop, rotation: 45))
    }

    func testManualBoxCannotBeClippedOrInvalid() {
        let page = CGSize(width: 600, height: 800)
        XCTAssertNil(PDFRedaction.manualBox(x: 0.8, y: 0, width: 0.21, height: 0.3, page: page))
        XCTAssertNil(PDFRedaction.manualBox(x: 0, y: -0.1, width: 0.1, height: 0.2, page: page))
        XCTAssertNil(PDFRedaction.manualBox(x: .nan, y: 0, width: 0.1, height: 0.2, page: page))
        XCTAssertNotNil(PDFRedaction.manualBox(x: 0.8, y: 0.8, width: 0.2, height: 0.2, page: page))
    }

    func testReopenedPixelsRejectPartialMasksWrongPositionAndLostContent() {
        let marks = [CGRect(x: 1, y: 0, width: 2, height: 1), CGRect(x: 2, y: 0, width: 2, height: 1)]
        var source = [UInt8](repeating: 255, count: 32)
        source[20] = 0
        source.withUnsafeBytes { pixels in
            XCTAssertFalse(PDFRedaction.hasVisibleDetail(pixels, width: 4, height: 2, box: marks[0]))
            XCTAssertTrue(PDFRedaction.hasVisibleDetail(pixels, width: 4, height: 2, box: marks[0].offsetBy(dx: 0, dy: 1)))
        }
        func check(_ candidate: [UInt8]) -> Bool {
            source.withUnsafeBytes { original in
                candidate.withUnsafeBytes { output in
                    PDFRedaction.verifiedPixels(before: original, after: output, width: 4, height: 2, marks: marks)
                }
            }
        }
        var result = source
        for i in 4..<16 { result[i] = 0 }
        XCTAssertTrue(check(result))
        XCTAssertFalse(check(source))
        XCTAssertFalse(check(Array(repeating: 0, count: 32)))
        XCTAssertFalse(check(Array(result[16...] + result[..<16])))
        result[20] = 255
        XCTAssertFalse(check(result))
        result[20] = 0
        result[8] = 255
        XCTAssertFalse(check(result))
    }

    func testPaddingMergeAndCoverageStayInsideThePage() throws {
        let page = CGSize(width: 200, height: 300)
        let bounds = CGRect(origin: .zero, size: page)
        let first = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 10, y: 20, width: 40, height: 12), in: bounds))
        let second = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 48, y: 20, width: 20, height: 12), in: bounds))
        let merged = PDFRedaction.merged([first, second])
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(PDFRedaction.covers(CGRect(x: 12, y: 22, width: 10, height: 8), marks: merged))
        XCTAssertFalse(PDFRedaction.covers(CGRect(x: 160, y: 240, width: 10, height: 8), marks: merged))
        let edge = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 0, y: 0, width: 8, height: 8), in: bounds))
        XCTAssertEqual(edge.minX, 0)
        XCTAssertEqual(edge.minY, 0)
        let manual = try XCTUnwrap(PDFRedaction.manualBox(x: 0.1, y: 0.2, width: 0.5, height: 0.1, page: page))
        XCTAssertEqual(manual.minX, 20, accuracy: 0.01)
        XCTAssertEqual(manual.width, 100, accuracy: 0.01)
        XCTAssertNil(PDFRedaction.manualBox(x: 0, y: 0, width: 0.01, height: 0.2, page: page))
    }
}
