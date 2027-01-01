import Foundation

/// Offline text comparison for two PDF versions. Pages stay aligned by index.
/// The algorithm is a deterministic Myers diff on normalized lines, then a
/// word-level diff inside a replaced line.
enum PDFDiff {
    enum Kind: String, Equatable, Sendable {
        case unchanged, added, removed, modified
    }

    struct Span: Equatable, Sendable {
        var kind: Kind
        var text: String
    }

    struct Hunk: Equatable, Sendable {
        var kind: Kind
        var before: String
        var after: String
        var spans: [Span]
    }

    struct Page: Equatable, Sendable {
        var index: Int
        var hunks: [Hunk]
        var changed: Bool { hunks.contains { $0.kind != .unchanged } }
    }

    struct Report: Equatable, Sendable {
        var pages: [Page]
        var addedCount: Int
        var removedCount: Int
        var modifiedCount: Int
        var changedPages: [Int]

        var markdown: String {
            var lines = [
                "# PDF 差异",
                "",
                "新增 \(addedCount) 行，删除 \(removedCount) 行，修改 \(modifiedCount) 行。",
                changedPages.isEmpty ? "没有发现文字差异。" : "有变动的页：\(changedPages.map(String.init).joined(separator: "、"))。",
                ""
            ]
            for page in pages where page.changed {
                lines.append("## 第 \(page.index) 页")
                for hunk in page.hunks where hunk.kind != .unchanged {
                    switch hunk.kind {
                    case .added: lines.append("+ \(hunk.after)")
                    case .removed: lines.append("- \(hunk.before)")
                    case .modified:
                        lines.append("- \(hunk.before)")
                        lines.append("+ \(hunk.after)")
                    case .unchanged: break
                    }
                }
                lines.append("")
            }
            return lines.joined(separator: "\n")
        }
    }

    static func compare(before: [String], after: [String], ignoreWhitespace: Bool = true) -> Report {
        let count = max(before.count, after.count)
        var pages = [Page]()
        var added = 0, removed = 0, modified = 0
        var changed = [Int]()
        for index in 0..<count {
            if Task.isCancelled { break }
            let left = index < before.count ? lines(in: before[index], ignoreWhitespace: ignoreWhitespace) : []
            let right = index < after.count ? lines(in: after[index], ignoreWhitespace: ignoreWhitespace) : []
            let hunks = diff(left, right)
            for hunk in hunks {
                switch hunk.kind {
                case .added: added += 1
                case .removed: removed += 1
                case .modified: modified += 1
                case .unchanged: break
                }
            }
            let page = Page(index: index + 1, hunks: hunks)
            if page.changed { changed.append(page.index) }
            pages.append(page)
        }
        return Report(pages: pages, addedCount: added, removedCount: removed,
                      modifiedCount: modified, changedPages: changed)
    }

    static func lines(in text: String, ignoreWhitespace: Bool) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                let raw = String(line)
                guard ignoreWhitespace else { return raw }
                return raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            .filter { !$0.isEmpty }
    }

    private static func diff(_ before: [String], _ after: [String]) -> [Hunk] {
        let script = myers(before, after)
        var hunks = [Hunk]()
        var index = 0
        while index < script.count {
            let step = script[index]
            if step.kind == .removed, index + 1 < script.count, script[index + 1].kind == .added {
                let next = script[index + 1]
                hunks.append(Hunk(kind: .modified, before: step.text, after: next.text,
                                  spans: words(step.text, next.text)))
                index += 2
                continue
            }
            hunks.append(Hunk(kind: step.kind, before: step.kind == .added ? "" : step.text,
                              after: step.kind == .removed ? "" : step.text, spans: []))
            index += 1
        }
        return hunks
    }

    private struct Step {
        var kind: Kind
        var text: String
    }

    /// Myers shortest edit script. Equal lines stay unchanged; the rest are
    /// deletions followed by insertions, which the caller may pair as modifications.
    private static func myers(_ before: [String], _ after: [String]) -> [Step] {
        let n = before.count, m = after.count
        if n == 0 { return after.map { Step(kind: .added, text: $0) } }
        if m == 0 { return before.map { Step(kind: .removed, text: $0) } }
        // Only the active diagonals are needed. Bound trace storage to about
        // 1 MiB per invocation, even for disjoint long paragraphs.
        let max = min(n + m, 256)
        func replacement() -> [Step] {
            var steps = [Step]()
            for i in 0..<Swift.max(n, m) {
                if Task.isCancelled { return [] }
                if i < n && i < m && before[i] == after[i] {
                    steps.append(Step(kind: .unchanged, text: before[i]))
                } else {
                    if i < n { steps.append(Step(kind: .removed, text: before[i])) }
                    if i < m { steps.append(Step(kind: .added, text: after[i])) }
                }
            }
            return steps
        }
        if abs(m - n) > max { return replacement() }
        var trace = [[Int]]()
        var v = Array(repeating: 0, count: 2 * max + 1)
        let offset = max
        var distance = -1
        search: for d in 0...max {
            if Task.isCancelled { return [] }
            for k in stride(from: -d, through: d, by: 2) {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, before[x] == after[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n, y >= m {
                    distance = d
                    trace.append(v)
                    break search
                }
            }
            trace.append(v)
        }
        if distance < 0 { return replacement() }
        var x = n, y = m
        var steps = [Step]()
        for d in stride(from: distance, through: 0, by: -1) {
            let previous = d == 0 ? Array(repeating: 0, count: 2 * max + 1) : trace[d - 1]
            let k = x - y
            let previousK: Int
            if d == 0 {
                previousK = 0
            } else if k == -d || (k != d && previous[offset + k - 1] < previous[offset + k + 1]) {
                previousK = k + 1
            } else {
                previousK = k - 1
            }
            let previousX = d == 0 ? 0 : previous[offset + previousK]
            let previousY = previousX - previousK
            while x > previousX, y > previousY {
                steps.append(Step(kind: .unchanged, text: before[x - 1]))
                x -= 1
                y -= 1
            }
            if d > 0 {
                if x == previousX {
                    steps.append(Step(kind: .added, text: after[y - 1]))
                    y -= 1
                } else {
                    steps.append(Step(kind: .removed, text: before[x - 1]))
                    x -= 1
                }
            }
        }
        return steps.reversed()
    }

    private static func words(_ before: String, _ after: String) -> [Span] {
        if before.utf8.count + after.utf8.count > 4096 {
            return [Span(kind: .removed, text: before), Span(kind: .added, text: after)]
        }
        let changes = myers(tokens(before), tokens(after))
        var result = [Span]()
        for change in changes {
            if change.kind == result.last?.kind {
                result[result.count - 1].text += change.text
            } else {
                result.append(Span(kind: change.kind, text: change.text))
            }
        }
        return result
    }

    private static func tokens(_ text: String) -> [String] {
        var result = [String]()
        var current = ""
        for character in text {
            if character.isASCII && character.isLetter {
                current.append(character)
            } else {
                if !current.isEmpty { result.append(current); current = "" }
                result.append(String(character))
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
