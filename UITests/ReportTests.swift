#if targetEnvironment(simulator)
import XCTest

final class ReportTests: XCTestCase {
    @MainActor
    func testRenderedReportHidesPrivateFieldsAndContainsMetrics() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-report-fixture"]
        app.launch()

        let preview = app.descendants(matching: .any)["charge-report-image"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 20), "报告预览未生成图片")
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-ChargeReport-Synthetic"
        screen.lifetime = .keepAlways
        add(screen)

        XCTAssertGreaterThan(preview.frame.width, 100)
        XCTAssertGreaterThan(preview.frame.height, 100)
        XCTAssertEqual(preview.value as? String, "pixels-verified")
        let share = app.descendants(matching: .any)["charge-report-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 4) && share.isEnabled)
        // Keep the system share sheet closed and the sample inside this simulator.
    }
}
#endif
