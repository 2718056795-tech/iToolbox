import Foundation
import XCTest
@testable import ToolboxCore

final class PrintLayoutTests: XCTestCase {
    private let tall = CGSize(width: 300, height: 500)
    private let wide = CGSize(width: 600, height: 400)
    private var settings = PrintLayoutSettings()

    private func plan(_ operation: PrintLayout.Operation, _ sizes: [CGSize]) throws -> [PrintLayout.Output] {
        try PrintLayout.plan(operation, pages: sizes, settings: settings)
    }

    private func order(_ output: PrintLayout.Output) -> [Int] {
        output.sheets.flatMap { $0.placements.map(\.index) }
    }

    func testSourceUsesVisibleIntersectionAndReadingDirection() throws {
        let media = CGRect(x: 30, y: 40, width: 300, height: 500)
        let crop = CGRect(x: -70, y: 70, width: 250, height: 520)
        for angle in [-90, 0, 90, 180, 270, 360, 450] {
            let source = try PrintLayout.Source(media: media, crop: crop, rotation: angle)
            XCTAssertTrue(source.cropped)
            XCTAssertEqual(source.crop, CGRect(x: 30, y: 70, width: 150, height: 470))
            XCTAssertEqual(source.rotation, (angle + 360) % 360)
            XCTAssertEqual(source.size, angle % 180 == 0 ? source.crop.size : CGSize(width: 470, height: 150))
        }
        XCTAssertFalse(try PrintLayout.Source(media: media, crop: media, rotation: 0).cropped)
        XCTAssertThrowsError(try PrintLayout.Source(media: media, crop: crop, rotation: 23))
        XCTAssertThrowsError(try PrintLayout.Source(media: media, crop: .zero, rotation: 0))
        XCTAssertThrowsError(try PrintLayout.Source(media: media, crop: crop.offsetBy(dx: 900, dy: 0), rotation: 0))
    }

    func testInsertBlanksUsesReferencePageAndPreservesOrder() throws {
        settings.blankCount = 2
        settings.page = 2
        let pages = [tall, wide, tall]
        for (position, slot) in [(PrintLayoutSettings.Insertion.start, 0), (.before, 1), (.after, 2), (.end, 3)] {
            settings.insertion = position
            let output = try plan(.insertBlank, pages)[0]
            XCTAssertEqual(order(output), [0, 1, 2])
            XCTAssertEqual(output.sheets.count, 5)
            for blank in output.sheets[slot...slot + 1] {
                XCTAssertTrue(blank.placements.isEmpty)
                XCTAssertEqual(blank.size, position == .before || position == .after ? wide : tall)
            }
        }
        settings.insertion = .afterEach
        settings.matchPage = false
        settings.paper = .letter
        let sheets = try plan(.insertBlank, pages)[0].sheets
        XCTAssertEqual(sheets.count, 9)
        XCTAssertEqual(sheets[1].size, CGSize(width: 612, height: 792))
        XCTAssertEqual(sheets[5].size, CGSize(width: 792, height: 612))
        XCTAssertEqual(sheets[6].placements.first?.index, 2)
    }

    func testInvalidInsertionAndPageLimitsFailWithoutClamping() throws {
        settings.insertion = .before
        for page in [0, 3, Int.max] {
            settings.page = page
            XCTAssertThrowsError(try plan(.insertBlank, [tall, wide])) {
                XCTAssertEqual($0 as? PrintLayout.Issue, .insertionPoint)
            }
        }
        settings.insertion = .afterEach
        settings.blankCount = .max
        XCTAssertThrowsError(try plan(.insertBlank, [tall]))
        settings.blankCount = 1
        XCTAssertEqual(try plan(.insertBlank, Array(repeating: tall, count: 250))[0].sheets.count, 500)
        XCTAssertThrowsError(try plan(.insertBlank, Array(repeating: tall, count: 251)))
        XCTAssertThrowsError(try plan(.nUp, Array(repeating: tall, count: 501)))
    }

    func testTitleBandsReserveSpaceAndExpandPhysicalSheetNumbers() throws {
        settings.header = "  第 {page} 页  "
        settings.footer = "{page} / {pages}"
        settings.skipCover = true
        settings.headerAlignment = .left
        settings.footerAlignment = .right
        let sheets = try plan(.runningTitle, [tall, wide, tall])[0].sheets
        XCTAssertTrue(sheets[0].titles.isEmpty)
        XCTAssertEqual(sheets[0].placements[0].rect.size, tall)
        XCTAssertEqual(sheets[1].titles.map(\.text), ["第 2 页", "2 / 3"])
        XCTAssertEqual(sheets[2].titles.map(\.text), ["第 3 页", "3 / 3"])
        XCTAssertEqual(sheets[2].titles.map(\.alignment), [.left, .right])
        for sheet in sheets.dropFirst() {
            let body = sheet.placements[0].rect
            XCTAssertGreaterThanOrEqual(body.minY, sheet.titles[0].band.maxY - 0.0001)
            XCTAssertLessThanOrEqual(body.maxY, sheet.titles[1].band.minY + 0.0001)
            XCTAssertEqual(body.width / body.height, sheet.size.width / sheet.size.height, accuracy: 0.0001)
        }
        XCTAssertThrowsError(try plan(.runningTitle, [tall]))
        settings.skipCover = false
        settings.footer = ""
        for title in ["   ", "A\nB", String(repeating: "x", count: 121)] {
            settings.header = title
            XCTAssertThrowsError(try plan(.runningTitle, [wide]))
        }
        settings.header = "X"
        XCTAssertThrowsError(try plan(.runningTitle, [CGSize(width: 40, height: 36)]))
    }

