import Foundation
import XCTest
@testable import ToolboxCore

final class PDFPrintPolicyTests: XCTestCase {
    /// Only metadata and object offsets. No encrypted input or user document.
    private func pdf(_ fields: String, inline: Bool = false, extra: String = "",
                     wrongOffset: Bool = false, wrongGeneration: Bool = false) -> Data {
        var text = "%PDF-1.7\n"
        let root = text.utf8.count
        text += "1 0 obj << /Type/Catalog /P -4 >> endobj\n"
        let policy = text.utf8.count
        let dict = "<< /Filter/Standard /R 4 /CF<</Nested<</P -4>>>> /U<2F50202D34> \(fields) >>"
        text += "2 1 obj \(inline ? "null" : dict) endobj\n"
        let xref = text.utf8.count
        text += "xref\n0 2\n0000000000 65535 f \n"
        text += String(format: "%010d 00000 n \n2 1\n%010d 00001 n \n", root, wrongOffset ? root : policy)
        let key = inline ? dict : "2 \(wrongGeneration ? 0 : 1) R"
        text += "trailer\n<</Root 1 0 R/Size 3 /Encrypt \(key) \(extra)>>\n"
        return Data("\(text)startxref\n\(xref)\n%%EOF\n".utf8)
    }

    func testSeparateLowQualityFromPrintDeniedAndFullQuality() throws {
        for inline in [true, false] {
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -3900", inline: inline)), .lowQualityOnly)
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -1852", inline: inline)), .fullQuality)
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -3904", inline: inline)), .denied)
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -1856", inline: inline)), .denied)
        }
    }

    func testFollowsTheReferencedFieldOnly() {
        let fields = "/O(one (two) \\) /P -4)\n% /P -4\n/P -3900"
        XCTAssertEqual(PDFPrintPolicy.inspect(pdf(fields, extra: "/ID [<00><11>]/P -4")), .lowQualityOnly)
        XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -4", wrongOffset: true)), .unverified)
        XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -4", wrongGeneration: true)), .unverified)
    }

    func testNoPrintingFromAmbiguousMetadataOrTruncatedRevision() {
        for fields in ["", "/P -4 /P -3900", "/P -4 /#50 -3900", "/P(4)", "/P -3", "/P 4294967296",
                       "/P 2052", "/P -196",
                       "/P -4 /R 5", "/P -4 /O(", "/P -4 /P[", "/P -4 /Key " + String(repeating: "[", count: 128)] {
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf(fields)), .unverified, fields)
        }
        for extra in ["/Prev 42", "/XRefStm 13", "/Encrypt 1 0 R"] {
            XCTAssertEqual(PDFPrintPolicy.inspect(pdf("/P -4", extra: extra)), .unverified, extra)
        }
        let full = pdf("/P -4")
        for length in 0..<(full.count - 1) {
            XCTAssertEqual(PDFPrintPolicy.inspect(Data(full.prefix(length))), .unverified)
        }
        XCTAssertEqual(PDFPrintPolicy.inspect(full + Data("trailing PDF update".utf8)), .unverified)
    }

    func testInvalidObjectMapAndRevisionSpecificReservedBits() {
        let body = String(decoding: pdf("/P -1852"), as: UTF8.self)
        for (key, invalid) in [("Root 1 0", "Root 1 2"), ("Root 1 0", "Root 9 0"),
                               ("0 2\n", "3 2\n"), ("1 0 obj", "1 1 obj"), ("/R 4", "/R 2")] {
            let changed = body.replacingOccurrences(of: key, with: invalid)
            XCTAssertNotEqual(body, changed)
            XCTAssertEqual(PDFPrintPolicy.inspect(Data(changed.utf8)), .unverified, invalid)
        }
        let legacy = String(decoding: pdf("/P -60"), as: UTF8.self).replacingOccurrences(of: "/R 4", with: "/R 2")
        XCTAssertEqual(PDFPrintPolicy.inspect(Data(legacy.utf8)), .fullQuality)
    }
}
