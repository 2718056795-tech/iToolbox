#if targetEnvironment(simulator)
import UIKit
import XCTest

final class TableExtractorTests: XCTestCase {
    // XCTest can return from typeText while the software keyboard is still
    // delivering the second digit. Observe the same field without typing again.
    @MainActor
    private func enterDigits(_ digits: String, in field: XCUIElement, app: XCUIApplication,
                             file: StaticString = #filePath, line: UInt = #line) -> String? {
        guard let original = field.value as? String, !original.contains(digits) else {
            failInteraction(in: app, name: "iToolbox-Table-UnexpectedInitialValue",
                            reason: "单元格初始内容不符合样本", file: file, line: line)
            return nil
        }
        field.typeText(digits)
        let received = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", digits),
                                                object: field)
        guard XCTWaiter.wait(for: [received], timeout: 10) == .completed,
              let value = field.value as? String, value.contains(digits) else {
            failInteraction(in: app, name: "iToolbox-Table-IncompleteEntry",
                            reason: "单次输入后未读到完整数字", file: file, line: line)
            return nil
        }
        return value
    }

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

    // The review sheet animates and its source preview is inserted asynchronously.
    // Observe three matching layouts, with the diagnostic screenshot between samples.
    @MainActor
    private func reviewCSVPoint(_ csv: XCUIElement, picker: XCUIElement?, bar: XCUIElement,
                                field: XCUIElement, in app: XCUIApplication) -> XCUICoordinate? {
        func layout() -> [CGRect]? {
            guard csv.exists, csv.isHittable, csv.isEnabled else { return nil }
            let button = csv.frame
            guard !button.isEmpty, app.frame.contains(button) else { return nil }
            guard let picker else { return [button] }
            guard picker.exists, picker.isEnabled, bar.exists, field.exists else { return nil }
            let bounds = picker.frame, navigation = bar.frame, cell = field.frame
            // CSV is the middle of XLSX / CSV / Word. Verify the control's center
            // is inside that segment and clear of the navigation bar and grid.
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            guard button.insetBy(dx: 2, dy: 2).contains(center),
                  navigation.maxY < center.y, center.y < cell.minY else { return nil }
            return [bounds, button, navigation, cell]
        }

        let deadline = Date().addingTimeInterval(picker == nil ? 8 : 15)
        var previous: [CGRect]?
        var before: XCUIScreenshot?
        repeat {
            let current = layout()
            if let current, current == previous, let bounds = current.first {
                if let before {
                    let shot = XCTAttachment(screenshot: before)
                    shot.name = "iToolbox-Table-ReviewBeforeCSV"
                    shot.lifetime = .deleteOnSuccess
                    add(shot)
                    // Use the checked screen position, independent of the AX activation point.
                    let window = app.frame
                    return app.coordinate(withNormalizedOffset: .zero).withOffset(
                        CGVector(dx: bounds.midX - window.minX, dy: bounds.midY - window.minY))
                }
                before = XCUIScreen.main.screenshot()
            } else {
                before = nil
            }
            previous = current
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        } while Date() < deadline
        failInteraction(in: app, name: "iToolbox-Table-ReviewCSVUnsettled",
                        reason: "CSV 点击位置未稳定，未发送点击。末次布局 \(String(describing: previous))")
        return nil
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
        let picker = app.segmentedControls.containing(.button, identifier: "XLSX").firstMatch
        let excel = picker.buttons["XLSX"].firstMatch
        let numeric = app.switches["table-calculate-rates"].firstMatch
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '输出格式' OR label == 'XLSX'")).firstMatch
        let menuSelection = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH '输出格式' AND (value == 'CSV' OR label CONTAINS 'CSV')")).firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            bar.exists && numeric.exists && (picker.exists || menu.exists)
        }, object: app)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed else {
            return failInteraction(in: app, name: "iToolbox-Table-ReviewFormatMissing",
                                   reason: "核对页未显示默认 XLSX 格式和数值转换开关")
        }
        let tabs = picker.exists
        let csv = tabs ? picker.buttons["CSV"].firstMatch : menuItem(in: app, identifier: "CSV", label: "CSV")
        if !tabs {
            guard !csv.exists, !menuSelection.exists, menu.isEnabled, menu.isHittable else {
                return failInteraction(in: app, name: "iToolbox-Table-ReviewMenuUnavailable",
                                       reason: "输出格式菜单无法点按或 CSV 已出现")
            }
            menu.tap()
        }

        guard let target = reviewCSVPoint(csv, picker: tabs ? picker : nil, bar: bar, field: field, in: app) else {
            return
        }
        if tabs && !(excel.exists && excel.isSelected && csv.exists && !csv.isSelected && numeric.exists) {
            return failInteraction(in: app, name: "iToolbox-Table-ReviewUnexpectedFormat",
                                   reason: "切换前应仅选中默认 XLSX，并显示数值转换开关")
        }
        let point = target.screenPoint
        guard csv.exists, csv.frame.insetBy(dx: 2, dy: 2).contains(point) else {
            return failInteraction(in: app, name: "iToolbox-Table-ReviewCSVMoved",
                                   reason: "点击位置已离开 CSV 分段，未发送点击。目标 \(point)")
        }
        target.tap()
        // Before editing starts only XLSX shows the numeric conversion switch.
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let selected = tabs ? csv.exists && csv.isSelected && excel.exists && !excel.isSelected : menuSelection.exists
            return selected && !numeric.exists
        }, object: app)
        guard XCTWaiter.wait(for: [chosen], timeout: 8) == .completed else {
            let state = tabs ? "CSV 选中 \(csv.exists && csv.isSelected)，XLSX 选中 \(excel.exists && excel.isSelected)"
                             : "菜单选中 CSV \(menuSelection.exists)"
            return failInteraction(in: app, name: "iToolbox-Table-ReviewCSVNotSelected",
                                   reason: "单击 \(point) 后未确认 CSV。\(state)，数值开关存在 \(numeric.exists)")
        }
        guard let original = field.value as? String, original.lowercased() == "coffee" else {
            return XCTFail("未找到样例表格的 Coffee 单元格")
        }
        field.tap()
        guard settledPoint(field, in: app) != nil else { return }
        let textStart = field.frame.minX
        let focused = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        focused.name = "iToolbox-Table-ReviewFocused"
        focused.lifetime = .keepAlways
        add(focused)
        guard let edited = enterDigits("99", in: field, app: app) else { return }
        guard edited.count == original.count + 2,
              edited.replacingOccurrences(of: "99", with: "") == original else {
            return failInteraction(in: app, name: "iToolbox-Table-IncorrectEntry",
                                   reason: "单元格原文被覆盖或数字重复输入")
        }
        let entry = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        entry.name = "iToolbox-Table-ReviewEdited"
        entry.lifetime = .keepAlways
        add(entry)
        XCTAssertEqual(field.frame.minX, textStart, accuracy: 1, "清除核对标记时文字起点不应左右移动")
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

        // Opening the export is not a save. The native Back action must
        // reveal exactly the same edit and format, with discard protection.
        let preview = app.navigationBars["预览"].firstMatch
        let saveButton = controls["save"].firstMatch
        tap(controls["table-confirm-export"].firstMatch)
        if alert.buttons["按当前内容导出"].firstMatch.waitForExistence(timeout: 3) {
            alert.buttons["按当前内容导出"].firstMatch.tap()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        let csvFile = controls.matching(NSPredicate(
            format: "label CONTAINS[c] '.csv' AND label != '.csv'")).firstMatch
        XCTAssertTrue(csvFile.waitForExistence(timeout: 8), "导出预览缺少 CSV 文件")
        XCTAssertTrue(saveButton.waitForExistence(timeout: 8) && saveButton.isHittable)
        XCTAssertFalse(controls["table-review-done"].firstMatch.exists)
        let exportPreview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        exportPreview.name = "iToolbox-Table-WorkflowCSV"
        exportPreview.lifetime = .keepAlways
        add(exportPreview)
        // The CSV preview has one toolbar button before it has been saved.
        let back = preview.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable)
        back.tap()
        waitUntilGone(preview)
        XCTAssertTrue(field.waitForExistence(timeout: 8) && field.isHittable)
        XCTAssertEqual(field.value as? String, edited)
        XCTAssertTrue(tabs ? csv.isSelected : menuSelection.exists)
        confirmDiscardOffered()
        discard.tap()
        waitUntilGone(discard)
        waitUntilGone(bar)
        XCTAssertFalse(field.exists)
        let process = app.buttons["process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout: 8) && process.isEnabled && process.isHittable)
    }

    @MainActor
    private func openStandaloneTable(largeText: Bool = false) -> XCUIApplication {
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
        return app
    }

    // Scroll along the margin so the nested table doesn't consume the gesture.
    @MainActor
    private func revealTableItem(_ item: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        for _ in 0..<6 where !item.isHittable {
            let down = item.frame.midY < app.frame.midY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: down ? 0.3 : 0.7))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: down ? 0.7 : 0.3))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(item.isEnabled && item.isHittable)
    }

    @MainActor
    func testStandaloneTableBackProtectsEditsUntilSaveOrExplicitDiscard() {
        let app = openStandaloneTable()
        let controls = app.descendants(matching: .any)
        let bar = app.navigationBars["提取表格"].firstMatch
        let back = bar.buttons["table-back"].firstMatch
        let cell = controls["table-cell-1-0"].firstMatch
        let saved = controls["table-saved"].firstMatch
        let alert = app.alerts.firstMatch
        func gone(_ element: XCUIElement) {
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)],
                 timeout: 8)
        }
        func edit(_ addition: String) -> String {
            revealTableItem(cell, in: app)
            let before = cell.value as? String
            cell.tap()
            let field = alert.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            XCTAssertEqual(field.value as? String, before)
            let submitted: String
            if addition.isEmpty {
                submitted = field.value as? String ?? ""
            } else {
                field.tap()
                guard let value = enterDigits(addition, in: field, app: app) else { return "" }
                submitted = value
            }
            alert.buttons["确定"].firstMatch.tap()
            gone(field)
            XCTAssertEqual(cell.value as? String, submitted)
            return submitted
        }
        XCTAssertTrue(bar.waitForExistence(timeout: 8))
        XCTAssertTrue(cell.waitForExistence(timeout: 10))
        guard let original = cell.value as? String, original.lowercased() == "coffee" else {
            return XCTFail("未找到样例表格的 Coffee 单元格")
        }
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        XCTAssertEqual(edit(""), original)
        XCTAssertEqual(cell.value as? String, original)
        XCTAssertTrue(back.exists)
        let edited = edit("99")
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        // Exercise edge navigation and the full-width back gesture on iOS 26.
        for x in [CGFloat(0.005), 0.18] {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.2))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.2))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(back.exists && back.isHittable)
            XCTAssertEqual(cell.value as? String, edited)
        }
        back.tap()
        let discard = alert.buttons["放弃修改"].firstMatch
        let keep = alert.buttons["继续核对"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 8) && discard.isHittable)
        XCTAssertTrue(keep.waitForExistence(timeout: 5) && keep.isHittable)
        keep.tap()
        gone(discard)
        XCTAssertEqual(cell.value as? String, edited)
        XCTAssertTrue(back.isHittable)
        let save = controls["table-save"].firstMatch
        revealTableItem(save, in: app)
        save.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        XCTAssertTrue(saved.label.contains("Excel") && saved.label.contains("本地副本"))
        XCTAssertTrue(back.exists)
        XCTAssertTrue(bar.exists)
        revealTableItem(cell, in: app)
        XCTAssertEqual(cell.value as? String, edited)
        let changed = edit("77")
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        XCTAssertNotEqual(changed, edited)
        XCTAssertTrue((cell.value as? String ?? "").contains("77"))
        XCTAssertFalse(saved.exists)
        back.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 8) && discard.isHittable)
        discard.tap()
        gone(discard)
        XCTAssertTrue(controls["table-import"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(bar.exists)
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["文件"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    private func checkExport(_ name: String, largeText: Bool = false) {
        let app = openStandaloneTable(largeText: largeText)
        let controls = app.descendants(matching: .any)
        func reveal(_ item: XCUIElement) {
            revealTableItem(item, in: app)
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
        if name == "Excel" {
            let numeric = app.switches["table-calculate-rates"].firstMatch
            reveal(numeric)
            XCTAssertEqual(numeric.value as? String, "0")
            guard let target = settledPoint(numeric, in: app, offset: CGVector(dx: 0.92, dy: 0.5)) else { return }
            target.tap()
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: numeric)
            let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: saved)
            guard XCTWaiter.wait(for: [enabled, cleared], timeout: 10) == .completed else {
                return failInteraction(in: app, name: "iToolbox-Table-NumberFormatFailed",
                                       reason: "启用金额转换后应清除上次保存状态")
            }
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-Table-Currency"
            shot.lifetime = .keepAlways
            add(shot)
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
        // The enclosing sheet can inherit the same identifier. Only the
        // TextView owns the keyboard even after tapping its visible wrapper.
        let editor = app.textViews["table-cell-editor"].firstMatch
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            alert.exists || editor.exists
        }, object: app)
        wait(for: [opened], timeout: 8)
        let sheet = editor.exists
        if largeText { XCTAssertTrue(sheet) }
        let field = sheet ? editor : alert.textFields.firstMatch
        XCTAssertTrue(field.isHittable)
        field.tap()
        guard let edited = enterDigits("99", in: field, app: app) else { return }
        let confirm = sheet ? app.navigationBars.buttons["确定"].firstMatch : alert.buttons["确定"].firstMatch
        if largeText {
            let bar = app.navigationBars["第 1 行 · 第 1 列"].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            bar.swipeDown()
            XCTAssertTrue(editor.exists && confirm.isHittable)
        }
        confirm.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)],
             timeout: 8)
        XCTAssertEqual(cell.value as? String, edited)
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
