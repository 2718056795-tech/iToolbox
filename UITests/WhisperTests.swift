#if targetEnvironment(simulator)
import XCTest

final class WhisperTests: XCTestCase {
    @MainActor
    func testImportModelAndTranscribeEnglishRecording() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture", "-itb-speech-fixture"]
        app.launch()
        let elements = app.descendants(matching: .any)
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "iToolbox-Whisper" + name
            image.lifetime = .keepAlways
            add(image)
        }
        func tap(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 15))
            if !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable && item.isEnabled)
            item.tap()
        }
        func chooseFile(_ name: String) {
            // The resource screen also displays the suggested filename as text.
            // Require the selectable row in the actual filtered list.
            tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch)
        }
        tap(app.tabBars.buttons["文件"].firstMatch)
        tap(elements["tool-笔记与转写"].firstMatch)
        tap(app.segmentedControls.buttons["音视频"].firstMatch)
        let language = elements["notes-speech-language"].firstMatch
        tap(language)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "英语")).firstMatch)
        let english = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "英语", "英语")
        wait(for: [XCTNSPredicateExpectation(predicate: english, object: language)], timeout: 8)

        tap(elements["whisper-options"].firstMatch)
        tap(elements["whisper-import"].firstMatch)
        chooseFile("ggml-small-q5_1.bin")
        capture("Import")
        let installation = elements.matching(NSPredicate(
            format: "identifier == %@ OR (identifier == %@ AND label == %@)",
            "whisper-issue", "whisper-status", "已安装"
        )).firstMatch
        XCTAssertTrue(installation.waitForExistence(timeout: 60), "未能完成 Whisper 模型导入和校验")
        XCTAssertEqual(installation.identifier, "whisper-status", installation.label)
        XCTAssertEqual(installation.label, "已安装")
        capture("Installed")

        // Force the local engine even on simulators with an Apple speech pack.
        let picker = app.segmentedControls["whisper-mode"].firstMatch
        let whisper = picker.buttons.matching(NSPredicate(format: "label == %@", "Whisper")).firstMatch
        tap(whisper)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: whisper)
        wait(for: [selected], timeout: 8)
        tap(elements["notes-resources-close"].firstMatch)
        tap(elements["import-folder"].firstMatch)
        chooseFile("ITBSpeech.m4a")

        let outcome = elements.matching(NSPredicate(
            format: "identifier IN %@", ["notes-editor", "import-error", "notes-missing-times"] as NSArray
        )).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 105), "Whisper 未完成样音转写")
        XCTAssertEqual(outcome.identifier, "notes-editor", outcome.label)
        let text = try XCTUnwrap(outcome.value as? String)
        XCTAssertTrue(text.contains("## 时间轴"))
        XCTAssertNotNil(text.range(of: #"- \*\*00:0[0-4]\*\* "#, options: .regularExpression))
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        XCTAssertGreaterThanOrEqual(words.intersection(["sky", "blue", "grass", "green", "sun", "shining", "today"]).count, 4)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        capture("Recording")
        tap(elements["notes-resources"].firstMatch)
        let remove = elements["whisper-delete"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 12))
        for _ in 0..<3 where !remove.isHittable { app.swipeUp() }
        tap(remove)
        tap(app.buttons["删除 Whisper 模型"].firstMatch)
        XCTAssertTrue(elements["whisper-import"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(remove.exists)
        XCTAssertEqual(elements["whisper-status"].firstMatch.label, "约 190 MB")
        tap(elements["notes-resources-close"].firstMatch)
        XCTAssertEqual(elements["notes-editor"].firstMatch.value as? String, text)
    }
}
#endif
