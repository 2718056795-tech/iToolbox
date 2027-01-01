import Foundation

/// Physical dimensions are stored in millimetres, type sizes in points.
/// The operation belongs to DocumentStep so a saved recipe has one source of truth.
struct PrintLayoutSettings: Codable, Equatable, Sendable {
    enum Paper: String, Codable, CaseIterable, Sendable {
        case a3 = "A3", a4 = "A4", a5 = "A5", letter = "Letter", legal = "Legal"

        var portrait: CGSize {
            switch self {
            case .a3: return CGSize(width: 297, height: 420).millimetresToPoints
            case .a4: return CGSize(width: 210, height: 297).millimetresToPoints
            case .a5: return CGSize(width: 148, height: 210).millimetresToPoints
            case .letter: return CGSize(width: 612, height: 792)
            case .legal: return CGSize(width: 612, height: 1008)
            }
        }
    }

    enum Orientation: String, Codable, Sendable { case automatic, portrait, landscape }
    enum Insertion: String, Codable, Sendable { case start, before, after, end, afterEach }
    enum Alignment: String, Codable, Sendable { case left, center, right }
    enum Tone: String, Codable, Sendable { case grayscale, binary }
    enum Parity: String, Codable, Sendable { case both, odd, even }

    var paper = Paper.a4
    var orientation = Orientation.automatic
    var marginMM = 8
    var enlarge = true
    var insertion = Insertion.end
    var page = 1
    var blankCount = 1
    var matchPage = true
    var header = ""
    var footer = ""
    var headerAlignment = Alignment.center
    var footerAlignment = Alignment.center
    var fontSize = 11
    var skipCover = false
    var pagesPerSheet = 2
    var gapMM = 4
    var byColumn = false
    var borders = false
    var tone = Tone.grayscale
    var threshold = 150
    var parity = Parity.both
    var reverseEven = false
    var imageOnly = false

    init() {}

    func paperSize(for reference: CGSize, nUp: Bool = false) -> CGSize {
        let landscape: Bool
        switch orientation {
        case .portrait: landscape = false
        case .landscape: landscape = true
        case .automatic:
            let wide = reference.width > reference.height
            landscape = nUp && (pagesPerSheet == 2 || pagesPerSheet == 6) ? !wide : wide
        }
        let size = paper.portrait
        return landscape ? CGSize(width: size.height, height: size.width) : size
    }
}

private extension CGSize {
    var millimetresToPoints: CGSize { CGSize(width: width * 72 / 25.4, height: height * 72 / 25.4) }
}

enum PrintLayout {
    enum Operation { case insertBlank, runningTitle, nUp, uniformPaper, monochrome, oddEven }
    enum Part { case document, odd, even }
    enum Issue: Error, Equatable {
        case invalidPage, pageLimit, insertionPoint, invalidSettings, emptyTitles, titleLength
        case noBody, noEvenPages, noSpace
    }

    static let counts = [2, 4, 6, 9]
    static let titleLimit = 120

    /// Raw PDF bounds are bottom-left, unrotated. Only the intersection
    /// can be used to compute the displayed aspect ratio or the rotation pivot.
    struct Source {
        let crop: CGRect
        let rotation: Int
        let size: CGSize
        let cropped: Bool

        init(media: CGRect, crop: CGRect, rotation: Int) throws {
            guard rotation % 90 == 0,
                  let layout = PDFRaster.png.layout(mediaBox: media, cropBox: crop,
                                                     sourceRotation: rotation, rotation: 0),
                  layout.crop.midX.isFinite, layout.crop.midY.isFinite,
                  PrintLayout.valid(layout.crop.size) else { throw Issue.invalidPage }
            self.crop = layout.crop
            self.rotation = (rotation % 360 + 360) % 360
            size = rotation % 180 == 0 ? layout.crop.size : CGSize(width: layout.crop.height, height: layout.crop.width)
            cropped = layout.crop != media
        }
    }

    /// Destinations use top-left reading coordinates, including on a landscape sheet.
    struct Placement {
        let index: Int
        let rect: CGRect
        let border: CGRect?
    }

    struct Title {
        let text: String
        let band: CGRect
        let alignment: PrintLayoutSettings.Alignment
    }

    struct Sheet {
        let size: CGSize
        var placements: [Placement] = []
        var titles: [Title] = []
    }

    struct Output {
        let part: Part
        let sheets: [Sheet]
    }

    private static func valid(_ size: CGSize) -> Bool {
        (1...14_400).contains(size.width) && (1...14_400).contains(size.height)
    }

