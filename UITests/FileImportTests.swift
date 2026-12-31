#if targetEnvironment(simulator)
import XCTest

final class FileImportTests: XCTestCase {
    @MainActor
    func testPDFThroughFiles() {
        checkImport("01-Pages")
    }

    @MainActor
    func testPDFToWordThroughFiles() {
        checkImport("01-Pages", in: .word)
    }

    @MainActor
    func testPDFThroughFilesAfterCancellingOpen() {
        checkImport("01-Pages", cancelBeforeSelection: true)
    }

    @MainActor
    func testPDFThroughHostedFiles() {
        checkImport("01-Pages", hosted: true)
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
    func testNotesFromTextThroughFilesAfterCancellingOpen() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    cancelBeforeSelection: true)
    }

    @MainActor
    func testNotesFromTextThroughHostedDirectButton() {
        // Hosted and standalone layouts now share the same primary action.
        // This still opens Files. Do not grant the test app a folder.
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    hosted: true)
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

    // Run the confirmation default on a fresh launch. Keep all five original
    // single-tap cases above, including the intentional cancel-before-pick.
    @MainActor
    func testNotesFromPDFWithOpen() {
        checkImport("01-Pages", in: .notes(["NORTH COAST", "LIGHTHOUSE"]), confirmedNote: true)
    }

    @MainActor
    func testNotesFromWordWithOpen() {
        checkImport("03-Word", in: .notes(["海岸观察记录"]), confirmedNote: true)
    }

    @MainActor
    func testNotesFromTextWithOpen() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]), confirmedNote: true)
    }

    @MainActor
    func testNotesFromTextThroughHostedWithOpen() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    hosted: true, confirmedNote: true)
    }

    @MainActor
    func testNotesFromTextWithOpenAfterCancellingOpen() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    cancelBeforeSelection: true, confirmedNote: true)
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
    func testTransparentPNGThroughFilesProducesPDF() {
        checkImport("07-Transparent", in: .image)
    }

    @MainActor
    func testZemaxThroughFiles() {
        checkImport("05-Zemax", in: .zemax)
    }

    @MainActor
    func testCodeVThroughHostedFiles() {
        checkImport("06-CodeV", in: .codeV, hosted: true)
    }

    private enum Destination: Equatable {
        case pdf, word, notes([String]), drive, image, zemax, codeV
    }

    @MainActor
    private func checkImport(_ filename: String, in destination: Destination = .pdf, selectDirectory: Bool = false,
                             hosted: Bool = false, cancelBeforeSelection: Bool = false, confirmedNote: Bool = false) {
        continueAfterFailure = false
        let name: String, tool: String, importID: String
        switch destination {
        case .pdf: (name, tool, importID) = (hosted ? "HostedPDF" : "PDF", "PDF 工具", "pdf-import")
        case .word: (name, tool, importID) = ("Word", "PDF 工具", "document-files")
        case .notes:
            name = (hosted ? "Hosted" : "") + (confirmedNote ? "ConfirmedNotes" : "Notes")
            (tool, importID) = ("笔记与转写", "notes-import")
        case .drive: (name, tool, importID) = ("Drive", "无线 U 盘", "drive-import")
        case .image: (name, tool, importID) = ("PNG", "PDF 工具", "media-files")
        case .zemax: (name, tool, importID) = ("Zemax", "光学文件", "optics-import")
        case .codeV: (name, tool, importID) = ("CODE V", "光学文件", "optics-import")
        }
        let optics = destination == .zemax || destination == .codeV
        let notesSelection: Bool
        if case .notes = destination { notesSelection = true } else { notesSelection = false }
        let tapNote = notesSelection && !confirmedNote && !selectDirectory
        let singleNote = tapNote && !cancelBeforeSelection
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-picker-fixture"]
        if hosted { app.launchArguments.append("-itb-hosted-filter") }
        // Use the production preference through NSArgumentDomain, scoped to
        // this process. It must not change the default for a later launch.
        if tapNote { app.launchArguments += ["-noteDocumentOpening", "tap"] }
        app.launch()

        func capture(_ stage: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            let screen = selectDirectory ? "Folder" : cancelBeforeSelection ? name + "-Reopen" : name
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

        tap(app.tabBars.buttons[optics ? "工具" : "文件"].firstMatch)
        tap(element("tool-" + tool))
        if destination == .image { tap(element("pdf-toPDF")) }
        if destination == .word { tap(element("pdf-action-word")) }
        if optics {
            // Wait for the loaded tool's actual action, not a segment moving
            // with the push transition. Check the selected file type *before*
            // opening Files so a missed format change is reported separately.
            let button = app.buttons["optics-import"].firstMatch
            func selectedFormat(_ ext: String) -> Bool {
                let ready = NSPredicate(format: "exists == true AND isHittable == true AND label CONTAINS %@", ext)
                return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: button)],
                                      timeout: 12) == .completed
            }
            guard selectedFormat("ZMX") else { return fail("光学文件入口未就绪") }
            if destination == .codeV {
                let segment = app.segmentedControls.buttons.matching(NSPredicate(
                    format: "identifier == %@ OR label == %@", "optics-codev", name)).firstMatch
                tap(segment)
                guard selectedFormat("SEQ") else { return fail("点击 CODE V 后选择文件按钮没有切换到 SEQ") }
            }
            for id in ["import-folder", "import-direct", "import-paste"] {
                XCTAssertFalse(element(id).exists)
            }
        }
        // A file name in the system sheet is not evidence of a completed copy.
        let outgoing = app.buttons.matching(NSPredicate(format: "label == %@", "取消共享"))
        let result: XCUIElement
        switch destination {
        case .pdf: result = element("pdf-page-2")
        case .notes: result = element("notes-editor")
        case .word: result = element("process")
        case .drive: result = outgoing.firstMatch
        case .image: result = element("media-file-count")
        case .zemax, .codeV: result = element("optics-summary")
        }
        XCTAssertFalse(result.exists, "导入前工作区必须为空")
        let importer = element(selectDirectory ? "import-folder" : importID)
        if destination == .image {
            XCTAssertTrue(importer.waitForExistence(timeout: 12))
            XCTAssertEqual(importer.value as? String, "图片")
        }
        let error = element("import-error")
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", filename)).firstMatch
        let kit = NSPredicate(format: "label BEGINSWITH[c] %@", "ImportCheck")
        let currentFolder = app.navigationBars.descendants(matching: .any).matching(kit).firstMatch
        // Match only the system picker's navigation control, never an app action.
        let open = app.navigationBars.buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(打开|Open|选取|Choose|选择|Select|添加|Add|完成|Done)(\s*[（(]?[0-9]+.*)?$"#))
            .firstMatch

        func ready(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            let predicate = NSPredicate(format: item === result && destination == .image
                ? "exists == true" : "exists == true AND isEnabled == true AND isHittable == true")
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: item)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }

        // Files cells can report an invalid activation point. Existence and a
        // visible frame are enough; the tap itself uses the thumbnail.
        func visible(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            guard item.waitForExistence(timeout: timeout) else { return false }
            let frame = item.frame
            return frame.width > 1 && frame.height > 1 && app.frame.intersects(frame)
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
            let samples = app.cells.matching(kit).firstMatch
            func enterSamples() -> Bool {
                if !currentFolder.exists {
                    guard ready(samples, timeout: 12) else { return false }
                    samples.tap()
                }
                guard currentFolder.waitForExistence(timeout: 12) else { return false }
                if selectDirectory { return true }
                if visible(file, timeout: 12), app.frame.contains(file.frame.centerForImport) { return true }
                // The seventh item can be below the fold in list mode.
                // Only scroll inside the external test directory.
                for _ in 0..<2 where currentFolder.exists {
                    if file.exists && file.frame.midY < app.frame.midY { app.swipeDown() }
                    else { app.swipeUp() }
                    if visible(file, timeout: 4), app.frame.contains(file.frame.centerForImport) { return true }
                }
                return false
            }
            // Recents can display a stale entry with the identical filename.
            // The navigation bar, not a cell, establishes the source folder.
            if currentFolder.exists || samples.exists { return enterSamples() }
            // Allow for the first-run Files introduction. The picker may use
            // the simulator language instead of the host app's language.
            for _ in 0..<2 {
                guard choose(["继续", "Continue", "开始使用", "Get Started"], in: app.buttons) else { break }
                if currentFolder.exists || samples.exists { return enterSamples() }
            }
            let folder = app.cells.matching(folderPredicate).firstMatch
            // Recents is empty on a new phone. Follow real Files controls to
            // the other app's directory. Re-evaluate after each transition,
            // not just once during the extension's first snapshot.
            let browse = ["浏览", "Browse"]
            let local = ["我的iPhone", "我的 iPhone", "On My iPhone"]
            for _ in 0..<3 {
                if currentFolder.exists || samples.exists { break }
                if folder.exists && ready(folder, timeout: 6) {
                    folder.tap()
                    break
                }
                if !choose(browse, in: app.tabBars.buttons, timeout: 10) {
                    choose(browse, in: app.buttons, timeout: 5)
                }
                if currentFolder.exists || samples.exists { break }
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
            return enterSamples()
        }

        func reopenPicker(_ reason: String) -> Bool {
            print("Synthetic Files reopen: reason=\(reason)")
            // Only restart a pending system sheet. Never clear an app error
            // or substitute a folder grant, paste or a pre-authorized URL.
            guard !error.exists, !result.exists, !(importer.exists && importer.isHittable) else { return false }
            if !choose(["取消", "Cancel", "关闭", "Close"], in: app.navigationBars.buttons) {
                let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
                let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                top.press(forDuration: 0.1, thenDragTo: bottom)
            }
            guard ready(importer, timeout: 15), !file.exists, !error.exists, !result.exists else { return false }
            if notesSelection && (reason == "cancel" || (reason == "retry" && !cancelBeforeSelection)) {
                let hint = element("notes-confirm-open")
                guard hint.waitForExistence(timeout: 8), hint.label.contains("打开"),
                      !tapNote || hint.label.contains("选中后确认"),
                      importer.label.contains("重新选择文档") else {
                    fail("取消后未显示下一次选取的打开步骤")
                    return false
                }
                capture(reason == "cancel" ? "OpenHint" : "RetryHint")
            }
            importer.tap()
            return showFile()
        }

        // An icon cell includes its filename, size, time and empty margins.
        // Tap the visible thumbnail itself, not the system cell's default
        // activation point. A list row has its label beside the icon.
        func tapDocument(_ item: XCUIElement, filenameOnly: Bool = false, directNoteTap: Bool = false) -> Bool {
            guard visible(item, timeout: 8), currentFolder.exists else { return false }
            // The thumbnail can appear before Files will accept the tap.
            // Keep one tap, on the same thumbnail, once the cell stops moving.
            // Files cells can report an invalid activation point, so hittable
            // is not required.
            let deadline = Date().addingTimeInterval(12)
            var previous = CGRect.null
            var stableSamples = 0
            func unchanged(_ a: CGRect, _ b: CGRect) -> Bool {
                !a.isNull && !b.isNull && abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
                    && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
            }
            while Date() < deadline, stableSamples < 2 {
                let current = item.frame
                let stable = unchanged(current, previous) && current.width > 1 && current.height > 1
                stableSamples = stable && item.exists && item.isEnabled ? stableSamples + 1 : 0
                previous = current
                if stableSamples < 2 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)) }
            }
            guard stableSamples == 2, currentFolder.exists, item.exists, item.isEnabled,
                  !app.alerts.firstMatch.exists, !error.exists, !result.exists else { return false }
            let frame = item.frame
            let viewport = app.frame
            guard unchanged(frame, previous), viewport.intersects(frame) else { return false }
            let listRow = frame.width > 2 * frame.height
            let point = listRow ? CGVector(dx: 0.36, dy: 0.50)
                                : CGVector(dx: 0.50, dy: filenameOnly ? 0.70 : 0.28)
            let target = CGPoint(x: frame.minX + frame.width * point.dx, y: frame.minY + frame.height * point.dy)
            guard frame.contains(target), viewport.contains(target) else { return false }
            let coordinate = app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: target.x - viewport.minX, dy: target.y - viewport.minY))
            if directNoteTap {
                // Resolve one tap against the actual Files cell when possible.
                // An invalid remote activation point needs the stable screen
                // coordinate instead. Choose before touching, never tap twice.
                let hittable = item.isHittable
                let touch = hittable ? item.coordinate(withNormalizedOffset: point) : coordinate
                let resolved = touch.screenPoint
                print("Files direct target: hittable=\(hittable), resolved=\(resolved), expected=\(target)")
                guard abs(resolved.x - target.x) < 1, abs(resolved.y - target.y) < 1,
                      currentFolder.exists, item.exists, item.isEnabled, !item.isSelected,
                      unchanged(item.frame, frame) else { return false }
                print("Files \(listRow ? "list" : "grid") tap \(resolved)")
                touch.tap()
                return true
            }
            print("Files \(listRow ? "list" : "grid") tap \(target)")
            coordinate.press(forDuration: 0.1)
            return true
        }

        func verifyDocument() {
            switch destination {
            case .notes(let expectedText):
                let text = result.value as? String ?? ""
                for marker in expectedText { XCTAssertTrue(text.contains(marker), "笔记缺少正文 \(marker)") }
            case .word:
                guard !currentFolder.exists, !file.exists else { return fail("系统选择器未关闭") }
                let mode = element("word-mode")
                guard mode.waitForExistence(timeout: 10),
                      mode.label.contains("图文混排") || (mode.value as? String)?.contains("图文混排") == true
                        || app.staticTexts["图文混排"].firstMatch.exists else {
                    return fail("选择 PDF 后未进入图文混排")
                }
                tap(result)
                let docx = element("word-open-export")
                guard docx.waitForExistence(timeout: 35), docx.label.contains(filename + ".docx") else {
                    return fail("未生成可打开的 Word 文档")
                }
                // A title or spinner alone is insufficient. Read the title
                // from the actual DOCX preview of this independent Files item.
                guard let shot = try? wordPreviewShot(containing: ["NORTHCOAST"], timeout: 30) else {
                    return fail("生成的 DOCX 预览中未读到样本第一页正文")
                }
                let picture = XCTAttachment(screenshot: shot)
                picture.name = "iToolbox-Files-Word-01-Pages-WordPreview"
                picture.lifetime = .keepAlways
                add(picture)
            case .pdf:
                XCTAssertTrue(element("pdf-page-1").exists)
                XCTAssertFalse(element("pdf-page-3").exists)
            case .zemax, .codeV:
                XCTAssertTrue(result.label.contains(name) && result.label.contains("4 个面"), result.label)
            case .drive:
                break // The outgoing list is checked separately.
            case .image:
                XCTAssertFalse(currentFolder.exists || file.exists)
                XCTAssertTrue(result.label.contains("已选 1 个文件"), result.label)
                let generate = element("media-generate")
                if generate.exists && !generate.isHittable { app.swipeUp() }
                guard ready(generate, timeout: 12) else { return fail("图片副本没有就绪") }
                generate.tap()
                let output = app.descendants(matching: .any).matching(NSPredicate(
                    format: "label CONTAINS %@", "图片合集.pdf")).firstMatch
                if !output.waitForExistence(timeout: 8) { app.swipeUp() }
                XCTAssertTrue(output.waitForExistence(timeout: 20), "透明 PNG 未能转成 PDF")
                XCTAssertTrue(element("media-share").exists)
                capture("Generated")
            }
        }

        if hosted && !optics {
            XCTAssertTrue(element("import-folder").waitForExistence(timeout: 8))
            XCTAssertTrue(element("import-paste").exists)
            XCTAssertFalse(element("import-direct").exists)
            XCTAssertFalse(app.buttons["直接选择文件"].exists)
            capture("Entry")
        }
        if confirmedNote {
            let hint = element("notes-confirm-open")
            guard hint.waitForExistence(timeout: 8), hint.label.contains("打开"),
                  importer.label.contains("选择文档"), !importer.label.contains("重新") else {
                return fail("默认入口缺少首次选取确认提示")
            }
            capture("ConfirmHint")
        } else if tapNote {
            XCTAssertTrue(importer.waitForExistence(timeout: 8))
            XCTAssertFalse(element("notes-confirm-open").exists, "轻点即打开不应提示首次确认")
            let help = element("notes-tap-help")
            XCTAssertTrue(help.exists && help.label.contains("取消后重新选择") && help.label.contains("打开"))
        }
        tap(importer)
        if optics || hosted {
            XCTAssertFalse(element("import-select-directory").exists)
            XCTAssertFalse(element("import-select-direct").exists)
        }
        if !showFile() {
            // A cold launch can leave an empty sheet before any file was tapped.
            capture("ColdStart")
            if cancelBeforeSelection { return fail("未出现可取消的首次文件选择") }
            if notesSelection { return fail("系统选取器首次未显示 \(filename)") }
            guard reopenPicker("cold") else { return fail("重试后系统选取器仍未显示 \(filename)") }
        }
        if cancelBeforeSelection {
            capture("BeforeCancel")
            guard reopenPicker("cancel") else { return fail("取消后无法重新打开系统文件选择器") }
            XCTAssertFalse(result.exists, "取消操作不应自动读取任何文件")
        }
        capture("Picker")
        if selectDirectory {
            guard ready(open, timeout: 10) else { return fail("系统未提供选取当前目录的操作") }
            open.tap()
            // Scope any system permission prompt to this synthetic directory.
            let alert = app.alerts.firstMatch
            if alert.waitForExistence(timeout: 3),
               alert.staticTexts.allElementsBoundByIndex.contains(where: { $0.label.contains("ImportCheck") }) {
                choose(["允许", "Allow", "打开", "Open"], in: alert.buttons)
            }
            func row(_ name: String) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            }
            let notes: Bool
            if case .notes = destination { notes = true } else { notes = false }
            let document = row(filename + (notes ? ".txt" : ".pdf"))
            guard ready(document, timeout: 25) else { return fail("系统文件夹选择后未进入应用内筛选列表") }
            XCTAssertTrue(row("01-Pages.pdf").exists)
            XCTAssertTrue(row("02-Scan.pdf").exists)
            XCTAssertEqual(row("03-Word.docx").exists, notes)
            XCTAssertEqual(row("04-Windows.txt").exists, notes)
            XCTAssertFalse(row("05-Zemax.zmx").exists)
            XCTAssertFalse(row("06-CodeV.seq").exists)
            XCTAssertFalse(row("07-Transparent.png").exists)
            capture("Filtered")
            document.tap()
            if destination == .pdf { tap(app.buttons["导入已选的 1 项"].firstMatch) }
            guard ready(result, timeout: 20) else { return fail("从外部目录选择后未读到文件") }
            verifyDocument()
            XCTAssertFalse(error.exists)
            capture("Imported")
            return
        }
        if optics {
            // Some Files releases expose grey rows as enabled to accessibility.
            // If a row appears actionable, try a real tap. Files must remain on
            // the ZMX choice and must not return that file to the application.
            let folder = app.navigationBars.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH[c] %@", "ImportCheck")).firstMatch
            guard folder.waitForExistence(timeout: 8) else { return fail("未打开混合格式样本目录") }
            let otherLensFormat = destination == .zemax ? "06-CodeV" : "05-Zemax"
            for other in [otherLensFormat, "01-Pages"] {
                let row = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", other)).firstMatch
                guard row.exists, row.isEnabled, row.isHittable else { continue }
                let couldConfirm = open.exists && open.isEnabled && open.isHittable
                let frame = row.frame
                let offset = CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)
                app.coordinate(withNormalizedOffset: .zero).withOffset(offset).tap()
                guard ready(file, timeout: 8), !result.exists, !error.exists,
                      couldConfirm || !(open.exists && open.isEnabled && open.isHittable) else {
                    return fail("\(name) 选择器允许选择 \(other)")
                }
            }
            capture("Filtered")
        }
        print("Synthetic Files selection \(filename), visible frame \(file.frame), viewport \(app.frame)")
        if !optics {
            guard tapDocument(file, directNoteTap: singleNote) else {
                return fail("系统样本目录中的目标未就绪或触点偏移，未执行点按")
            }
            // Record the initial selection. The editor must still show the decoded body.
            if singleNote || confirmedNote { capture("Tapped") }
        } else {
            file.tap()
        }
        let singleSelection = optics || singleNote
        var extraConfirmations = 0
        do {
            // A one-tap transfer may already have replaced Files with the
            // editor. Do not mistake the editor's Done button for Open.
            if ready(open, timeout: singleSelection ? 3 : 20), currentFolder.exists, file.exists {
                capture("Selected")
                if singleNote { extraConfirmations += 1 }
                open.tap()
            } else if confirmedNote || (tapNote && cancelBeforeSelection) {
                return fail("确认模式和取消后重选必须能在第一次选取时点一次系统「打开」")
            } else if !singleSelection {
                // A thumbnail tap can close Files and finish the import before
                // Open becomes hittable. The later checks still require the document.
                guard result.exists || ready(result, timeout: 8) else {
                    return fail("选中 \(filename) 后系统「打开」按钮不可操作")
                }
            }
        }

        // A visible document in the system sheet is never an import result.
        // Retry the actual user action only if that sheet is still active.
        var selections = 1
        if !ready(result, timeout: 25) {
            // Keep the actual stalled screen before any diagnostic reopen.
            capture("WaitingForReturn")
            guard !error.exists else { return fail("应用报告 \(filename) 导入失败") }
            if notesSelection {
                let shown = file.exists && visible(file, timeout: 1)
                let selected = file.exists && file.isSelected
                let confirm = open.exists && open.isEnabled
                print("Files after single tap: directory=\(currentFolder.exists), file=\(shown), selected=\(selected), confirm=\(confirm), alert=\(app.alerts.firstMatch.exists), importer=\(importer.exists && importer.isHittable)")
                // Open can leave the sheet up when Files cannot resolve the
                // bookmark. Select the same synthetic file once more. The
                // editor and its decoded body are still required below.
                if shown, currentFolder.exists {
                    if confirm { extraConfirmations += 1; open.tap() }
                    if !ready(result, timeout: 12), file.exists {
                        selections += 1
                        guard reopenPicker("retry"), tapDocument(file) else {
                            return fail(cancelBeforeSelection ? "取消后重新直选未读到 \(filename)"
                                        : "点选 \(filename) 后未收到系统直选的导入结果")
                        }
                        if ready(open, timeout: 15), currentFolder.exists, file.exists {
                            extraConfirmations += 1
                            open.tap()
                        }
                    }
                }
                guard ready(result, timeout: 20) else {
                    return fail(cancelBeforeSelection ? "取消后重新直选未读到 \(filename)"
                                : "点选 \(filename) 后未收到系统直选的导入结果")
                }
            } else if file.exists && file.isHittable {
                capture("Retry")
                if !singleSelection {
                    // A stale Files bookmark can survive another tap on Open.
                    // Cancel this system picker and select the original item
                    // again. Never grant directory access for a single file.
                    guard reopenPicker("retry"), visible(file, timeout: 10) else {
                        return fail("重新打开系统选取器后未能定位文档")
                    }
                    capture("Reopened")
                    selections += 1
                    guard tapDocument(file) else { return fail("重选时目标文件不在可点击范围内") }
                    guard ready(open, timeout: 15) else { return fail("重新选择后无法确认打开") }
                    open.tap()
                } else if ready(open, timeout: 5) {
                    extraConfirmations += 1
                    open.tap()
                } else {
                    // In single-select Files a stalled icon can ignore both a
                    // cell tap and a thumbnail tap. Start one fresh picker and
                    // locate the same named document again before retrying.
                    guard reopenPicker("retry") else { return fail("无法在系统选取器中重新定位 \(filename)") }
                    capture("Reopened")
                    selections += 1
                    guard tapDocument(file, filenameOnly: true) else { return fail("无法在系统目录中选取 \(filename) 的文件名") }
                    if ready(open, timeout: 5) { open.tap() }
                }
                guard ready(result, timeout: 25) else { return fail("重新选取 \(filename) 后仍未出现导入结果") }
            } else if !ready(result, timeout: 15) {
                // The picker may have closed while XCTest was taking its last
                // remote snapshot. Require the app's result and verify it below.
                return fail(importer.exists && importer.isHittable ? "已返回应用但没有导入结果" : "系统文件选取超时")
            }
        }
        print("Synthetic Files result: selections=\(selections) extraConfirmations=\(extraConfirmations)")
        XCTAssertFalse(error.exists, "单文件导入不应报告错误")
        if notesSelection {
            XCTAssertFalse(file.exists, "正文出现后系统文件选择器应已关闭")
            XCTAssertFalse(currentFolder.exists)
            XCTAssertFalse(element("notes-confirm-open").exists)
            XCTAssertFalse(element("notes-tap-help").exists)
        }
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
        // Always verify the recovered document first. Recovery is useful
        // diagnostic evidence but cannot make a first-selection test pass.
        XCTAssertEqual(selections, 1, "首次选取没有交付文件，重选不算首次成功")
        if singleNote {
            XCTAssertEqual(extraConfirmations, 0, "普通单选必须直接打开笔记，无需再次确认")
        } else if confirmedNote || tapNote {
            XCTAssertEqual(extraConfirmations, 0, "笔记打开后不应需要再次确认")
        }
    }
}
private extension CGRect {
    var centerForImport: CGPoint { CGPoint(x: midX, y: midY) }
}
#endif
