import XCTest
@testable import ToolboxCore

final class BarcodeReportTests: XCTestCase {
    func testOrderEmptySheetsAndRepeatedValuesSurviveUTF8RoundTrip() throws {
        let qr = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "中文\n00017.25", data: nil))
        let line = try XCTUnwrap(BarcodeReport.Code(format: "EAN-8", text: "01234565", data: nil))
        var report = BarcodeReport()
        try report.append(source: "A.pdf", page: 2, codes: [qr, line, qr])
        try report.append(source: "A.pdf", page: 3, codes: [])
        try report.append(source: "B.jpg", page: nil, codes: [line], unreadable: 1)
        let expected = """
        [1] A.pdf · 2
        QR
        中文
        00017.25
        EAN-8
        01234565
        QR
        中文
        00017.25

        [2] A.pdf · 3
        none

        [3] B.jpg
        EAN-8
        01234565
        failed × 1

        """
        XCTAssertEqual(report.count, 4)
        XCTAssertEqual(report.text(empty: "none", unreadable: "failed"), expected)
    }

    func testBinaryPayloadIsLabeledAndReversible() throws {
        let bytes = Data([0, 255, 129, 0, 46])
        let code = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: nil, data: bytes))
        XCTAssertEqual(code.label, "QR · Base64")
        XCTAssertEqual(Data(base64Encoded: code.payload), bytes)
        let nul = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "a\u{0}b", data: nil))
        XCTAssertTrue(nul.binary)
        XCTAssertEqual(Data(base64Encoded: nul.payload), Data([97, 0, 98]))
        XCTAssertNil(BarcodeReport.Code(format: "QR", text: nil, data: Data()))
        XCTAssertNil(BarcodeReport.Code(format: "QR", text: "", data: nil))
    }

    func testOversizedBatchRejectedBeforePublishingPartialSheet() throws {
        var report = BarcodeReport()
        let code = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "ok", data: nil))
        try report.append(source: "first", page: nil, codes: [code])
        let tooMany = Array(repeating: code, count: BarcodeReport.maxCodes)
        XCTAssertThrowsError(try report.append(source: "second", page: nil, codes: tooMany))
        let large = try XCTUnwrap(BarcodeReport.Code(
            format: "QR", text: String(repeating: "a", count: BarcodeReport.maxBytes), data: nil))
        XCTAssertThrowsError(try report.append(source: "second", page: nil, codes: [large]))
        XCTAssertEqual(report.count, 1)
        XCTAssertEqual(report.sheets.count, 1)
        for i in 2...BarcodeReport.maxSheets {
            try report.append(source: "a.pdf", page: i, codes: [])
        }
        XCTAssertThrowsError(try report.append(source: "other", page: nil, codes: []))
        XCTAssertEqual(report.sheets.count, BarcodeReport.maxSheets)
    }
}