    static func titles(_ s: PrintLayoutSettings) throws -> (String, String) {
        let header = s.header.trimmingCharacters(in: .whitespacesAndNewlines)
        let footer = s.footer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !header.isEmpty || !footer.isEmpty else { throw Issue.emptyTitles }
        for text in [header, footer] {
            guard text.count <= titleLimit, text.utf8.count <= 2048,
                  !text.contains(where: \.isNewline), text.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw Issue.titleLength }
        }
        return (header, footer)
    }

    static func plan(_ operation: Operation, pages: [CGSize], settings s: PrintLayoutSettings) throws -> [Output] {
        guard !pages.isEmpty, pages.allSatisfy(valid) else { throw Issue.invalidPage }
        guard pages.count <= PDFBook.limit else { throw Issue.pageLimit }
        func original(_ index: Int) -> Sheet {
            let rect = CGRect(origin: .zero, size: pages[index])
            return Sheet(size: rect.size, placements: [Placement(index: index, rect: rect, border: nil)])
        }

        let sheets: [Sheet]
        switch operation {
        case .insertBlank:
            guard s.blankCount > 0 else { throw Issue.invalidSettings }
            let repeats = s.insertion == .afterEach ? pages.count : 1
            guard s.blankCount <= (PDFBook.limit - pages.count) / repeats else { throw Issue.pageLimit }
            func blanks(at index: Int) -> [Sheet] {
                let size = s.matchPage ? pages[index] : s.paperSize(for: pages[index])
                return Array(repeating: Sheet(size: size), count: s.blankCount)
            }
            if s.insertion == .afterEach {
                sheets = pages.indices.flatMap { [original($0)] + blanks(at: $0) }
            } else {
                let index: Int
                switch s.insertion {
                case .start: index = 0
                case .end: index = pages.count - 1
                default:
                    guard (1...pages.count).contains(s.page) else { throw Issue.insertionPoint }
                    index = s.page - 1
                }
                let before = s.insertion == .start || s.insertion == .before
                var result = pages.indices.map(original)
                result.insert(contentsOf: blanks(at: index), at: before ? index : index + 1)
                sheets = result
            }
        case .runningTitle:
            guard (8...24).contains(s.fontSize) else { throw Issue.invalidSettings }
            guard !s.skipCover || pages.count > 1 else { throw Issue.noBody }
            let (header, footer) = try titles(s)
            sheets = try pages.indices.map { index in
                if s.skipCover && index == 0 { return original(index) }
                var sheet = Sheet(size: pages[index])
                let band = CGFloat(s.fontSize * 2 + 12)
                let top = header.isEmpty ? 0 : band
                let bottom = footer.isEmpty ? 0 : band
                let body = CGRect(x: 0, y: top, width: sheet.size.width, height: sheet.size.height - top - bottom)
                guard body.size.width > 36, body.size.height >= 24 else { throw Issue.noSpace }
                let rect = try fit(pages[index], in: body, enlarge: false)
                sheet.placements = [Placement(index: index, rect: rect, border: nil)]
                func add(_ value: String, y: CGFloat, alignment: PrintLayoutSettings.Alignment) {
                    guard !value.isEmpty else { return }
                    let text = value.replacingOccurrences(of: "{page}", with: String(index + 1))
                        .replacingOccurrences(of: "{pages}", with: String(pages.count))
                    let box = CGRect(x: 18, y: y, width: body.width - 36, height: band)
                    sheet.titles.append(Title(text: text, band: box, alignment: alignment))
                }
                add(header, y: 0, alignment: s.headerAlignment)
                add(footer, y: body.maxY, alignment: s.footerAlignment)
                return sheet
            }
        case .nUp, .uniformPaper:
            let nUp = operation == .nUp
            guard (0...30).contains(s.marginMM),
                  !nUp || (counts.contains(s.pagesPerSheet) && (0...20).contains(s.gapMM))
            else { throw Issue.invalidSettings }
            let count = nUp ? s.pagesPerSheet : 1
            let size = s.paperSize(for: pages[0], nUp: nUp)
            let cells = try grid(count: count, size: size, settings: s)
            sheets = try stride(from: 0, to: pages.count, by: count).map { start in
                let placements = try (start..<min(start + count, pages.count)).map { index in
                    let cell = cells[index - start]
                    let rect = try fit(pages[index], in: cell, enlarge: s.enlarge)
                    return Placement(index: index, rect: rect, border: nUp && s.borders ? cell : nil)
                }
                return Sheet(size: size, placements: placements)
            }
        case .monochrome:
            guard s.tone != .binary || (1...254).contains(s.threshold) else { throw Issue.invalidSettings }
            sheets = pages.indices.map(original)
        case .oddEven:
            var outputs = [Output]()
            if s.parity != .even {
                let odd = stride(from: 0, to: pages.count, by: 2).map(original)
                outputs.append(Output(part: .odd, sheets: odd))
            }
            if s.parity != .odd, pages.count > 1 {
                var even = stride(from: 1, to: pages.count, by: 2).map(original)
                if s.reverseEven { even.reverse() }
                outputs.append(Output(part: .even, sheets: even))
            }
            guard !outputs.isEmpty else { throw Issue.noEvenPages }
            return outputs
        }
        return [Output(part: .document, sheets: sheets)]
    }

    private static func grid(count: Int, size: CGSize, settings s: PrintLayoutSettings) throws -> [CGRect] {
        let margin = CGFloat(s.marginMM) * 72 / 25.4
        let gap = count == 1 ? 0 : CGFloat(s.gapMM) * 72 / 25.4
        let wide = size.width > size.height
        let columns: Int
        switch count {
        case 1: columns = 1
        case 2: columns = wide ? 2 : 1
        case 4: columns = 2
        case 6: columns = wide ? 3 : 2
        case 9: columns = 3
        default: throw Issue.invalidSettings
        }
        let rows = count / columns
        let width = (size.width - 2 * margin - CGFloat(columns - 1) * gap) / CGFloat(columns)
        let height = (size.height - 2 * margin - CGFloat(rows - 1) * gap) / CGFloat(rows)
        guard width >= 12, height >= 12 else { throw Issue.noSpace }
        return (0..<count).map { i in
            let x = s.byColumn ? i / rows : i % columns
            let y = s.byColumn ? i % rows : i / columns
            return CGRect(x: margin + CGFloat(x) * (width + gap), y: margin + CGFloat(y) * (height + gap),
                          width: width, height: height)
        }
    }

    private static func fit(_ page: CGSize, in rect: CGRect, enlarge: Bool) throws -> CGRect {
        let scale = min(rect.width / page.width, rect.height / page.height, enlarge ? .greatestFiniteMagnitude : 1)
        let width = page.width * scale, height = page.height * scale
        guard width >= 1, height >= 1 else { throw Issue.noSpace }
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}
