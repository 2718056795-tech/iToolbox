import XCTest
@testable import ToolboxCore

final class PDFSearchTests: XCTestCase {
    func testScanNeedsAllRecognizedLinesIncludingRepeatedLines() throws {
        let probe = try XCTUnwrap(PDFSearch.Probe(recognized: [
            "OCEAN GARDEN", "海岸 记录", "重复", "重复", "office END."
        ]))
        XCTAssertEqual(probe.terms, ["OCEAN", "END"])
        XCTAssertTrue(probe.containsLines(in: "OCEAN\nGARDEN  重复\n海岸记录 重复 of\u{FB01}ce END."))
        XCTAssertFalse(probe.containsLines(in: nil))
        XCTAssertFalse(probe.containsLines(in: "OCEAN 海岸记录 重复 重复 office END."))
        XCTAssertFalse(probe.containsLines(in: "OCEAN GARDEN 重复 重复 office END."))
        XCTAssertFalse(probe.containsLines(in: "OCEAN GARDEN 海岸记录 重复 office END."))
        XCTAssertFalse(probe.containsLines(in: "OCEAN GARDEN 海岸记录 重复 重复 office"))
    }

    func testScanChecksBoundedSearchTermsAtBothEndsOfThePage() throws {
        XCTAssertNil(PDFSearch.Probe(recognized: []))
        XCTAssertNil(PDFSearch.Probe(recognized: ["  ", "…"]))
        XCTAssertNil(PDFSearch.Probe(source: "    "))
        XCTAssertEqual(PDFSearch.Probe(source: "OCEAN GARDEN")?.terms, ["OCEAN"])
        XCTAssertEqual(PDFSearch.Probe(recognized: ["OCEAN GARDEN"])?.terms, ["OCEAN", "GARDEN"])
        XCTAssertEqual(PDFSearch.Probe(recognized: ["水面", "水面"])?.terms, ["水面"])
        let long = "开始" + String(repeating: "字", count: 24) + "终点"
        XCTAssertEqual(PDFSearch.Probe(recognized: ["《" + long + "》。", "…"])?.terms,
                       [String(long.prefix(16)), String(long.suffix(16))])
    }

    func testSearchTermsIgnoreNoiseAndKeepShortMultilingualText() {
        XCTAssertNil(PDFSearch.sample(nil))
        XCTAssertNil(PDFSearch.sample(" \n\t… — � "))
        XCTAssertEqual(PDFSearch.sample(" \n 〈本机识别〉更多"), "本机识别")
        XCTAssertEqual(PDFSearch.sample("2026-01-12"), "2026")
        XCTAssertEqual(PDFSearch.sample("I am here"), "I")
        XCTAssertEqual(PDFSearch.sample(String(repeating: "a", count: 40)), String(repeating: "a", count: 16))
    }

    func testVisionBoxMatchesUniformRasterScaleAndRotation() throws {
        let crop = CGRect(x: 40, y: 70, width: 100, height: 150)
        let bounds = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        for degrees in [0, 90, 180, 270] {
            let layout = try XCTUnwrap(PDFRaster.recognition.layout(
                mediaBox: crop, cropBox: crop, sourceRotation: 90, rotation: degrees - 90))
            let box = try XCTUnwrap(PDFSearch.lineBox(bounds, crop: crop, raster: layout.target, degrees: degrees))
            let expected = degrees % 180 == 0
                ? CGRect(x: -25, y: 0, width: 50, height: 37.5)
                : CGRect(x: -37.5, y: 0, width: 75, height: 25)
            XCTAssertEqual(box, expected)
        }
        let outside = CGRect(x: 1.5, y: 0.2, width: 0.5, height: 0.5)
        XCTAssertNil(PDFSearch.lineBox(outside, crop: crop, raster: crop, degrees: 0))
        XCTAssertNil(PDFSearch.lineBox(bounds, crop: crop, raster: .zero, degrees: 0))
    }
}
