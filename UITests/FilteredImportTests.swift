#if targetEnvironment(simulator)
import XCTest

final class FilteredImportTests: XCTestCase {
    @MainActor
    func testPasteAFileWithoutOpeningThePicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-paste-fixture"]
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        let entry = app.descendants(matching: .any)["tool-PDF 工具"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let page = app.descendants(matching: .any)["pdf-page-2"].firstMatch
        XCTAssertFalse(page.exists)
        let paste = app.descendants(matching: .any)["import-paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                             object: paste)], timeout: 10)
        if !paste.isHittable { app.swipeUp() }
        capture("Paste")
        paste.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15), "粘贴两页 PDF 后应展示第二页")
        XCTAssertFalse(app.descendants(matching: .any)["import-error"].firstMatch.exists)
        capture("Pasted")
    }

    @MainActor
    func testHostedFolderFilterOpensListAndReusesOnlyFolderRequests() {
        let app = openFolder(in: "PDF 工具", hosted: true)
        let controls = app.descendants(matching: .any)
        let change = controls["import-change-folder"].firstMatch
        let pdf = waitForRow("ITBPickerPages.pdf", in: app, timeout: 20)
        XCTAssertTrue(pdf.exists)
        XCTAssertTrue(change.isHittable)
        XCTAssertFalse(controls["import-select-direct"].firstMatch.exists)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        capture("HostedFolder")
        app.navigationBars.buttons["取消"].firstMatch.tap()
        let filter = controls["import-folder"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        XCTAssertTrue(waitForRow("ITBPickerPages.pdf", in: app, timeout: 15).exists)
        XCTAssertTrue(change.isHittable)
    }

    @MainActor
    func testImportValidPDFAlongsideBrokenFile() {
        let app = openFolder(in: "PDF 工具")
        let broken = waitForRow("ITBPickerBroken.pdf", in: app, timeout: 10)
        let pages = waitForRow("ITBPickerPages.pdf", in: app, timeout: 5)
        XCTAssertTrue(broken.exists)
        XCTAssertTrue(pages.exists)
        for filename in ["ITBPickerText.txt", "ITBPickerWord.docx", "ITBPickerWrong.png"] {
            XCTAssertFalse(row(filename, in: app).exists, "PDF 筛选不应包含 \(filename)")
        }
        broken.tap()
        pages.tap()
        let submit = app.buttons["导入已选的 2 项"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        capture("PDF-Selected")
        submit.tap()

        let page = app.descendants(matching: .any)["pdf-page-2"].firstMatch
        let error = app.descendants(matching: .any)["import-error"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "损坏的 PDF 不应阻止正常文件导入")
        XCTAssertTrue(error.waitForExistence(timeout: 5), "应显示损坏文件的错误信息")
        XCTAssertTrue(page.exists && error.exists)
        capture("PDF-Partial")
    }

    @MainActor
    func testConvertImagesFromFileTabToPDF() {
        let app = openFolder(in: "多图转 PDF")
        let name = "ITBPickerWrong.png"
        let image = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] %@ OR identifier == %@", name, name)).firstMatch
        // This is the first folder open on a fresh simulator, including
        // fixture creation. The initial folder sheet may still be loading.
        guard image.waitForExistence(timeout: 30) else {
            capture("ImagesToPDF-MissingPNG")
            if row("没有符合格式的文件", in: app).exists { return XCTFail("图片筛选漏掉了 \(name)") }
            if row("无法读取文件夹", in: app).exists { return XCTFail("读取图片文件夹失败") }
            if !app.navigationBars["图片"].firstMatch.exists { return XCTFail("没有打开图片筛选列表") }
            return XCTFail("图片筛选列表未加载 \(name)")
        }
        XCTAssertFalse(row("ITBPickerPages.pdf", in: app).exists)
        XCTAssertFalse(row("ITBPickerWord.docx", in: app).exists)
        XCTAssertTrue(image.isEnabled && image.isHittable, "无法选择 \(name)")
        image.tap()
        let confirm = app.buttons["导入已选的 1 项"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10) && confirm.isEnabled)
        capture("ImagesToPDF-Selected")
        confirm.tap()
        generateCopy(in: app)
        var file = waitForRow("图片合集.pdf", in: app, timeout: 8)
        if !file.exists { app.swipeUp() }
        file = waitForRow("图片合集.pdf", in: app, timeout: 20)
        XCTAssertTrue(file.exists, "没有生成图片合集.pdf")
        XCTAssertTrue(row("已生成 1 个文件", in: app).exists)
        XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
        capture("ImagesToPDF")

        // Start with an existing quick export, then publish from the editor.
        // The source row must keep the Files name and the parent must offer
        // the published file when the editor closes.
        let arrange = app.buttons["media-arrange"].firstMatch
        for _ in 0..<3 where !arrange.isHittable { app.swipeDown() }
        XCTAssertTrue(arrange.isHittable)
        arrange.tap()
        XCTAssertTrue(waitForRow(name, in: app, timeout: 15).exists)
        let process = app.buttons["process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout: 10))
        process.tap()
        let output = app.textFields["outputName"].firstMatch
        XCTAssertTrue(output.waitForExistence(timeout: 20))
        guard let base = output.value as? String, !base.isEmpty else { return XCTFail("预览未提供默认 PDF 文件名") }
        let save = app.buttons["save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        XCTAssertTrue(app.buttons["share"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["done"].firstMatch.tap()
        let stored = app.descendants(matching: .any)["media-pdf-stored"].firstMatch
        if !stored.waitForExistence(timeout: 5) || !stored.isHittable { app.swipeUp() }
        XCTAssertTrue(stored.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForRow(base + ".pdf", in: app, timeout: 10).exists)
        XCTAssertFalse(row("图片合集.pdf", in: app).exists)
        XCTAssertTrue(app.buttons["media-share"].firstMatch.exists)
    }

    @MainActor
    func testConvertPDFToImagesFromFileTabAndSaveBoth() {
        let app = openFolder(in: "PDF 转图片")
        let pdf = waitForRow("ITBPickerPages.pdf", in: app, timeout: 12)
        XCTAssertTrue(pdf.exists)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        XCTAssertFalse(row("ITBPickerWord.docx", in: app).exists)
        pdf.tap()
        let confirm = app.buttons["导入已选的 1 项"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10) && confirm.isEnabled)
        capture("PDFToImages-Selected")
        confirm.tap()
        generateCopy(in: app)
        let save = app.descendants(matching: .any)["images-save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 25))
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(waitForRow("已保存 2 张图片到相册", in: app, timeout: 35).exists)
        if !row("第002页.png", in: app).exists { app.swipeUp() }
        XCTAssertTrue(waitForRow("第001页.png", in: app, timeout: 8).exists)
        XCTAssertTrue(row("第002页.png", in: app).exists)
        XCTAssertFalse(save.exists)
        capture("PDFToImages")

        let share = app.buttons["保存或分享全部"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        let longImage = app.segmentedControls["media-pdf-format"].buttons["长图"].firstMatch
        for _ in 0..<3 where !longImage.isHittable { app.swipeDown() }
        XCTAssertTrue(longImage.waitForExistence(timeout: 10) && longImage.isHittable)
        longImage.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: longImage)
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: share)
        wait(for: [selected, cleared], timeout: 18)
        XCTAssertFalse(row("第001页.png", in: app).exists)
        XCTAssertFalse(row("第002页.png", in: app).exists)
        XCTAssertTrue(app.buttons["media-generate"].firstMatch.isEnabled)
        // All three formats consume the same original selection, in place.
        // No second file picker or additional process button is permitted.
        generateCopy(in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 25))
        if !row("长图.png", in: app).exists { app.swipeUp() }
        XCTAssertTrue(waitForRow("长图.png", in: app, timeout: 10).exists)
        XCTAssertFalse(app.buttons["document-files"].firstMatch.exists)
        let store = app.buttons["pdf-images-store"].firstMatch
        if !store.isHittable { app.swipeUp() }
        XCTAssertTrue(store.waitForExistence(timeout: 10) && store.isHittable)
        store.tap()
        XCTAssertTrue(waitForRow("已存入本地副本", in: app, timeout: 15).exists)
        capture("LongImage")
        let jpg = app.segmentedControls["media-pdf-format"].buttons["JPG"].firstMatch
        for _ in 0..<3 where !jpg.isHittable { app.swipeDown() }
        XCTAssertTrue(jpg.waitForExistence(timeout: 10) && jpg.isHittable)
        jpg.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: share)
        wait(for: [gone], timeout: 12)
        generateCopy(in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 25))
        if !row("第002页.jpg", in: app).exists { app.swipeUp() }
        XCTAssertTrue(waitForRow("第002页.jpg", in: app, timeout: 10).exists)
        XCTAssertTrue(row("第001页.jpg", in: app).exists)
        XCTAssertFalse(row("长图.png", in: app).exists)
        XCTAssertFalse(app.buttons["document-files"].firstMatch.exists)
        capture("JPEG")
        let prefix = app.textFields["pdf-images-name"].firstMatch
        if !prefix.isHittable { app.swipeDown() }
        XCTAssertTrue(prefix.waitForExistence(timeout: 10))
        prefix.tap()
        prefix.typeText("5301\n")
        if !store.isHittable { app.swipeUp() }
        XCTAssertTrue(store.waitForExistence(timeout: 10) && store.isHittable)
        store.tap()
        XCTAssertTrue(waitForRow("已存入本地副本", in: app, timeout: 15).exists)
        if !row("5301-002.jpg", in: app).exists { app.swipeUp() }
        for filename in ["5301-001.jpg", "5301-002.jpg"] {
            let preview = app.buttons.matching(identifier: "media-preview")
                .matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 8), filename)
        }
        XCTAssertFalse(row("第001页.jpg", in: app).exists)
        XCTAssertTrue(share.exists)
    }

    @MainActor
    private func generateCopy(in app: XCUIApplication) {
        let button = app.descendants(matching: .any)["media-generate"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        wait(for: [enabled], timeout: 18)
        if !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }

    @MainActor
    func testDriveShareListOnlyContainsSelectedFiles() {
        let app = openFolder(in: "无线 U 盘")
        let plain = waitForRow("ITBPickerText.txt", in: app, timeout: 12)
        let docx = row("ITBPickerWord.docx", in: app)
        XCTAssertTrue(plain.exists)
        XCTAssertTrue(docx.exists)
        plain.tap()
        docx.tap()
        app.buttons["导入已选的 2 项"].firstMatch.tap()
        let remove = app.buttons["取消共享"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "应完成临时副本写入")
        // The folder sheet and the drive list expose the same name as different element types.
        XCTAssertTrue(rowExists("ITBPickerText.txt", in: app) && rowExists("ITBPickerWord.docx", in: app))
        XCTAssertFalse(row("ITBPickerPages.pdf", in: app).exists)
        capture("Drive-Selected")
        remove.tap()
        XCTAssertTrue(rowExists("ITBPickerWord.docx", in: app) && !rowExists("ITBPickerText.txt", in: app))
        remove.tap()
        XCTAssertFalse(rowExists("ITBPickerWord.docx", in: app))
        // The separate macOS loopback test covers the network transaction.
    }

    @MainActor
    func testImageOnlyPDFThroughOfflineRecognition() {
        let app = openFolder(in: "笔记与转写", scan: true)
        let scan = waitForRow("ITBPickerScan.pdf", in: app, timeout: 12)
        XCTAssertTrue(scan.exists)
        scan.tap()
        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 65), "无法识别纯图片 PDF")
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains("本机文字识别"))
        XCTAssertTrue(text.uppercased().contains("GARDEN"))
        XCTAssertTrue(text.contains("灯塔"))
        capture("Notes-Scan")
    }

    @MainActor
    func testSubtitlesAreFilteredAndProduceTimestampedNotes() {
        let app = openFolder(in: "笔记与转写", mode: "字幕")
        let title = waitForRow("ITBPickerCues.srt", in: app, timeout: 12)
        XCTAssertTrue(title.exists)
        for filename in ["ITBPickerPages.pdf", "ITBPickerText.txt", "ITBPickerWrong.png"] {
            XCTAssertFalse(row(filename, in: app).exists, "字幕筛选不能包含 \(filename)")
        }
        title.tap()
        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let note = editor.value as? String ?? ""
        XCTAssertTrue(note.contains("海边的灯塔") && note.contains("01:26"))
        capture("Notes-Subtitles")
        assertTranslationUnavailable(in: app)
        let format = app.buttons["字幕 SRT"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        for _ in 0..<3 where !format.isHittable { app.swipeDown() }
        XCTAssertTrue(format.isHittable, "无法选择原文字幕 SRT")
        format.tap()
        let export = app.descendants(matching: .any)["notes-export"].firstMatch
        XCTAssertEqual(export.label, "导出 SRT")
        if !export.isHittable { app.swipeUp() }
        capture("Notes-SRT")
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertFalse(sheet.exists)
        export.tap()
        guard sheet.waitForExistence(timeout: 25) else {
            return failInteraction(in: app, name: "iToolbox-OriginalSRTShare", reason: "未能打开原 SRT 的系统分享页")
        }
        capture("Notes-SRT-Export")
    }

    @MainActor
    private func assertTranslationUnavailable(in app: XCUIApplication) {
        let elements = app.descendants(matching: .any)
        let panel = elements["notes-bilingual"].firstMatch
        let unavailable = elements["notes-translation-unavailable"].firstMatch
        let expected: String
        if #unavailable(iOS 18.0) {
            XCTAssertFalse(panel.exists)
            expected = "iOS 18"
        } else {
            expected = "模拟器"
            guard panel.waitForExistence(timeout: 8) else {
                return failInteraction(in: app, name: "iToolbox-TranslationToggle", reason: "缺少双语字幕折叠入口")
            }
            for _ in 0..<3 where !panel.isHittable { app.swipeUp() }
            guard panel.isHittable else {
                return failInteraction(in: app, name: "iToolbox-TranslationToggle", reason: "双语字幕折叠入口无法点按")
            }
            panel.tap()
            let expanded = elements.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                "notes-translation-unavailable", "正在检查翻译语言包…")).firstMatch
            if !expanded.waitForExistence(timeout: 3), !expanded.exists, panel.isHittable {
                // A standalone DisclosureGroup may use only its trailing chevron as the toggle.
                let toggle = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@",
                    "notes-bilingual", "双语字幕")).firstMatch
                let row = toggle.isHittable ? toggle : panel
                row.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            }
        }
        guard unavailable.waitForExistence(timeout: 8), unavailable.label.contains(expected) else {
            let actual = unavailable.exists ? unavailable.label : "无提示"
            return failInteraction(in: app, name: "iToolbox-TranslationUnavailable",
                                   reason: "未显示翻译不可用提示「\(expected)」，实际状态：\(actual)")
        }
        XCTAssertFalse(elements["notes-translate"].firstMatch.exists)
        XCTAssertFalse(elements["notes-export-bilingual"].firstMatch.exists)
        XCTAssertTrue(app.buttons["字幕 SRT"].firstMatch.exists)
        if !unavailable.isHittable { app.swipeUp() }
        capture("TranslationUnavailable")
    }

    @MainActor
    func testMarkdownFolderShowsDocumentsAndReadsWord() {
        let app = openFolder(in: "笔记与转写")
        let word = waitForRow("ITBPickerWord.docx", in: app, timeout: 10)
        XCTAssertTrue(word.exists)
        XCTAssertTrue(row("ITBPickerPages.pdf", in: app).exists)
        XCTAssertTrue(row("ITBPickerText.txt", in: app).exists)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        capture("Notes-Documents")
        word.tap()

        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertTrue((editor.value as? String)?.contains("ITBWORDPROOF") == true)
        capture("Notes-Word")
    }

    @MainActor
    func testRetryOnlyInterruptedSpeechAndKeepCompletedCues() {
        let app = openFolder(in: "笔记与转写", mode: "音视频", interrupted: true)
        func find(_ identifier: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 35), "缺少 \(identifier)")
            return item
        }
        let file = waitForRow("ITBSpeechStereo.wav", in: app, timeout: 10)
        XCTAssertTrue(file.exists)
        file.tap()
        XCTAssertTrue(find("notes-missing-times").label.contains("00:45–01:30"))
        let recovered = find("notes-recovered-text")
        XCTAssertTrue(recovered.label.contains("第一段已完成。"))
        XCTAssertTrue(recovered.label.contains("第二段临时内容。"))
        capture("SpeechRecovery")
        find("notes-resources").tap()
        XCTAssertFalse(find("notes-speech-language").isEnabled)
        find("notes-resources-close").tap()
        find("notes-retry").tap()
        let draft = find("notes-editor").value as? String ?? ""
        XCTAssertEqual(draft.components(separatedBy: "第一段已完成。").count, 2)
        XCTAssertTrue(draft.contains("**00:47** 第二段已补齐。"))
        XCTAssertFalse(draft.contains("临时内容"))
        XCTAssertTrue(find("notes-export").isEnabled)
        capture("SpeechResumed")
    }

    @MainActor
    private func openFolder(in tool: String, mode: String? = nil,
                            scan: Bool = false, interrupted: Bool = false, hosted: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture"]
        if hosted { app.launchArguments.append("-itb-hosted-filter") }
        if scan { app.launchArguments.append("-itb-scan-fixture") }
        if interrupted { app.launchArguments += ["-itb-speech-fixture", "-itb-interrupted-fixture"] }
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        let path: [String]
        switch tool {
        case "多图转 PDF": path = ["tool-PDF 工具", "pdf-toPDF"]
        case "PDF 转图片": path = ["tool-PDF 工具", "pdf-fromPDF"]
        default: path = ["tool-" + tool]
        }
        for id in path + ["import-folder"] {
            if id == "import-folder", let mode {
                let tab = app.buttons[mode].firstMatch
                XCTAssertTrue(tab.waitForExistence(timeout: 10))
                tab.tap()
            }
            let button = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), "找不到 \(id)")
            if !button.isHittable { app.swipeUp() }
            if id == "import-folder", tool == "多图转 PDF" {
                let files = app.descendants(matching: .any)["media-files"].firstMatch
                XCTAssertTrue(files.waitForExistence(timeout: 10))
                XCTAssertEqual(files.value as? String, "图片")
                // The button shares a Form row with Paste. Tap its leading
                // label once the navigation transition has completed.
                let ready = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"), object: button)
                wait(for: [ready], timeout: 10)
                button.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            } else {
                button.tap()
            }
        }
        return app
    }

    @MainActor
    private func row(_ filename: String, in app: XCUIApplication) -> XCUIElement {
        // Prefer buttons and static text. A descendants(.any) query walks the
        // whole SwiftUI tree and has timed out while the result list is on screen.
        let named = NSPredicate(format: "label CONTAINS %@", filename)
        let button = app.buttons.matching(named).firstMatch
        if button.exists { return button }
        let text = app.staticTexts.matching(named).firstMatch
        if text.exists { return text }
        return app.otherElements.matching(named).firstMatch
    }

    @MainActor
    private func rowExists(_ filename: String, in app: XCUIApplication) -> Bool {
        let named = NSPredicate(format: "label CONTAINS %@", filename)
        return app.buttons.matching(named).firstMatch.exists
            || app.staticTexts.matching(named).firstMatch.exists
            || app.otherElements.matching(named).firstMatch.exists
    }

    @MainActor
    private func waitForRow(_ filename: String, in app: XCUIApplication, timeout: TimeInterval) -> XCUIElement {
        // Resolve the element type only after the row appears. Calling row()
        // while the folder list is still loading binds the wait to a missing
        // Other element, and the later button or static text never satisfies it.
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if rowExists(filename, in: app) { return row(filename, in: app) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return row(filename, in: app)
    }

    @MainActor
    private func capture(_ stage: String) {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-FilteredFiles-" + stage
        screen.lifetime = .keepAlways
        add(screen)
    }
}
#endif
