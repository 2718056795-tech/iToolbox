import Foundation

/// Extract existing sentences locally. Keep at most five ranked excerpts in
/// memory and present them in reading order, without generating new claims.
enum NoteHighlights {
    enum Failure: LocalizedError {
        case empty, limit

        var errorDescription: String? {
            switch self {
            case .empty: return "没有可提取的正文。标题、表头、页码、代码块和 JSON 会被跳过，请添加正文或带文字的时间轴。"
            case .limit: return "原文要点最多处理 2 MB 文本，请先拆分文档。"
            }
        }
    }

    private struct Excerpt {
        let index: Int
        let key: String
        let score: Int
        let text: String
        let unfinishedCaption: Bool
    }

    private static let punctuation = CharacterSet(charactersIn: "。.!！?？；;，,、：:*_… ")
    private static let brackets = CharacterSet(charactersIn: "\\[]()（）【】")
    private static let timestamp = try? NSRegularExpression(pattern:
        #"^(?:\*\*|\[)?(\d{1,3}:\d{2}(?::\d{2})?)(?:\*\*|\](?:\([^)]*\))?)?(?=\s|$)"#)
    private static let tableDivider = try? NSRegularExpression(pattern: #"^\|(?:[ \t]*:?-{3,}:?[ \t]*\|)+$"#)
    private static let escapedHeading = try? NSRegularExpression(pattern: ##"^(?:\\#){1,6}(?:\s|$)"##)
    private static let fences = ["```", "~~~", "\\`\\`\\`", "\\~\\~\\~"]
    private static let pageNotices: Set<String> = [
        "> 本机文字识别，结果请核对。", "（此页没有可提取的文字层。）",
        "（此页没有可提取的文字层。）（本机文字识别未完成。）"
    ]

    // Match only bounded excerpts. Compile these once for long transcripts.
    private static let informative = try? NSRegularExpression(pattern:
        #"结论|关键|建议|决定|需要|目标|结果|必须|截止|负责|下一步|风险|已完成|预计|原因|因此|降低|提高|增长|下降|\b(goals?|results?|decisions?|decided|must|should|important|because|therefore|deadlines?|next steps?|action items?|risks?|agreed|completed|reduced|increased|decreased|due by)\b"#)
    private static let metadata = try? NSRegularExpression(pattern:
        #"^(?:(?:标题|题目|作者|来源|title|author|source)\s*[:：]|(?:第\s*\d+(?:\s*/\s*\d+)?\s*页(?:[，, ]*共\s*\d+\s*页)?|page\s+\d+(?:\s*(?:of|/)\s*\d+)?|目录|时间轴|table of contents|transcript)$)"#)
    private static let preamble = try? NSRegularExpression(pattern:
        #"^(?:(?:speaker|说话人)\s*\d+\s*[:：]\s*)?(?:(?:嗯+|呃+|啊+|额+|那个|就是说|然后呢|大家好|um+|uh+|erm+|okay|ok|well|you know|hello everyone)(?:[，,、 ]++|$))+"#)
    private static let noise: Set<String> = [
        "音乐", "掌声", "笑声", "music", "applause", "laughter", "inaudible",
        "谢谢", "谢谢大家", "感谢观看", "感谢收看", "欢迎回来", "感谢大家的收听",
        "thank you", "thanks", "thank you everyone", "thanks for watching", "welcome back"
    ]

    private static func matches(_ pattern: NSRegularExpression?, _ value: String) -> Bool {
        pattern?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    // Keep the entire row together, including leading zeros, decimals and
    // literal escaped pipes in the cell contents. Ignore empty edge cells.
    private static func tableValues(_ line: String) -> String {
        var values = line.drop { $0.isWhitespace || $0 == "|" }
        while let last = values.last, last.isWhitespace || (last == "|" && values.dropLast().last != "\\") {
            values.removeLast()
        }
        return String(values)
    }

    static func make(_ text: String, progress: Progress) async throws -> String {
        func check() throws {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
        }
        try check()
        let bytes = text.utf8.count
        guard bytes <= DocumentMarkdown.outputLimit else { throw Failure.limit }
        // Converted JSON is fenced. A pasted object/array may arrive bare.
        // Require valid JSON so a timestamp or Markdown link isn't discarded.
        if let first = text.first(where: { !$0.isWhitespace }), first == "{" || first == "[",
           text.last(where: { !$0.isWhitespace }) == (first == "{" ? "}" : "]"),
           (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil {
            try check()
            throw Failure.empty
        }
        progress.totalUnitCount = Int64(bytes)
        progress.completedUnitCount = 0
        var best = [Excerpt]()
        var position = 0

        func consider(_ sentence: Substring, stamp: String) throws {
            position += 1
            if position.isMultiple(of: 128) { try check() }
            let prefix = sentence.drop(while: \.isWhitespace).prefix(180)
            // A single grapheme can contain an arbitrary number of combining marks.
            guard prefix.utf8.count <= 1024 else { return }
            let body = prefix.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard body.contains(where: \.isLetter) else { return }
            // Preserve the exact wording in the bullet. Ignore speech fillers
            // only for comparison and scoring, keeping negation and figures.
            var key = body.lowercased().trimmingCharacters(in: punctuation)
            let question = body.hasSuffix("?") || body.hasSuffix("？")
            if let match = preamble?.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)),
               let range = Range(match.range, in: key) {
                key.removeSubrange(range)
            }
            guard !key.isEmpty, !matches(metadata, key) else { return }
            if key.utf8.count < 100, noise.contains(key.trimmingCharacters(in: brackets)) { return }
            let count = key.count
            let numbered = key.contains(where: \.isNumber)
            if key.contains("，") || key.contains(",") {
                if !numbered { key = key.replacingOccurrences(of: "，", with: "") }
                key = key.replacingOccurrences(of: ", ", with: " ")
            }
            if let existing = best.firstIndex(where: { $0.key == key }) {
                // Prefer an answer over an otherwise identical question.
                let old = best[existing].text
                guard !question, old.hasSuffix("?") || old.hasSuffix("？") else { return }
                best.remove(at: existing)
            }
            // Concise CJK decisions often take fewer characters than English.
            let substantive = count >= 8 || (count >= 6 && key.contains { !$0.isASCII && $0.isLetter })
            var score = substantive ? 2 : 0
            if count >= 18 && count <= 120 { score += 1 }
            if numbered { score += 1 }
            if question { score -= 3 }
            let clipped = prefix.endIndex != sentence.endIndex
            if clipped { score -= 2 }
            // Rolling captions sometimes repeat an unfinished phrase and add
            // its ending. Keep the complete cue with its own original time.
            if !stamp.isEmpty, !clipped, let previous = best.firstIndex(where: {
                $0.index == position - 1 && $0.unfinishedCaption && key.hasPrefix($0.key)
            }) {
                best.remove(at: previous)
            }
            if best.count == 5 && score + 3 <= best[4].score { return }
            if matches(informative, key) { score += 3 }
            guard best.count < 5 || score > best[4].score else { return }
            let unfinished = !stamp.isEmpty && count >= 6 && body.last?.isLetter == true && !clipped
            let item = Excerpt(index: position, key: key, score: score,
                               text: stamp + body + (clipped ? "…" : ""), unfinishedCaption: unfinished)
            best.insert(item, at: best.firstIndex { $0.score < score } ?? best.count)
            if best.count > 5 { best.removeLast() }
        }

        // Traverse lines lazily, even for documents with very many blank lines.
        var rest = text[...]
        var fence: String?
        var lastUpdate = 0
        func report(_ processed: Int) throws {
            guard processed - lastUpdate >= 16_384 else { return }
            try check()
            lastUpdate = processed
            progress.completedUnitCount = Int64(processed)
        }
        while !rest.isEmpty {
            let processed = bytes - rest.utf8.count
            try report(processed)
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            var line = rest[..<end].trimmingCharacters(in: .whitespaces)
            rest = rest[end...].dropFirst()
            if let marker = fence {
                if line.hasPrefix(marker) { fence = nil }
                continue
            }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if let marker = fences.first(where: { line.hasPrefix($0) }) {
                fence = marker
                continue
            }
            // TXT/PDF conversion escapes each '#' separately. A literal issue
            // number like \#42 is still text, not an escaped Markdown heading.
            if line.hasPrefix("\\#"), matches(escapedHeading, line) { continue }
            if pageNotices.contains(line) { continue }
            let tableRow = line.hasPrefix("|") && line.hasSuffix("|")
            if tableRow {
                // DocumentMarkdown puts a divider immediately below the header.
                // Its 256-column limit keeps this lookahead small.
                if rest.first == "|" {
                    let next = rest.prefix { !$0.isNewline }
                    if next.utf8.count <= 4096, matches(tableDivider, String(next)) { continue }
                }
                line = tableValues(line)
            }
            // Markdown also permits headings underlined with === or ---.
            if !tableRow, let marker = rest.first, marker == "=" || marker == "-",
               line.last?.isLetter == true || line.last?.isNumber == true {
                let underline = rest.prefix { !$0.isNewline }
                if underline.count >= 3, underline.allSatisfy({ $0 == marker }) { continue }
            }
            if !tableRow, let first = line.first, "-*+>•".contains(first), line.dropFirst().first?.isWhitespace == true {
                line = line.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            var stamp = ""
            if !tableRow, line.hasPrefix("**") || line.hasPrefix("[") || line.first?.isNumber == true,
               let match = timestamp?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let time = Range(match.range, in: line),
               let clock = Range(match.range(at: 1), in: line) {
                stamp = "**\(line[clock])** "
                line.removeSubrange(time)
            }
            if line.contains("](") || line.contains("://") {
                if line.range(of: #"^(?:!?\[[^]]*\]\([^)]*\)|\[[^]]*\]:.*|(?:来源|原视频|链接|Source)[：:].*)$"#,
                              options: [.regularExpression, .caseInsensitive]) != nil { continue }
                line = line.replacingOccurrences(of: #"!?\[([^\[\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"https?://[^\s，。！？]+"#, with: "", options: [.regularExpression, .caseInsensitive])
            }
            // A timestamp belongs to the whole caption. Split prose at
            // sentence boundaries, keeping decimal points inside numbers.
            var start = line.startIndex
            if stamp.isEmpty && !tableRow {
                for (offset, index) in line.indices.enumerated() {
                    if offset > 0 && offset.isMultiple(of: 16_384) {
                        try report(processed + line.utf8.distance(from: line.startIndex, to: index))
                    }
                    let c = line[index]
                    let next = line.index(after: index)
                    if "。!?！？".contains(c) || c == "." && (next == line.endIndex || line[next].isWhitespace) {
                        try consider(line[start..<next], stamp: "")
                        start = next
                    }
                }
            }
            if start < line.endIndex { try consider(line[start...], stamp: stamp) }
        }
        try check()
        guard !best.isEmpty else { throw Failure.empty }
        let bullets = best.sorted { $0.index < $1.index }.map { "- " + $0.text }
        progress.completedUnitCount = progress.totalUnitCount
        return "## 原文要点\n\n" + bullets.joined(separator: "\n") + "\n\n---\n\n"
    }
}