    func testEveryGridFitsMixedOrientationsWithoutDroppingTheTail() throws {
        let pages = (0..<19).map { $0.isMultiple(of: 2) ? tall : wide }
        settings.borders = true
        for count in PrintLayout.counts {
            settings.pagesPerSheet = count
            for direction in [PrintLayoutSettings.Orientation.automatic, .portrait, .landscape] {
                settings.orientation = direction
                for byColumn in [false, true] {
                    settings.byColumn = byColumn
                    let output = try plan(.nUp, pages)[0]
                    XCTAssertEqual(output.sheets.count, (pages.count + count - 1) / count)
                    XCTAssertEqual(order(output), Array(pages.indices))
                    for sheet in output.sheets {
                        let paper = CGRect(origin: .zero, size: sheet.size)
                        for placement in sheet.placements {
                            let cell = try XCTUnwrap(placement.border)
                            let page = pages[placement.index]
                            // Compare edges directly. CGRect.contains(rect) on Linux
                            // can fail for fractional widths after subtraction.
                            for (outer, inner) in [(paper, cell), (cell, placement.rect)] {
                                XCTAssertGreaterThanOrEqual(inner.minX, outer.minX - 0.00001)
                                XCTAssertGreaterThanOrEqual(inner.minY, outer.minY - 0.00001)
                                XCTAssertLessThanOrEqual(inner.maxX, outer.maxX + 0.00001)
                                XCTAssertLessThanOrEqual(inner.maxY, outer.maxY + 0.00001)
                            }
                            XCTAssertEqual(placement.rect.width / placement.rect.height,
                                           page.width / page.height, accuracy: 0.00001)
                            XCTAssertFalse(sheet.placements.contains {
                                $0.index != placement.index && $0.rect.intersects(placement.rect)
                            })
                        }
                    }
                }
            }
        }
    }

    func testPaperDirectionGridOrderAndPhysicalMargins() throws {
        settings.paper = .a4
        settings.marginMM = 10
        settings.gapMM = 5
        settings.borders = true
        let two = try plan(.nUp, [tall, wide])[0].sheets[0]
        XCTAssertEqual(two.size.width, 297 * 72 / 25.4, accuracy: 0.001)
        let first = try XCTUnwrap(two.placements[0].border)
        let second = try XCTUnwrap(two.placements[1].border)
        XCTAssertEqual(first.minX, 10 * 72 / 25.4, accuracy: 0.001)
        XCTAssertEqual(second.minX - first.maxX, 5 * 72 / 25.4, accuracy: 0.001)
        XCTAssertEqual(first.minY, second.minY)
        settings.pagesPerSheet = 4
        settings.byColumn = true
        let four = try plan(.nUp, [wide, tall, wide, tall])[0].sheets[0]
        XCTAssertEqual(four.placements[1].rect.midX, four.placements[0].rect.midX, accuracy: 0.001)
        XCTAssertGreaterThan(four.placements[1].rect.midY, four.placements[0].rect.midY)
    }

    func testUniformPaperKeepsOrientationAcrossTheFileAndNeverStretches() throws {
        settings.enlarge = false
        settings.paper = .letter
        let pages = [wide, tall, CGSize(width: 1000, height: 1200)]
        let output = try plan(.uniformPaper, pages)[0]
        for (index, sheet) in output.sheets.enumerated() {
            let rect = sheet.placements[0].rect
            XCTAssertEqual(sheet.size, CGSize(width: 792, height: 612))
            XCTAssertEqual(rect.midX, 396, accuracy: 0.001)
            XCTAssertEqual(rect.midY, 306, accuracy: 0.001)
            XCTAssertLessThanOrEqual(rect.width, pages[index].width)
            XCTAssertEqual(rect.width / rect.height, pages[index].width / pages[index].height, accuracy: 0.0001)
        }
        XCTAssertEqual(output.sheets[1].placements[0].rect.size, tall)
        XCTAssertLessThan(output.sheets[2].placements[0].rect.height, 612)
    }

    func testParityIsOneBasedAndReversesEvenPagesOnly() throws {
        let pages = Array(repeating: tall, count: 7)
        settings.reverseEven = true
        let both = try plan(.oddEven, pages)
        XCTAssertEqual(both.map(\.part), [.odd, .even])
        XCTAssertEqual(both.map(order), [[0, 2, 4, 6], [5, 3, 1]])
        XCTAssertEqual(try plan(.oddEven, [tall]).map(order), [[0]])
        settings.parity = .even
        XCTAssertThrowsError(try plan(.oddEven, [tall]))
        XCTAssertEqual(try plan(.oddEven, pages).map(order), [[5, 3, 1]])
        settings.parity = .odd
        XCTAssertEqual(try plan(.oddEven, pages).map(order), [[0, 2, 4, 6]])
    }

