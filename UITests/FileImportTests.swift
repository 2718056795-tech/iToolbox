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

    // Independent paths. Neither may recover a failed first-selection test.
    @MainActor
    func testNotesFromTextWithOneTimeConfirmationKeepsTap() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    confirmedNote: true, noteEntry: .confirmOnce)
    }

    @MainActor
    func testNotesHostedFolderAfterTwoCancelledFileRequests() {
        checkImport("04-Windows", in: .notes(["中文文档导入成功。", "海岸记录第 4 页。"]),
                    selectDirectory: true, hosted: true, noteEntry: .folderAfterCancels)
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

    private enum NoteEntry { case primary, confirmOnce, folderAfterCancels }

    @MainActor
    private func checkImport(_ filename: String, in destination: Destination = .pdf, selectDirectory: Bool = false,
                             hosted: Bool = false, cancelBeforeSelection: Bool = false, confirmedNote: Bool = false,
                             noteEntry: NoteEntry = .primary) {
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
        if tapNote || noteEntry != .primary { app.launchArguments += ["-noteDocumentOpening", "tap"] }
        app.launch()

        func capture(_ stage: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            let screen: String
            switch noteEntry {
            case .primary: screen = selectDirectory ? "Folder" : cancelBeforeSelection ? name + "-Reopen" : name
            case .confirmOnce: screen = "Notes-ConfirmOnce"
            case .folderAfterCancels: screen = "HostedNotes-FolderAfterCancels"
            }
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
        // Files may hide the extension or append a comma and type to the label.
        let suffixes = ["01-Pages": "pdf", "02-Scan": "pdf", "03-Word": "docx", "04-Windows": "txt",
                        "05-Zemax": "zmx", "06-CodeV": "seq", "07-Transparent": "png"]
        guard let suffix = suffixes[filename] else { return fail("未知样本，未选择任何文件") }
        let stem = NSRegularExpression.escapedPattern(for: filename)
        let labelPattern = "^" + stem + #"(?:\."# + suffix + #")?(?:,.*)?$"#
        let file = app.cells.matching(NSPredicate(format: "label MATCHES[c] %@", labelPattern)).firstMatch
        let kit = NSPredicate(format: "label BEGINSWITH[c] %@", "ImportCheck")
        let currentFolder = app.navigationBars.descendants(matching: .any).matching(kit).firstMatch
        // Match only the system picker's navigation control, never an app action.
        let open = app.navigationBars.containing(kit).buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(打开|Open|选取|Choose|选择|Select|添加|Add|完成|Done)(\s*[（(]?[0-9]+.*)?$"#))
            .firstMatch

        func ready(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            let predicate = NSPredicate(format: item === result && destination == .image
                ? "exists == true" : "exists == true AND isEnabled == true AND isHittable == true")
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: item)
            let deadline = ContinuousClock.now + .seconds(timeout)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed && ContinuousClock.now < deadline
        }

        // Files cells can report an invalid activation point. Existence and a
        // visible frame are enough; the tap itself uses the thumbnail.
        func visible(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            let deadline = ContinuousClock.now + .seconds(timeout)
            guard item.waitForExistence(timeout: timeout), ContinuousClock.now < deadline else { return false }
            let frame = item.frame
            return frame.width > 1 && frame.height > 1 && app.frame.intersects(frame) && ContinuousClock.now < deadline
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

        func dismissFiles() {
            if !choose(["取消", "Cancel", "关闭", "Close"], in: app.navigationBars.buttons) {
                let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
                let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                top.press(forDuration: 0.1, thenDragTo: bottom)
            }
        }

        func reopenPicker(_ reason: String) -> Bool {
            print("Synthetic Files reopen: reason=\(reason)")
            // Only restart a pending system sheet. Never clear an app error
            // or substitute a folder grant, paste or a pre-authorized URL.
            guard !error.exists, !result.exists, !(importer.exists && importer.isHittable) else { return false }
            dismissFiles()
            guard ready(importer, timeout: 15), !file.exists, !error.exists, !result.exists else { return false }
            if notesSelection && reason == "cancel" {
                let hint = element("notes-confirm-open")
                guard hint.waitForExistence(timeout: 8), hint.label.contains("打开"),
                      !tapNote || hint.label.contains("选中后确认"),
                      importer.label.contains("重新选择文档") else {
                    fail("取消后未显示下一次选取的打开步骤")
                    return false
                }
                capture("OpenHint")
            }
            importer.tap()
            guard showFile() else { return false }
            capture("Reopened")
            return true
        }

        // An icon cell includes its filename, size, time and empty margins.
        // Tap the visible thumbnail itself, not the system cell's default
        // activation point. A list row has its label beside the icon.
        var selections = 0
        func tapDocument(_ item: XCUIElement, directNoteTap: Bool = false) -> Bool {
            guard selections == 0 else { return false }
            guard visible(item, timeout: 8), currentFolder.exists else { return false }
            // The thumbnail can appear before Files will accept the tap.
            // Keep one tap, on the same thumbnail, once the cell stops moving.
            // Files cells can report an invalid activation point, so hittable
            // is not required.
            let deadline = ContinuousClock.now + .seconds(12)
            var previous = CGRect.null
            var stableSamples = 0
            func unchanged(_ a: CGRect, _ b: CGRect) -> Bool {
                !a.isNull && !b.isNull && abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
                    && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
            }
            // One AX read per sample. Never combine a stale enabled flag with a newer frame.
            func candidate() -> CGRect? {
                guard let cell = try? item.snapshot(), cell.isEnabled, !cell.isSelected,
                      cell.frame.width > 1, cell.frame.height > 1 else { return nil }
                return cell.frame
            }
            let settled: CGRect? = observeUI(until: deadline) {
                guard let current = candidate() else {
                    stableSamples = 0
                    previous = .null
                    return nil
                }
                let stable = unchanged(current, previous)
                stableSamples = stable ? stableSamples + 1 : 0
                previous = current
                return stableSamples == 2 ? current : nil
            }
            guard let settled, currentFolder.exists, !app.alerts.firstMatch.exists,
                  !error.exists, !result.exists, ContinuousClock.now < deadline,
                  let frame = candidate(), ContinuousClock.now < deadline else { return false }
            let viewport = app.frame
            guard unchanged(frame, settled), viewport.intersects(frame), ContinuousClock.now < deadline else { return false }
            let listRow = frame.width > 2 * frame.height
            // Aim at the selection circle on the multi-select thumbnail.
            // The single-tap picker has no circle. Use the thumbnail itself.
            let point = listRow ? CGVector(dx: 0.36, dy: 0.50)
                : CGVector(dx: 0.50, dy: directNoteTap ? 0.28 : 0.34)
            let target = CGPoint(x: frame.minX + frame.width * point.dx, y: frame.minY + frame.height * point.dy)
            guard frame.contains(target), viewport.contains(target) else { return false }
            let coordinate = app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: target.x - viewport.minX, dy: target.y - viewport.minY))
            if directNoteTap {
                // Check the actual remote cell when possible, then use its
                // verified location on the application. Resolving a remote
                // cell again during touch synthesis can trigger fresh AX
                // queries between finger-down and finger-up.
                let hittable = item.isHittable
                let touch = hittable ? item.coordinate(withNormalizedOffset: point) : coordinate
                let resolved = touch.screenPoint
                let screen = coordinate.screenPoint
                print("Files direct target: hittable=\(hittable), resolved=\(resolved), expected=\(target)")
                guard abs(resolved.x - target.x) < 1, abs(resolved.y - target.y) < 1,
                      abs(screen.x - target.x) < 1, abs(screen.y - target.y) < 1,
                      currentFolder.exists, let latest = candidate(),
                      unchanged(latest, frame) else { return false }
                guard ContinuousClock.now < deadline else { return false }
                coordinate.tap()
                selections += 1
                print("Files \(listRow ? "list" : "grid") tap \(screen)")
                return true
            }
            guard ContinuousClock.now < deadline else { return false }
            coordinate.press(forDuration: 0.1)
            selections += 1
            print("Files \(listRow ? "list" : "grid") tap \(target)")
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
        if noteEntry != .primary {
            XCTAssertTrue(element("notes-tap-help").waitForExistence(timeout: 8))
            XCTAssertFalse(element("notes-confirm-open").exists)
            XCTAssertTrue(element("notes-confirm-once").exists)
            capture("TapPreference")
        } else if confirmedNote {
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
        if noteEntry == .folderAfterCancels {
            let direct = element("notes-import")
            // Cancel *before* touching any file, first in tap mode, then
            // in the read-only retry. Only the folder action grants a folder.
            for attempt in 1...2 {
                tap(direct)
                guard showFile(), currentFolder.exists, visible(file, timeout: 10) else {
                    return fail("第 \(attempt) 次未打开系统样本目录")
                }
                capture("BeforeCancel\(attempt)")
                dismissFiles()
                guard ready(direct, timeout: 15), !currentFolder.exists, !file.exists,
                      !error.exists, !result.exists else { return fail("取消后未回到空白笔记入口") }
                let help = element("notes-import-alternatives")
                XCTAssertTrue(help.waitForExistence(timeout: 5))
                XCTAssertTrue(help.label.contains("按文件夹筛选") && help.label.contains("粘贴"))
                XCTAssertTrue(help.label.contains("旧版容器可能复制整个目录"))
                XCTAssertTrue(element("import-paste").exists)
                if attempt == 1 {
                    XCTAssertTrue(direct.label.contains("重新选择文档"))
                    XCTAssertTrue(element("notes-confirm-open").label.contains("选中后确认"))
                    XCTAssertFalse(element("notes-confirm-once").exists)
                } else {
                    XCTAssertTrue(element("notes-tap-help").exists)
                    XCTAssertFalse(element("notes-confirm-open").exists)
                    XCTAssertTrue(element("notes-confirm-once").exists)
                }
                capture("Alternatives\(attempt)")
            }
        }
        tap(noteEntry == .confirmOnce ? element("notes-confirm-once") : importer)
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
            if noteEntry == .folderAfterCancels {
                XCTAssertTrue(element("import-change-folder").exists)
                capture("FirstListing")
                tap(app.navigationBars.buttons["取消"].firstMatch)
                guard ready(importer, timeout: 12), !result.exists, !error.exists else {
                    return fail("取消筛选后不应读取任何文档")
                }
                tap(importer)
                guard ready(document, timeout: 15), !currentFolder.exists,
                      element("import-change-folder").exists else {
                    return fail("模拟宿主重新筛选时没有复用原目录授权")
                }
                capture("ReusedListing")
            }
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
                return fail("系统样本目录中的目标未就绪、超时或触点偏移，未执行点按")
            }
            // Record the initial selection. The editor must still show the decoded body.
            if singleNote || confirmedNote { capture("Tapped") }
        } else {
            file.tap()
            selections += 1
        }
        let singleSelection = optics || singleNote
        var confirmations = 0
        do {
            // A one-tap transfer may already have replaced Files with the
            // editor. Do not mistake the editor's Done button for Open.
            let timeout: TimeInterval = singleSelection ? 3 : 20
            let deadline = ContinuousClock.now + .seconds(timeout)
            if ready(open, timeout: timeout), currentFolder.exists, file.exists {
                if singleNote { return fail("轻点即打开出现了系统确认步骤，未补点") }
                capture("Selected")
                guard ContinuousClock.now < deadline, currentFolder.exists, file.exists,
                      open.exists, open.isEnabled, open.isHittable,
                      ContinuousClock.now < deadline else {
                    return fail("确认打开前已超时或系统选择器发生变化，未发送点击")
                }
                open.tap()
                confirmations += 1
            } else if confirmedNote || (tapNote && cancelBeforeSelection) {
                if result.exists && !currentFolder.exists {
                    // Separate content delivery from confirmation. An early
                    // return must not be credited as an explicit Open.
                    verifyDocument()
                    capture("ReturnedWithoutOpen")
                    return fail("点选后已出现编辑器，但未执行系统「打开」，确认流程未通过")
                }
                return fail("确认模式和取消后重选必须能在第一次选取时点一次系统「打开」")
            } else if !singleSelection {
                // A thumbnail tap can close Files and finish the import before
                // Open becomes hittable. The later checks still require the document.
                guard result.exists || ready(result, timeout: 8) else {
                    return fail("选中 \(filename) 后系统「打开」按钮不可操作")
                }
            }
        }

        // Preserve the stalled picker. A later callback, a second Open or a
        // new request cannot establish delivery of the first selection.
        guard ready(result, timeout: 25) else {
            capture("WaitingForReturn")
            guard !error.exists else { return fail("应用报告 \(filename) 导入失败") }
            if notesSelection {
                let cell = try? file.snapshot()
                let shown = cell.map { app.frame.intersects($0.frame) } ?? false
                let selected = cell?.isSelected ?? false
                let confirm = open.exists && open.isEnabled
                print("Files after single tap: directory=\(currentFolder.exists), file=\(shown), selected=\(selected), confirm=\(confirm), alert=\(app.alerts.firstMatch.exists), importer=\(importer.exists && importer.isHittable)")
                if importer.exists, importer.isHittable, element("notes-confirm-open").exists { capture("RetryHint") }
            } else if file.exists && file.isHittable {
                capture("Retry")
            }
            return fail("首次选取 \(filename) 后未在 25 秒内收到导入结果，不重选或再次确认")
        }
        let extraConfirmations = max(0, confirmations - (singleNote ? 0 : 1))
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
        // Verify both the contents and the number of actual selection gestures.
        XCTAssertEqual(selections, 1, "首次选取没有交付文件，重选不算首次成功")
        if singleNote {
            XCTAssertEqual(extraConfirmations, 0, "普通单选必须直接打开笔记，无需再次确认")
        } else if confirmedNote || tapNote {
            XCTAssertEqual(confirmations, 1, "确认模式和取消后重选应恰好点一次系统「打开」")
        }
        if noteEntry == .confirmOnce {
            tap(app.buttons["新建"].firstMatch)
            tap(app.alerts.buttons["清除并新建"].firstMatch)
            XCTAssertTrue(element("notes-tap-help").waitForExistence(timeout: 10))
            XCTAssertTrue(element("notes-confirm-once").exists)
            XCTAssertFalse(element("notes-confirm-open").exists)
            XCTAssertFalse(element("notes-import-alternatives").exists)
            XCTAssertFalse(result.exists)
            capture("TapRestored")
        }
    }
}
private extension CGRect {
    var centerForImport: CGPoint { CGPoint(x: midX, y: midY) }
}
#endif
