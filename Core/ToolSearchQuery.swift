import Foundation

/// Search text only. Never normalize user filenames or decoded code payloads.
enum ToolSearchQuery {
    private static let arrows = ["->", "=>", "→", "⇒", "⟶", "➜", "➡︎", "➡️", "➡"]
    private static let sourceFormats: Set<String> = [
        "pdf", "jpg", "jpeg", "png", "txt", "md", "markdown", "csv", "xlsx", "tsv", "excel",
        "qr", "qrcode", "barcode", "条形码", "图片", "照片", "多图", "表格", "图像", "二维码", "条码", "扫码"
    ]

    static func key(_ query: String) -> String {
        var s = query.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().filter { !$0.isWhitespace }
        if s.hasPrefix(".") && s.count > 1 { s.removeFirst() }
        for arrow in arrows where s.contains(arrow) {
            s = s.replacingOccurrences(of: arrow, with: "转")
        }
        // "PDF2JPG" is a conversion. "Code128", "BZ2" and "2-up" are not.
        if let i = s.firstIndex(of: "2"), sourceFormats.contains(String(s[..<i])),
           s.index(after: i) != s.endIndex {
            s.replaceSubrange(i...i, with: "转")
        }
        if let i = s.firstIndex(of: "转"), sourceFormats.contains(String(s[..<i])) {
            let next = s.index(after: i)
            if next < s.endIndex, s[next] == "." { s.remove(at: next) }
        }
        return s
    }
}
