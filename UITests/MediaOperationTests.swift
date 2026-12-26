#if DEBUG && targetEnvironment(simulator)
import XCTest

final class MediaOperationTests: XCTestCase {
    @MainActor
    func testConvertAndDecodeLocalMedia() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-media-fixture"]
        app.launch()
        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 15))
        tools.tap()
        let entry = app.descendants(matching: .any)["tool-媒体转换"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        let run = app.buttons["media-verify"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()

        let result = app.descendants(matching: .any)["media-report"].firstMatch
        let finished = result.waitForExistence(timeout: 150)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-MediaOperations"
        image.lifetime = .keepAlways
        add(image)
        guard finished else { return XCTFail("媒体验证超时") }
        let report = result.label
        let record = XCTAttachment(string: report)
        record.name = "本地媒体转换实测"
        record.lifetime = .keepAlways
        add(record)
        print("本地媒体转换实测\n\(report)")
        XCTAssertFalse(report.contains("验证失败"), report)
        for evidence in ["HEIC → JPG、PNG", "重命名 2 份", "PDF → PNG 2 页", "长边 2400",
                         "/ 5000 字节", "MOV 320×240", "GIF 20 帧", "视频转 GIF 6 帧",
                         "15 帧动图 1000 ms", "X 动图 20 帧", "M4A 解码",
                         "MP4", "/ 250000 字节", "已拒绝损坏图片", "失败或取消后保留已选原件与结果"] {
            XCTAssertTrue(report.contains(evidence), "缺少 \(evidence)。\(report)")
        }
    }
}
#endif
