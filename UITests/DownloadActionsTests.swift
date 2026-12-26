#if targetEnvironment(simulator)
import XCTest

final class DownloadActionsTests: XCTestCase {
    @MainActor
    func testShareFailsWhenNoSelectedOriginalDownloads() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-download-failure-fixture"]
        app.launch()
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 20))
        files.tap()
        let controls = app.descendants(matching: .any)
        for identifier in ["tool-链接下载", "link-resolve", "link-share"] {
            let item = controls[identifier].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 15), identifier)
            if !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable && item.isEnabled, identifier)
            item.tap()
        }
        let message = controls["link-message"].firstMatch
        guard message.waitForExistence(timeout: 15), message.label == "没有文件可分享。请查看各项原因后重试。" else {
            return failInteraction(in: app, name: "iToolbox-DownloadFailed", reason: "整批下载失败时应明确显示没有文件可分享")
        }
        XCTAssertEqual(controls["link-item-1"].firstMatch.value as? String, "已选")
        XCTAssertTrue(controls["link-share"].firstMatch.isEnabled)
        XCTAssertFalse(controls["link-saved-count"].firstMatch.exists)
        XCTAssertFalse(controls["ActivityListView"].firstMatch.exists)
    }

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
        let audio = menuItem(in: app, identifier: "link-open-提取音频", label: "提取音频")
        revealAction(audio, in: app)
        let audioStarted = controls.matching(NSPredicate(format:
            "identifier == %@ OR identifier == %@", "link-cancel", "link-message")).firstMatch
        chooseMenuAction(in: app, item: audio, label: "提取音频", acknowledgement: audioStarted)
        let noAudio = controls["link-message"].firstMatch
        guard noAudio.waitForExistence(timeout: 20), noAudio.label.contains("没有音轨") else {
            let message = noAudio.exists ? noAudio.label : "无提示"
            return failInteraction(in: app, name: "iToolbox-AudioTrack", reason: "未提示视频缺少音轨，实际状态：\(message)")
        }
        tap("link-continue")
        let action = menuItem(in: app, identifier: "link-open-提取画面字幕", label: "提取画面字幕")
        revealAction(action, in: app)
        let screenCaptionsStarted = controls.matching(NSPredicate(format:
            "identifier == %@ OR identifier == %@", "link-cancel", "screen-current")).firstMatch
        guard action.waitForExistence(timeout: 8), action.isEnabled, !action.frame.isEmpty,
              app.frame.contains(action.frame), !audio.exists else {
            return failInteraction(in: app, name: "iToolbox-SilentVideoMenu",
                                   reason: "无声视频的处理菜单应显示「提取画面字幕」并隐藏「提取音频」")
        }
        chooseMenuAction(in: app, item: action, label: "提取画面字幕", acknowledgement: screenCaptionsStarted)
        tap("screen-current")
        let editor = controls["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 180))
        let value = (editor.value as? String ?? "").uppercased().filter(\.isLetter)
        XCTAssertTrue(value.contains("OCEANGARDEN") && value.contains("SUMMERLIGHT"))
        XCTAssertTrue(app.buttons["字幕 SRT"].firstMatch.exists)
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

    @MainActor
    private func revealAction(_ item: XCUIElement, in app: XCUIApplication) {
        // The processing buttons sit below the preview. A row can exist in the
        // tree while its frame is still under the tab bar, so the tap never lands.
        for _ in 0..<5 {
            if item.exists, item.isHittable, !item.frame.isEmpty, app.frame.contains(item.frame) { return }
            app.swipeUp()
        }
    }
}
#endif
