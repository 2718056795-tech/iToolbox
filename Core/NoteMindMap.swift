import Foundation

/// A local projection of the edited note. Node IDs are stable across renames,
/// folding and pagination. No data is written back to the original text.
struct NoteMindMap: Sendable {
    struct Node: Identifiable, Sendable {
        let id: Int
        var title: String
        var children = [Int]()
    }

    private(set) var nodes: [Node]
    private static let limit = 4_000
    private static let lineLimit = 65_536

    static func make(_ draft: String, title: String) async throws -> Self {
        try Task.checkCancellation()
        guard draft.utf8.count <= 4 * 1024 * 1024 else {
            throw DocumentMarkdown.Failure("笔记超过 4 MB，请分段生成导图。")
        }
        var map = Self(nodes: [Node(id: 0, title: clean(title) ?? "笔记")])
        var headings = [(level: Int, id: Int)]()
        var lists = [(indent: Int, id: Int)]()
        var fence: String?
        var usedHeading = false
        var remaining = draft[...]
        while !remaining.isEmpty {
            try Task.checkCancellation()
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let raw = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard line.utf8.count <= lineLimit else {
                throw DocumentMarkdown.Failure("有段文字过长，请换行后再生成导图。")
            }
            if let marker = fence {
                if line.hasPrefix(marker), line.allSatisfy({ $0 == marker.first }) {
                    fence = nil
                } else {
                    try map.append(line, to: headings.last?.id ?? 0)
                }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix { $0 == line.first })
                lists.removeAll()
                continue
            }
            if ["---", "***", "___"].contains(line) {
                // The note summary uses a rule to separate it from the source.
                headings.removeAll()
                lists.removeAll()
                continue
            }
            guard let label = clean(try PlainNoteText.render(line)) else { continue }
            let hashes = line.prefix(7).prefix { $0 == "#" }.count
            if (1...6).contains(hashes), line.dropFirst(hashes).first?.isWhitespace == true {
                lists.removeAll()
                while let last = headings.last, last.level >= hashes { headings.removeLast() }
                if hashes == 1 && map.nodes.count == 1 && !usedHeading {
                    map.nodes[0].title = label
                    usedHeading = true
                } else {
                    let id = try map.append(label, to: headings.last?.id ?? 0)
                    headings.append((hashes, id))
                }
            } else if isList(line) {
                let indent = raw.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                while let last = lists.last, last.indent >= indent { lists.removeLast() }
                guard headings.count + lists.count < 12 else {
                    throw DocumentMarkdown.Failure("导图最多支持 12 层分支，请减少列表缩进后重试。")
                }
                let id = try map.append(label, to: lists.last?.id ?? headings.last?.id ?? 0)
                lists.append((indent, id))
            } else {
                lists.removeAll()
                let parent = headings.last?.id ?? 0
                // Give a pasted paragraph separate branches without treating
                // decimal points in numbers or URLs as sentence boundaries.
                var part = ""
                for character in label {
                    part.append(character)
                    if "。！？；".contains(character) || (character.isWhitespace && part.dropLast().last == ".") {
                        if let text = clean(part) { try map.append(text, to: parent) }
                        part = ""
                    }
                }
                if let text = clean(part) { try map.append(text, to: parent) }
            }
        }
        guard map.nodes.count > 1 || usedHeading else {
            throw DocumentMarkdown.Failure("没有可生成导图的内容，请先输入笔记。")
        }
        return map
    }

    private static func isList(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") { return true }
        let digits = line.prefix(10).prefix { $0.isASCII && $0.isNumber }
        let rest = line.dropFirst(digits.count)
        return !digits.isEmpty && (rest.hasPrefix(". ") || rest.hasPrefix(") ") || rest.hasPrefix("、"))
    }

    private static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    private mutating func append(_ title: String, to parent: Int) throws -> Int {
        guard nodes.count < Self.limit else {
            throw DocumentMarkdown.Failure("导图最多支持 4,000 个节点，请分段生成。")
        }
        let id = nodes.count
        nodes[parent].children.append(id)
        nodes.append(Node(id: id, title: title))
        return id
    }

    mutating func rename(_ id: Int, to label: String) throws {
        guard nodes.indices.contains(id), let title = Self.clean(label) else {
            throw DocumentMarkdown.Failure("节点文字不能为空。")
        }
        guard title.utf8.count <= Self.lineLimit else {
            throw DocumentMarkdown.Failure("节点文字过长，请缩短后重试。")
        }
        nodes[id].title = title
    }

    /// Each page contains a small set of leaves with all their ancestors.
    /// Parent positions are the midpoint of their first and last visible child.
    struct Diagram: Sendable {
        struct Block: Identifiable, Sendable {
            let id: Int
            let column: Int
            let row: Double
            let parent: Int?
            let branch: Int
        }
        let blocks: [Block]
        let page: Int
        let pageCount: Int
        let rows: Int
        let columns: Int
    }

    func diagram(page requested: Int, folded: Set<Int>) -> Diagram {
        let pageSize = 5
        var leaves = [Int]()
        func visit(_ id: Int) {
            if nodes[id].children.isEmpty || folded.contains(id) { leaves.append(id) }
            else { for child in nodes[id].children { visit(child) } }
        }
        visit(0)
        let pageCount = (leaves.count + pageSize - 1) / pageSize
        let page = min(max(requested, 0), pageCount - 1)
        let visible = leaves.dropFirst(page * pageSize).prefix(pageSize)
        let rows = Dictionary(uniqueKeysWithValues: visible.enumerated().map { ($1, Double($0)) })
        var blocks = [Diagram.Block]()
        func place(_ id: Int, parent: Int?, depth: Int, color: Int) -> Double? {
            let row: Double
            if let visibleRow = rows[id] {
                row = visibleRow
            } else {
                guard !folded.contains(id) else { return nil }
                let children = nodes[id].children
                let midpoints = children.enumerated().compactMap { index, child in
                    place(child, parent: id, depth: depth + 1,
                          color: children.count > 1 && color < 0 ? index % 4 : color)
                }
                guard let first = midpoints.first, let last = midpoints.last else { return nil }
                row = (first + last) / 2
            }
            blocks.append(Diagram.Block(id: id, column: depth, row: row, parent: parent, branch: color))
            return row
        }
        _ = place(0, parent: nil, depth: 0, color: -1)
        return Diagram(blocks: blocks.sorted { $0.id < $1.id }, page: page, pageCount: pageCount,
                       rows: rows.count, columns: (blocks.map(\.column).max() ?? 0) + 1)
    }

    /// OPML always includes the full tree, including folded and off-page nodes.
    func opml() throws -> String {
        var result = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<opml version=\"2.0\"><head><title>"
        result += Self.xml(nodes[0].title) + "</title></head><body>\n"
        func write(_ id: Int) throws {
            try Task.checkCancellation()
            result += "<outline text=\"" + Self.xml(nodes[id].title) + "\""
            let children = nodes[id].children
            if children.isEmpty { result += "/>\n" }
            else {
                result += ">\n"
                for child in children { try write(child) }
                result += "</outline>\n"
            }
        }
        try write(0)
        return result + "</body></opml>\n"
    }

    func export(into folder: URL) async throws -> URL {
        try NoteExportFile.write(opml(), title: "导图_" + nodes[0].title, into: folder, format: .opml)
    }

    private static func xml(_ text: String) -> String {
        var output = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&apos;"
            case "\n": output += "&#10;"
            case "\r": output += "&#13;"
            case "\t": output += "&#9;"
            case _ where scalar.value < 32 || scalar.value == 0xFFFE || scalar.value == 0xFFFF:
                output += "�"
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}
