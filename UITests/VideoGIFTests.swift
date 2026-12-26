#if targetEnvironment(simulator)
import XCTest

final class VideoGIFTests: XCTestCase {
    @MainActor
    func testTrimGeneratePreviewSaveAndAdjustVideoGIF() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-gif-fixture"]
        app.launch()

        func find(_ id: String, timeout: TimeInterval = 15) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            if !item.waitForExistence(timeout: timeout) {
                let errors = ["import-error", "gif-playback-error", "images-save-error"]
                let error = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "identifier IN %@", errors as NSArray)).firstMatch
                XCTFail("未显示 \(id)。\(error.exists ? error.label : "未收到完成反馈")")
            }
            return item
        }

        func reveal(_ item: XCUIElement) {
            // Scroll along the margin to avoid changing either trim slider.
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.66))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.41))
            for _ in 0..<5 {
                if item.isHittable { return }
                let above = item.frame.midY < app.frame.midY
                (above ? upper : lower).press(forDuration: 0.08, thenDragTo: above ? lower : upper,
                                              withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(item.isHittable, "无法显示 \(item.identifier)")
        }

        func tap(_ item: XCUIElement) {
            reveal(item)
            XCTAssertTrue(item.isEnabled, "无法操作 \(item.identifier)")
            item.tap()
        }

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "iToolbox-" + name
            image.lifetime = .keepAlways
            add(image)
        }

        func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
        }

        func rate(_ fps: Int) -> XCUIElement {
            let button = app.descendants(matching: .any)["gif-rate"].firstMatch.buttons
                .matching(NSPredicate(format: "label == %@", "\(fps) 帧")).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), "未显示 \(fps) 帧选项")
            return button
        }

        func verifyTrim() {
            for (id, expected) in [("gif-start-slider", "0.10秒"), ("gif-length-slider", "3.80秒")] {
                let slider = app.sliders[id].firstMatch
                XCTAssertTrue(slider.waitForExistence(timeout: 10), "未显示 \(id)")
                XCTAssertEqual(normalized(slider.value as? String ?? ""), expected, "片段参数不符 \(id)")
            }
            XCTAssertTrue(rate(6).isSelected, "应保留 6 帧/秒")
        }

        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        tools.tap()
        tap(find("tool-媒体转换"))
        tap(find("media-视频转 GIF"))
        tap(find("gif-fixture"))
        _ = find("gif-generate", timeout: 45)
        XCTAssertTrue(rate(10).isSelected, "初始帧率应为 10 帧/秒")
        tap(rate(6))
        tap(find("gif-start-more"))
        tap(find("gif-length-less"))
        verifyTrim()
        capture("GIFEditor")

        tap(find("gif-generate"))
        let summary = find("gif-output-summary", timeout: 60)
        XCTAssertTrue(normalized(summary.label).hasPrefix("3.80秒·23帧·"), summary.label)
        let toggle = find("gif-playback-toggle")
        func expectToggle(_ label: String) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: toggle)
            wait(for: [ready], timeout: 6)
        }
        // Reduce Motion can leave the preview on its first frame.
        if toggle.label == "播放 GIF 预览" { tap(toggle) }
        expectToggle("暂停 GIF 预览")
        tap(toggle)
        expectToggle("播放 GIF 预览")
        capture("GIFResult")
        tap(toggle)
        expectToggle("暂停 GIF 预览")

        // The disposable simulator grants add-only Photos access before launch.
        tap(find("images-save"))
        let saved = find("images-saved", timeout: 45)
        XCTAssertTrue(saved.label.contains("已保存 1 张图片到相册"), saved.label)
        XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
        let share = find("gif-share")
        reveal(share)
        XCTAssertTrue(share.isEnabled)
        capture("GIFSaved")

        tap(find("gif-adjust"))
        XCTAssertTrue(find("gif-generate").isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["gif-output-summary"].firstMatch.exists)
        verifyTrim()
        tap(find("gif-previous"))
        XCTAssertTrue(normalized(find("gif-output-summary").label).hasPrefix("3.80秒·23帧·"))
        XCTAssertTrue(find("images-saved").label.contains("已保存 1 张图片到相册"))
        tap(find("gif-adjust"))
        XCTAssertTrue(find("gif-generate").isEnabled)
        verifyTrim()
    }
}
#endif
