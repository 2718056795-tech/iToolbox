#if targetEnvironment(simulator)
import XCTest

final class TableExtractorTests: XCTestCase {
    @MainActor
    func testReadTableEditAndShareCSV() {
        checkExport("CSV")
    }

    @MainActor
    func testReadTableEditAndShareExcel() {
        checkExport("Excel")
    }

    @MainActor
    func testReadTableEditAndShareWord() {
        checkExport("Word")
    }

    @MainActor
    func testWorkflowReviewRetainsCorrectionsUntilExplicitDiscard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-table-review-fixture"]
        app.launch()
        let controls = app.descendants(matching: .any)
        func tap(_ control: XCUIElement) {
            for _ in 0..<4 {
                if control.waitForExistence(timeout: 2) && control.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(control.isHittable)
            control.tap()
        }
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        tap(controls["tool-工作流"].firstMatch)
        tap(app.buttons["运行表格核对与导出"].firstMatch)
        tap(controls["process"].firstMatch)
        let field = app.textFields["table-review-0-1-0"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 150))
        field.tap()
        field.typeText("99")
        let bar = app.navigationBars["核对表格"].firstMatch
        let cancel = controls["table-review-cancel"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.swipeDown()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        let keep = app.buttons["继续核对"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        XCTAssertTrue((field.value as? String ?? "").contains("99"))
        cancel.tap()
        let discard = app.buttons["放弃修改"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(controls["process"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    private func checkExport(_ name: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-table-fixture"]
        app.launch()
        let controls = app.descendants(matching: .any)
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        let tool = controls["tool-提取表格"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        if !tool.isHittable { app.swipeUp() }
        tool.tap()
        let outcome = controls.matching(NSPredicate(format:
            "identifier == 'table-size' OR identifier == 'import-error'")).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 150))
        XCTAssertEqual(outcome.identifier, "table-size", outcome.label)
        let coffee = controls["table-cell-1-0"].firstMatch
        XCTAssertTrue(coffee.waitForExistence(timeout: 10))
        XCTAssertTrue((coffee.value as? String ?? "").lowercased().contains("coffee"))
        let format = app.buttons[name == "Excel" ? "Excel (.xlsx)" : name].firstMatch
        let ready = NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true")
        wait(for: [XCTNSPredicateExpectation(predicate: ready, object: format)], timeout: 15)
        let initialY = format.frame.midY
        if name != "Excel" { format.tap() }
        let export = controls["table-export"].firstMatch
        let selection = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: format)
        let label = NSPredicate(format: "label CONTAINS %@ AND isHittable == true", name)
        let output = XCTNSPredicateExpectation(predicate: label, object: export)
        let state = XCTWaiter.wait(for: [selection, output], timeout: 12)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name == "CSV" ? "iToolbox-Table" : "iToolbox-Table-" + name
        image.lifetime = .keepAlways
        add(image)
        XCTAssertEqual(state, .completed, "选中的格式和导出按钮必须一致")
        XCTAssertTrue(format.isSelected)
        XCTAssertEqual(format.frame.midY, initialY, accuracy: 1, "切换格式时选择器不应移动")

        coffee.tap()
        let editor = app.alerts.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let field = editor.textFields.firstMatch
        field.tap()
        field.typeText("99")
        editor.buttons["确定"].tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: editor)],
             timeout: 8)
        XCTAssertTrue((coffee.value as? String ?? "").contains("99"))
        XCTAssertTrue(export.label.contains(name))
        export.tap()
        let share = controls.matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 25))
    }
}
#endif
