#if targetEnvironment(simulator)
    import XCTest

    extension XCTestCase {
        /// Form and List may omit distant rows entirely. Use their frame when
        /// available, otherwise search in the expected direction, then reverse.
        @MainActor func revealDocumentItem(_ item: XCUIElement, in app: XCUIApplication,
                                           towardTop: Bool = false, timeout: TimeInterval = 12,
                                           file: StaticString = #filePath, line: UInt = #line) {
            let deadline = Date().addingTimeInterval(timeout)
            if item.waitForExistence(timeout: 2), item.isHittable { return }
            for attempt in 0..<8 {
                let frame = item.exists ? item.frame : .zero
                let searchTop = frame.isEmpty ? (attempt < 3 ? towardTop : !towardTop) : frame.midY < app.frame.midY
                if searchTop { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                if item.waitForExistence(timeout: 0.5), item.isHittable { return }
                if Date() >= deadline { break }
            }
            let visible = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: max(1, deadline.timeIntervalSinceNow)),
                           .completed, "无法显示 \(item)", file: file, line: line)
        }

        @MainActor func mediaPreview(_ filename: String, in app: XCUIApplication) -> XCUIElement {
            app.buttons.matching(identifier: "media-preview")
                .matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
        }
    }

    final class DocumentWorkshopTests: XCTestCase {
        @MainActor func testReorderPreviewSaveAndWorkflow() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-document-fixture"]
            app.launch()
            func capture(_ name: String) {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "iToolbox-Workshop-" + name
                shot.lifetime = .keepAlways
                add(shot)
            }
            func tap(_ id: String, towardTop: Bool = false) {
                let control = app.descendants(matching: .any)[id].firstMatch
                revealDocumentItem(control, in: app, towardTop: towardTop)
                XCTAssertTrue(control.isEnabled, id)
                control.tap()
            }
            func choose(_ id: String, _ option: String, towardTop: Bool = false) {
                tap(id, towardTop: towardTop)
                // A popover row can inherit the picker's identifier. Its own
                // option label alone is not evidence that the picker changed.
                let selected = app.descendants(matching: .any).matching(NSPredicate(
                    format: "identifier == %@ AND (value == %@ OR (label != %@ AND label CONTAINS %@))",
                    id, option, option, option)).firstMatch
                let item = menuItem(in: app, identifier: option, label: option)
                chooseMenuAction(in: app, item: item, label: option, acknowledgement: selected)
            }
            XCTAssertTrue(app.tabBars.buttons["文件"].firstMatch.waitForExistence(timeout: 20))
            app.tabBars.buttons["文件"].firstMatch.tap()
            let elements = app.descendants(matching: .any)
            XCTAssertTrue(elements["tool-PDF 工具"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(elements["tool-文档工坊"].firstMatch.exists)
            XCTAssertFalse(app.staticTexts["本机处理"].firstMatch.exists)
            XCTAssertFalse(elements["tool-PDF 转图片"].firstMatch.exists)
            XCTAssertFalse(elements["tool-多图转 PDF"].firstMatch.exists)
            XCTAssertFalse(app.staticTexts["文档转换"].firstMatch.exists)
            capture("Home")
            tap("tool-PDF 工具")
            XCTAssertTrue(elements["pdf-action-compress"].firstMatch.waitForExistence(timeout: 8))
            for id in ["pdf-toPDF", "pdf-fromPDF", "pdf-action-word", "pdf-action-extractText",
                       "pdf-action-searchable", "pdf-table-source", "pdf-action-split", "pdf-action-crop",
                       "pdf-action-watermark", "pdf-action-sign", "pdf-action-ink",
                       "pdf-action-insertBlank", "pdf-action-runningTitle", "pdf-action-nUp",
                       "pdf-action-uniformPaper", "pdf-action-monochrome", "pdf-action-oddEven",
                       "pdf-action-barcodes", "pdf-number", "pdf-stamp", "pdf-diff", "pdf-privacy",
                       "pdf-action-redact"] {
                XCTAssertEqual(elements.matching(identifier: id).count, 1, id)
            }
            capture("PDF")
            tap("pdf-toPDF")
            tap("media-arrange")
            let first = app.staticTexts["Page 1.png"].firstMatch
            let second = app.staticTexts["Page 2.png"].firstMatch
            func expectOrder(_ upper: XCUIElement, _ lower: XCUIElement) {
                let ordered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    upper.exists && lower.exists && !upper.frame.isEmpty && !lower.frame.isEmpty
                        && upper.frame.midY < lower.frame.midY
                }, object: app)
                wait(for: [ordered], timeout: 8)
            }
            let move = app.buttons["up"].firstMatch
            revealDocumentItem(move, in: app)
            expectOrder(first, second)
            move.tap()
            expectOrder(second, first)
            choose("compose-paper", "Letter", towardTop: true)
            choose("target", "2 MB")
            capture("Order")
            tap("process")
            XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 20))
            let size = app.staticTexts["result-size"].firstMatch
            XCTAssertTrue(size.waitForExistence(timeout: 10))
            XCTAssertTrue(size.label.contains(where: \.isNumber))
            XCTAssertFalse(size.label.contains("−0%"))
            let target = app.staticTexts["result-target"].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            // The two counts are separate fields, each potentially grouped by locale.
            let counts = target.label.components(separatedBy: "·").map { $0.filter(\.isNumber) }
            XCTAssertEqual(counts.first, "2000000")
            guard counts.count == 2, let actual = Int(counts[1]) else { return XCTFail(target.label) }
            XCTAssertTrue((1...2_000_000).contains(actual), target.label)
            capture("Preview")
            let name = app.textFields["outputName"].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 8))
            guard let previous = name.value as? String, !previous.isEmpty else { return XCTFail("没有默认文件名") }
            name.tap()
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count + 1))
            name.typeText("5320\n")
            XCTAssertEqual(name.value as? String, "5320")
            tap("save")
            XCTAssertTrue(app.buttons["share"].waitForExistence(timeout: 20))
            capture("Saved")
            tap("done")
            XCTAssertTrue(app.navigationBars["多图转 PDF"].waitForExistence(timeout: 8))
            let stored = elements["media-pdf-stored"].firstMatch
            XCTAssertTrue(stored.waitForExistence(timeout: 12), "未显示已存入本地副本")
            revealDocumentItem(mediaPreview("5320.pdf", in: app), in: app)
            let share = app.buttons["media-share"].firstMatch
            revealDocumentItem(share, in: app, towardTop: true)
            XCTAssertTrue(share.isEnabled)
            XCTAssertFalse(app.buttons["media-pdf-store"].firstMatch.exists)
            capture("SavedBatch")
            app.navigationBars["多图转 PDF"].buttons.firstMatch.tap()
            let pdfTools = app.navigationBars["PDF 工具"].firstMatch
            XCTAssertTrue(pdfTools.waitForExistence(timeout: 10))
            pdfTools.buttons.firstMatch.tap()
            tap("tool-工作流")
            XCTAssertTrue(app.navigationBars["工作流"].waitForExistence(timeout: 10))
            capture("Flows")
        }

        @MainActor func testConvertPickedPDFToWordAndSave() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-itb-picker-fixture", "-itb-folder-fixture"]
            app.launch()
            func touch(_ element: XCUIElement) {
                XCTAssertTrue(element.waitForExistence(timeout: 20))
                if !element.isHittable { app.swipeUp() }
                XCTAssertTrue(element.isEnabled && element.isHittable)
                element.tap()
            }
            let all = app.descendants(matching: .any)
            touch(app.tabBars.buttons["文件"].firstMatch)
            touch(all["tool-PDF 工具"].firstMatch)
            touch(all["pdf-action-word"].firstMatch)
            touch(all["document-folder"].firstMatch)
            touch(all.matching(NSPredicate(format:"label CONTAINS %@", "ITBPickerPages.pdf")).firstMatch)
            touch(app.buttons["导入已选的 1 项"].firstMatch)
            let mode = all["word-mode"].firstMatch
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            XCTAssertTrue(mode.label.contains("图文混排") || (mode.value as? String)?.contains("图文混排") == true
                          || app.staticTexts["图文混排"].firstMatch.exists)
            let options = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            options.name = "iToolbox-Workshop-WordOptions"
            options.lifetime = .keepAlways
            add(options)
            touch(all["process"].firstMatch)
            let file = all.matching(NSPredicate(format:"label CONTAINS %@", "ITBPickerPages.docx")).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout:20))
            XCTAssertTrue(all["word-open-export"].firstMatch.waitForExistence(timeout: 10))
            touch(all["word-source"].firstMatch)
            XCTAssertTrue(all["word-open-source"].firstMatch.waitForExistence(timeout: 10))
            snapshot("WordSource")
            touch(all["word-result"].firstMatch)
            XCTAssertTrue(all["word-open-export"].firstMatch.waitForExistence(timeout: 10))
            touch(app.buttons["save"].firstMatch)
            XCTAssertTrue(app.buttons["share"].firstMatch.waitForExistence(timeout:20))
            XCTAssertTrue(file.exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-Workshop-Word"
            shot.lifetime = .keepAlways
            add(shot)
        }

        @MainActor private func snapshot(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-Workshop-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }

        @MainActor private func tap(_ item: XCUIElement, in app: XCUIApplication) {
            XCTAssertTrue(item.waitForExistence(timeout: 18))
            for _ in 0..<5 where !item.isHittable {
                if item.frame.midY < app.frame.midY {
                    app.swipeDown(velocity: .slow)
                } else {
                    app.swipeUp(velocity: .slow)
                }
            }
            XCTAssertTrue(item.isEnabled && item.isHittable)
            item.tap()
        }

        @MainActor private func openFiles(_ app: XCUIApplication, codes: Bool = false) {
            continueAfterFailure = false
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-itb-picker-fixture", "-itb-folder-fixture"]
            if codes { app.launchArguments.append("-itb-codes-fixture") }
            app.launch()
            tap(app.tabBars.buttons["文件"].firstMatch, in: app)
        }

        @MainActor private func pick(_ name: String, in app: XCUIApplication) {
            let all = app.descendants(matching: .any)
            tap(all["document-folder"].firstMatch, in: app)
            tap(all.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch, in: app)
            tap(app.buttons["导入已选的 1 项"].firstMatch, in: app)
        }

        @MainActor func testBarcodeSheetAndCopy() {
            let app = XCUIApplication()
            openFiles(app, codes: true)
            let all = app.descendants(matching: .any)
            tap(all["tool-识别二维码与条码"].firstMatch, in: app)
            pick("ITBPickerLabel.png", in: app)
            tap(all["process"].firstMatch, in: app)
            XCTAssertTrue(app.staticTexts["ITB-QR-00042"].firstMatch.waitForExistence(timeout: 25))
            tap(app.buttons["复制"].firstMatch, in: app)
            XCTAssertTrue(app.buttons["已复制"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["ITB-QR-00042"].firstMatch.exists)
            snapshot("Codes")
            tap(all["save"].firstMatch, in: app)
            XCTAssertTrue(all["share"].firstMatch.waitForExistence(timeout: 12))
        }

        @MainActor func testDiffLoadsBothSlotsFromSameFolderAndCompares() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            tap(all["pdf-diff"].firstMatch, in: app)
            let run = app.buttons["pdf-diff-run"].firstMatch
            XCTAssertTrue(run.waitForExistence(timeout: 10))
            XCTAssertFalse(run.isEnabled)
            for id in ["pdf-diff-before", "pdf-diff-after"] {
                tap(app.buttons[id + "-folder"].firstMatch, in: app)
                let file = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "ITBPickerPages.pdf")).firstMatch
                tap(file, in: app)
                let loaded = NSPredicate(format: "label CONTAINS %@ AND enabled == true", "ITBPickerPages.pdf")
                wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: app.buttons[id].firstMatch)], timeout: 16)
                if id == "pdf-diff-before" { XCTAssertFalse(run.isEnabled) }
            }
            tap(run, in: app)
            XCTAssertTrue(all["pdf-diff-filter"].firstMatch.waitForExistence(timeout: 20))
            snapshot("Difference")
            tap(app.buttons["pdf-diff-copy"].firstMatch, in: app)
            XCTAssertTrue(app.buttons["pdf-diff-export"].firstMatch.exists)
        }

        @MainActor func testLayoutSaveAndOpenTextResultInLibrary() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            tap(all["pdf-action-nUp"].firstMatch, in: app)
            pick("ITBPickerPages.pdf", in: app)
            XCTAssertTrue(all["process"].firstMatch.waitForExistence(timeout: 16))
            XCTAssertTrue(all["layout-n-up"].firstMatch.exists)
            snapshot("Layout")
            tap(all["process"].firstMatch, in: app)
            XCTAssertTrue(all["document-print-preview"].firstMatch.waitForExistence(timeout: 20))
            tap(all["save"].firstMatch, in: app)
            XCTAssertTrue(all["share"].firstMatch.waitForExistence(timeout: 12))
            snapshot("Sheet")
            tap(all["done"].firstMatch, in: app)
            tap(app.navigationBars["PDF 工具"].buttons.firstMatch, in: app)
            tap(all["tool-本地副本"].firstMatch, in: app)
            let match = app.buttons["library-open-多页合一.pdf"].firstMatch
            revealDocumentItem(match, in: app, timeout: 20)
            snapshot("Library")
            let search = app.searchFields.firstMatch
            revealDocumentItem(search, in: app, towardTop: true)
            search.tap()
            let query = "ITBPDFSECOND"
            search.typeText(query)
            // SwiftUI may merge the excerpt into the open button's label.
            let snippet = match.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", query)).firstMatch
            let found = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                match.exists && (match.label.contains(query) || snippet.exists)
            }, object: match)
            wait(for: [found], timeout: 18)
            revealDocumentItem(match, in: app)
            snapshot("LibrarySearch")
            match.tap()
            XCTAssertTrue(app.navigationBars["多页合一.pdf"].firstMatch.waitForExistence(timeout: 12))
            XCTAssertTrue(all["document-print-preview"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertTrue(all["share"].firstMatch.exists)
            snapshot("Reopened")
        }
    }
#endif
