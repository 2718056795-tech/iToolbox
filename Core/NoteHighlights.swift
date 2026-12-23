import Foundation

/// Extract existing sentences locally. Keep at most five ranked excerpts in
/// memory and present them in reading order, without generating new claims.
enum NoteHighlights {
    enum Failure: LocalizedError {
        case empty, limit

        var errorDescription: String? {
            switch self {
            case .empty: return "没有可提取的正文，请添加文字或带内容的时间轴。"
            case .limit: return "原文要点最多处理 2 MB 文本，请先拆分文档。"
            }
        }
    }

    private struct Excerpt {
        let index: Int
        let key: String
        let score: Int
        let text: String
    }

    private static let punctuation = CharacterSet(charactersIn: "。.!！?？；;*_ ")

    static func make(_ text: String, progress: Progress) async throws -> String {
        func check() throws {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
        }
        try check()
        let bytes = text.utf8.count
        guard bytes <= DocumentMarkdown.outputLimit else { throw Failure.limit }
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
            let key = body.lowercased().trimmingCharacters(in: punctuation)
            guard !best.contains(where: { $0.key == key }) else { return }
            let count = body.count
            var score = count >= 8 ? 2 : 0
            if count >= 18 && count <= 120 { score += 1 }
            if body.contains(where: \.isNumber) { score += 1 }
            let clipped = prefix.endIndex != sentence.endIndex
            if clipped { score -= 2 }
            if best.count == 5 && score + 3 <= best[4].score { return }
            if key.range(of: #"结论|关键|建议|决定|需要|目标|结果|必须|\b(goal|result|decision|must|should|important|because)\b"#,
                         options: .regularExpression) != nil { score += 3 }
            guard best.count < 5 || score > best[4].score else { return }
            let item = Excerpt(index: position, key: key, score: score, text: stamp + body + (clipped ? "…" : ""))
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
            if line.hasPrefix("~~~") || line.hasPrefix("```") {
                fence = String(line.prefix(3))
                continue
            }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if let first = line.first, "-*+>•".contains(first), line.dropFirst().first?.isWhitespace == true {
                line = line.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            var stamp = ""
            if line.hasPrefix("**") || line.hasPrefix("[") || line.first?.isNumber == true,
               let time = line.range(of: #"^(?:\*\*|\[)?\d{2}:\d{2}(?::\d{2})?(?:\*\*|\](?:\([^)]*\))?)?(?=\s|$)"#,
                                     options: .regularExpression) {
                let clock = line[time].prefix { $0 != "]" }.filter { $0.isNumber || $0 == ":" }
                stamp = "**" + clock + "** "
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
            if stamp.isEmpty {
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
