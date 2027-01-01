#if targetEnvironment(simulator)
import XCTest

/// Run once on the dedicated simulator between -publish-zip and -finish-unzip.
/// Only the system Files app opens the archive. No document is opened here.
final class FilesSetupTests: XCTestCase {
    @MainActor
    func testUnpackSamples() {
        continueAfterFailure = false
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        files.launch()
        XCTAssertTrue(files.wait(for: .runningForeground, timeout: 20))

        func capture(_ stage: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "ITBFiles-Unpack-" + stage
            image.lifetime = .keepAlways
            add(image)
        }
        func fail(_ message: String) {
            capture("Failure")
            XCTFail(message)
        }
        @discardableResult
        func choose(_ titles: [String], in query: XCUIElementQuery, timeout: TimeInterval = 4) -> Bool {
            let labels = titles as NSArray
            let item = query.matching(NSPredicate(format: "label IN %@ OR identifier IN %@", labels, labels)).firstMatch
            guard item.waitForExistence(timeout: timeout), item.isEnabled, item.isHittable else { return false }
            item.tap()
            return true
        }
        func inFolder(_ name: String, timeout: TimeInterval = 0) -> Bool {
            let bar = files.navigationBars[name].firstMatch
            if bar.exists { return true }
            let title = files.navigationBars.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH[c] %@", name)).firstMatch
            if timeout == 0 { return title.exists }
            return title.waitForExistence(timeout: timeout) || bar.exists
        }
        // Large Files icons sometimes lack a usable accessibility activation
        // point. Tap the visible thumbnail, never an item in Recents.
        func tapItem(_ item: XCUIElement) -> Bool {
            guard item.exists, item.isEnabled, !files.alerts.firstMatch.exists else { return false }
            let frame = item.frame
            let offset = frame.width > frame.height * 2 ? CGVector(dx: 0.36, dy: 0.5) : CGVector(dx: 0.5, dy: 0.28)
            let point = item.coordinate(withNormalizedOffset: offset)
            guard frame.width > 1, frame.height > 1, frame.contains(point.screenPoint),
                  files.frame.contains(point.screenPoint) else { return false }
            point.tap()
            return true
        }

        let browse = ["浏览", "Browse"]
        let local = ["我的 iPhone", "我的iPhone", "On My iPhone"]
        let source = files.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "ITBFiles")).firstMatch
        for _ in 0..<2 {
            guard choose(["继续", "Continue", "开始使用", "Get Started"], in: files.buttons) else { break }
        }
        for _ in 0..<3 {
            if inFolder("ITBFiles") { break }
            if !choose(browse, in: files.tabBars.buttons) { choose(browse, in: files.buttons) }
            if inFolder("ITBFiles") { break }
            if !source.waitForExistence(timeout: 3) {
                let items = files.descendants(matching: .any)
                if !choose(local, in: items) {
                    choose(browse, in: files.navigationBars.buttons)
                    choose(local, in: items)
                }
            }
            if source.waitForExistence(timeout: 8), tapItem(source) { break }
        }
        guard inFolder("ITBFiles", timeout: 12) else { return fail("未进入本机 ITBFiles 目录") }

        // Extensions may be hidden. Publication requires an empty destination
        // and the archive is the only matching item before extraction.
        let entries = files.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "ImportCheck"))
        let archive = entries.firstMatch
        guard archive.waitForExistence(timeout: 15), entries.count == 1 else {
            return fail("未找到唯一的 ImportCheck 压缩包")
        }
        let originalLabel = archive.label
        let originalID = archive.identifier
        capture("Archive")
        guard tapItem(archive) else { return fail("无法点按 ImportCheck 压缩包") }

        // Some versions navigate into the new folder. Otherwise wait for
        // both entries, then open only a distinguishable, non-ZIP item.
        let deadline = Date().addingTimeInterval(30)
        while !inFolder("ImportCheck", timeout: 1), Date() < deadline {
            guard inFolder("ITBFiles"), entries.count == 2 else { continue }
            let pair = entries.allElementsBoundByIndex
            guard pair.count == 2 else { continue }
            let knownLabel = pair.contains { $0.label == originalLabel }
            let knownID = !originalID.isEmpty && pair.contains { $0.identifier == originalID }
            let candidates = pair.filter { item in
                let label = item.label.lowercased()
                guard !label.contains("zip"), !label.contains("压缩"),
                      !item.identifier.lowercased().hasSuffix(".zip") else { return false }
                return label.contains("folder") || label.contains("文件夹")
                    || (knownLabel && item.label != originalLabel) || (knownID && item.identifier != originalID)
            }
            guard candidates.count == 1, let directory = candidates.first else { continue }
            guard tapItem(directory) else { return fail("无法进入解压后的 ImportCheck 文件夹") }
            break
        }
        guard inFolder("ImportCheck", timeout: 12) else { return fail("解压后未进入 ImportCheck 文件夹") }
        for name in ["01-Pages", "03-Word", "04-Windows"] {
            let sample = files.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", name)).firstMatch
            guard sample.waitForExistence(timeout: 10) else { return fail("解压目录中缺少 " + name) }
        }
        capture("Verified")
    }
}
#endif
