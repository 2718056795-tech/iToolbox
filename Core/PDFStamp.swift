import Foundation

/// Geometry for a double-frame status stamp. Drawing stays in the app.
enum PDFStamp {
    enum Preset: String, CaseIterable, Sendable {
        case reviewed = "已审核"
        case confidential = "机密"
        case copy = "原件一致"
        case copyOnly = "仅限复印"
        case voided = "作废"
        case draft = "草稿"
    }

    enum Ink: String, CaseIterable, Sendable {
        case red, blue, black
    }

    enum Corner: String, CaseIterable, Sendable {
        case topRight, bottomRight, center, topLeft, bottomLeft
    }

    enum Scope: String, CaseIterable, Sendable {
        case all, first, last
    }

    struct Options: Equatable, Sendable {
        var text = Preset.reviewed.rawValue
        var includeDate = false
        /// `yyyy-MM-dd`. Empty means the caller supplies no date line.
        var date = ""
        var ink = Ink.red
        var corner = Corner.bottomRight
        var angle = 0.0
        var scope = Scope.all
    }

    static func cleaned(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Preset.reviewed.rawValue }
        return String(trimmed.prefix(16))
    }

    static func angle(_ requested: Double) -> CGFloat {
        let allowed = [-15.0, 0, 15]
        let nearest = allowed.min { abs($0 - requested) < abs($1 - requested) } ?? 0
        return CGFloat(nearest)
    }

    static func applies(pageIndex: Int, pageCount: Int, scope: Scope) -> Bool {
        guard pageCount > 0, pageIndex >= 0, pageIndex < pageCount else { return false }
        switch scope {
        case .all: return true
        case .first: return pageIndex == 0
        case .last: return pageIndex == pageCount - 1
        }
    }

    static func dateLine(includeDate: Bool, date: String) -> String? {
        guard includeDate else { return nil }
        let trimmed = date.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Stamp box in page points, top-left origin. The box stays inside the page.
    static func frame(page: CGSize, corner: Corner, title: String, dated: Bool) -> CGRect {
        let width = min(page.width - 36, max(108, CGFloat(cleaned(title).count) * 22 + 36))
        let height: CGFloat = dated ? 56 : 42
        let inset: CGFloat = 22
        let x: CGFloat
        let y: CGFloat
        switch corner {
        case .topLeft:
            x = inset
            y = inset
        case .topRight:
            x = max(inset, page.width - width - inset)
            y = inset
        case .bottomLeft:
            x = inset
            y = max(inset, page.height - height - inset)
        case .bottomRight:
            x = max(inset, page.width - width - inset)
            y = max(inset, page.height - height - inset)
        case .center:
            x = max(inset, (page.width - width) / 2)
            y = max(inset, (page.height - height) / 2)
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func rgb(_ ink: Ink) -> (CGFloat, CGFloat, CGFloat) {
        switch ink {
        case .red: return (0.72, 0.12, 0.14)
        case .blue: return (0.12, 0.32, 0.68)
        case .black: return (0.16, 0.16, 0.18)
        }
    }
}
