#if targetEnvironment(simulator)
import XCTest

final class OnDeviceToolsTests: XCTestCase {
    @MainActor
    func testInspectResourcesAndChangeSpeechLanguageWithoutDownloading() {
        let app = openResources()
        let model = find("notes-ai-status", in: app)
        XCTAssertFalse(model.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        _ = speechState(in: app)
        selectLanguage("粤语", in: app)
        _ = speechState(in: app)
        selectLanguage("英语", in: app)
        _ = speechState(in: app)
        let refresh = find("notes-resources-refresh", in: app)
        if !refresh.isHittable { app.swipeUp() }
        refresh.tap()
        _ = speechState(in: app)

        capture("iToolbox-OnDeviceTools")
        find("notes-resources-close", in: app).tap()
        let importer = find("notes-import", in: app)
        XCTAssertTrue(importer.isEnabled && importer.isHittable, "关闭资源页后应仍可选择文档")
    }

    @MainActor
    func testTranscribeSyntheticEnglishOnlyWithInstalledAsset() throws {
        let app = openResources(arguments: ["-itb-picker-fixture", "-itb-folder-fixture", "-itb-speech-fixture"])
        selectLanguage("英语", in: app)
        let state = speechState(in: app)
        guard state == "已安装" else {
            capture("iToolbox-Speech-Unavailable")
            throw XCTSkip("英语语音包状态为「\(state)」，未下载资源，未转写音频。")
        }
        find("notes-resources-close", in: app).tap()
        let video = app.segmentedControls.buttons["音视频"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 8))
        video.tap()
        let language = find("notes-speech-language", in: app)
        XCTAssertTrue(displayed(language).contains("英语"), "转写语言应与资源页一致")
        let folder = find("import-folder", in: app)
        if !folder.isHittable { app.swipeUp() }
        folder.tap()
        let sample = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "ITBSpeech.m4a")).firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 12), "未列出合成的音频文件")
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "ITBPickerText.txt")).firstMatch.exists)
        sample.tap()

        let outcome = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ OR identifier == %@", "notes-editor", "import-error")
        ).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 60), "本机转写没有完成")
        checkPassive(in: app)
        if outcome.identifier == "import-error" {
            capture("iToolbox-Speech-Error")
            if outcome.label.contains("英语语音包在转写前已不可用") {
                throw XCTSkip("英语语音包在选择文件后不可用，未请求旧版听写权限。")
            }
            return XCTFail("已安装英语语音包，但未能转写。\(outcome.label)")
        }
        let note = try XCTUnwrap(outcome.value as? String)
        XCTAssertTrue(note.contains("## 时间轴"))
        XCTAssertNotNil(note.range(of: #"- \*\*00:0[0-4]\*\* "#, options: .regularExpression))
        // 4.02 seconds of synthetic mono AAC. Do not require identical punctuation.
        // "The sky is blue. The grass is green. The sun is shining today."
        let words = Set(note.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        XCTAssertGreaterThanOrEqual(words.intersection(["sky", "blue", "grass", "green", "sun", "shining", "today"]).count, 2)
        capture("iToolbox-Speech-Transcript")
    }

    @MainActor
    private func openResources(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + arguments
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        find("tool-Markdown 笔记", in: app).tap()
        let resources = find("notes-resources", in: app)
        XCTAssertEqual(resources.label, "本机 AI 与语音包")
        resources.tap()
        return app
    }

    @MainActor
    private func find(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let item = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "缺少 \(id)")
        return item
    }

    @MainActor
    private func displayed(_ item: XCUIElement) -> String {
        (item.label + (item.value as? String ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    private func selectLanguage(_ name: String, in app: XCUIApplication) {
        let language = find("notes-speech-language", in: app)
        if !language.isHittable { app.swipeUp() }
        XCTAssertTrue(language.isHittable && language.isEnabled)
        language.tap()
        let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        let selected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", name, name),
            object: language)
        wait(for: [selected], timeout: 6)
        XCTAssertTrue(displayed(language).contains(name))
    }

    @MainActor
    private func speechState(in app: XCUIApplication) -> String {
        let item = find("notes-speech-status", in: app)
        let states = ["已安装", "可下载", "系统正在下载", "未提供下载"]
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label IN %@ OR value IN %@", states as NSArray, states as NSArray),
            object: item)
        wait(for: [settled], timeout: 20)
        checkPassive(in: app)
        let state = states.first { $0 == item.label || $0 == (item.value as? String) }
        XCTAssertNotNil(state, "语音包状态未返回")
        let download = app.descendants(matching: .any)["notes-speech-download"].firstMatch
        XCTAssertEqual(download.exists, state == "可下载", "仅可安装的语言应提供下载按钮")
        return state ?? ""
    }

    @MainActor
    private func checkPassive(in app: XCUIApplication) {
        let installation = app.descendants(matching: .any)["notes-speech-downloading"].firstMatch
        XCTAssertFalse(installation.exists, "应用不应自动下载语音包")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 1), "出现系统授权提示")
        XCTAssertFalse(app.alerts.firstMatch.exists, "不应弹出确认框")
    }

    @MainActor
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
#endif
