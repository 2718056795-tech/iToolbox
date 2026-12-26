#if targetEnvironment(simulator)
import XCTest

final class DeviceSummaryTests: XCTestCase {
    @MainActor
    func testGenerateDeviceSummaryAndRestoreOriginal() throws {
        try checkDigest(.automatic)
    }

    @MainActor
    func testExtractHighlightsOfflineAndRestoreOriginal() throws {
        try checkDigest(.fromSheet)
    }

    @MainActor
    func testMainSummaryButtonWhenAppleIntelligenceIsIneligible() throws {
        try checkDigest(.ineligible)
    }

    private enum Path { case automatic, ineligible, fromSheet }

    @MainActor
    private func checkDigest(_ path: Path) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Only the timeline and, for two tests, the reported eligibility are
        // controlled. All excerpts and any model output come from the app.
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
        if path != .automatic { app.launchArguments.append("-itb-ineligible-fixture") }
        app.launch()

        func find(_ identifier: String) -> XCUIElement {
            let element = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 10), "缺少 \(identifier)")
            return element
        }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }

        // This can be the first launch on a freshly booted simulator.
        // Wait for the actual dashboard and an actionable tab, then require
        // a single tap to reach Files before looking for the note workspace.
        XCTAssertTrue(app.navigationBars["充电"].firstMatch.waitForExistence(timeout: 30))
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: filesTab)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        filesTab.tap()
        guard app.navigationBars["文件"].firstMatch.waitForExistence(timeout: 20) else {
            capture("iToolbox-NotesTab-Failure")
            return XCTFail("点按文件标签后未进入文件页")
        }
        find("tool-笔记与转写").tap()
        let editor = find("notes-editor")
        let original = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(original.contains("沿海岸步道向北。"))
        XCTAssertTrue(original.contains("01:26") && original.contains("傍晚抵达灯塔"))
        XCTAssertFalse(original.contains("## 本机 AI 摘要"))

        let restoreTitle = "恢复生成前的原文"
        let restore = app.buttons[restoreTitle].firstMatch
        if path != .automatic {
            find("notes-resources").tap()
            XCTAssertEqual(find("notes-offline-status").label, "可用")
            XCTAssertEqual(find("notes-ai-status").label, "系统未提供模型")
            capture("iToolbox-OfflineResources")
            if path == .fromSheet {
                find("notes-resource-extract").tap()
            } else {
                find("notes-resources-close").tap()
            }
        }
        if path != .fromSheet {
            let generate = find("notes-generate-summary")
            if !generate.isHittable { app.swipeUp() }
            XCTAssertTrue(generate.isEnabled && generate.isHittable)
            generate.tap()
        }
        let outcome = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR label == %@", restoreTitle, "无法完成操作")
        ).firstMatch
        guard outcome.waitForExistence(timeout: 120) else {
            capture("iToolbox-DeviceSummary-Timeout")
            return XCTFail("等待本机摘要超时")
        }
        let alert = app.alerts.firstMatch
        if alert.exists {
            let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            capture("iToolbox-DeviceSummary-Alert")
            return XCTFail("本机摘要错误。\(message)")
        }

        let model = try XCTUnwrap(editor.value as? String).hasPrefix("## 本机 AI 摘要")
        if path != .automatic { XCTAssertFalse(model) }
        let heading = model ? "## 本机 AI 摘要\n\n" : "## 原文要点\n\n"
        let tail = "\n\n---\n\n" + original
        let generated = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "value BEGINSWITH %@ AND value ENDSWITH %@", heading, tail), object: editor)
        wait(for: [generated], timeout: 25)
        let result = try XCTUnwrap(editor.value as? String)
        let body = result.dropFirst(heading.count).dropLast(tail.count)
        XCTAssertTrue(body.contains { !$0.isWhitespace }, "未能生成正文")
        if !model {
            XCTAssertEqual(String(body), "- **00:02** 沿海岸步道向北。\n- **01:26** 傍晚抵达灯塔，记录日落前的光线。")
            XCTAssertFalse(result.contains("## 本机 AI 摘要"))
        }
        capture(model ? "iToolbox-DeviceSummary" : (path == .automatic ? "iToolbox-AutoDigest" : "iToolbox-Highlights"))

        if !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable && restore.isEnabled)
        restore.tap()
        let confirm = app.buttons["恢复原文"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original), object: editor)
        wait(for: [restored], timeout: 25)
        XCTAssertEqual(editor.value as? String, original)
        XCTAssertFalse(restore.exists)
        if path == .automatic, !model {
            throw XCTSkip("已验证本机摘录与恢复原文。系统未生成 Apple 智能摘要。")
        }
    }
}
#endif
