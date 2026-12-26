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
        let summary = preview.label
        for metric in ["00:02:00", "12.00 W", "0.400 Wh", "监测事件 1 次"] {
            XCTAssertTrue(summary.contains(metric), "报告的辅助功能描述缺少 \(metric)")
        }
        for hidden in ["电量", "百分点", "%", "ITBReportPrivate"] {
            XCTAssertFalse(summary.contains(hidden), "报告的辅助功能描述仍包含 \(hidden)")
        }
        let share = app.descendants(matching: .any)["charge-report-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 4) && share.isEnabled)
        if !share.isHittable { app.swipeUp() }
        XCTAssertTrue(share.isHittable)
        let activity = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label BEGINSWITH %@ OR label BEGINSWITH %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertFalse(activity.exists)
        share.tap()
        XCTAssertTrue(activity.waitForExistence(timeout: 20), "未打开系统分享面板")
        // No destination is selected. The sample stays in the simulator.
    }

    @MainActor
    func testReportWithoutPowerStillShowsDurationAndExplainsMissingMetrics() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-report-no-power-fixture"]
        app.launch()

        let preview = app.descendants(matching: .any)["charge-report-image"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertEqual(preview.value as? String, "pixels-verified")
        XCTAssertTrue(preview.label.contains("监测时长 00:02:00"))
        XCTAssertTrue(preview.label.contains("平均输入功率 —"))
        XCTAssertTrue(preview.label.contains("本次监测未获取有效输入功率"))
        XCTAssertTrue(app.descendants(matching: .any)["charge-report-share"].firstMatch.isEnabled)
    }
}
#endif
