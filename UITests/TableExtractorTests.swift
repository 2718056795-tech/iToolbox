#if targetEnvironment(simulator)
import XCTest

final class TableExtractorTests: XCTestCase {
    @MainActor
    func testReadTableEditAndShareCSV() {
        checkExport(excel: false)
    }

    @MainActor
    func testReadTableEditAndShareExcel() {
        checkExport(excel: true)
    }

    @MainActor
    private func checkExport(excel: Bool) {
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
        let format = app.segmentedControls.buttons[excel ? "Excel (.xlsx)" : "CSV"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        if !excel { format.tap() }
        XCTAssertTrue(format.isSelected)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = excel ? "iToolbox-Table-Excel" : "iToolbox-Table"
        image.lifetime = .keepAlways
        add(image)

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
        controls["table-export"].firstMatch.tap()
        let share = controls.matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 25))
    }
}
#endif