    func testBinaryPixelsThresholdBoundariesAndCancellation() throws {
        let progress = Progress(totalUnitCount: 1)
        var pixels: [UInt8] = [0, 1, 127, 128, 129, 254, 255]
        try pixels.withUnsafeMutableBytes { try PrintLayout.binarize($0, threshold: 128, progress: progress) }
        XCTAssertEqual(pixels, [0, 0, 0, 255, 255, 255, 255])
        progress.cancel()
        XCTAssertThrowsError(try pixels.withUnsafeMutableBytes {
            try PrintLayout.binarize($0, threshold: 120, progress: progress)
        }) { XCTAssertTrue($0 is CancellationError) }
        settings.tone = .binary
        settings.threshold = 300
        XCTAssertThrowsError(try plan(.monochrome, [tall]))
    }

    func testTextCheckRequiresRepeatedTextAndPreservesNumbers() {
        var check = PrintLayout.TextCheck()
        check.include("Total 17.25\nﬁle")
        check.include("Total 17.25")
        XCTAssertTrue(check.matches("file\n Total Total 17.25 17.25"))
        XCTAssertFalse(check.matches("Total 17.25 file"))
        XCTAssertFalse(check.matches("Total 17.25 file Total 17.2"))
    }

    func testNumberOrderAndCellAssociationSurviveReorderedExtraction() {
        var check = PrintLayout.TextCheck()
        check.include("Total 17.25 · 1,240.00")
        XCTAssertFalse(check.matches("Total 71.25 · 1,240.00"))
        XCTAssertFalse(check.matches("Total 17.25 · 1,204.00"))
        XCTAssertTrue(check.matches("1,240.00 · Total 17.25"))
        typealias Check = PrintLayout.TextCheck
        let a = "Alpha 17.25", b = "Beta 44.00"
        XCTAssertTrue(Check.matches(b + "\n" + a, regions: [(a, a), (b, b)]))
        XCTAssertTrue(Check.matches(b + "\nAlpha 1 7 . 2 5", regions: [(a, "Alpha 1 7 . 2 5"), (b, b)]))
        XCTAssertTrue(Check.matches("Alpha 1 7 . 2 5", regions: [(a, nil)]))
        XCTAssertFalse(Check.matches("+17.25 -44.00", regions: [("-17.25 +44.00", nil)]))
        XCTAssertTrue(Check.matches("Beta Alpha 44.00 17.25", regions: [(a, nil), (b, b)]))
        XCTAssertFalse(Check.matches("Alpha 44.00 Beta 17.25", regions: [(a, "Alpha 44.00"), (b, "Beta 17.25")]))
        XCTAssertFalse(Check.matches("Beta Alpha 44.00 71.25", regions: [(a, nil), (b, nil)]))
        XCTAssertFalse(Check.matches(a, regions: [(a, a), (b, nil)]))
    }

    func testPixelCheckRejectsBlankDisplacedOrRecolouredContent() throws {
        typealias Pixels = PrintLayout.PixelCheck
        func sample(_ start: Int?, channel: Int = 0, level: UInt8 = 0) throws -> Pixels {
            var bytes = [UInt8](repeating: 255, count: Pixels.edge * Pixels.edge * 4)
            if let start {
                for y in 30..<170 {
                    for x in start..<(start + 96) { bytes[(y * Pixels.edge + x) * 4 + channel] = level }
                }
            }
            return try bytes.withUnsafeBytes { try Pixels(rgbx: $0) }
        }
        let blank = try sample(nil), original = try sample(40)
        XCTAssertTrue(blank.matches(blank))
        XCTAssertTrue(original.matches(try sample(41, level: 3)))
        XCTAssertFalse(original.matches(blank))
        XCTAssertFalse(blank.matches(original))
        XCTAssertFalse(original.matches(try sample(220)))
        XCTAssertFalse(original.matches(try sample(40, channel: 2)))
    }

    func testSettingsRoundTripAndRejectInvalidGeometry() throws {
        settings.paper = .a5
        settings.header = "报告 {page}"
        settings.byColumn = true
        settings.blankCount = 12
        settings.tone = .binary
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(PrintLayoutSettings.self, from: data), settings)
        XCTAssertThrowsError(try plan(.uniformPaper, []))
        XCTAssertThrowsError(try plan(.uniformPaper, [CGSize(width: CGFloat.nan, height: 200)]))
        XCTAssertThrowsError(try plan(.nUp, [CGSize(width: 2, height: 15_000)]))
        settings.pagesPerSheet = .max
        XCTAssertThrowsError(try plan(.nUp, [tall]))
        settings.marginMM = -1
        XCTAssertThrowsError(try plan(.uniformPaper, [tall]))
    }
}
