#if targetEnvironment(simulator)
import XCTest

final class DownloadActionsTests: XCTestCase {
    @MainActor
    func testShareFailsWhenNoSelectedOriginalDownloads() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-download-failure-fixture"]
        app.launch()
        let files = app.tabBars.buttons["工具"].firstMatch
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

        let files = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 20))
        files.tap()
        tap("tool-链接下载")
        tap("link-resolve")
        let audio = menuItem(in: app, identifier: "link-open-提取音频", label: "提取音频")
        let disclosure = app.buttons["link-continue"].firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 12))
        XCTAssertEqual(disclosure.value as? String, "已展开")
        XCTAssertTrue(audio.waitForExistence(timeout: 8))
        revealAction(disclosure, in: app)
        disclosure.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: audio)], timeout: 8)
        XCTAssertEqual(disclosure.value as? String, "已收起")
        revealAction(disclosure, in: app)
        disclosure.tap()
        XCTAssertTrue(audio.waitForExistence(timeout: 8))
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
        XCTAssertFalse(app.navigationBars["笔记与转写"].buttons["workspace-back"].firstMatch.exists)
        app.navigationBars["笔记与转写"].buttons.firstMatch.tap()
        let choice = controls["link-item-1"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertEqual(choice.value as? String, "已选")
        XCTAssertTrue(controls["link-photos"].firstMatch.isEnabled)
    }

    @MainActor
    func testEditedDownloadNoteCanCancelOrConfirmReturn() throws {
        let (app, original) = try editDownloadedNote()
        let editor = app.textViews["notes-editor"].firstMatch
        let edited = try XCTUnwrap(editor.value as? String)
        XCTAssertEqual(edited.count, original.count + 1)
        XCTAssertEqual(edited.replacingOccurrences(of: "7", with: ""), original)
        let back = app.navigationBars["批量识字"].buttons["workspace-back"].firstMatch
        let alert = app.alerts.firstMatch
        let keep = alert.buttons["继续编辑"].firstMatch
        let discard = alert.buttons["放弃修改并返回"].firstMatch
        func requestReturn() {
            XCTAssertTrue(back.isHittable && back.isEnabled)
            back.tap()
            XCTAssertTrue(discard.waitForExistence(timeout: 8) && discard.isHittable)
            XCTAssertTrue(keep.waitForExistence(timeout: 8) && keep.isHittable)
            let question = "放弃当前笔记的修改？"
            XCTAssertTrue(alert.label == question || alert.staticTexts[question].firstMatch.exists)
        }
        swipeBack(in: app)
        XCTAssertFalse(alert.exists)
        XCTAssertEqual(editor.value as? String, edited)
        requestReturn()
        keep.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: alert)], timeout: 8)
        XCTAssertEqual(editor.value as? String, edited)
        requestReturn()
        discard.tap()
        assertGallerySelection(in: app)
    }

    @MainActor
    func testRestoringDownloadedNoteAllowsSwipeBackWithoutConfirmation() throws {
        let (app, original) = try editDownloadedNote()
        let editor = app.textViews["notes-editor"].firstMatch
        editor.typeText(XCUIKeyboardKey.delete.rawValue)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original),
                                             object: editor)], timeout: 8)
        XCTAssertFalse(app.navigationBars["批量识字"].buttons["workspace-back"].firstMatch.exists)
        swipeBack(in: app)
        assertGallerySelection(in: app)
    }

    @MainActor
    private func swipeBack(in app: XCUIApplication) {
        let close = app.buttons["收起"].firstMatch
        if close.exists && close.isHittable { close.tap() }
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.45)))
    }

    @MainActor
    private func editDownloadedNote() throws -> (XCUIApplication, String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Exercise the download route with a synthetic image and a fixed note, independent of OCR.
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-gallery-fixture", "-itb-notes-fixture"]
        app.launch()
        let files = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 20))
        files.tap()
        let controls = app.descendants(matching: .any)
        for id in ["tool-链接下载", "link-resolve", "link-item-2"] {
            let item = controls[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 15), id)
            revealAction(item, in: app)
            XCTAssertTrue(item.isHittable && item.isEnabled, id)
            item.tap()
        }
        openBatchRecognition(in: app)
        let editor = app.textViews["notes-editor"].firstMatch
        if !editor.waitForExistence(timeout: 20) {
            failInteraction(in: app, name: "iToolbox-DownloadNote-EditorMissing",
                            reason: "批量识字已启动，但未进入笔记编辑器")
        }
        let original = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(original.contains("沿海岸步道向北。"))
        let back = app.navigationBars["批量识字"].buttons["workspace-back"].firstMatch
        XCTAssertFalse(back.exists)
        editor.tap()
        editor.typeText("7")
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue((editor.value as? String)?.contains("7") == true)
        return (app, original)
    }

    @MainActor
    private func openBatchRecognition(in app: XCUIApplication) {
        let action = app.buttons["link-open-批量识字"].firstMatch
        guard action.waitForExistence(timeout: 8) else {
            return failInteraction(in: app, name: "iToolbox-DownloadNote-ActionMissing",
                                   reason: "选择第二张图片后未出现批量识字按钮")
        }
        revealAction(action, in: app)
        let started = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == %@ OR identifier == %@", "link-cancel", "notes-editor")).firstMatch
        guard !started.exists, action.exists, action.isEnabled, action.isHittable,
              !action.frame.isEmpty, app.frame.contains(action.frame) else {
            return failInteraction(in: app, name: "iToolbox-DownloadNote-BeforeTap",
                                   reason: "批量识字按钮不可点按，或点按前已有进度或编辑器")
        }
        // This is an inline button. A single activation must start the download or open the editor.
        action.tap()
        guard started.waitForExistence(timeout: 4) else {
            return failInteraction(in: app, name: "iToolbox-DownloadNote-AfterTap",
                                   reason: "点按批量识字后未出现下载进度或笔记编辑器")
        }
    }

    @MainActor
    private func assertGallerySelection(in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["链接下载"].firstMatch.waitForExistence(timeout: 12))
        let controls = app.descendants(matching: .any)
        let selected = controls["link-item-2"].firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(controls["notes-editor"].firstMatch.exists)
        XCTAssertEqual(controls["link-item-1"].firstMatch.value as? String, "未选")
        XCTAssertEqual(selected.value as? String, "已选")
        XCTAssertTrue(controls["link-share"].firstMatch.isEnabled)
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
