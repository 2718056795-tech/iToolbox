import XCTest
@testable import ToolboxCore

final class BarcodeReportTests: XCTestCase {
    private typealias Reading = BarcodeReport.Reading

    // Independently specified Code 128 B "A", including checksum and quiet zones.
    private var stripe: [UInt8] {
        var row = [UInt8](repeating: 255, count: 30)
        for (i, n) in "2112141113231311232331112".compactMap(\.wholeNumberValue).enumerated() {
            row += repeatElement(i.isMultiple(of: 2) ? 0 : 255, count: 3 * n)
        }
        return row + [UInt8](repeating: 255, count: 30)
    }

    func testRepeatedScanlinesKeepSeparatePhysicalLabelsAndReadingOrder() throws {
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let qr = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "A", data: nil))
        let row = stripe, white = [UInt8](repeating: 255, count: row.count)
        // Two labels side by side, then a third just one white row below.
        let pair: [UInt8] = row + row
        let blank: [UInt8] = white + white
        let single: [UInt8] = row + white
        var rows = Array(repeating: pair, count: 30)
        rows.append(blank)
        rows.append(contentsOf: Array(repeating: single, count: 30))
        let pixels = Array(rows.joined())
        func scans(_ x: Int, _ y: Int, _ count: Int) -> [Reading] {
            (0..<count).map { i in
                Reading(code: a, bounds: CGRect(x: x + 30, y: y + i * 2, width: row.count - 60, height: 1))
            }
        }
        let marker = Reading(code: qr, bounds: CGRect(x: 10, y: 20, width: 10, height: 10))
        let readings = scans(0, 0, 15) + scans(row.count, 0, 5) + [marker] + scans(0, 31, 15)
        var passes = 0
        let codes = try BarcodeReport.physicalCodes(readings, width: row.count * 2, height: rows.count,
                                                    pixels: { passes += 1; return pixels }, check: {})
        XCTAssertEqual(passes, 1)
        XCTAssertEqual(codes, [a, a, qr, a])
        let unknown = Array(repeating: Reading(code: a, bounds: .zero), count: 15)
        XCTAssertEqual(try BarcodeReport.physicalCodes(unknown, width: row.count * 2, height: rows.count,
                                                       pixels: { pixels }, check: {}), [a, a, a])
    }

    func testSpeckledBarsStillCollapseThinScanlinesWithoutJoiningTheNextLabel() throws {
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let row = stripe
        let blank = [UInt8](repeating: 255, count: row.count)
        var rows = Array(repeating: row, count: 24)
        // Break the first bar's center on some rows. A one-pixel probe stops
        // there, while the rest of the symbol is still the same label.
        for y in stride(from: 1, to: 24, by: 3) {
            rows[y][30] = 255
            rows[y][31] = 255
        }
        rows.append(blank)
        rows.append(contentsOf: Array(repeating: row, count: 24))
        let pixels = Array(rows.joined())
        func scans(_ top: Int) -> [Reading] {
            (0..<8).map { i in
                Reading(code: a, bounds: CGRect(x: 30, y: top + i * 3, width: row.count - 60, height: 1))
            }
        }
        let codes = try BarcodeReport.physicalCodes(scans(0) + scans(25), width: row.count, height: rows.count,
                                                    pixels: { pixels }, check: {})
        XCTAssertEqual(codes, [a, a])
    }

    func testOverlappingVisionHitsWithDifferentExtentsWithoutPixelConfirmation() throws {
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let bounds = [CGRect(x: 5, y: 10, width: 70, height: 20),
                      CGRect(x: 7, y: 11, width: 65, height: 2),
                      CGRect(x: 7, y: 44, width: 65, height: 2)]
        let readings = bounds.map { Reading(code: a, bounds: $0) }
        XCTAssertEqual(try BarcodeReport.physicalCodes(readings, width: 100, height: 60,
                                                       pixels: { Array(repeating: 255, count: 6000) }, check: {}), [a, a])
    }

    func testOnePixelObservationsAcrossPaddedCode128Canvas() throws {
        // A renderer may pad both ends of the bars. Detections over its
        // quiet rows must not be counted again. Ink on a neighbour still
        // interrupts the padding even if it does not decode.
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let row = stripe
        let white = [UInt8](repeating: 255, count: row.count)
        let padding = Array(repeating: white, count: 8)
        let bars = Array(repeating: row, count: 40)
        let label = padding + bars + padding
        let step = 56.0 / 15.0
        let first: [Double] = (0..<15).map { (Double($0) + 0.5) * step }
        let second: [Double] = [61, 73, 84, 95, 106]
        func count(_ rows: [[UInt8]], _ centers: [Double], vertical: Bool = false) throws -> Int {
            let bounds = centers.map { y in
                vertical ? CGRect(x: y - 0.5, y: 0, width: 1, height: Double(row.count)) :
                    CGRect(x: 0, y: y - 0.5, width: Double(row.count), height: 1)
            }
            var pixels = Array(rows.joined())
            if vertical { pixels = row.indices.flatMap { x in rows.map { $0[x] } } }
            let readings = bounds.map { Reading(code: a, bounds: $0) }
            return try BarcodeReport.physicalCodes(readings, width: vertical ? rows.count : row.count,
                                                    height: vertical ? row.count : rows.count,
                                                    pixels: { pixels }, check: {}).count
        }
        XCTAssertEqual(try count(label, first), 1)
        XCTAssertEqual(try count(label + label, first + second), 2)
        XCTAssertEqual(try count(label + label, first + second, vertical: true), 2)
        let other = Array(repeating: [UInt8](repeating: 0, count: row.count), count: 5)
        let partial = padding + bars + [white] + other
        XCTAssertEqual(try count(partial, [16, 25, 34, 51]), 2)
        // Close labels separated by only one blank row are independent.
        XCTAssertEqual(try count(bars + [white] + bars, [1, 19, 38, 42, 77]), 2)
        XCTAssertEqual(try count(label + Array(repeating: white, count: 40), [1, 38, 88]), 2)
    }

    func testVerticalScanlinesAndUnverifiedSecondLocation() throws {
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let row = stripe
        let pixels = row.flatMap { [UInt8](repeating: $0, count: 30) + [UInt8](repeating: 255, count: 40) }
        let readings = [1, 8, 15, 22, 26, 55].map { x in
            Reading(code: a, bounds: CGRect(x: x, y: 30, width: 1, height: row.count - 60))
        }
        // Only the first location is confirmed by the independent decoder.
        // A Vision hit at a different location cannot silently disappear.
        XCTAssertEqual(try BarcodeReport.physicalCodes(readings, width: 70, height: row.count,
                                                       pixels: { pixels }, check: {}), [a, a])
        let light = pixels.map { $0 == 0 ? UInt8(155) : UInt8(235) }
        XCTAssertEqual(try BarcodeReport.physicalCodes(readings, width: 70, height: row.count,
                                                       pixels: { light }, check: {}), [a, a])
    }

    func testLocationChecksAreBoundedAndCancellableBeforeDeduplication() throws {
        let a = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "A", data: nil))
        let first = Reading(code: a, bounds: CGRect(x: 10, y: 10, width: 80, height: 30))
        let second = Reading(code: a, bounds: first.bounds.offsetBy(dx: 2, dy: 1))
        let third = Reading(code: a, bounds: first.bounds.offsetBy(dx: 0, dy: 32))
        let blank = [UInt8](repeating: 255, count: 100 * 100)
        XCTAssertEqual(try BarcodeReport.physicalCodes([first, second, third], width: 100, height: 100,
                                                       pixels: { blank }, check: {}), [a, a])
        var checks = 0
        XCTAssertThrowsError(try BarcodeReport.physicalCodes([first, second], width: 100, height: 100,
                                                             pixels: { blank }, check: {
            checks += 1
            if checks == 5 { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        let large = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: String(repeating: "1",
                                                   count: BarcodeReport.maxBytes / 2 + 1), data: nil))
        for batch in [Array(repeating: first, count: BarcodeReport.maxCodes + 1),
                      Array(repeating: Reading(code: large, bounds: first.bounds), count: 2)] {
            XCTAssertThrowsError(try BarcodeReport.physicalCodes(batch, width: 100, height: 100,
                                                                 pixels: { XCTFail(); return blank }, check: {})) {
                XCTAssertTrue($0 is BarcodeReport.Limit)
            }
        }
    }

    func testOrderEmptySheetsAndRepeatedValuesSurviveUTF8RoundTrip() throws {
        let qr = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "中文\n00017.25", data: nil))
        let line = try XCTUnwrap(BarcodeReport.Code(format: "EAN-8", text: "01234565", data: nil))
        var report = BarcodeReport()
        try report.append(source: "A.pdf", page: 2, codes: [qr, line, qr])
        try report.append(source: "A.pdf", page: 3, codes: [])
        try report.append(source: "B.jpg", page: nil, codes: [line], unreadable: 1)
        let expected = """
        [1] A.pdf · 2
        QR · JSON
        "中文\\n00017.25"
        EAN-8
        01234565
        QR · JSON
        "中文\\n00017.25"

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

    func testMultilinePayloadCannotInjectCodesOrSheetHeadings() throws {
        func report(_ values: [String]) throws -> String {
            var result = BarcodeReport()
            let codes = try values.map { try XCTUnwrap(BarcodeReport.Code(format: "QR", text: $0, data: nil)) }
            try result.append(source: "labels.pdf", page: 1, codes: codes)
            return result.text(empty: "none", unreadable: "error")
        }
        let pair = try report(["one", "two"])
        XCTAssertEqual(pair, "[1] labels.pdf · 1\nQR\none\nQR\ntwo\n")
        XCTAssertNotEqual(try report(["one\nQR\ntwo"]), pair)
        for value in ["one\nQR\ntwo", "line\r\n\r\n[2] fake\nQR", "\r\u{85}\u{2028}\u{2029}\"\\中文"] {
            let lines = try report([value]).split(whereSeparator: \.isNewline)
            XCTAssertEqual(lines.count, 3)
            XCTAssertEqual(lines[1], "QR · JSON")
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(lines[2].utf8)), value)
        }
    }

    func testNumericIdentifiersStayVerbatimAndCanBeSpokenDigitByDigit() throws {
        var report = BarcodeReport()
        let labels = ["0", "000000", "01234565", "000123456789012345678901234567890"]
        let codes = try labels.map { try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: $0, data: nil)) }
        try report.append(source: "labels", page: nil, codes: codes)
        XCTAssertEqual(codes.map(\.payload), labels)
        XCTAssertTrue(codes.allSatisfy(\.isDigitsOnly))
        let saved = report.text(empty: "none", unreadable: "error")
        XCTAssertEqual(saved, "[1] labels\n" + labels.map { "Code 128\n\($0)\n" }.joined())
        for text in [" 00012 ", "AB001", "https://example.invalid/001", "12.0"] {
            let code = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: text, data: nil))
            XCTAssertFalse(code.isDigitsOnly)
            XCTAssertEqual(code.payload, text)
        }
    }

    func testBinaryPayloadIsLabeledAndReversible() throws {
        let bytes = Data([0, 255, 129, 0, 46])
        let code = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: nil, data: bytes))
        XCTAssertEqual(code.label, "QR · Base64")
        XCTAssertEqual(Data(base64Encoded: code.payload), bytes)
        let nul = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: "a\u{0}b", data: nil))
        XCTAssertTrue(nul.binary)
        XCTAssertEqual(Data(base64Encoded: nul.payload), Data([97, 0, 98]))
        XCTAssertEqual(BarcodeReport.Code(format: "QR", text: "a\u{0}b", data: Data()), nul)
        XCTAssertEqual(BarcodeReport.Code(format: "QR", text: "a\u{0}b", data: bytes), code)
        let digits = try XCTUnwrap(Data(base64Encoded: "0000"))
        let binary = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: nil, data: digits))
        XCTAssertFalse(binary.isDigitsOnly)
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
