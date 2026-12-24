#if targetEnvironment(simulator)
import XCTest

final class FileImportTests: XCTestCase {
    @MainActor
    func testPDFThroughFiles() {
        checkImport("01-Pages")
    }

    @MainActor
    func testPDFThroughSystemFolderGrant() {
        checkImport("01-Pages", selectDirectory: true)
    }

    @MainActor
    func testNotesFromTextThroughFiles() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]))
    }

    @MainActor
    func testNotesFromTextThroughSystemFolderGrant() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]), selectDirectory: true)
    }

    @MainActor
    func testNotesFromWordThroughFiles() {
        checkImport("03-Word", in: .notes(["海岸观察记录"]))
    }

    @MainActor
    func testNotesFromPDFThroughFiles() {
        checkImport("01-Pages", in: .notes(["NORTH COAST", "LIGHTHOUSE"]))
    }

    @MainActor
    func testWirelessDrivePasteWithoutSystemPicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-paste-fixture"]
        app.launch()
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        let controls = app.descendants(matching: .any)
        let entry = controls["tool-无线 U 盘"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let paste = controls["import-paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 12))
        let summary = controls["drive-summary"].firstMatch
        XCTAssertFalse(summary.exists)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                             object: paste)], timeout: 12)
        if !paste.isHittable { app.swipeUp() }
        paste.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 25))
        XCTAssertFalse(controls["import-error"].firstMatch.exists)
        XCTAssertTrue(app.buttons["取消共享"].firstMatch.exists)
        XCTAssertTrue(app.buttons["开启临时会话"].firstMatch.isEnabled)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-Drive-Paste"
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testWirelessDriveThroughFiles() {
        checkImport("03-Word", in: .drive)
    }

    @MainActor
    func testZemaxThroughFiles() {
        checkImport("05-Zemax", in: .zemax)
    }

    @MainActor
    func testZemaxThroughHostedFolderAndCodeVWithSameGrant() {
        checkImport("05-Zemax", in: .zemax, selectDirectory: true)
    }

    private enum Destination: Equatable {
        case pdf, notes([String]), drive, zemax
    }

    @MainActor
    private func checkImport(_ filename: String, in destination: Destination = .pdf, selectDirectory: Bool = false) {
        continueAfterFailure = false
        let name: String, tool: String, importID: String
        switch destination {
        case .pdf: (name, tool, importID) = ("PDF", "PDF 工具", "pdf-import")
        case .notes: (name, tool, importID) = ("Notes", "笔记与转写", "notes-import")
        case .drive: (name, tool, importID) = ("Drive", "无线 U 盘", "drive-import")
        case .zemax: (name, tool, importID) = ("Zemax", "光学文件", "optics-import")
        }
        let zemax = destination == .zemax
        let hostedOptics = zemax && selectDirectory
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-picker-fixture"]
        if hostedOptics { app.launchArguments.append("-itb-hosted-filter") }
        app.launch()

        func capture(_ stage: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            let screen = selectDirectory ? "Folder" : name
            attachment.name = "iToolbox-Files-\(screen)-\(filename)-\(stage)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func fail(_ message: String) {
            capture("Failure")
            XCTFail(message)
        }
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any)[id].firstMatch
        }
        func tap(_ control: XCUIElement) {
            XCTAssertTrue(control.waitForExistence(timeout: 15))
            if !control.isHittable { app.swipeUp() }
            XCTAssertTrue(control.isHittable && control.isEnabled)
            control.tap()
        }

        tap(app.tabBars.buttons[zemax ? "工具" : "文件"].firstMatch)
        tap(element("tool-" + tool))
        if zemax {
            tap(app.buttons.matching(NSPredicate(
                format: "identifier == 'optics-zemax' OR label == 'Zemax'")).firstMatch)
        }
        // A file name in the system sheet is not evidence of a completed copy.
        let outgoing = app.buttons.matching(NSPredicate(format: "label == %@", "取消共享"))
        let result: XCUIElement
        switch destination {
        case .pdf: result = element("pdf-page-2")
        case .notes: result = element("notes-editor")
        case .drive: result = outgoing.firstMatch
        case .zemax: result = element("optics-summary")
        }
        XCTAssertFalse(result.exists, "导入前工作区必须为空")
        let importer = element(selectDirectory && !hostedOptics ? "import-folder" : importID)
        func beginImport() {
            tap(importer)
            if hostedOptics { tap(element("import-select-directory")) }
        }
        let error = element("import-error")
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", filename)).firstMatch
        // Match only the system picker's navigation control, never an app action.
        let open = app.navigationBars.buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(打开|Open|选取|Choose|选择|Select|添加|Add|完成|Done)(\s*[（(]?[0-9]+.*)?$"#))
            .firstMatch

        func ready(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            let predicate = NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true")
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: item)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }

        @discardableResult
        func choose(_ labels: [String], in query: XCUIElementQuery, timeout: TimeInterval = 3) -> Bool {
            let titles = labels as NSArray
            let item = query.matching(NSPredicate(format: "label IN %@ OR identifier IN %@", titles, titles)).firstMatch
            // A remote accessibility snapshot can take longer than the old
            // two-second predicate timeout, even when Browse is on screen.
            guard item.waitForExistence(timeout: timeout) else { return false }
            guard (item.isEnabled && item.isHittable) || ready(item, timeout: timeout) else { return false }
            item.tap()
            return true
        }

        func showFile() -> Bool {
            let folderPredicate = NSPredicate(format: "label BEGINSWITH[c] %@", "ITBFiles")
            let currentFolder = app.navigationBars.descendants(matching: .any).matching(folderPredicate).firstMatch
            if selectDirectory && currentFolder.waitForExistence(timeout: 4) { return true }
            if ready(file, timeout: 5) { return true }
            // Allow for the first-run Files introduction. The picker may use
            // the simulator language instead of the host app's language.
            for _ in 0..<2 {
                guard choose(["继续", "Continue", "开始使用", "Get Started"], in: app.buttons) else { break }
                if ready(file, timeout: 3) { return true }
            }
            let folder = app.cells.matching(folderPredicate).firstMatch
            // Recents is empty on a new phone. Follow real Files controls to
            // the other app's directory. Re-evaluate after each transition,
            // not just once during the extension's first snapshot.
            let browse = ["浏览", "Browse"]
            let local = ["我的iPhone", "我的 iPhone", "On My iPhone"]
            for _ in 0..<3 {
                if currentFolder.exists || file.exists { break }
                if folder.exists && ready(folder, timeout: 6) {
                    folder.tap()
                    break
                }
                if !choose(browse, in: app.tabBars.buttons, timeout: 10) {
                    choose(browse, in: app.buttons, timeout: 5)
                }
                if currentFolder.exists || file.exists { break }
                if !folder.waitForExistence(timeout: 4) {
                    let items = app.descendants(matching: .any)
                    if !choose(local, in: items, timeout: 6) {
                        choose(browse, in: app.navigationBars.buttons)
                        choose(local, in: items, timeout: 6)
                    }
                }
                if ready(folder, timeout: 10) {
                    folder.tap()
                    break
                }
            }
            if selectDirectory && currentFolder.waitForExistence(timeout: 8) { return true }
            return ready(file, timeout: 20)
        }

        func reopenPicker() -> Bool {
            // Only restart a pending system sheet. Never clear an app error
            // or substitute a folder grant, paste or a pre-authorized URL.
            guard !error.exists, !result.exists, !(importer.exists && importer.isHittable) else { return false }
            if !choose(["取消", "Cancel", "关闭", "Close"], in: app.navigationBars.buttons) {
                let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
                let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                top.press(forDuration: 0.1, thenDragTo: bottom)
            }
            // Cancelling a nested directory picker returns to the hosted
            // browser rather than to the tool's initial import button.
            let retry = hostedOptics ? element("import-select-directory") : importer
            guard ready(retry, timeout: 15), !file.exists, !error.exists, !result.exists else { return false }
            retry.tap()
            return showFile()
        }

        func retrySingleFile() -> Bool {
            // Some Files versions expose multiple cells while replacing a
            // cached Quick Look thumbnail. Stay inside the same system sheet
            // and directory, but request a list row instead of that thumbnail.
            let buttons = app.navigationBars.buttons
            let more = buttons.matching(NSPredicate(format: "label MATCHES[c] %@",
                #"^(更多|更多操作|更多选项|More|More Actions|More Options)$"#)).firstMatch
            if file.frame.height > 75, more.exists, more.isHittable {
                more.tap()
                let choices = app.descendants(matching: .any)
                let list = choices.matching(NSPredicate(format: "label MATCHES[c] %@",
                    #"^(列表|列表显示|以列表显示|List|As List|List View)$"#)).firstMatch
                if ready(list, timeout: 5) {
                    list.tap()
                } else {
                    capture("ViewOptions")
                    // Tap the empty part of this test directory to dismiss
                    // the menu. Never dismiss an app error or system alert.
                    guard !app.alerts.firstMatch.exists, !error.exists else { return false }
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.76)).tap()
                }
            }
            guard ready(file, timeout: 8) else { return false }
            let folder = app.navigationBars.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH[c] %@", "ITBFiles")).firstMatch
            guard folder.exists else { return false }
            let frame = file.frame
            guard app.frame.contains(frame), frame.width > 0, frame.height > 0 else { return false }
            let listRow = frame.height <= 75
            capture(listRow ? "ListRow" : "FileName")
            // Tap the text, beneath an icon or to the right of a list preview.
            let target = CGVector(dx: frame.minX - app.frame.minX + frame.width * (listRow ? 0.36 : 0.50),
                                  dy: frame.minY - app.frame.minY + frame.height * (listRow ? 0.50 : 0.70))
            app.coordinate(withNormalizedOffset: .zero).withOffset(target).tap()
            return true
        }

        func verifyDocument() {
            switch destination {
            case .notes(let expectedText):
                let text = result.value as? String ?? ""
                for marker in expectedText { XCTAssertTrue(text.contains(marker), "笔记缺少正文 \(marker)") }
            case .pdf:
                XCTAssertTrue(element("pdf-page-1").exists)
                XCTAssertFalse(element("pdf-page-3").exists)
            case .zemax:
                XCTAssertTrue(result.label.contains("Zemax") && result.label.contains("4 个面"), result.label)
            case .drive:
                break // The outgoing list is checked separately.
            }
        }

        beginImport()
        if !showFile() {
            // A cold launch can leave an empty sheet before any file was tapped.
            capture("ColdStart")
            guard reopenPicker() else { return fail("重试后系统选取器仍未显示 \(filename)") }
        }
        capture("Picker")
        if selectDirectory {
            guard ready(open, timeout: 10) else { return fail("系统未提供选取当前目录的操作") }
            open.tap()
            // Scope any system permission prompt to this synthetic directory.
            let alert = app.alerts.firstMatch
            if alert.waitForExistence(timeout: 3),
               alert.staticTexts.allElementsBoundByIndex.contains(where: { $0.label.contains("ITBFiles") }) {
                choose(["允许", "Allow", "打开", "Open"], in: alert.buttons)
            }
            func row(_ name: String) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            }
            let notes: Bool
            if case .notes = destination { notes = true } else { notes = false }
            let document = row(filename + (zemax ? ".zmx" : notes ? ".txt" : ".pdf"))
            guard ready(document, timeout: 25) else { return fail("系统文件夹选择后未进入应用内筛选列表") }
            XCTAssertEqual(row("01-Pages.pdf").exists, !zemax)
            XCTAssertEqual(row("02-Scan.pdf").exists, !zemax)
            XCTAssertEqual(row("03-Word.docx").exists, notes)
            XCTAssertEqual(row("04-Windows.txt").exists, notes)
            XCTAssertEqual(row("05-Zemax.zmx").exists, zemax)
            XCTAssertFalse(row("06-CodeV.seq").exists)
            capture("Filtered")
            document.tap()
            if destination == .pdf { tap(app.buttons["导入已选的 1 项"].firstMatch) }
            guard ready(result, timeout: 20) else { return fail("从外部目录选择后未读到文件") }
            verifyDocument()
            XCTAssertFalse(error.exists)
            capture("Imported")
            if hostedOptics {
                // Reuse the granted directory, but rebuild its file list for
                // CODE V without granting access or dragging in a new file.
                tap(app.buttons["重新选择"].firstMatch)
                tap(app.buttons.matching(NSPredicate(
                    format: "identifier == 'optics-codev' OR label == 'CODE V'")).firstMatch)
                tap(importer)
                let seq = row("06-CodeV.seq")
                guard ready(seq, timeout: 25) else { return fail("CODE V 没有复用已授权目录") }
                for hidden in ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt", "05-Zemax.zmx"] {
                    XCTAssertFalse(row(hidden).exists, "CODE V 筛选列表不应包含 " + hidden)
                }
                capture("CodeV-Filtered")
                seq.tap()
                guard ready(result, timeout: 20) else { return fail("未读取选中的 SEQ") }
                XCTAssertTrue(result.label.contains("CODE V") && result.label.contains("4 个面"), result.label)
                XCTAssertFalse(error.exists)
                capture("CodeV-Imported")
            }
            return
        }
        if zemax {
            // Some Files releases expose grey rows as enabled to accessibility.
            // If a row appears actionable, try a real tap. Files must remain on
            // the ZMX choice and must not return that file to the application.
            let folder = app.navigationBars.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH[c] %@", "ITBFiles")).firstMatch
            guard folder.waitForExistence(timeout: 8) else { return fail("未打开混合格式样本目录") }
            for other in ["06-CodeV", "01-Pages"] {
                let row = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", other)).firstMatch
                guard row.exists, row.isEnabled, row.isHittable else { continue }
                let couldConfirm = open.exists && open.isEnabled && open.isHittable
                let frame = row.frame
                let offset = CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)
                app.coordinate(withNormalizedOffset: .zero).withOffset(offset).tap()
                guard ready(file, timeout: 8), !result.exists, !error.exists,
                      couldConfirm || !(open.exists && open.isEnabled && open.isHittable) else {
                    return fail("Zemax 选择器允许选择 \(other)")
                }
            }
            capture("Filtered")
        }
        print("Synthetic Files selection \(filename), visible frame \(file.frame), viewport \(app.frame)")
        file.tap()
        // The default drive importer returns on the first tap, like Notes.
        // Allow the app to finish copying even when Files has no Open button.
        let singleSelection = destination != .pdf
        // Some hosts force multi-select for all formats. Prefer the picker
        // confirmation over tapping an already selected cell a second time.
        if ready(open, timeout: singleSelection ? 3 : 20) {
            capture("Selected")
            open.tap()
        } else if !singleSelection && !result.exists {
            return fail("选中 \(filename) 后系统「打开」按钮不可操作")
        }

        // A visible document in the system sheet is never an import result.
        // Retry the actual user action only if that sheet is still active.
        if !ready(result, timeout: 25) {
            guard !error.exists else { return fail("应用报告 \(filename) 导入失败") }
            if file.exists && file.isHittable {
                capture("Retry")
                if ready(open, timeout: 5) {
                    open.tap()
                } else if singleSelection {
                    // In single-select Files a stalled icon can ignore both a
                    // cell tap and a thumbnail tap. Start one fresh picker and
                    // locate the same named document again before retrying.
                    guard reopenPicker() else { return fail("无法在系统选取器中重新定位 \(filename)") }
                    capture("Reopened")
                    guard retrySingleFile() else { return fail("无法在系统目录中选取 \(filename) 的文件名") }
                    if ready(open, timeout: 5) { open.tap() }
                } else {
                    return fail("系统未保留选中状态或「打开」按钮不可用")
                }
                guard ready(result, timeout: 25) else { return fail("重新选取 \(filename) 后仍未出现导入结果") }
            } else if !ready(result, timeout: 15) {
                // The picker may have closed while XCTest was taking its last
                // remote snapshot. Require the app's result and verify it below.
                return fail(importer.exists && importer.isHittable ? "已返回应用但没有导入结果" : "系统文件选取超时")
            }
        }
        XCTAssertFalse(error.exists, "单文件导入不应报告错误")
        capture("Imported")
        if destination == .drive {
            let selected = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", filename + ".docx")).firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 8), "下载列表中缺少所选的 Word 文件")
            XCTAssertEqual(outgoing.count, 1, "只能准备本次选中的文件")
            let start = app.buttons["开启临时会话"].firstMatch
            XCTAssertTrue(start.exists && start.isEnabled, "准备完毕后仍应等待用户手动开启会话")
            XCTAssertFalse(app.buttons["停止传输"].firstMatch.exists)
            result.tap()
            let gone = NSPredicate(format: "exists == false")
            wait(for: [XCTNSPredicateExpectation(predicate: gone, object: result),
                       XCTNSPredicateExpectation(predicate: gone, object: selected)], timeout: 10)
            XCTAssertTrue(importer.isEnabled)
        } else {
            verifyDocument()
        }
    }
}
#endif
