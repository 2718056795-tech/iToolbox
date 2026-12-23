#if targetEnvironment(simulator)
import XCTest

final class DeviceSummaryTests: XCTestCase {
    @MainActor
    func testGenerateDeviceSummaryAndRestoreOriginal() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // The fixture supplies the timeline only. Generation uses the system model.
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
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

        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        find("tool-Markdown 笔记").tap()
        let editor = find("notes-editor")
        let original = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(original.contains("沿海岸步道向北。"))
        XCTAssertTrue(original.contains("01:26") && original.contains("傍晚抵达灯塔"))
        XCTAssertFalse(original.contains("## 本机 AI 摘要"))

        let restoreTitle = "恢复生成前的原文"
        let restore = app.buttons[restoreTitle].firstMatch
        func skipIfUnchanged(_ reason: String) throws {
            guard editor.waitForExistence(timeout: 8), editor.value as? String == original, !restore.exists else {
                capture("iToolbox-DeviceSummary-UnexpectedEdit")
                return XCTFail("模型不可用时应完整保留原文")
            }
            let note = XCTAttachment(string: reason)
            note.name = "本机摘要未测原因"
            note.lifetime = .keepAlways
            add(note)
            throw XCTSkip("本机摘要生成与还原未测。\(reason)")
        }

        let generate = app.buttons["notes-generate-summary"].firstMatch
        if !generate.waitForExistence(timeout: 5) {
            find("notes-resources").tap()
            let state = find("notes-ai-status").label
            capture("iToolbox-DeviceSummary-Unavailable")
            find("notes-resources-close").tap()
            guard !state.isEmpty, state != "已就绪" else {
                return XCTFail("没有显示生成按钮，模型状态为「\(state)」")
            }
            return try skipIfUnchanged(state)
        }

        XCTAssertTrue(generate.isEnabled && generate.isHittable)
        generate.tap()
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
            let unavailableOrRefused = [
                "本机摘要需要 iOS 26", "系统未向此设备提供 Apple 智能", "开启 Apple 智能",
                "查看模型状态", "请检查系统版本和 Apple 智能支持的语言", "Apple 智能与 Siri」中检查可用性",
                "本机模型尚不支持这段文字的语言", "本机模型无法为这段内容生成摘要"
            ]
            guard unavailableOrRefused.contains(where: { message.contains($0) }) else {
                return XCTFail("出现未预期的摘要错误。\(message)")
            }
            alert.buttons["好"].firstMatch.tap()
            return try skipIfUnchanged(message)
        }

        let heading = "## 本机 AI 摘要\n\n"
        let tail = "\n\n---\n\n" + original
        let generated = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "value BEGINSWITH %@ AND value ENDSWITH %@", heading, tail), object: editor)
        wait(for: [generated], timeout: 8)
        let result = try XCTUnwrap(editor.value as? String)
        let body = result.dropFirst(heading.count).dropLast(tail.count)
        XCTAssertTrue(body.contains { !$0.isWhitespace }, "本机模型未生成摘要正文")
        capture("iToolbox-DeviceSummary")

        XCTAssertTrue(restore.isHittable && restore.isEnabled)
        restore.tap()
        let confirm = app.buttons["恢复原文"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original), object: editor)
        wait(for: [restored], timeout: 8)
        XCTAssertEqual(editor.value as? String, original)
        XCTAssertFalse(restore.exists)
    }
}
#endif
