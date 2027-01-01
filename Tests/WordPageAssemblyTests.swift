import Foundation
import XCTest
@testable import ToolboxCore

final class WordPageAssemblyTests: XCTestCase {
    func testWhiteTextOnDarkBandSurvivesOnlyWhenSampledBeforeClear() {
        XCTAssertTrue(WordPageAssembly.bandInkVisible(paper: 0x0000FF, ink: 0xFFFFFF, clearedToWhite: false))
        XCTAssertFalse(WordPageAssembly.bandInkVisible(paper: 0x0000FF, ink: 0xFFFFFF, clearedToWhite: true))
        XCTAssertTrue(WordPageAssembly.keepsEditableText(sampled: 5, total: 5))
        XCTAssertFalse(WordPageAssembly.keepsEditableText(sampled: 1, total: 5))
    }

    func testFooterBandDoesNotClaimBodyRows() {
        XCTAssertTrue(WordPageAssembly.isFooter(lineTop: 812, lineHeight: 12, pageHeight: 841.89))
        XCTAssertFalse(WordPageAssembly.isFooter(lineTop: 200, lineHeight: 14, pageHeight: 841.89))
        XCTAssertFalse(WordPageAssembly.isFooter(lineTop: 830, lineHeight: 20, pageHeight: 841.89))
    }
}
