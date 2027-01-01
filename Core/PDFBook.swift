import Foundation

/// An occurrence in the output document. The source file and zero-based page
/// index are shared by copies, but each occurrence has its own ID and rotation.
struct PDFLeaf: Identifiable, Hashable, Sendable {
    let id = UUID()
    let file: URL
    let name: String
    let index: Int
    var rotation: Int {
        didSet { rotation = Self.normalized(rotation) }
    }

    init(file: URL, name: String, index: Int, rotation: Int = 0) {
        self.file = file
        self.name = name
        self.index = index
        self.rotation = Self.normalized(rotation)
    }

    private static func normalized(_ degrees: Int) -> Int {
        ((degrees / 90 % 4 + 4) % 4) * 90
    }

    fileprivate func copy() -> PDFLeaf {
        PDFLeaf(file: file, name: name, index: index, rotation: rotation)
    }
}

struct PDFBook: Sendable {
    static let limit = 500
    private(set) var pages: [PDFLeaf] = []
    private(set) var selected: Set<UUID> = []
    private var history: [(pages: [PDFLeaf], selected: Set<UUID>)] = []

    /// A source can become unreachable only when a snapshot is popped or
    /// evicted. Avoid walking all 20 snapshots on every selection gesture.
    private(set) var retentionGeneration: UInt64 = 0

    var retainedFiles: Set<URL> {
        var files = Set(pages.map(\.file))
        for state in history {
            files.formUnion(state.pages.lazy.map(\.file))
        }
        return files
    }

    var canUndo: Bool { !history.isEmpty }
    var selectedPages: [PDFLeaf] { pages.filter { selected.contains($0.id) } }

    /// Number the live workspace before filtering, including reordered copies.
    var tablePages: [(number: Int, leaf: PDFLeaf)] {
        pages.enumerated().compactMap { index, leaf in
            guard selected.isEmpty || selected.contains(leaf.id) else { return nil }
            return (index + 1, leaf)
        }
    }

    private enum Failure: LocalizedError {
        case tooMany, invalidPage, invalidRange(Int)

        var errorDescription: String? {
            switch self {
            case .tooMany: return "整理后的 PDF 最多可包含 \(PDFBook.limit) 页。"
            case .invalidPage: return "无法添加页面，请检查原始 PDF 的页码。"
            case .invalidRange(0): return "请先添加 PDF。"
            case .invalidRange(let count): return "请输入 1 到 \(count) 之间的页码，用逗号分隔，连续页码用短横线连接。"
            }
        }
    }

    mutating func append(_ incoming: [PDFLeaf]) throws {
        guard !incoming.isEmpty else { return }
        guard incoming.count <= Self.limit - pages.count else { throw Failure.tooMany }
        guard incoming.allSatisfy({ $0.index >= 0 }) else { throw Failure.invalidPage }
        remember()
        var ids = Set(pages.map(\.id))
        for page in incoming {
            pages.append(ids.insert(page.id).inserted ? page : page.copy())
        }
    }

    mutating func toggle(_ id: UUID) {
        guard pages.contains(where: { $0.id == id }) else { return }
        if selected.remove(id) == nil { selected.insert(id) }
    }

    mutating func selectAll() {
        selected = selected.count == pages.count ? [] : Set(pages.map(\.id))
    }

    /// Ranges use the current one-based document positions. Validate the entire
    /// expression before replacing the selection so a typo cannot partially apply.
    mutating func select(_ range: String) throws {
        let invalid = Failure.invalidRange(pages.count)
        func position(_ text: String) throws -> Int {
            let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(digits), value > 0, value <= pages.count else { throw invalid }
            return value - 1
        }

        let input = range.folding(options: .widthInsensitive, locale: nil)
        let separators = CharacterSet(charactersIn: ",、;")
        let dashes = CharacterSet(charactersIn: "-–—~至")
        var ids: Set<UUID> = []
        for item in input.components(separatedBy: separators) {
            let bounds = item.components(separatedBy: dashes)
            guard bounds.count == 1 || bounds.count == 2 else { throw invalid }
            let start = try position(bounds[0])
            let end = bounds.count == 2 ? try position(bounds[1]) : start
            guard start <= end else { throw invalid }
            ids.formUnion(pages[start...end].map(\.id))
        }
        selected = ids
    }

    mutating func rotate() {
        guard !selected.isEmpty else { return }
        remember()
        for i in pages.indices where selected.contains(pages[i].id) {
            pages[i].rotation += 90
        }
    }

    mutating func duplicate() throws {
        guard !selected.isEmpty else { return }
        guard selected.count <= Self.limit - pages.count else { throw Failure.tooMany }
        remember()
        var result: [PDFLeaf] = []
        var copies: Set<UUID> = []
        for page in pages {
            result.append(page)
            if selected.contains(page.id) {
                let copy = page.copy()
                result.append(copy)
                copies.insert(copy.id)
            }
        }
        pages = result
        selected = copies
    }

    mutating func remove() {
        guard !selected.isEmpty else { return }
        remember()
        pages.removeAll { selected.contains($0.id) }
        selected.removeAll()
    }

    mutating func move(_ id: UUID, to target: UUID) {
        guard id != target, let from = pages.firstIndex(where: { $0.id == id }),
              let to = pages.firstIndex(where: { $0.id == target }) else { return }
        remember()
        let moved = pages.remove(at: from)
        pages.insert(moved, at: to)
    }

    mutating func reverse() {
        guard pages.count > 1 else { return }
        remember()
        pages.reverse()
    }

    private mutating func remember() {
        if history.count == 20 {
            history.removeFirst()
            retentionGeneration &+= 1
        }
        history.append((pages, selected))
    }

    mutating func undo() {
        guard let previous = history.popLast() else { return }
        retentionGeneration &+= 1
        pages = previous.pages
        selected = previous.selected
    }
}
