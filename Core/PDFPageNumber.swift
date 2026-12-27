import Foundation

/// Page-number labels and placement. Drawing stays in the app so this stays
/// free of PDFKit and can run in the Linux tests.
enum PDFPageNumber {
    enum Format: String, Codable, CaseIterable, Sendable {
        case slash
        case chineseTotal
        case chinese
        case english
    }

    enum Corner: String, Codable, CaseIterable, Sendable {
        case topLeft, topCenter, topRight
        case bottomLeft, bottomCenter, bottomRight

        var isTop: Bool {
            switch self {
            case .topLeft, .topCenter, .topRight: return true
            case .bottomLeft, .bottomCenter, .bottomRight: return false
            }
        }
    }

    enum Ink: String, Codable, CaseIterable, Sendable {
        case light, dark
    }

    struct Options: Equatable, Sendable {
        var format = Format.slash
        var corner = Corner.bottomCenter
        var skipCover = false
        var start = 1
        var fontSize = 10.0
        var ink = Ink.dark
    }

    static func fontSize(_ requested: Double) -> CGFloat {
        guard requested.isFinite else { return 10 }
        return CGFloat(min(18, max(8, requested)))
    }

    static func startNumber(_ requested: Int) -> Int {
        min(9999, max(1, requested))
    }

    /// Cover page stays unnumbered. Later pages count from `start`.
    static func displayNumber(pageIndex: Int, pageCount: Int, skipCover: Bool, start: Int) -> Int? {
        guard pageCount > 0, pageIndex >= 0, pageIndex < pageCount else { return nil }
        if skipCover && pageIndex == 0 { return nil }
        let offset = skipCover ? pageIndex - 1 : pageIndex
        return startNumber(start) + offset
    }

    static func numberedCount(pageCount: Int, skipCover: Bool) -> Int {
        max(0, skipCover ? pageCount - 1 : pageCount)
    }

    static func lastNumber(pageCount: Int, skipCover: Bool, start: Int) -> Int {
        startNumber(start) + max(0, numberedCount(pageCount: pageCount, skipCover: skipCover) - 1)
    }

    static func label(format: Format, number: Int, total: Int) -> String {
        switch format {
        case .slash: return "\(number) / \(total)"
        case .chineseTotal: return "第 \(number) 页 / 共 \(total) 页"
        case .chinese: return "第 \(number) 页"
        case .english: return "Page \(number) of \(total)"
        }
    }

    /// Origin of the label in page points, top-left origin, matching PDF preview.
    static func origin(corner: Corner, page: CGSize, text: CGSize, fontSize: CGFloat) -> CGPoint {
        let inset = max(18, fontSize)
        let y = corner.isTop ? inset : max(inset, page.height - text.height - inset)
        let x: CGFloat
        switch corner {
        case .topLeft, .bottomLeft:
            x = inset
        case .topCenter, .bottomCenter:
            x = max(inset, (page.width - text.width) / 2)
        case .topRight, .bottomRight:
            x = max(inset, page.width - text.width - inset)
        }
        return CGPoint(x: x, y: y)
    }

    /// Use the measured single-line label and the displayed (rotated) crop.
    /// Never clamp an overflowing label onto the edge of a small page.
    static func frame(corner: Corner, page: CGSize, text: CGSize, fontSize: CGFloat) -> CGRect? {
        guard [page.width, page.height, text.width, text.height, fontSize].allSatisfy({ $0.isFinite && $0 > 0 })
        else { return nil }
        let size = CGSize(width: ceil(text.width), height: ceil(text.height))
        let inset = max(18, fontSize)
        guard size.width + 2 * inset <= page.width, size.height + 2 * inset <= page.height else { return nil }
        return CGRect(origin: origin(corner: corner, page: page, text: size, fontSize: fontSize), size: size)
    }

    static func gray(_ ink: Ink) -> CGFloat {
        ink == .light ? 0.62 : 0.28
    }
}
