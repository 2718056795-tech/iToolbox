#if targetEnvironment(simulator)
import XCTest

extension XCTestCase {
    // AX and screenshots are synchronous. A sample that finishes at or after
    // the deadline must never authorize an input, even if it matched.
    @MainActor
    func observeUI<Value>(until deadline: ContinuousClock.Instant, interval: TimeInterval = 0.2,
                          sample: () throws -> Value?) rethrows -> Value? {
        while ContinuousClock.now < deadline {
            let result = try sample()
            let now = ContinuousClock.now
            guard now < deadline else { return nil }
            if let result { return result }
            let remaining = now.duration(to: deadline) / .seconds(1)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: min(interval, remaining)))
        }
        return nil
    }
}

// Both format pickers use native segments. Read every choice from one
// accessibility snapshot so a transition can't mix old and new selections.
@MainActor
extension XCUIElementSnapshot {
    var formatDescendants: [any XCUIElementSnapshot] {
        children.flatMap { [$0] + $0.formatDescendants }
    }

    var formatTitle: String { label.isEmpty ? identifier : label }

    var selectedFormats: [String] {
        formatDescendants.filter { $0.elementType == .button && $0.isSelected }.map(\.formatTitle)
    }

    func hasSelectedFormat(_ expected: String, among options: [String]) -> Bool {
        let buttons = formatDescendants.filter { $0.elementType == .button }
        return elementType == .segmentedControl && isEnabled && buttons.count == options.count
            && options.contains(expected) && options.allSatisfy { title in
                buttons.contains { $0.formatTitle == title && $0.isSelected == (title == expected) }
            }
    }
}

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
        guard let pdf = waitForRow("ITBPickerPages.pdf", in: app, timeout: 20) else { return }
        XCTAssertTrue(pdf.exists)
        XCTAssertTrue(change.isHittable)
        XCTAssertFalse(controls["import-select-direct"].firstMatch.exists)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        capture("HostedFolder")
        app.navigationBars.buttons["取消"].firstMatch.tap()
        let filter = controls["import-folder"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        guard let reopened = waitForRow("ITBPickerPages.pdf", in: app, timeout: 15) else { return }
        XCTAssertTrue(reopened.exists)
        XCTAssertTrue(change.isHittable)
    }

    @MainActor
    func testImportValidPDFAlongsideBrokenFile() {
        let app = openFolder(in: "PDF 工具")
        guard let broken = waitForRow("ITBPickerBroken.pdf", in: app, timeout: 10),
              let pages = waitForRow("ITBPickerPages.pdf", in: app, timeout: 5) else { return }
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
        revealDocumentItem(image, in: app)
        XCTAssertTrue(image.isEnabled, "无法选择 \(name)")
        image.tap()
        let confirm = app.buttons["导入已选的 1 项"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10) && confirm.isEnabled)
        capture("ImagesToPDF-Selected")
        confirm.tap()
        generateCopy(in: app)
        let quick = mediaPreview("图片合集.pdf", in: app)
        revealDocumentItem(quick, in: app, timeout: 25)
        XCTAssertTrue(row("已生成 1 个文件", in: app).exists)
        XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
        capture("ImagesToPDF")

        // Start with an existing quick export, then publish from the editor.
        // The source row must keep the Files name and the parent must offer
        // the published file when the editor closes.
        let arrange = app.buttons["media-arrange"].firstMatch
        revealDocumentItem(arrange, in: app, towardTop: true)
        arrange.tap()
        let process = app.buttons["process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout: 15))
        revealDocumentItem(app.staticTexts[name].firstMatch, in: app)
        process.tap()
        let output = app.textFields["outputName"].firstMatch
        XCTAssertTrue(output.waitForExistence(timeout: 20))
        guard let base = output.value as? String, !base.isEmpty else { return XCTFail("预览未提供默认 PDF 文件名") }
        let publishedName = base.lowercased().hasSuffix(".pdf") ? base : base + ".pdf"
        XCTAssertNotEqual(publishedName, "图片合集.pdf")
        let save = app.buttons["save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        assertPublishedPreview(in: app)
        app.buttons["done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["多图转 PDF"].firstMatch.waitForExistence(timeout: 10))
        assertSavedMedia([publishedName], receipt: .pdf, in: app)
        XCTAssertFalse(quick.exists)
        capture("ImagesToPDF-Saved")

        let trash = app.buttons["media-trash"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 8))
        trash.tap()
        waitUntilGone(trash)
        XCTAssertFalse(app.alerts.firstMatch.exists, "已存入本地副本，无需确认")
        let generate = app.buttons["media-generate"].firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 8) && !generate.isEnabled)
    }

    @MainActor
    func testConvertPDFToImagesFromFileTabAndSaveBoth() {
        let app = openFolder(in: "PDF 转图片")
        guard let pdf = waitForRow("ITBPickerPages.pdf", in: app, timeout: 12) else { return }
        revealDocumentItem(pdf, in: app)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        XCTAssertFalse(row("ITBPickerWord.docx", in: app).exists)
        pdf.tap()
        let confirm = app.buttons["导入已选的 1 项"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10) && confirm.isEnabled)
        capture("PDFToImages-Selected")
        confirm.tap()
        generateCopy(in: app)
        let save = app.descendants(matching: .any)["images-save"].firstMatch
        revealDocumentItem(save, in: app, timeout: 25)
        save.tap()
        let png = ["第001页.png", "第002页.png"]
        assertSavedMedia(png, receipt: .photos, in: app)
        capture("PDFToImages")

        let share = app.buttons["media-share"].firstMatch
        let picker = app.segmentedControls["media-pdf-format"].firstMatch
        func changeFormat(from previous: String, to title: String, removing names: [String]) -> Bool {
            revealDocumentItem(share, in: app, towardTop: true)
            XCTAssertTrue(share.isEnabled)
            // After a save, the shortened Form can leave part of the picker
            // under the navigation bar. Bring its source row into view first.
            let source = app.descendants(matching: .any)["media-pdf-source"].firstMatch
            revealDocumentItem(source, in: app, towardTop: true)
            XCTAssertEqual(source.label, "ITBPickerPages.pdf")
            let segment = picker.buttons[title].firstMatch
            revealDocumentItem(segment, in: app, towardTop: true)
            guard selectPDFImageFormat(title, from: previous, picker: picker, in: app,
                                       until: .now + .seconds(15), timeout: 12,
                                       name: "iToolbox-FilteredFiles") else { return false }
            // Scroll back to the end of the Form before checking absence.
            // The old rows may have disappeared just by scrolling to the picker.
            let generate = app.buttons["media-generate"].firstMatch
            revealDocumentItem(generate, in: app)
            app.swipeUp()
            XCTAssertTrue(generate.isHittable && generate.isEnabled)
            XCTAssertFalse(share.exists)
            XCTAssertFalse(app.buttons["images-save"].firstMatch.exists)
            XCTAssertFalse(app.buttons["pdf-images-store"].firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any)["images-saved"].firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any)["pdf-images-stored"].firstMatch.exists)
            for name in names { XCTAssertFalse(mediaPreview(name, in: app).exists, name) }
            XCTAssertEqual(app.buttons.matching(identifier: "media-preview").count, 0)
            return true
        }
        // All three formats consume the same original selection, in place.
        // No second file picker or additional process button is permitted.
        guard changeFormat(from: "PNG", to: "长图", removing: png) else { return }
        generateCopy(in: app)
        revealDocumentItem(mediaPreview("长图.png", in: app), in: app, timeout: 25)
        XCTAssertFalse(app.buttons["document-files"].firstMatch.exists)
        let store = app.buttons["pdf-images-store"].firstMatch
        revealDocumentItem(store, in: app, towardTop: true)
        store.tap()
        assertSavedMedia(["长图.png"], receipt: .images, in: app)
        capture("LongImage")
        guard changeFormat(from: "长图", to: "JPG", removing: ["长图.png"]) else { return }
        generateCopy(in: app)
        let jpg = ["第001页.jpg", "第002页.jpg"]
        for filename in jpg { revealDocumentItem(mediaPreview(filename, in: app), in: app, timeout: 25) }
        XCTAssertEqual(app.buttons.matching(identifier: "media-preview").count, jpg.count)
        XCTAssertFalse(mediaPreview("长图.png", in: app).exists)
        XCTAssertFalse(app.buttons["document-files"].firstMatch.exists)
        capture("JPEG")
        let prefix = app.textFields["pdf-images-name"].firstMatch
        revealDocumentItem(prefix, in: app, towardTop: true)
        let first = app.staticTexts["output-sequence"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(first.label.hasSuffix(jpg[0]))
        prefix.tap()
        enterOutputName("5301", in: prefix, app: app)
        let numbered = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label ENDSWITH %@", "5301-001.jpg"), object: first)
        guard XCTWaiter.wait(for: [numbered], timeout: 8) == .completed else {
            return failInteraction(in: app, name: "iToolbox-FilteredFiles-FilenamePreview",
                                   reason: "输入完整前缀后未显示第一张图片的目标文件名")
        }
        capture("JPEG-Name")
        revealDocumentItem(store, in: app)
        store.tap()
        assertSavedMedia(["5301-001.jpg", "5301-002.jpg"], receipt: .images, in: app)
        for filename in jpg { XCTAssertFalse(mediaPreview(filename, in: app).exists, filename) }
        capture("JPEG-Saved")
    }

    @MainActor
    private func generateCopy(in app: XCUIApplication) {
        let button = app.descendants(matching: .any)["media-generate"].firstMatch
        revealDocumentItem(button, in: app, timeout: 20)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        wait(for: [enabled], timeout: 18)
        button.tap()
        // While generating, this row is replaced by progress and Cancel.
        // Wait for it to return before looking for offscreen output rows.
        XCTAssertTrue(button.waitForExistence(timeout: 25))
    }

    @MainActor
    func testDriveShareListOnlyContainsSelectedFiles() {
        let app = openFolder(in: "无线 U 盘")
        guard let plain = waitForRow("ITBPickerText.txt", in: app, timeout: 12) else { return }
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
    private func waitUntilGone(_ item: XCUIElement) {
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)],
             timeout: 8)
    }

    @MainActor
    private func openDrive(_ fixture: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture", fixture]
        app.launch()
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        let entry = app.descendants(matching: .any)["tool-无线 U 盘"].firstMatch
        revealDocumentItem(entry, in: app)
        entry.tap()
        XCTAssertTrue(app.buttons["drive-trash"].firstMatch.waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    func testDriveBackAndTrashProtectReceivedFileAndAllowNewSelectionAfterClear() {
        let app = openDrive("-itb-drive-inbox-fixture")
        let alert = app.alerts.firstMatch
        let discard = alert.buttons["清除本次传输"].firstMatch
        let single = app.buttons["丢弃临时文件"].firstMatch
        revealDocumentItem(single, in: app)
        XCTAssertTrue(rowExists("ITBTransfer.txt", in: app))
        app.buttons["workspace-back"].firstMatch.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 8))
        alert.buttons["取消"].firstMatch.tap()
        waitUntilGone(alert)
        XCTAssertTrue(rowExists("ITBTransfer.txt", in: app))
        single.tap()
        XCTAssertTrue(alert.buttons["丢弃临时文件"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(discard.exists)
        alert.buttons["取消"].firstMatch.tap()
        waitUntilGone(alert)

        let trash = app.buttons["drive-trash"].firstMatch
        trash.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 8))
        discard.tap()
        waitUntilGone(alert)
        waitUntilGone(trash)
        revealDocumentItem(app.staticTexts["还没有收到文件"].firstMatch, in: app)
        XCTAssertFalse(rowExists("ITBTransfer.txt", in: app))

        let folder = app.buttons["import-folder"].firstMatch
        revealDocumentItem(folder, in: app, towardTop: true)
        folder.tap()
        guard let item = waitForRow("ITBPickerText.txt", in: app, timeout: 20) else { return }
        revealDocumentItem(item, in: app)
        item.tap()
        let confirm = app.buttons["导入已选的 1 项"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8) && confirm.isEnabled)
        confirm.tap()
        let remove = app.buttons["取消共享"].firstMatch
        revealDocumentItem(remove, in: app, timeout: 15)
        XCTAssertTrue(rowExists("ITBPickerText.txt", in: app))
        app.buttons["workspace-back"].firstMatch.tap()
        waitUntilGone(remove)
        waitUntilGone(trash)
        XCTAssertFalse(alert.exists)
        XCTAssertTrue(app.buttons["drive-import"].firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    func testDriveAsksWhileActiveButClearsSavedFileDirectlyAfterStop() {
        let app = openDrive("-itb-drive-active-fixture")
        let trash = app.buttons["drive-trash"].firstMatch
        let alert = app.alerts.firstMatch
        trash.tap()
        XCTAssertTrue(alert.buttons["清除本次传输"].firstMatch.waitForExistence(timeout: 8))
        alert.buttons["取消"].firstMatch.tap()
        waitUntilGone(alert)
        let stop = app.buttons["停止传输"].firstMatch
        revealDocumentItem(stop, in: app, towardTop: true)
        stop.tap()
        waitUntilGone(stop)
        revealDocumentItem(app.buttons["另存"].firstMatch, in: app)
        XCTAssertTrue(rowExists("ITBTransfer.txt", in: app))
        XCTAssertTrue(rowExists("已保存副本", in: app))
        XCTAssertTrue(trash.exists)
        trash.tap()
        waitUntilGone(trash)
        XCTAssertFalse(alert.exists)
        revealDocumentItem(app.staticTexts["还没有收到文件"].firstMatch, in: app)
        XCTAssertFalse(rowExists("ITBTransfer.txt", in: app))
    }

    @MainActor
    func testImageOnlyPDFThroughOfflineRecognition() {
        let app = openFolder(in: "笔记与转写", scan: true)
        guard let scan = waitForRow("ITBPickerScan.pdf", in: app, timeout: 12) else { return }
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
        guard let title = waitForRow("ITBPickerCues.srt", in: app, timeout: 12,
                                     failure: "iToolbox-FilteredFiles-MissingSRT") else { return }
        guard title.exists else {
            return failInteraction(in: app, name: "iToolbox-FilteredFiles-MissingSRT",
                                   reason: "选中字幕来源后未发现 SRT 文件")
        }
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
        guard let word = waitForRow("ITBPickerWord.docx", in: app, timeout: 10) else { return }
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
        guard let file = waitForRow("ITBSpeechStereo.wav", in: app, timeout: 10) else { return }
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
                guard let segment = settledPoint(tab, in: app) else { return app }
                segment.tap()
                let active = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
                guard XCTWaiter.wait(for: [active], timeout: 10) == .completed,
                      mode != "字幕" || app.buttons["选择字幕"].firstMatch.waitForExistence(timeout: 8) else {
                    failInteraction(in: app, name: "iToolbox-FilteredFiles-SourceFailed",
                                    reason: "来源切换后未出现对应的导入入口")
                    return app
                }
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
    private func waitForRow(_ filename: String, in app: XCUIApplication, timeout: TimeInterval,
                            failure: String = "iToolbox-FilteredFiles-RowMissing",
                            file: StaticString = #filePath, line: UInt = #line) -> XCUIElement? {
        // Resolve the element type only after the row appears. Calling row()
        // while the folder list is still loading binds the wait to a missing
        // Other element, and the later button or static text never satisfies it.
        let match: XCUIElement? = observeUI(until: .now + .seconds(timeout)) {
            let candidate = row(filename, in: app)
            return candidate.exists ? candidate : nil
        }
        if let match { return match }
        failInteraction(in: app, name: failure, reason: "未在时限内找到 \(filename)", file: file, line: line)
        return nil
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
