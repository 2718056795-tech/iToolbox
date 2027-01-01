import Foundation
import XCTest
@testable import ToolboxCore

final class PagePresentationTests: XCTestCase {
    private typealias Frame = PagePresentation.Frame
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    private func contents() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path) }

    // Only exercise the container and geometry here. Apple's encoder and
    // decoding every embedded JPEG are covered by PDFSlideExportTests.
    private func envelope(_ index: Int) -> PagePresentation.Page {
        .init(jpeg: Data([0xff, 0xd8, 0xff, 0xe0, UInt8(index % 255), 0xff, 0xd9]),
              width: index.isMultiple(of: 2) ? 720 : 1280, height: 960)
    }

    func testCanvasAspectRangeAndPlacement() throws {
        let sizes = [(1, 1), (1, 16384), (16384, 1), (2048, 1536), (1536, 2048), (793, 1123), (923, 299)]
        for aspect in PagePresentation.Aspect.allCases {
            for (width, height) in sizes {
                let frame = try Frame.canvas(aspect, width: width, height: height)
                XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 914400)
                for (w, h) in sizes {
                    let image = try frame.fit(width: w, height: h)
                    XCTAssertGreaterThan(min(image.width, image.height), 0)
                    XCTAssertGreaterThanOrEqual(min(image.x, image.y), 0)
                    XCTAssertTrue(image.width == frame.width || image.height == frame.height)
                    XCTAssertLessThanOrEqual(abs(image.x * 2 + image.width - frame.width), 1)
                    XCTAssertLessThanOrEqual(abs(image.y * 2 + image.height - frame.height), 1)
                    XCTAssertLessThanOrEqual(2 * abs(image.width * h - image.height * w), max(w, h))
                }
            }
        }
        XCTAssertEqual(try Frame.canvas(.wide, width: 4, height: 3), Frame(width: 12192000, height: 6858000))
        XCTAssertEqual(try Frame.canvas(.standard, width: 4, height: 3), Frame(width: 9144000, height: 6858000))
    }

    func testInvalidSizeAndCountNeverAskRendererForOutput() throws {
        for invalid in [Int.min, -1, 0, 16385, Int.max] {
            XCTAssertThrowsError(try Frame.canvas(.firstPage, width: invalid, height: 1))
            XCTAssertThrowsError(try Frame.canvas(.wide, width: 1, height: invalid))
            XCTAssertThrowsError(try Frame(width: invalid, height: 914400).fit(width: 1, height: 1))
        }
        let target = root.appendingPathComponent("deck.pptx")
        for count in [-1, 0, 501, Int.max] {
            XCTAssertThrowsError(try PagePresentation.write(to: target, count: count) { index in
                XCTFail("rendered an invalid count")
                return self.envelope(index)
            })
        }
        XCTAssertEqual(try contents(), [])
    }

    func testMalformedMiddleImageAndCancellationCleanEveryStagedFile() throws {
        let target = root.appendingPathComponent("deck.pptx")
        for data in [Data(), Data([0xff, 0xd8, 0xff]), Data([1, 2, 3, 0xff, 0xd9])] {
            XCTAssertThrowsError(try PagePresentation.write(to: target, count: 3) { i in
                i == 1 ? .init(jpeg: data, width: 500, height: 200) : self.envelope(i)
            })
            XCTAssertEqual(try contents(), [])
        }
        for stop in 1...9 {
            var checks = 0
            XCTAssertThrowsError(try PagePresentation.write(to: target, count: 3, check: {
                checks += 1
                if checks == stop { throw CancellationError() }
            }, render: envelope)) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(try contents(), [])
        }
    }

    func testRefusesOverwriteEvenWhenTargetAppearsDuringRendering() throws {
        let target = root.appendingPathComponent("deck.pptx")
        let original = Data("keep this".utf8)
        XCTAssertThrowsError(try PagePresentation.write(to: target, count: 1) { n in
            try original.write(to: target)
            return self.envelope(n)
        })
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertThrowsError(try PagePresentation.write(to: target, count: 1, render: envelope))
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try contents(), ["deck.pptx"])
    }

    func testDistinctEmbeddedImagesAtPageLimitAndNoExternalLinks() throws {
        let target = root.appendingPathComponent("报告.PPTX")
        var order: [Int] = []
        try PagePresentation.write(to: target, count: 500) { i in
            order.append(i)
            return self.envelope(i)
        }
        XCTAssertEqual(order, Array(0..<500))
        let storage = String(decoding: try Data(contentsOf: target), as: UTF8.self)
        XCTAssertEqual(storage.components(separatedBy: "<p:pic>").count - 1, 500)
        XCTAssertTrue(storage.contains("ppt/media/image500.jpg"))
        XCTAssertTrue(storage.contains("ppt/slides/_rels/slide500.xml.rels"))
        XCTAssertFalse(storage.contains("TargetMode=\"External\""))
        XCTAssertFalse(storage.contains(".pdf"))
        XCTAssertFalse(storage.contains(root.path))
    }
}
