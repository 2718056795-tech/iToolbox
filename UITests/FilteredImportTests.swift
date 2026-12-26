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
    func testImportValidPDFAlongsideBrokenFile() {
        let app = openFolder(in: "PDF 工具")
        let broken = row("ITBPickerBroken.pdf", in: app)
        let pages = row("ITBPickerPages.pdf", in: app)
        XCTAssertTrue(broken.waitForExistence(timeout: 10))
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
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
        let file = row("图片合集.pdf", in: app)
        if !file.waitForExistence(timeout: 8) { app.swipeUp() }
        XCTAssertTrue(file.waitForExistence(timeout: 20), "没有生成图片合集.pdf")
        XCTAssertTrue(row("已生成 1 个文件", in: app).exists)
        XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
        capture("ImagesToPDF")
    }

    @MainActor
    func testConvertPDFToImagesFromFileTabAndSaveBoth() {
        let app = openFolder(in: "PDF 转图片")
        let pdf = row("ITBPickerPages.pdf", in: app)
        XCTAssertTrue(pdf.waitForExistence(timeout: 12))
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        XCTAssertFalse(row("ITBPickerWord.docx", in: app).exists)
        pdf.tap()
        generateCopy(in: app)
        let save = app.descendants(matching: .any)["images-save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 25))
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(row("已保存 2 张图片到相册", in: app).waitForExistence(timeout: 35))
        if !row("第002页.png", in: app).exists { app.swipeUp() }
        XCTAssertTrue(row("第001页.png", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(row("第002页.png", in: app).exists)
        XCTAssertFalse(save.exists)
        capture("PDFToImages")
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
        let plain = row("ITBPickerText.txt", in: app)
        let docx = row("ITBPickerWord.docx", in: app)
        XCTAssertTrue(plain.waitForExistence(timeout: 12))
        plain.tap()
        docx.tap()
        app.buttons["导入已选的 2 项"].firstMatch.tap()
        let remove = app.buttons["取消共享"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 15), "应完成临时副本写入")
        XCTAssertTrue(plain.exists && docx.exists)
        XCTAssertFalse(row("ITBPickerPages.pdf", in: app).exists)
        capture("Drive-Selected")
        remove.tap()
        XCTAssertTrue(docx.exists && !plain.exists)
        remove.tap()
        XCTAssertFalse(docx.exists)
        // The separate macOS loopback test covers the network transaction.
    }

    @MainActor
    func testImageOnlyPDFThroughOfflineRecognition() {
        let app = openFolder(in: "笔记与转写", scan: true)
        let scan = row("ITBPickerScan.pdf", in: app)
        XCTAssertTrue(scan.waitForExistence(timeout: 12))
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
        let title = row("ITBPickerCues.srt", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 12))
        for filename in ["ITBPickerPages.pdf", "ITBPickerText.txt", "ITBPickerWrong.png"] {
            XCTAssertFalse(row(filename, in: app).exists, "字幕筛选不能包含 \(filename)")
        }
        title.tap()
        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let note = editor.value as? String ?? ""
        XCTAssertTrue(note.contains("海边的灯塔") && note.contains("01:26"))
        capture("Notes-Subtitles")
        let format = app.segmentedControls.buttons["字幕 SRT"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        if !format.isHittable { app.swipeUp() }
        format.tap()
        let export = app.descendants(matching: .any)["notes-export"].firstMatch
        XCTAssertEqual(export.label, "导出 SRT")
        if !export.isHittable { app.swipeUp() }
        capture("Notes-SRT")
        export.tap()
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
            "ITBPickerCues.srt", "存储到", "Save to Files"))
        XCTAssertTrue(sheet.firstMatch.waitForExistence(timeout: 25), "未能打开 SRT 分享页")
        capture("Notes-SRT-Export")
    }

    @MainActor
    func testUnavailableTranslationStillHasOriginalSubtitleExport() {
        let app = openFolder(in: "笔记与转写", mode: "字幕")
        let file = row("ITBPickerCues.srt", in: app)
        XCTAssertTrue(file.waitForExistence(timeout: 12))
        file.tap()
        let elements = app.descendants(matching: .any)
        XCTAssertTrue(elements["notes-editor"].firstMatch.waitForExistence(timeout: 15))
        let panel = elements["notes-bilingual"].firstMatch
        let unavailable = elements["notes-translation-unavailable"].firstMatch
        if #available(iOS 18.0, *) {
            XCTAssertTrue(panel.waitForExistence(timeout: 8))
            for _ in 0..<3 where !panel.isHittable { app.swipeUp() }
            XCTAssertTrue(panel.isHittable)
            panel.tap()
            XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
            XCTAssertTrue(unavailable.label.contains("模拟器"))
        } else {
            XCTAssertFalse(panel.exists)
            XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
            XCTAssertTrue(unavailable.label.contains("iOS 18"))
        }
        XCTAssertFalse(elements["notes-translate"].firstMatch.exists)
        XCTAssertFalse(elements["notes-export-bilingual"].firstMatch.exists)
        XCTAssertTrue(app.segmentedControls.buttons["字幕 SRT"].firstMatch.exists)
        if !unavailable.isHittable { app.swipeUp() }
        capture("TranslationUnavailable")
    }

    @MainActor
    func testMarkdownFolderShowsDocumentsAndReadsWord() {
        let app = openFolder(in: "笔记与转写")
        let word = row("ITBPickerWord.docx", in: app)
        XCTAssertTrue(word.waitForExistence(timeout: 10))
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
        let file = row("ITBSpeechStereo.wav", in: app)
        XCTAssertTrue(file.waitForExistence(timeout: 10))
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
                            scan: Bool = false, interrupted: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture"]
        if scan { app.launchArguments.append("-itb-scan-fixture") }
        if interrupted { app.launchArguments += ["-itb-speech-fixture", "-itb-interrupted-fixture"] }
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        for id in ["tool-" + tool, "import-folder"] {
            if id == "import-folder", let mode {
                let tab = app.segmentedControls.buttons[mode].firstMatch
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
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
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
