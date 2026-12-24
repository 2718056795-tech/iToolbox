#if targetEnvironment(simulator)
import XCTest

final class WhisperTests: XCTestCase {
    @MainActor
    func testImportModelAndTranscribeEnglishRecording() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture", "-itb-speech-fixture",
                               "-itb-movie-speech-fixture"]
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
            // A swipe while the system language menu animates dismisses it.
            let ready = NSPredicate(format: "exists == true AND isHittable == true AND isEnabled == true")
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: item)],
                             timeout: 6) != .completed {
                app.swipeUp()
                wait(for: [XCTNSPredicateExpectation(predicate: ready, object: item)], timeout: 10)
            }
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
        // A UISegmentedControl may still expose its old selected trait as
        // the picker sheet closes. Check the mode-specific help rendered by
        // the actual SwiftUI binding, independently of accessibility traits.
        let mode = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "全程在本机使用 Whisper"
        )).firstMatch
        let automatic = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "优先使用已安装的系统语音包"
        )).firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 15))
        tap(whisper)
        if !mode.waitForExistence(timeout: 6), automatic.exists, whisper.isHittable {
            // Requesting a particular segment is idempotent. Never blindly
            // toggle any options, and keep the first failure visible.
            capture("SelectionPending")
            whisper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        capture("Mode")
        XCTAssertTrue(mode.waitForExistence(timeout: 12), "未切换到本机 Whisper")
        XCTAssertFalse(automatic.exists)
        tap(elements["notes-resources-close"].firstMatch)
        XCTAssertTrue(elements["whisper-options"].firstMatch.waitForExistence(timeout: 12))
        func checkTranscript(_ name: String, _ screenshot: String) throws -> String {
            tap(elements["import-folder"].firstMatch)
            chooseFile(name)
            let outcome = elements.matching(NSPredicate(
                format: "identifier IN %@", ["notes-editor", "import-error", "notes-missing-times"] as NSArray
            )).firstMatch
            guard outcome.waitForExistence(timeout: 105), outcome.identifier == "notes-editor" else {
                capture(screenshot + "Failure")
                let issue = elements["notes-last-issue"].firstMatch
                let detail = issue.exists ? issue.label : (outcome.exists ? outcome.label : "等待超时")
                XCTFail("Whisper 未完成 \(name) 转写，\(detail)")
                return ""
            }
            capture(screenshot)
            let text = try XCTUnwrap(outcome.value as? String)
            XCTAssertTrue(text.contains("## 时间轴"))
            XCTAssertNotNil(text.range(of: #"- \*\*00:0[0-4]\*\* "#, options: .regularExpression))
            let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
            let expected = ["sky", "blue", "grass", "green", "sun", "shining", "today"]
            XCTAssertGreaterThanOrEqual(words.intersection(expected).count, 4)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
            return text
        }
        _ = try checkTranscript("ITBSpeech.m4a", "Recording")
        tap(app.navigationBars["笔记与转写"].buttons["新建"].firstMatch)
        tap(app.buttons["清除并新建"].firstMatch)
        // Also require real video extraction, resampling and downmix. The
        // 44.1 kHz stereo test movie carries speech in the right channel only.
        let text = try checkTranscript("ITBSpeechVideo.mp4", "Movie")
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
