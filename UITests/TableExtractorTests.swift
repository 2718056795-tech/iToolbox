#if targetEnvironment(simulator)
import UIKit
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
    func testTableFormatMenuAndFullScreenCellEditor() {
        checkExport("CSV", largeText: true)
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
        let bar = app.navigationBars["核对表格"].firstMatch
        let cancel = bar.buttons["table-review-cancel"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        // Use a non-default format so recreating the sheet cannot pass.
        let csv = app.buttons["CSV"].firstMatch
        let tabs = csv.exists
        let menuSelection = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH '输出格式' AND (value == 'CSV' OR label CONTAINS 'CSV')")).firstMatch
        if tabs {
            csv.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: csv)
            wait(for: [selected], timeout: 8)
        } else {
            let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '输出格式' OR label == 'XLSX'")).firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            menu.tap()
            chooseMenuAction(in: app, item: menuItem(in: app, identifier: "CSV", label: "CSV"),
                             label: "CSV", acknowledgement: menuSelection)
        }
        guard let original = field.value as? String, original.lowercased() == "coffee" else {
            return XCTFail("未找到样例表格的 Coffee 单元格")
        }
        field.tap()
        field.typeText("99")
        guard let edited = field.value as? String, edited.contains("99"),
              edited.replacingOccurrences(of: "99", with: "") == original else {
            return XCTFail("未写入单元格修改")
        }
        bar.swipeDown()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5) && cancel.isHittable)
        XCTAssertEqual(field.value as? String, edited)
        let alert = app.alerts.firstMatch
        let discard = alert.buttons["放弃修改"].firstMatch
        let keep = alert.buttons["继续核对"].firstMatch
        func confirmDiscardOffered() {
            cancel.tap()
            XCTAssertTrue(discard.waitForExistence(timeout: 8) && discard.isHittable)
            XCTAssertTrue(keep.waitForExistence(timeout: 5) && keep.isHittable)
            let question = "放弃未导出的表格修改？"
            XCTAssertTrue(alert.label == question || alert.staticTexts[question].firstMatch.exists)
        }
        confirmDiscardOffered()
        keep.tap()
        func waitUntilGone(_ item: XCUIElement) {
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)],
                 timeout: 8)
        }
        waitUntilGone(discard)
        XCTAssertTrue(field.waitForExistence(timeout: 5) && field.isHittable)
        XCTAssertEqual(field.value as? String, edited)
        XCTAssertTrue(tabs ? csv.isSelected : menuSelection.exists)
        let retained = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        retained.name = "iToolbox-Table-ReviewRetained"
        retained.lifetime = .keepAlways
        add(retained)
        confirmDiscardOffered()
        discard.tap()
        waitUntilGone(discard)
        waitUntilGone(bar)
        XCTAssertFalse(field.exists)
        let process = app.buttons["process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout: 8) && process.isEnabled && process.isHittable)
    }

    @MainActor
    private func checkExport(_ name: String, largeText: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-table-fixture"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityMedium.rawValue]
        }
        app.launch()
        let controls = app.descendants(matching: .any)
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        let tool = controls["tool-提取表格"].firstMatch
        revealDocumentItem(tool, in: app)
        tool.tap()
        let outcome = controls.matching(NSPredicate(format:
            "identifier == 'table-size' OR identifier == 'import-error'")).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 150))
        XCTAssertEqual(outcome.identifier, "table-size", outcome.label)
        // Scroll along the margin so the nested table doesn't consume the gesture.
        func reveal(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 10))
            for _ in 0..<6 where !item.isHittable {
                let down = item.frame.midY < app.frame.midY
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: down ? 0.3 : 0.7))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: down ? 0.7 : 0.3))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(item.isEnabled && item.isHittable)
        }
        let cell = controls[largeText ? "table-cell-0-0" : "table-cell-1-0"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        XCTAssertTrue((cell.value as? String ?? "").lowercased().contains(largeText ? "item" : "coffee"))
        let export = controls["table-export"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 15))
        let saved = controls["table-saved"].firstMatch
        if !largeText && name != "Word" {
            let save = controls["table-save"].firstMatch
            reveal(save)
            save.tap()
            XCTAssertTrue(saved.waitForExistence(timeout: 20))
            XCTAssertTrue(saved.label.contains("Excel") && saved.label.contains("本地副本"))
            XCTAssertFalse(controls["import-error"].firstMatch.exists)
        }
        let title = name == "Excel" ? "Excel (.xlsx)" : name
        let tabs = app.buttons["CSV"].firstMatch.exists && app.buttons["Word"].firstMatch.exists
        if largeText { XCTAssertFalse(tabs) }
        let format = tabs ? app.buttons[title].firstMatch : controls["table-format"].firstMatch
        reveal(format)
        let initialY = format.frame.midY
        let selected: NSPredicate
        if tabs {
            if name != "Excel" { format.tap() }
            selected = NSPredicate(format: "isSelected == true")
        } else {
            if name != "Excel" {
                format.tap()
                let result = app.buttons.matching(NSPredicate(
                    format: "identifier == 'table-export' AND label CONTAINS %@", name)).firstMatch
                chooseMenuAction(in: app, item: menuItem(in: app, identifier: title, label: title),
                                 label: title, acknowledgement: result)
            }
            selected = NSPredicate(format: "value == %@ OR label == %@", title, title)
        }
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: format)], timeout: 12)
        XCTAssertEqual(format.frame.midY, initialY, accuracy: 1, "切换格式时选择器不应移动")
        if name != "Excel" { XCTAssertFalse(saved.exists) }
        reveal(export)
        XCTAssertTrue(export.label.contains(name), "选中的格式和导出按钮必须一致")
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = largeText ? "iToolbox-Table-Large" : (name == "CSV" ? "iToolbox-Table" : "iToolbox-Table-" + name)
        image.lifetime = .keepAlways
        add(image)
        reveal(cell)
        cell.tap()
        let alert = app.alerts.firstMatch
        let editor = controls["table-cell-editor"].firstMatch
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            alert.exists || editor.exists
        }, object: app)
        wait(for: [opened], timeout: 8)
        let sheet = editor.exists
        if largeText { XCTAssertTrue(sheet) }
        let field = sheet ? editor : alert.textFields.firstMatch
        field.tap()
        field.typeText("99")
        let confirm = sheet ? app.navigationBars.buttons["确定"].firstMatch : alert.buttons["确定"].firstMatch
        confirm.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)],
             timeout: 8)
        XCTAssertTrue((cell.value as? String ?? "").contains("99"))
        XCTAssertFalse(saved.exists)
        reveal(export)
        XCTAssertTrue(export.label.contains(name))
        export.tap()
        let share = controls.matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 25))
    }
}
#endif
