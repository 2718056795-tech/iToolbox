import Foundation

/// Text-only printing. Keep code and tables literal. This parser never
/// executes HTML, visits a link or fetches an image.
enum NotePrintLayout {
    enum Style: Hashable, Sendable {
        case heading(Int), body, code, quote, list, blank
    }
    struct Line: Equatable, Sendable {
        let text: String
        let style: Style
    }
    static let maxBytes = 768 * 1024
    static let maxUnits = 250_000
    static let maxLines = 18_000

    static func lines(_ draft: String, source: Bool = false, progress: Progress? = nil) throws -> [Line] {
        try check(progress)
        guard draft.utf8.count <= maxBytes, draft.utf16.count <= maxUnits else { throw limit }
        guard !draft.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw DocumentMarkdown.Failure("内容包含不可打印的空字符，请核对笔记。")
        }
        let normalized = draft.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var links = try LinkFilter(source ? "" : normalized, progress: progress)
        var remaining = normalized[...]
        var result: [Line] = []
        var fence: (character: Character, length: Int, index: Int, opening: String)?
        var inputLines = 0
        while !remaining.isEmpty {
            try check(progress)
            guard inputLines < maxLines else { throw limit }
            inputLines += 1
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let line = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            if source {
                result.append(Line(text: String(line), style: .code))
                continue
            }
            var safe = try links.filtered(line, inCode: fence != nil)
            // A pasted URL or angle-bracket autolink has no Markdown label.
            // Strip HTTP userinfo without altering a public path or email.
            if safe.contains("://"), safe.contains("@") {
                safe = safe.replacingOccurrences(of: #"(?i)\b(https?://)[^/?#\s<>|"]*@"#,
                                                 with: "$1", options: .regularExpression)
            }
            let content = safe.dropFirst(safe.prefix(3).prefix { $0 == " " }.count)
            let first = content.first
            let marker = content.prefix { ($0 == "`" || $0 == "~") && $0 == first }
            let suffix = content[marker.endIndex...]
            if let open = fence {
                if first == open.character, marker.count >= open.length,
                   suffix.allSatisfy(\.isWhitespace) {
                    fence = nil
                    continue
                }
                result.append(Line(text: safe, style: .code))
            } else if marker.count >= 3, let character = marker.first {
                // A second run on this line can be inline code. Never pass
                // that line back to the TXT block parser as a new opener.
                if suffix.contains(character) {
                    result.append(Line(text: safe, style: .code))
                } else {
                    fence = (character, marker.count, result.count, safe)
                }
            } else if line.allSatisfy(\.isWhitespace) {
                result.append(Line(text: "", style: .blank))
            } else {
                result.append(try formatted(safe[...]))
            }
        }
        // An unmatched opener may itself contain the only meaningful text.
        if let open = fence {
            result.insert(Line(text: open.opening, style: .code), at: open.index)
        }
        // Do not introduce a final blank page due solely to trailing line breaks.
        while result.last?.text.allSatisfy(\.isWhitespace) == true { result.removeLast() }
        try check(progress)
        guard !result.isEmpty else { throw DocumentMarkdown.Failure("笔记内容为空，请先输入文字。") }
        return result
    }

    private static func check(_ progress: Progress?) throws {
        try Task.checkCancellation()
        if progress?.isCancelled == true { throw CancellationError() }
    }

    private static var limit: DocumentMarkdown.Failure {
        DocumentMarkdown.Failure("笔记过长，请拆分后分别导出 PDF。")
    }

    // Find pairs before printing the first line of a possibly multiline label.
    // Each bracket is stacked once. Never rescan a nested label or its suffix.
    private struct LinkFilter {
        private struct Link {
            let bracket: String.Index
            let target: Substring
            let end: String.Index
            let complex: Bool
            let escaped: Bool
        }
        private var links: [String.Index: Link] = [:]
        private var endings: [String.Index: (end: String.Index, keepMarkup: Bool)] = [:]
        private var skipUntil: String.Index?

        init(_ text: String, progress: Progress?) throws {
            guard text.contains("]("), text.contains("[") else { return }
            var stack: [String.Index] = []
            var escapedStack: [String.Index] = []
            var lastSyntax: String.Index?
            var escaped = false
            var rest = text[...]
            var pipeRow = false
            var lineStart = true
            var count = 0
            while let character = rest.first {
                count += 1
                if count.isMultiple(of: 4096) { try check(progress) }
                let index = rest.startIndex
                rest = rest.dropFirst()
                if character.isNewline {
                    if lineStart || pipeRow { stack.removeAll(keepingCapacity: true) }
                    lineStart = true
                    pipeRow = false
                    escapedStack.removeAll(keepingCapacity: true)
                    escaped = false
                    lastSyntax = index
                    continue
                }
                if lineStart && !character.isWhitespace {
                    lineStart = false
                    pipeRow = character == "|"
                }
                if character == "\\" {
                    escaped.toggle()
                    lastSyntax = index
                    continue
                }
                let literal = escaped
                escaped = false
                if character == "[" {
                    if literal { escapedStack.append(index) }
                    else { stack.append(index) }
                    lastSyntax = index
                    continue
                }
                guard character == "]" else { continue }
                // Imported text can escape both brackets. It must not pop
                // the surrounding Markdown label when its own bracket closes.
                // TXT may still print a target following a lone escaped ']'.
                let imported = escapedStack.last.map { escaped in
                    guard let inner = stack.last else { return true }
                    return literal && escaped > inner
                } ?? false
                let tentative = literal && !imported
                let opening = imported ? escapedStack.popLast() : (tentative ? stack.last : stack.popLast())
                guard let opening, rest.first == "(" else { continue }
                rest = rest.dropFirst()
                let start = rest.startIndex
                let end = Self.targetEnd(&rest, pipeRow: pipeRow, tentative: tentative)
                let target = text[start..<end]
                guard !target.isEmpty else { continue }
                // A later real close can supersede a literal fraction such as
                // '\](1/2)'. Keep explicit private URLs and paths hidden either way.
                if tentative, target.contains(":") || target.hasPrefix(".") ||
                    target.hasPrefix("/") || target.hasPrefix("\\") {
                    if isPrivate(target, after: nil) { endings[index] = (rest.startIndex, true) }
                } else {
                    links[opening] = Link(bracket: index, target: target, end: rest.startIndex,
                                          complex: lastSyntax != opening && !tentative, escaped: imported)
                }
                lastSyntax = index
            }
        }

        private static func targetEnd(_ rest: inout Substring, pipeRow: Bool, tentative: Bool) -> String.Index {
            // Markdown allows whitespace around the destination. Only cross
            // a line break at its edges, never through an unfinished paragraph.
            let space: (Character) -> Bool = { $0 == " " || $0 == "\t" }
            let leading = rest.drop(while: space)
            let wrapped = !pipeRow && !tentative && leading.first?.isNewline == true
            if wrapped { rest = leading.dropFirst() }
            let input = rest
            // Parentheses inside <...> are literal, even if unbalanced.
            let destination = wrapped ? rest.drop(while: space) : leading
            if destination.first == "<", let stop = destination.dropFirst().firstIndex(where: {
                $0 == ">" || $0 == "<" || $0.isNewline || (pipeRow && $0 == "|")
            }), destination[stop] == ">" {
                rest = destination[stop...].dropFirst()
            }
            var depth = 0
            var escapedClose: String.Index?
            var nextLabel: String.Index?
            while let character = rest.first, !character.isNewline {
                if character == ")" && depth == 0 { break }
                // A missing ')' must not consume the rest of a table.
                if pipeRow && character == "|" { break }
                if character == "[" {
                    if tentative { break }
                    if input[..<rest.startIndex].last?.isWhitespace == true { nextLabel = rest.startIndex }
                }
                // A bracket can be part of a path. Only recover at the next
                // link delimiter, so a run of bad '\)' never rescans a suffix.
                if rest.hasPrefix("](") || rest.hasPrefix("\\](") {
                    if tentative || escapedClose != nil { break }
                    if let nextLabel { rest = input[nextLabel...]; break }
                }
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                if character == "\\" {
                    rest = rest.dropFirst()
                    if rest.first?.isNewline == true { break }
                    if depth == 0, rest.first == ")" { escapedClose = rest.startIndex }
                }
                rest = rest.dropFirst()
            }
            if !pipeRow, depth == 0, rest.first?.isNewline == true {
                var next = rest.dropFirst().drop(while: space)
                // A short quoted title can occupy the line before the close.
                if let quote = next.first, quote == "\"" || quote == "'",
                   let stop = next.dropFirst().firstIndex(where: { $0 == quote || $0.isNewline }), next[stop] == quote {
                    next = next[stop...].dropFirst().drop(while: space)
                    if next.first?.isNewline == true { next = next.dropFirst().drop(while: space) }
                }
                if next.first == ")" {
                    let end = rest.startIndex
                    rest = next.dropFirst()
                    return end
                }
            }
            if rest.first != ")", let escapedClose { rest = input[escapedClose...] }
            if wrapped && rest.first != ")" {
                rest = leading
                return rest.startIndex
            }
            let end = rest.startIndex
            if rest.first == ")" { rest = rest.dropFirst() }
            return end
        }

        mutating func filtered(_ line: Substring, inCode: Bool) throws -> String {
            guard !links.isEmpty || !endings.isEmpty || skipUntil != nil else { return String(line) }
            var rest = line
            if let skipUntil {
                guard skipUntil <= line.endIndex else { return "" }
                rest = line[skipUntil...]
                self.skipUntil = nil
            }
            let content = rest.drop(while: \.isWhitespace)
            let literal = inCode || content.first == "|" || content.hasPrefix("```") || content.hasPrefix("~~~")
            var inlineEnd: String.Index?
            var start = rest.startIndex
            var result = ""
            while let index = rest.firstIndex(where: { $0 == "[" || $0 == "]" || $0 == "`" }) {
                rest = rest[index...].dropFirst()
                if line[index] == "`" {
                    if inlineEnd == index {
                        inlineEnd = nil
                    } else if line[..<index].reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) {
                        inlineEnd = rest.firstIndex(of: "`")
                    }
                } else if let link = links.removeValue(forKey: index) {
                    try Task.checkCancellation()
                    let before = line[..<index]
                    let inlineCode = inlineEnd.map { index < $0 } ?? false
                    let prefix = link.escaped ? before.dropLast().last : (inCode || inlineCode ? before.last : nil)
                    guard isPrivate(link.target, after: prefix) else { continue }
                    // Literal rows retain [label](). Let the TXT renderer handle
                    // simple labels, but unwrap pairs it cannot parse itself.
                    let keep = literal || inlineCode || link.escaped || !link.complex
                    endings[link.bracket] = (link.end, keep)
                    if !keep {
                        result.append(contentsOf: line[start..<index])
                        // Removing '[' must not turn a label into a heading or fence.
                        if result.isEmpty, let first = rest.first,
                           "#>*~`|".contains(first) || rest.hasPrefix("- ") || rest.hasPrefix("+ ") {
                            result.append("\\")
                        }
                        start = rest.startIndex
                    }
                } else if let ending = endings.removeValue(forKey: index) {
                    result.append(contentsOf: line[start..<index])
                    if ending.keepMarkup { result.append("]()") }
                    if ending.end > line.endIndex {
                        skipUntil = ending.end
                        return result
                    }
                    start = ending.end
                    rest = line[start...]
                }
            }
            result.append(contentsOf: line[start...])
            return result
        }
    }

    private static func isPrivate(_ target: Substring, after prefix: Character?) -> Bool {
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'")))
        if value.lowercased().hasPrefix("file:") { return true }
        if !value.contains("://") {
            // Keep subscript calls such as handlers[i](a / b) literal.
            if let prefix, prefix.isASCII, prefix.isLetter || prefix.isNumber || prefix == "_" { return false }
            return value.contains("/") || value.contains("\\")
        }
        guard value.utf8.count <= 8192, let url = URLComponents(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.percentEncodedUser == nil, url.percentEncodedPassword == nil else { return true }
        return url.queryItems?.contains {
            ["token", "access_token", "api_key", "password", "signature"].contains($0.name.lowercased())
        } == true
    }

    private static func formatted(_ line: Substring) throws -> Line {
        let hashes = line.prefix(7).prefix { $0 == "#" }.count
        // Only known punctuation can bypass rendering. An empty rendering
        // can mean the entire line was a deliberately suppressed link.
        if line == "---" || line == "***" || line == "___" ||
            (hashes > 0 && line.dropFirst(hashes).allSatisfy(\.isWhitespace)) ||
            (line.first.map { "-*+>".contains($0) } == true && line.dropFirst().allSatisfy(\.isWhitespace)) {
            return Line(text: String(line), style: .body)
        }
        let style: Style
        if (1...6).contains(hashes), line.dropFirst(hashes).first == " " { style = .heading(hashes) }
        else if line.hasPrefix("> ") { style = .quote }
        else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") { style = .list }
        else { style = .body }
        if line.contains("|") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.first == "|" && trimmed.last == "|" {
                return Line(text: String(line), style: .code)
            }
        }
        let raw = String(line)
        let literal = try PlainNoteText.render(raw)
        if literal.allSatisfy(\.isWhitespace) { return Line(text: "", style: .blank) }
        // Inline formatting can hide the first digit from the TXT parser.
        if style == .list || style == .quote, let sign = line.first, sign != "*" {
            let body = line.dropFirst(2).drop(while: \.isWhitespace)
            if body.hasPrefix("**") || body.first == "`" {
                let number = literal.drop { $0.isWhitespace || "+-−.,".contains($0) }
                if number.unicodeScalars.first?.properties.generalCategory == .decimalNumber {
                    return Line(text: "\(sign) " + literal, style: style)
                }
            }
        }
        if style == .list && literal != raw && !literal.hasPrefix("- ") && !literal.hasPrefix("+ ") {
            return Line(text: "• " + literal, style: .list)
        }
        return Line(text: literal, style: style)
    }
}
