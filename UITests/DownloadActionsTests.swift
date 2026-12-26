#if targetEnvironment(simulator)
import XCTest

final class DownloadActionsTests: XCTestCase {
    @MainActor
    func testDownloadSilentVideoReadItsCaptionsAndReturnToSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-actions-fixture"]
        app.launch()
        let controls = app.descendants(matching: .any)
        func tap(_ id: String) {
            let item = controls[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 20), id)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }

        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 20))
        files.tap()
        tap("tool-链接下载")
        tap("link-resolve")
        tap("link-continue")
        let audio = controls.matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "link-open-提取音频", "提取音频")).firstMatch
        XCTAssertTrue(audio.waitForExistence(timeout: 8))
        audio.tap()
        let noAudio = controls["link-message"].firstMatch
        XCTAssertTrue(noAudio.waitForExistence(timeout: 20), "没有提示视频缺少音轨")
        XCTAssertTrue(noAudio.label.contains("没有音轨"), noAudio.label)
        tap("link-continue")
        XCTAssertFalse(controls.matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "link-open-提取音频", "提取音频")).firstMatch.exists)
        let action = controls.matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "link-open-提取画面字幕", "提取画面字幕")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 8))
        action.tap()
        tap("screen-current")
        let editor = controls["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 180))
        let value = (editor.value as? String ?? "").uppercased().filter(\.isLetter)
        XCTAssertTrue(value.contains("OCEANGARDEN") && value.contains("SUMMERLIGHT"))
        XCTAssertTrue(app.segmentedControls.buttons["字幕 SRT"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iToolbox-ScreenCaptions"
        shot.lifetime = .keepAlways
        add(shot)
        app.navigationBars["笔记与转写"].buttons.firstMatch.tap()
        let choice = controls["link-item-1"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 12))
        XCTAssertEqual(choice.value as? String, "已选")
        XCTAssertTrue(controls["link-photos"].firstMatch.isEnabled)
    }
}
#endif
