#if targetEnvironment(simulator)
    import Vision
    import XCTest

    extension XCTestCase {
        /// Capture only a rendered fixture body, never a title or filename.
        @MainActor func wordPreviewShot(containing markers: [String], timeout: TimeInterval = 25) throws -> XCUIScreenshot? {
            let deadline = ContinuousClock.now + .seconds(timeout)
            return try observeUI(until: deadline, interval: 0.25) {
                let shot = XCUIScreen.main.screenshot()
                guard ContinuousClock.now < deadline else { return nil }
                let visible = try autoreleasepool {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["en-US"]
                    request.usesLanguageCorrection = false
                    request.regionOfInterest = CGRect(x: 0.015, y: 0.17, width: 0.97, height: 0.66)
                    let image = try XCTUnwrap(shot.image.cgImage)
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    return (request.results ?? []).contains { line in
                        line.topCandidates(3).contains { candidate in
                            let text = candidate.string.uppercased().filter(\.isLetter)
                            return markers.contains { text.contains($0) }
                        }
                    }
                }
                return visible ? shot : nil
            }
        }

        /// A SwiftUI row can enter the accessibility tree while its sheet or
        /// native menu is still moving. Observe it without sending any input.
        /// Only the caller performs a gesture, exactly once.
        @MainActor func settledPoint(_ item: XCUIElement, in app: XCUIApplication,
                                     offset: CGVector = CGVector(dx: 0.5, dy: 0.5),
                                     until deadline: ContinuousClock.Instant = .now + .seconds(15),
                                     name: String = "iToolbox-UnsettledControl",
                                     file: StaticString = #filePath, line: UInt = #line) -> XCUICoordinate? {
            var previous = CGRect.null
            let target: XCUICoordinate? = observeUI(until: deadline) {
                if item.exists && item.isEnabled && item.isHittable {
                    let rect = item.frame
                    if !rect.isEmpty, rect == previous {
                        let point = item.coordinate(withNormalizedOffset: offset)
                        let location = point.screenPoint
                        if rect.contains(location), app.frame.contains(location) { return point }
                    }
                    previous = rect
                } else {
                    previous = .null
                }
                return nil
            }
            if let target, ContinuousClock.now < deadline { return target }
            failInteraction(in: app, name: name,
                            reason: "控件未稳定或不可点按 \(item)，末次区域 \(previous)", file: file, line: line)
            return nil
        }

        /// Submit only when the field has received all keystrokes. No retyping,
        /// paste or automatic correction of a partial value.
        @MainActor func enterOutputName(_ value: String, in field: XCUIElement, app: XCUIApplication,
                                        file: StaticString = #filePath, line: UInt = #line) {
            field.typeText(value)
            let accepted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                      object: field)
            guard XCTWaiter.wait(for: [accepted], timeout: 10) == .completed else {
                return failInteraction(in: app, name: "iToolbox-OutputIncomplete",
                                       reason: "文件名未完整输入", file: file, line: line)
            }
            field.typeText("\n")
            guard field.value as? String == value else {
                return failInteraction(in: app, name: "iToolbox-OutputAfterSubmit",
                                       reason: "提交后的文件名与输入不符", file: file, line: line)
            }
        }

        /// Form and List may omit distant rows entirely. Use their frame when
        /// available, otherwise search in the expected direction, then reverse.
        @MainActor func revealDocumentItem(_ item: XCUIElement, in app: XCUIApplication,
                                           towardTop: Bool = false, timeout: TimeInterval = 12,
                                           file: StaticString = #filePath, line: UInt = #line) {
            let deadline = ContinuousClock.now + .seconds(timeout)
            func visible(within limit: TimeInterval) -> Bool {
                let remaining = ContinuousClock.now.duration(to: deadline) / .seconds(1)
                return remaining > 0 && item.waitForExistence(timeout: min(remaining, limit))
                    && ContinuousClock.now < deadline && item.isHittable && ContinuousClock.now < deadline
            }
            if visible(within: 2) { return }
            for attempt in 0..<8 {
                guard ContinuousClock.now < deadline else { break }
                let frame = item.exists ? item.frame : .zero
                let searchTop = frame.isEmpty ? (attempt < 3 ? towardTop : !towardTop) : frame.midY < app.frame.midY
                guard ContinuousClock.now < deadline else { break }
                if searchTop { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                if visible(within: 0.5) { return }
            }
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: item)
            let remaining = ContinuousClock.now.duration(to: deadline) / .seconds(1)
            guard remaining > 0, XCTWaiter.wait(for: [ready], timeout: remaining) == .completed,
                  ContinuousClock.now < deadline else {
                return failInteraction(in: app, name: "iToolbox-Document-ItemTimeout",
                                       reason: "未在时限内显示 \(item)", file: file, line: line)
            }
        }

        enum MediaReceipt: String {
            case pdf = "media-pdf-stored"
            case images = "pdf-images-stored"
            case photos = "images-saved"
        }

        @MainActor func assertPublishedPreview(in app: XCUIApplication,
                                              file: StaticString = #filePath, line: UInt = #line) {
            let share = app.buttons["share"].firstMatch
            XCTAssertTrue(share.waitForExistence(timeout: 20), file: file, line: line)
            XCTAssertTrue(app.navigationBars["已保存"].firstMatch.waitForExistence(timeout: 8), file: file, line: line)
            XCTAssertTrue(share.isEnabled && share.isHittable, file: file, line: line)
        }

        @MainActor func assertSavedMedia(_ names: [String], receipt: MediaReceipt, in app: XCUIApplication,
                                        file: StaticString = #filePath, line: UInt = #line) {
            guard let first = names.first else { return XCTFail("没有预期的输出", file: file, line: line) }
            let preview = mediaPreview(first, in: app)
            let markers = app.descendants(matching: .any).matching(identifier: receipt.rawValue)
            let caption = receipt == .photos ? "已保存 \(names.count) 张图片到相册" : "已存入本地副本"
            let saveID: String
            switch receipt {
            case .pdf:
                // After dismissing the editor, the Form may not have loaded the output yet.
                revealDocumentItem(preview, in: app, file: file, line: line)
                saveID = "media-pdf-store"
            case .images: saveID = "pdf-images-store"
            case .photos: saveID = "images-save"
            }
            // For an in-place save the draft previews can already have the final names.
            guard markers.firstMatch.waitForExistence(timeout: receipt == .photos ? 35 : 15) else {
                return XCTFail("未出现保存回执 \(receipt.rawValue)", file: file, line: line)
            }
            if receipt != .pdf {
                revealDocumentItem(preview, in: app, file: file, line: line)
            }
            let share = app.buttons["media-share"].firstMatch
            revealDocumentItem(share, in: app, towardTop: true, file: file, line: line)
            XCTAssertTrue(share.isEnabled, file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any)[saveID].firstMatch.exists, file: file, line: line)

            // A Label may expose the icon and text separately. Only trust the
            // receipt in this output section, never the first matching text in the app.
            let screen = app.frame
            let shareY = share.frame.midY
            let lower = receipt == .photos ? app.navigationBars.firstMatch.frame.maxY : shareY
            let upper = receipt == .photos ? shareY : preview.frame.midY
            func inRow(_ frame: CGRect) -> Bool {
                !frame.isEmpty && screen.contains(frame) && lower < frame.midY && frame.midY < upper
            }
            let visible = markers.allElementsBoundByIndex.filter { inRow($0.frame) }
            let labeled = visible.contains { $0.label == caption }
            if !labeled {
                let icons = visible.filter { $0.elementType == .image }.map { $0.frame.midY }
                let texts = app.staticTexts.matching(NSPredicate(format: "label == %@", caption))
                let sameRow = texts.allElementsBoundByIndex.contains { text in
                    let frame = text.frame
                    return inRow(frame) && icons.contains { frame.minY <= $0 && $0 <= frame.maxY }
                }
                XCTAssertTrue(sameRow, "当前输出行缺少回执「\(caption)」", file: file, line: line)
            }

            for name in names {
                let output = mediaPreview(name, in: app)
                revealDocumentItem(output, in: app, file: file, line: line)
                XCTAssertTrue(output.isEnabled, name, file: file, line: line)
                if names.count > 1 {
                    let single = app.buttons.matching(identifier: "media-share-file")
                        .matching(NSPredicate(format: "label == %@", "分享 " + name)).firstMatch
                    revealDocumentItem(single, in: app, file: file, line: line)
                    XCTAssertTrue(single.isEnabled, name, file: file, line: line)
                }
            }
            XCTAssertEqual(app.buttons.matching(identifier: "media-preview").count, names.count, file: file, line: line)
        }

        @MainActor func mediaPreview(_ filename: String, in app: XCUIApplication) -> XCUIElement {
            app.buttons.matching(identifier: "media-preview")
                .matching(mediaFilename(filename)).firstMatch
        }

        func mediaFilename(_ filename: String) -> NSPredicate {
            // SwiftUI combines the filename with a second, numeric size label.
            // A source index, a different prefix or a second extension must fail.
            let name = NSRegularExpression.escapedPattern(for: filename)
            return NSPredicate(format: "label MATCHES %@", "(?s)" + name + #"(?:[\s,，、]+\d.*)?"#)
        }
    }

    final class DocumentWorkshopTests: XCTestCase {
        func testMediaFilenameMatchesOnlyTheWholeName() {
            for (name, other) in [("5320.pdf", "15320.pdf"), ("长图.png", "001-长图.png"),
                                  ("第001页.jpg", "001-第001页.jpg"), ("5301-002.jpg", "15301-002.jpg")] {
                let predicate = mediaFilename(name)
                XCTAssertTrue(predicate.evaluate(with: ["label": name]))
                XCTAssertTrue(predicate.evaluate(with: ["label": name + ", 47 KB · 46,617 字节"]))
                XCTAssertFalse(predicate.evaluate(with: ["label": other + ", 47 KB · 46,617 字节"]))
                XCTAssertFalse(predicate.evaluate(with: ["label": name + ".bak"]))
            }
        }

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
            func selection(_ id: String, _ option: String) -> XCUIElement {
                // A popover row can inherit the picker's identifier. Its own
                // option label alone is not evidence that the picker changed.
                app.descendants(matching: .any).matching(NSPredicate(
                    format: "identifier == %@ AND (value == %@ OR (label != %@ AND label CONTAINS %@))",
                    id, option, option, option)).firstMatch
            }
            func choose(_ id: String, _ option: String, towardTop: Bool = false) {
                tap(id, towardTop: towardTop)
                let item = menuItem(in: app, identifier: option, label: option)
                chooseMenuAction(in: app, item: item, label: option, acknowledgement: selection(id, option))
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
            for id in ["pdf-toPDF", "pdf-fromPDF", "pdf-action-word", "pdf-action-slides", "pdf-action-extractText",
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
                    guard upper.exists, lower.exists else { return false }
                    // Each frame lookup is a remote snapshot. Compare one
                    // pair, without another pass during the reorder animation.
                    let a = upper.frame, b = lower.frame
                    return !a.isEmpty && !b.isEmpty && a.midY < b.midY
                }, object: app)
                wait(for: [ordered], timeout: 20)
            }
            let move = app.buttons["up"].firstMatch
            revealDocumentItem(move, in: app)
            expectOrder(first, second)
            move.tap()
            expectOrder(second, first)
            choose("compose-paper", "Letter", towardTop: true)
            choose("target", "2 MB")
            XCTAssertTrue(selection("compose-paper", "Letter").waitForExistence(timeout: 5))
            revealDocumentItem(move, in: app)
            expectOrder(second, first)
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
            XCTAssertTrue(elements["result-share"].firstMatch.exists)
            XCTAssertTrue(elements["result-continue"].firstMatch.exists)
            capture("Preview")
            let name = app.textFields["outputName"].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 8))
            guard let previous = name.value as? String, !previous.isEmpty else { return XCTFail("没有默认文件名") }
            name.tap()
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count + 1))
            enterOutputName("5320", in: name, app: app)
            tap("save")
            assertPublishedPreview(in: app)
            capture("Saved")
            tap("done")
            XCTAssertTrue(app.navigationBars["多图转 PDF"].waitForExistence(timeout: 8))
            assertSavedMedia(["5320.pdf"], receipt: .pdf, in: app)
            let output = mediaPreview("5320.pdf", in: app)
            var details = output.label
            if !details.contains("·") {
                let bytes = output.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "·")).firstMatch
                guard bytes.waitForExistence(timeout: 5) else { return XCTFail("已保存的输出缺少字节数：\(details)") }
                details = bytes.label
            }
            XCTAssertEqual(details.components(separatedBy: "·").last?.filter(\.isNumber), String(actual), details)
            capture("SavedBatch")
            app.navigationBars["多图转 PDF"].buttons.firstMatch.tap()
            let pdfTools = app.navigationBars["PDF 工具"].firstMatch
            XCTAssertTrue(pdfTools.waitForExistence(timeout: 10))
            pdfTools.buttons.firstMatch.tap()
            tap("tool-工作流")
            XCTAssertTrue(app.navigationBars["工作流"].waitForExistence(timeout: 10))
            capture("Flows")
        }

        /// The DOCX readback can still be displaying its spinner when the share
        /// button is enabled. Require the synthetic first page on screen.
        /// The filename, segmented control and navigation bar cannot pass.
        @MainActor private func renderedPage(named name: String, ledger: Bool) throws {
            let markers = ledger ? ["SAMPLE"] : ["PDFFIRST", "PDFIRST"]
            if let shot = try wordPreviewShot(containing: markers) {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = "iToolbox-Workshop-" + name
                attachment.lifetime = .keepAlways
                add(attachment)
                return
            }
            snapshot(name + "-NotRendered")
            XCTFail("预览区没有显示合成文件第一页的正文标记（\(name)）")
        }

        @MainActor func testConvertPickedPDFToWordAndSave() throws {
            try checkWordPreview(ledger: false)
        }

        /// Capture the DOCX readback on both sides of publication.
        /// The independent reader also verifies the two-tone logo in the
        /// preview region of each screen.
        @MainActor func testWordShowsLedgerPictureBeforeAndAfterSaving() throws {
            try checkWordPreview(ledger: true)
        }

        @MainActor private func checkWordPreview(ledger: Bool) throws {
            continueAfterFailure = false
            let app = XCUIApplication()
            let stem = ledger ? "ITBPickerLedger" : "ITBPickerPages"
            let prefix = ledger ? "Ledger" : "Word"
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-itb-picker-fixture", "-itb-folder-fixture"]
            if ledger { app.launchArguments.append("-itb-ledger-fixture") }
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
            touch(all.matching(NSPredicate(format:"label CONTAINS %@", stem + ".pdf")).firstMatch)
            touch(app.buttons["导入已选的 1 项"].firstMatch)
            let mode = all["word-mode"].firstMatch
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            XCTAssertTrue(mode.label.contains("图文混排") || (mode.value as? String)?.contains("图文混排") == true
                          || app.staticTexts["图文混排"].firstMatch.exists)
            let options = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            options.name = "iToolbox-Workshop-" + prefix + "Options"
            options.lifetime = .keepAlways
            add(options)
            touch(all["process"].firstMatch)
            let file = all.matching(NSPredicate(format:"label CONTAINS %@", stem + ".docx")).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout:20))
            XCTAssertTrue(all["word-open-export"].firstMatch.waitForExistence(timeout: 10))
            try renderedPage(named: prefix + "BeforeSaving", ledger: ledger)
            touch(all["word-source"].firstMatch)
            if !all["word-open-source"].firstMatch.waitForExistence(timeout: 4) {
                touch(all["word-source"].firstMatch)
            }
            XCTAssertTrue(all["word-open-source"].firstMatch.waitForExistence(timeout: 10))
            try renderedPage(named: prefix + "Source", ledger: ledger)
            touch(all["word-result"].firstMatch)
            if !all["word-open-export"].firstMatch.waitForExistence(timeout: 4) {
                touch(all["word-result"].firstMatch)
            }
            XCTAssertTrue(all["word-open-export"].firstMatch.waitForExistence(timeout: 10))
            touch(app.buttons["save"].firstMatch)
            XCTAssertTrue(app.buttons["share"].firstMatch.waitForExistence(timeout:20))
            XCTAssertTrue(file.exists)
            XCTAssertTrue(all["word-open-export"].firstMatch.waitForExistence(timeout: 10))
            try renderedPage(named: prefix, ledger: ledger)
        }

        @MainActor private func snapshot(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-Workshop-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }

        @MainActor private func tap(_ item: XCUIElement, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
            guard item.waitForExistence(timeout: 18) else {
                snapshot("ControlMissing")
                XCTFail("未找到 \(item)", file: file, line: line)
                return
            }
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

        @MainActor private func openFiles(_ app: XCUIApplication, codes: Bool = false, delayed: Bool = false) {
            continueAfterFailure = false
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-itb-picker-fixture", "-itb-folder-fixture"]
            if codes { app.launchArguments.append("-itb-codes-fixture") }
            if delayed { app.launchArguments.append("-itb-delayed-folder-fixture") }
            app.launch()
            tap(app.tabBars.buttons[codes ? "工具" : "文件"].firstMatch, in: app)
        }

        @MainActor private func pick(_ name: String, in app: XCUIApplication, delayed: Bool = false) {
            tap(app.buttons["document-folder"].firstMatch, in: app)
            if delayed {
                let retry = app.buttons["import-retry-folder"].firstMatch
                guard retry.waitForExistence(timeout: 18), retry.isHittable else {
                    snapshot("FolderRetryMissing")
                    return XCTFail("慢速读取未给出重试入口")
                }
                snapshot("FolderDelayed")
                guard let point = settledPoint(retry, in: app) else { return }
                point.tap()
            }
            // A cold simulator builds the QR image on the first request.
            // Wait for the actual file button without reopening the picker.
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            guard row.waitForExistence(timeout: 35) else {
                snapshot("FolderMissingRow")
                XCTFail("首次打开文件夹没有列出 \(name)")
                return
            }
            if name == "ITBPickerLabel.png" {
                XCTAssertFalse(app.buttons["import-retry-folder"].firstMatch.exists)
                snapshot(delayed ? "FolderRetryListed" : "CodesListed")
            }
            let deadline = ContinuousClock.now + .seconds(15)
            guard let point = settledPoint(row, in: app, offset: CGVector(dx: 0.38, dy: 0.5),
                                           until: deadline) else { return }
            XCTAssertFalse(row.isSelected)
            guard ContinuousClock.now < deadline else {
                return failInteraction(in: app, name: "iToolbox-Workshop-SelectionTimeout",
                                       reason: "核对文件行时已超时，未发送点击")
            }
            point.tap()
            let checked = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true AND value == %@", "已选，第 1 项"), object: row)
            guard XCTWaiter.wait(for: [checked], timeout: 12) == .completed else {
                return failInteraction(in: app, name: "iToolbox-Workshop-SelectionMissing",
                                       reason: "单击文件行后未出现第一个选中标记")
            }
            if name == "ITBPickerLabel.png" { snapshot(delayed ? "FolderRetrySelected" : "CodesSelected") }
            tap(app.buttons["导入已选的 1 项"].firstMatch, in: app)
        }

        @MainActor func testPDFAppendFromEmptyAndSelectedGrid() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            let folder = app.buttons["import-folder"].firstMatch
            let add = app.buttons["pdf-add"].firstMatch
            let choose = app.buttons["pdf-import"].firstMatch
            func appendPages() {
                tap(folder, in: app)
                let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "ITBPickerPages.pdf"))
                tap(row.firstMatch, in: app)
                tap(app.buttons["导入已选的 1 项"].firstMatch, in: app)
            }
            XCTAssertTrue(choose.waitForExistence(timeout: 10))
            XCTAssertFalse(add.exists)
            appendPages()
            let first = all["pdf-page-1"].firstMatch
            tap(first, in: app)
            XCTAssertFalse(choose.exists)
            XCTAssertEqual(app.buttons.matching(identifier: "pdf-add").count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: "import-folder").count, 1)
            appendPages()
            XCTAssertTrue(all["pdf-page-4"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertTrue((first.value as? String)?.hasPrefix("已选") == true)
            XCTAssertTrue((all["pdf-page-4"].firstMatch.value as? String)?.hasPrefix("未选") == true)
            XCTAssertEqual(app.buttons["pdf-export"].firstMatch.label, "导出所选")

            // Grow the real grid without adding a second import fixture.
            for _ in 0..<3 {
                tap(all["pdf-all"].firstMatch, in: app)
                tap(all["pdf-copy"].firstMatch, in: app)
            }
            tap(all["pdf-jump-to-add"].firstMatch, in: app)
            XCTAssertTrue(add.waitForExistence(timeout: 8) && add.isHittable && folder.isHittable)
            appendPages()
            XCTAssertTrue(all["pdf-page-34"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertEqual(app.buttons["pdf-export"].firstMatch.label, "导出所选")
        }

        @MainActor func testRetryDelayedFolderThenDecodeBarcode() {
            let app = XCUIApplication()
            openFiles(app, codes: true, delayed: true)
            tap(app.descendants(matching: .any)["tool-识别二维码与条码"].firstMatch, in: app)
            pick("ITBPickerLabel.png", in: app, delayed: true)
            tap(app.descendants(matching: .any)["process"].firstMatch, in: app)
            XCTAssertTrue(app.staticTexts["ITB-QR-00042"].firstMatch.waitForExistence(timeout: 25))
            XCTAssertTrue(app.buttons["复制"].firstMatch.waitForExistence(timeout: 5))
            snapshot("FolderRetryDecoded")
        }

        @MainActor func testCameraUnavailableReturnsToImageAndPDFImport() {
            let app = XCUIApplication()
            openFiles(app, codes: true)
            let all = app.descendants(matching: .any)
            tap(all["tool-识别二维码与条码"].firstMatch, in: app)
            XCTAssertTrue(app.buttons["barcode-camera"].firstMatch.waitForExistence(timeout: 10))
            snapshot("CameraEntry")
            tap(app.buttons["barcode-camera"].firstMatch, in: app)
            let fallback = app.buttons["barcode-camera-fallback"].firstMatch
            XCTAssertTrue(fallback.waitForExistence(timeout: 10))
            snapshot("CameraUnavailable")
            tap(fallback, in: app)
            XCTAssertTrue(app.buttons["document-files"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons["document-folder"].firstMatch.exists)
            XCTAssertFalse(all["codes-results"].firstMatch.exists)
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

        @MainActor func testBarcodeExcelCanCloseWithoutLosingTextReport() {
            let app = XCUIApplication()
            openFiles(app, codes: true)
            let all = app.descendants(matching: .any)
            tap(all["tool-识别二维码与条码"].firstMatch, in: app)
            pick("ITBPickerLabel.png", in: app)
            tap(all["process"].firstMatch, in: app)
            let value = app.staticTexts["ITB-QR-00042"].firstMatch
            XCTAssertTrue(value.waitForExistence(timeout: 25))
            tap(all["codes-excel"].firstMatch, in: app)
            let xlsx = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "扫码清单.xlsx")).firstMatch
            XCTAssertTrue(xlsx.waitForExistence(timeout: 15))
            XCTAssertTrue(all["save"].firstMatch.isEnabled)
            snapshot("CodesExcel")
            tap(all["codes-excel-close"].firstMatch, in: app)
            XCTAssertTrue(value.waitForExistence(timeout: 8))
            tap(app.buttons["复制"].firstMatch, in: app)
            XCTAssertTrue(app.buttons["已复制"].firstMatch.waitForExistence(timeout: 5))
            tap(all["save"].firstMatch, in: app)
            XCTAssertTrue(all["share"].firstMatch.waitForExistence(timeout: 12))
        }

        @MainActor func testPDFToPresentationAndSave() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            tap(all["pdf-action-slides"].firstMatch, in: app)
            pick("ITBPickerPages.pdf", in: app)
            XCTAssertTrue(all["slides-aspect"].firstMatch.waitForExistence(timeout: 15))
            snapshot("Slides")
            tap(all["process"].firstMatch, in: app)
            let deck = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ITBPickerPages.pptx")).firstMatch
            XCTAssertTrue(deck.waitForExistence(timeout: 25))
            snapshot("SlidesPreview")
            tap(all["save"].firstMatch, in: app)
            XCTAssertTrue(all["share"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertTrue(deck.exists)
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

        @MainActor func testContinueUnsavedPDFIntoCompressionAndReturn() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            tap(all["pdf-action-nUp"].firstMatch, in: app)
            pick("ITBPickerPages.pdf", in: app)
            tap(all["process"].firstMatch, in: app)
            let share = app.buttons["result-share"].firstMatch
            XCTAssertTrue(share.waitForExistence(timeout: 20))
            XCTAssertTrue(share.isEnabled)
            XCTAssertTrue(all["save"].firstMatch.exists)
            snapshot("UnsavedPDF")
            tap(all["result-continue"].firstMatch, in: app)
            let action = menuItem(in: app, identifier: "result-compress", label: "指定大小压缩")
            let editor = app.navigationBars["指定大小压缩"].firstMatch
            chooseMenuAction(in: app, item: action, label: "指定大小压缩", acknowledgement: editor)
            XCTAssertTrue(all["target"].firstMatch.waitForExistence(timeout: 12))
            XCTAssertTrue(all["process"].firstMatch.waitForExistence(timeout: 16))
            snapshot("ContinueCompression")
            tap(all["process"].firstMatch, in: app)
            let target = all["result-target"].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 24))
            snapshot("CompressionResult")
            // SwiftUI can expose the toolbar group as an Other with the same
            // identifier as its button. Only tap a visible button on the sheet.
            let buttons = app.navigationBars.buttons.matching(NSPredicate(
                format: "identifier == %@ OR label == %@", "done", "完成"))
            let deadline = ContinuousClock.now + .seconds(12)
            let done = observeUI(until: deadline) {
                buttons.allElementsBoundByIndex.first { $0.isEnabled && $0.isHittable }
            }
            guard let done, ContinuousClock.now < deadline else {
                return failInteraction(in: app, name: "iToolbox-Compression-Done",
                                       reason: "压缩结果页没有可点按的完成按钮")
            }
            done.tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                   object: target)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 15), .completed)
            XCTAssertTrue(share.waitForExistence(timeout: 10))
            XCTAssertTrue(share.isEnabled && share.isHittable)
            XCTAssertTrue(all["save"].firstMatch.exists)
            XCTAssertFalse(target.exists)
            snapshot("ReturnedPDF")
        }

        @MainActor func testCurrentPDFOffersPrintBeforeAnyPaperResize() {
            let app = XCUIApplication()
            openFiles(app)
            let all = app.descendants(matching: .any)
            tap(all["tool-PDF 工具"].firstMatch, in: app)
            tap(all["pdf-action-uniformPaper"].firstMatch, in: app)
            XCTAssertFalse(all["document-print-preview"].firstMatch.exists)
            pick("ITBPickerPages.pdf", in: app)
            let printControl = all["document-print-preview"].firstMatch
            if printControl.waitForExistence(timeout: 16) {
                let button = app.buttons["document-print-preview"].firstMatch
                let target = button.waitForExistence(timeout: 2) ? button : printControl
                revealDocumentItem(target, in: app)
                XCTAssertTrue(target.isEnabled)
                XCTAssertTrue(target.label.contains("直接打印当前 PDF"))
            } else {
                let unavailable = all["document-print-notice"].firstMatch
                revealDocumentItem(unavailable, in: app)
                XCTAssertTrue(unavailable.exists)
            }
            XCTAssertFalse(all["save"].firstMatch.exists)
            snapshot("OriginalPrint")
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
