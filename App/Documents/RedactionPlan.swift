import PDFKit

/// Shared by the interactive preview and the exporter. Only value types leave
/// the PDFKit worker. Manual marks never contribute to a phrase's hit count.
struct RedactionPlan {
    struct Hit {
        let phrase: String
        let count: Int
    }

    let layouts: [PDFRedaction.Layout]
    let marks: [[CGRect]]
    let hits: [Hit]
    let unsearchable: [Int]

    private struct Location: Equatable {
        let page: Int
        let box: CGRect
    }

    private static var limitIssue: DocumentIssue {
        let limit = PDFRedaction.matchLimit
        return DocumentIssue("匹配超过 \(limit) 处，请缩小文字范围。", "More than \(limit) matches. Narrow the search.")
    }

    static func phrases(_ text: String) throws -> [String] {
        do {
            return try PDFRedaction.phrases(in: text)
        } catch PDFRedaction.InputError.tooMany {
            let limit = PDFRedaction.phrasesLimit
            throw DocumentIssue("最多输入 \(limit) 条不同的关键词。", "Enter at most \(limit) distinct phrases.")
        } catch PDFRedaction.InputError.tooLong(let line) {
            let limit = PDFRedaction.lengthLimit
            throw DocumentIssue("第 \(line) 行超过 \(limit) 个字符。", "Line \(line) exceeds \(limit) characters.")
        }
    }

    init(_ doc: PDFDocument, text: String, progress: Progress) throws {
        let phrases = try Self.phrases(text)
        guard doc.pageCount > 0, doc.pageCount <= PDFBook.limit, !doc.isLocked else { throw DocumentIssue.invalid }
        var layouts = [PDFRedaction.Layout]()
        var unsearchable = [Int]()
        var spellings = SearchIdeographs.Spellings(phrases, budget: PDFRedaction.matchLimit)
        for index in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            guard let page = doc.page(at: index), let ref = page.pageRef,
                  let layout = PDFRedaction.Layout(media: ref.getBoxRect(.mediaBox), crop: ref.getBoxRect(.cropBox),
                                                    rotation: Int(ref.rotationAngle)),
                  (page.rotation % 360 + 360) % 360 == layout.rotation else {
                throw DocumentIssue("无法核对第 \(index + 1) 页的尺寸或旋转方向。",
                                    "Cannot verify the size or rotation of page \(index + 1).")
            }
            try PDFWordVisibility.checkOverlays(page, index: index)
            guard page.annotations.isEmpty else {
                throw DocumentIssue("文档含批注或表单，请先提供扁平化副本。", "Flatten annotations and forms before redacting.")
            }
            if let source = page.string, source.contains(where: { !$0.isWhitespace }) {
                guard try spellings.collect(in: source) else { throw Self.limitIssue }
            } else {
                unsearchable.append(index + 1)
            }
            layouts.append(layout)
        }
        var marks = Array(repeating: [CGRect](), count: layouts.count)
        var hits = [Hit]()
        var total = 0
        for (number, phrase) in phrases.enumerated() {
            try PDFProcessor.check(progress)
            var found = [[Location]]()
            for spelling in spellings.variants[number] {
                try PDFProcessor.check(progress)
                var previous: PDFSelection?
                var iterations = 0
                while let match = doc.findString(spelling, fromSelection: previous, withOptions: [.caseInsensitive]) {
                    try PDFProcessor.check(progress)
                    iterations += 1
                    guard iterations <= PDFRedaction.matchLimit else { throw Self.limitIssue }
                    previous = match
                    // Use actual PDFKit line selections even for alternate
                    // spellings. A union can destroy text between lines.
                    let lines = match.selectionsByLine()
                    guard !lines.isEmpty else { throw Self.positionIssue }
                    var locations = [Location]()
                    for line in lines {
                        guard line.pages.count == 1, let page = line.pages.first else { throw Self.positionIssue }
                        let index = doc.index(for: page)
                        guard layouts.indices.contains(index), let box = layouts[index].mark(line.bounds(for: page))
                        else { throw Self.positionIssue }
                        locations.append(Location(page: index, box: box))
                    }
                    // PDFKit may itself match both spellings at one location.
                    if found.contains(locations) { continue }
                    total += 1
                    guard total <= PDFRedaction.matchLimit else { throw Self.limitIssue }
                    found.append(locations)
                    for location in locations { marks[location.page].append(location.box) }
                }
            }
            hits.append(Hit(phrase: phrase, count: found.count))
        }
        self.layouts = layouts
        self.unsearchable = unsearchable
        self.marks = marks
        self.hits = hits
    }

    private static let positionIssue = DocumentIssue(
        "无法定位全部匹配文字，请检查裁剪范围或改用手动区域。",
        "Some matches could not be located. Check the crop or use manual redaction.")

    func manualBox(_ step: DocumentStep) throws -> CGRect? {
        guard step.redactManual else { return nil }
        guard (1...layouts.count).contains(step.page) else {
            throw DocumentIssue("手动区域的页码必须在 1 到 \(layouts.count) 之间。",
                                "The manual area must be on page 1 through \(layouts.count).")
        }
        guard let rect = PDFRedaction.manualBox(x: step.redactX, y: step.redactY, width: step.redactW,
                                                height: step.redactH, page: layouts[step.page - 1].pixels.size) else {
            throw DocumentIssue("请在页内框选，宽高至少各占 2%。", "Keep the box on the page and at least 2% wide and tall.")
        }
        return rect.integral
    }

    func validatedMarks(_ step: DocumentStep) throws -> [[CGRect]] {
        let manual = try manualBox(step)
        guard !hits.isEmpty || manual != nil else {
            throw DocumentIssue("请输入关键词或框选区域。", "Enter a phrase or draw a box.")
        }
        if !hits.isEmpty, !unsearchable.isEmpty {
            let pages = unsearchable.map(String.init).joined(separator: ", ")
            throw DocumentIssue("第 \(pages) 页无可搜索文字，可能是扫描页。请先识字或清空关键词并手动框选。",
                                "No searchable text on pages \(pages). Run OCR first or clear the phrases and draw a box.")
        }
        let missing = hits.filter { $0.count == 0 }.map(\.phrase).joined(separator: " · ")
        guard missing.isEmpty else {
            throw DocumentIssue("未找到以下关键词，无法导出。\n\(missing)", "No matches for these phrases. Export stopped.\n\(missing)")
        }
        var result = marks
        if let manual { result[step.page - 1].append(manual) }
        return result
    }
}
