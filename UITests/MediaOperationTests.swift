#if DEBUG && targetEnvironment(simulator)
import XCTest

final class MediaOperationTests: XCTestCase {
    @MainActor
    func testCompressionKeepsBothSelectedFilesAcrossModeChanges() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture", "-itb-speech-fixture",
                               "-itb-movie-speech-fixture"]
        app.launch()

        let elements = app.descendants(matching: .any)
        let target = app.textFields["目标大小"].firstMatch
        let generate = app.buttons["media-generate"].firstMatch
        let files = elements["media-files"].firstMatch
        let selected = elements.matching(NSPredicate(format: "label BEGINSWITH %@", "已选 1 个文件")).firstMatch
        let image = "ITBPickerWrong.png"
        let video = "ITBSpeechVideo.mp4"

        func reveal(_ element: XCUIElement, towardTop: Bool = false) {
            for _ in 0..<4 where !element.isHittable {
                if towardTop { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(element.isHittable, "未能显示 \(element.identifier)")
        }

        func tap(_ element: XCUIElement, towardTop: Bool = false) {
            XCTAssertTrue(element.waitForExistence(timeout: 12))
            reveal(element, towardTop: towardTop)
            XCTAssertTrue(element.isEnabled, "无法操作 \(element.identifier)")
            element.tap()
        }

        func expectMode(_ mode: String) {
            let change = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND value == %@", mode), object: files)
            wait(for: [change], timeout: 12)
        }

        func switchMode(to mode: String) {
            tap(app.buttons[mode].firstMatch, towardTop: true)
            expectMode(mode)
        }

        func select(_ file: String, excluding otherFile: String) {
            tap(app.buttons["import-folder"].firstMatch, towardTop: true)
            let choices = app.buttons
            let fileRow = choices.matching(NSPredicate(format: "label CONTAINS %@", file)).firstMatch
            XCTAssertTrue(fileRow.waitForExistence(timeout: 30), "筛选列表没有显示 \(file)")
            XCTAssertFalse(choices.matching(NSPredicate(format: "label CONTAINS %@", otherFile)).firstMatch.exists)
            tap(fileRow)
            XCTAssertTrue(selected.waitForExistence(timeout: 15), "未导入 \(file)")
        }

        func setTarget(_ value: String) {
            tap(target)
            target.typeText(value)
            XCTAssertEqual(target.value as? String, value)
        }

        func generateRetainedFile(targetValue: String, resultName: String) {
            XCTAssertTrue(selected.waitForExistence(timeout: 12), "切换后未保留原件")
            XCTAssertTrue(target.waitForExistence(timeout: 12))
            XCTAssertEqual(target.value as? String, targetValue, "切换后未保留目标大小")
            let output = elements.matching(NSPredicate(format: "label CONTAINS %@", resultName)).firstMatch
            XCTAssertFalse(output.exists)
            tap(generate)
            if !output.waitForExistence(timeout: 5) { app.swipeUp() }
            XCTAssertTrue(output.waitForExistence(timeout: 30), "切回后没有生成 \(resultName)")
            XCTAssertTrue(app.staticTexts["已生成 1 个文件"].firstMatch.exists)
        }

        tap(app.tabBars.buttons["工具"].firstMatch)
        tap(elements["tool-按大小压缩"].firstMatch)
        expectMode("图片")
        select(image, excluding: video)
        setTarget("1")

        switchMode(to: "视频")
        XCTAssertFalse(selected.exists, "视频模式不应沿用图片原件")
        select(video, excluding: image)
        setTarget("2")

        // These small fixtures fit the configured ceilings. The workbench
        // still validates and exports each media file, preserving its format.
        switchMode(to: "图片")
        generateRetainedFile(targetValue: "1", resultName: "原件副本.png")
        switchMode(to: "视频")
        generateRetainedFile(targetValue: "2", resultName: "原件副本.mp4")

        let trash = app.buttons["media-trash"].firstMatch
        let alert = app.alerts.firstMatch
        let discard = alert.buttons["清除选择和结果"].firstMatch
        let output = elements.matching(NSPredicate(format: "label CONTAINS %@", "原件副本.mp4")).firstMatch
        let share = app.buttons["media-share"].firstMatch
        tap(trash)
        XCTAssertTrue(discard.waitForExistence(timeout: 8))
        alert.buttons["取消"].firstMatch.tap()
        let gone = NSPredicate(format: "exists == false")
        wait(for: [XCTNSPredicateExpectation(predicate: gone, object: alert)], timeout: 8)
        XCTAssertTrue(output.exists)
        XCTAssertTrue(share.waitForExistence(timeout: 8) && share.isEnabled)
        XCTAssertTrue(trash.isEnabled)
        tap(trash)
        XCTAssertTrue(discard.waitForExistence(timeout: 8))
        discard.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: gone, object: alert),
                   XCTNSPredicateExpectation(predicate: gone, object: trash)], timeout: 8)
        XCTAssertFalse(selected.exists || output.exists || share.exists)
        XCTAssertTrue(generate.waitForExistence(timeout: 8) && !generate.isEnabled)
    }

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
