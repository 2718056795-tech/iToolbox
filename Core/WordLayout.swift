import Foundation

/// Page coordinates are converted to twips once. All row heights, column
/// boundaries and paragraph indents come from the same absolute positions.
struct WordLayout {
    struct Cell {
        var runs: [WordLine]
        let left: Int
        var right: Int
        // Preserve source line boundaries even where ascenders and descenders overlap.
        var breaks: [Int] = []

        var endsInNumber: Bool {
            guard let last = runs.last else { return false }
            return last.looksLikeAmount || last.text.last?.isNumber == true
        }

        var visualLines: [Cell] {
            guard !breaks.isEmpty else { return [self] }
            return zip([0] + breaks, breaks + [runs.count]).map { start, end in
                Cell(runs: Array(runs[start..<end]), left: left, right: right)
            }
        }

        func halfPoints(_ run: WordLine, height: Int, scale: CGFloat) -> Int {
            let natural = max(2, Int((run.fontSize * scale * 2).rounded()))
            // Word stores size in half-points. One point is 20 twips, so the
            // largest size that fits an exact row is height / 10 half-points.
            let fit = max(2, height / 10)
            if natural <= fit { return min(1638, natural) }
            // Tight bilingual rows cannot keep the original size without
            // clipping. Prefer at least 75% of the source size for readability.
            return min(1638, max(natural * 3 / 4, min(natural, fit)))
        }

        /// A raised single-line cell should not inherit all the extra leading
        /// from its lower neighbour. Only use the available whitespace. The
        /// whole font and row height remain unchanged, including on editing.
        func paragraphHeight(in row: Row, scale: CGFloat) -> Int {
            guard breaks.isEmpty, let anchor = runs.max(by: { $0.fontSize < $1.fontSize }),
                  anchor.rect.height >= anchor.fontSize * 0.5,
                  anchor.rect.height <= anchor.fontSize * 1.25 else { return row.height }
            let center = Int((anchor.rect.midY * scale * 20).rounded())
            let rise = row.top + row.height / 2 - center
            guard rise > 10 else { return row.height }  // Ignore sub-half-point jitter.
            let minimum = halfPoints(anchor, height: row.height, scale: scale) * 10
            return min(row.height, max(minimum, row.height - rise))
        }

        /// Arial can be wider than the original PDF font. Estimate advances
        /// in ems, then condense just the horizontal dimension so a long
        /// description won't wrap into the next row. Allow room for rounding.
        func widthPercent(available: Int, height: Int, scale: CGFloat) throws -> Int {
            var natural: CGFloat = 0
            var fallback: CGFloat = 0
            var numeric = false
            for run in runs {
                let size = CGFloat(halfPoints(run, height: height, scale: scale)) * 10
                var em: CGFloat = 0
                var extra: CGFloat = 0
                for (index, scalar) in run.text.unicodeScalars.enumerated() {
                    if index % 4096 == 0 { try Task.checkCancellation() }
                    // DejaVu Sans substitutes 0.636 em tabular digits for
                    // Helvetica's 0.556. In an exact-height row even one
                    // wrapped digit is invisible in a printed statement.
                    switch scalar {
                    case "0"..."9": numeric = true; extra += run.bold ? 0.14 : 0.08
                    case ".", ",", " ": extra += run.bold ? 0.11 : 0.05
                    case "-": extra += run.bold ? 0.09 : 0.03
                    case "+": extra += 0.22
                    case "%": extra += run.bold ? 0.12 : 0.07
                    case "(", ")": extra += 0.13
                    default: break
                    }
                    switch scalar {
                    case "i", "l", "I", "j", "'", ".", ",", " ", "!", ":", ";", "|": em += 0.28
                    case "f", "r", "t", "-", "(", ")", "/": em += 0.34
                    case "M", "W", "m", "w", "@", "%": em += 0.89
                    case "A"..."Z": em += 0.71
                    case "0"..."9": em += 0.56
                    case "a"..."z": em += run.bold ? 0.60 : 0.55
                    case "\u{0}"..."\u{ff}": em += 0.63
                    default: em += scalar.properties.generalCategory == .nonspacingMark ? 0 : 1
                    }
                }
                natural += size * em
                fallback += size * (em + extra)
            }
            let target = min(CGFloat(right - left) * 1.04, CGFloat(available) * 0.96)
            let regular = target / max(1, natural)
            // Only add the reserve when the available column really is
            // narrow. Wide columns keep their original horizontal scale.
            let safe = numeric ? min(regular, CGFloat(available) * 0.94 / max(1, fallback)) : regular
            return max(1, min(100, Int(safe * 100)))
        }
    }

    struct Row {
        let top: Int
        let height: Int
        let cells: [Cell]
    }

    let width: Int
    let height: Int
    let scale: CGFloat
    let rows: [Row]
    private var stackedValues = [Int: StackedValue]()
    let footerRows: [[WordLine]]
    let bottomMargin: Int
    let footerDistance: Int
    struct FooterPlacement {
        let before: Int
        let height: Int
    }
    let footerPlacements: [FooterPlacement]

    /// Reserve the current section's footer and its closing paragraph before
    /// positioning body rows. Even the final page needs a paragraph after a table.
    init(_ page: WordPage, reserveBottom: Int = 20) throws {
        let size = page.points
        guard size.width.isFinite, size.height.isFinite, min(size.width, size.height) > 0,
            max(size.width, size.height) < 30_000 else { throw WordDocument.invalid }
        // Word caps either dimension at 22 inches.
        let scale = min(1, 1580 / max(size.width, size.height))
        self.scale = scale
        let unit = scale * 20
        width = max(1440, Int((size.width * unit).rounded()))
        height = max(1440, Int((size.height * unit).rounded()))

        let bounds = CGRect(origin: .zero, size: size)
        func validate(_ rect: CGRect) throws {
            guard rect.origin.x.isFinite, rect.origin.y.isFinite,
                rect.size.width > 0, rect.size.height > 0,
                rect.size.width < 30_000, rect.size.height < 30_000,
                bounds.intersects(rect) else { throw WordDocument.invalid }
        }
        for image in page.graphics {
            try validate(image.rect)
            guard image.png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw WordDocument.invalid }
        }
        for shape in page.shapes {
            try validate(shape.rect)
            guard shape.lineWidth.isFinite, shape.lineWidth >= 0, shape.lineWidth < 100 else {
                throw WordDocument.invalid
            }
            guard shape.fill != nil || shape.stroke != nil else { throw WordDocument.invalid }
        }
        var remaining = WordDocument.xmlLimit
        var lines = [WordLine]()
        var footer = [WordLine]()
        for line in page.lines {
            try Task.checkCancellation()
            try validate(line.rect)
            guard line.fontSize > 0, line.fontSize < 30_000 else { throw WordDocument.invalid }
            remaining -= line.text.utf8.count
            guard remaining >= 0 else { throw WordDocument.large }
            guard !line.text.isEmpty else { continue }
            if WordPageAssembly.isFooter(lineTop: line.rect.minY, lineHeight: line.rect.height, pageHeight: size.height) {
                footer.append(line)
            } else {
                lines.append(line)
            }
        }

        let artwork = page.graphics.map(\.rect) + page.shapes.map(\.rect)
        let dividers = artwork.filter { $0.width <= 3 && $0.height >= max(6, $0.width * 4) }
        let pageWidth = width
        // Partition before joining amount fragments, including in tabbed
        // footers. A thin rule can separate even two closely spaced numbers.
        func columns(_ fragments: [WordLine]) -> [Cell] {
            var cells = [Cell]()
            for line in fragments.sorted(by: { $0.rect.minX < $1.rect.minX }) {
                let left = min(pageWidth - 1, max(0, Int((line.rect.minX * unit).rounded())))
                let right = max(left + 1, min(pageWidth, Int((line.rect.maxX * unit).rounded())))
                if let previous = cells.last?.right, let prior = cells.last?.runs.last {
                    let gap = left - previous
                    let threshold = max(2, Int(WordAmount.columnGap(prior, line) * unit))
                    let rule = gap > 0 && gap < threshold && dividers.contains {
                        $0.midX * unit > CGFloat(previous) && $0.midX < line.rect.minX
                            && $0.minY <= min(prior.rect.midY, line.rect.midY)
                            && $0.maxY >= max(prior.rect.midY, line.rect.midY)
                    }
                    if (gap < threshold && !rule) || cells.count == 63 {
                        cells[cells.count - 1].runs.append(line)
                        cells[cells.count - 1].right = max(previous, right)
                        continue
                    }
                }
                cells.append(Cell(runs: [line], left: left, right: right))
            }
            return cells
        }

        func overlapsColumn(_ line: WordLine, in row: some Collection<WordLine>) -> Bool {
            row.contains {
                min($0.rect.maxX, line.rect.maxX) - max($0.rect.minX, line.rect.minX)
                    > 0.35 * min($0.rect.width, line.rect.width)
            }
        }
        // Allow a quarter em for descenders when different type sizes make
        // midpoint comparisons unreliable. Require full vertical containment.
        func baseline(_ line: WordLine) -> CGFloat {
            line.rect.maxY - min(line.rect.height, line.fontSize) / 4
        }
        func aligned(_ larger: WordLine, _ smaller: WordLine) -> Bool {
            larger.rect.minY <= smaller.rect.minY && larger.rect.maxY >= smaller.rect.maxY
                && abs(baseline(smaller) - baseline(larger)) <= min(2, smaller.fontSize / 4)
        }

        // Separate fragments on one baseline (e.g. a label and page number)
        // share a single footer line. Keep repeated text at distinct positions.
        var groups = [[WordLine]]()
        for line in footer.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            try Task.checkCancellation()
            if let row = groups.last, let first = row.first,
               first.sharesBand(with: line) || (line.rect.midY - first.rect.midY <= 5 &&
                   line.rect.midY - first.rect.midY <= min(first.fontSize, line.fontSize) * 0.75),
               !overlapsColumn(line, in: row) {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
            }
        }
        // A larger amount can start above the footer cutoff even when it
        // shares a baseline with its caption. Match against the original
        // footer anchors only, never displacing an occupied column.
        if !groups.isEmpty {
            let anchors = groups.map { $0[0] }
            lines = try lines.filter { line in
                try Task.checkCancellation()
                let y = baseline(line)
                guard WordPageAssembly.isFooter(lineTop: y, lineHeight: line.rect.maxY - y, pageHeight: size.height),
                      let i = anchors.indices.min(by: { abs(baseline(anchors[$0]) - y) < abs(baseline(anchors[$1]) - y) })
                else { return true }
                let anchor = anchors[i]
                guard (aligned(line, anchor) || anchor.sharesBand(with: line)),
                      !overlapsColumn(line, in: groups[i]) else { return true }
                groups[i].append(line)
                return false
            }
        }
        footerRows = groups.map { columns($0).flatMap { WordAmount.merge($0.runs) } }
        // The background is anchored to the PDF page. Keep the footer at
        // the measured baseline, including the gaps between multiple rows.
        let pageHeight = height
        // The tallest run determines Word's leading and baseline. Retain
        // the measured median when all the runs have the same type size.
        let centers = groups.map { group in
            let anchor = group.reduce(group[group.count / 2]) { $1.fontSize > $0.fontSize ? $1 : $0 }
            return Int((anchor.rect.midY * unit).rounded())
        }
        var placements = [FooterPlacement]()
        var previousEnd = 0
        var total = 0
        for (index, group) in groups.enumerated() {
            let font = group.map { min($0.fontSize, $0.rect.height * 1.15) }.max() ?? 8
            var leading = max(20, Int((font * unit * 1.22).rounded()))
            if index + 1 < centers.count { leading = min(leading, max(20, centers[index + 1] - centers[index])) }
            let top = max(previousEnd, min(pageHeight - leading, centers[index] - leading / 2))
            let before = index == 0 ? 0 : top - previousEnd
            placements.append(FooterPlacement(before: before, height: leading))
            previousEnd = top + leading
            total += before + leading
        }
        footerPlacements = placements
        footerDistance = groups.isEmpty ? 0 : max(0, height - previousEnd)
        bottomMargin = groups.isEmpty ? 0 : max(WordPageAssembly.footerMarginTwips, footerDistance + total)

        // Compare with the first fragment, so small baseline jitter cannot
        // chain several consecutive lines into one row. Same-column stacks
        // stay on separate rows even when a centered value sits between them.
        lines.sort { $0.rect.midY < $1.rect.midY }
        var bands = [(center: Int, leading: Int, cells: [Cell])]()
        var start = 0
        while start < lines.count {
            try Task.checkCancellation()
            let first = lines[start]
            var useTallAnchor = false
            var end = start + 1
            while end < lines.count {
                let next = lines[end]
                if !first.sharesBand(with: next) {
                    // Restrict the baseline fallback to distinct columns. A short
                    // decimal fragment or a second caption cannot bridge rows.
                    let (left, right) = first.rect.minX < next.rect.minX ? (first, next) : (next, first)
                    guard first.fontSize > next.fontSize, next.rect.height >= next.fontSize * 0.45,
                          aligned(first, next),
                          right.rect.minX - left.rect.maxX >= WordAmount.columnGap(left, right),
                          !overlapsColumn(next, in: lines[start..<end]) else { break }
                    useTallAnchor = true
                }
                end += 1
            }
            let fragments = Array(lines[start..<end])
            let cells = columns(fragments)
            let font = fragments.map { min($0.fontSize, $0.rect.height * 1.15) }.max() ?? 0
            let anchor = useTallAnchor ? first : lines[(start + end) / 2]
            let center = Int((anchor.rect.midY * unit).rounded())
            bands.append((center, max(20, Int((font * unit * 1.22).rounded())), cells))
            start = end
        }

        // Reserve a tiny paragraph at each end for drawings and section breaks.
        // Split tight leading between neighbours and never accumulate rounding
        // errors by independently rounding all the inter-line gaps.
        let bottom = height - max(reserveBottom, bottomMargin) - 60
        guard bands.count * 20 <= bottom - 20 else { throw WordDocument.large }
        var result = [Row]()
        var cursor = 20
        for (i, band) in bands.enumerated() {
            let limit = bottom - (bands.count - i - 1) * 20
            var leading = min(band.leading, limit - cursor)
            if i + 1 < bands.count {
                leading = min(leading, max(20, bands[i + 1].center - band.center))
            }
            var top = min(limit - leading, max(cursor, band.center - leading / 2))
            // A nearby line can squeeze a table row below its font size.
            // Reuse only the empty space above, keeping the bottom fixed so
            // later rows and the page boundary stay in their original places.
            if band.cells.count > 1, leading < band.leading, top > cursor {
                let extra = min(top - cursor, band.leading - leading)
                top -= extra
                leading += extra
            }
            result.append(Row(top: top, height: leading, cells: band.cells))
            cursor = top + leading
        }
        rows = Self.mergeWrappedParagraphs(result, artwork: artwork, unit: unit)
        // A following pair can begin above its first band. Resolve from the
        // bottom up so two neighbours never claim the same white space.
        for index in rows.indices.reversed() {
            try Task.checkCancellation()
            if let pair = makeStackedValue(at: index, bottom: bottom, artwork: artwork) {
                stackedValues[index] = pair
            }
        }
    }

    /// Join naturally wrapped single-column lines into one editable paragraph.
    /// Table rows and numeric columns stay split so amounts keep their alignment.
    private static func mergeWrappedParagraphs(_ rows: [Row], artwork: [CGRect], unit: CGFloat) -> [Row] {
        var merged = [Row]()
        var index = 0
        while index < rows.count {
            var current = rows[index]
            var next = index + 1
            while next < rows.count, canMerge(current, rows[next]) {
                // A Word paragraph has just one exact line spacing. Compare
                // the original rows, never the accumulated block height.
                let prior = rows[next - 1], following = rows[next]
                if next > index + 1 {
                    let pitch = rows[index + 1].top - rows[index].top
                    let interval = following.top - prior.top
                    // Two independently rounded differences can vary by two twips.
                    guard abs(interval - pitch) <= 2 else { break }
                }
                // A page-anchored illustration or rule cannot move with the
                // text. Preserve the space allocated to it, even between two
                // otherwise evenly spaced lines. Ignore unrelated columns.
                let left = min(prior.cells[0].left, following.cells[0].left)
                let right = max(prior.cells[0].right, following.cells[0].right)
                let startY = prior.top + prior.height / 2
                let endY = following.top + following.height / 2
                let between = CGRect(x: CGFloat(left) / unit, y: CGFloat(startY) / unit,
                                     width: CGFloat(right - left) / unit, height: CGFloat(endY - startY) / unit)
                if artwork.contains(where: { $0.intersects(between) && !$0.contains(between) }) { break }
                var runs = current.cells[0].runs
                runs.append(contentsOf: rows[next].cells[0].runs)
                let cell = Cell(runs: runs, left: min(current.cells[0].left, rows[next].cells[0].left),
                                right: max(current.cells[0].right, rows[next].cells[0].right),
                                breaks: current.cells[0].breaks + [current.cells[0].runs.count])
                let bottom = rows[next].top + rows[next].height
                current = Row(top: current.top, height: max(current.height, bottom - current.top), cells: [cell])
                next += 1
            }
            merged.append(current)
            index = next
        }
        return merged
    }

    private static func canMerge(_ first: Row, _ second: Row) -> Bool {
        guard first.cells.count == 1, second.cells.count == 1 else { return false }
        let left = first.cells[0], right = second.cells[0]
        guard abs(left.left - right.left) <= 80 else { return false }
        guard second.top - (first.top + first.height) <= second.height,
              left.breaks.count < 63 else { return false }
        return !left.endsInNumber && !right.endsInNumber
    }

    /// Two short captions in different scripts often share a single value,
    /// centered vertically in the adjacent column. Three full-width rows
    /// leave only half a line of space for each of the first two fonts.
    struct StackedValue {
        let upper: Cell
        let lower: Cell
        let amount: Cell
        let end: Int
        let top: Int
        let height: Int
        let split: Int
    }

    func stackedValue(at start: Int) -> StackedValue? {
        stackedValues[start]
    }

    private func makeStackedValue(at start: Int, bottom: Int, artwork: [CGRect]) -> StackedValue? {
        guard start + 1 < rows.count, rows[start].cells.count <= 2 else { return nil }
        // A value within baseline tolerance can already be in a caption's row.
        var end = start + 2
        let count = rows[start].cells.count + rows[start + 1].cells.count
        if count == 2 { end += 1 }
        guard count <= 3, end <= rows.count else { return nil }
        let cells = rows[start..<end].flatMap(\.cells)
        guard cells.count == 3, cells.allSatisfy({ $0.runs.count == 1 }) else { return nil }
        let right = cells.filter { $0.runs[0].looksLikeAmount }
        guard right.count == 1 else { return nil }
        let amount = right[0]
        let labels = cells.filter { !$0.runs[0].looksLikeAmount }
        let upper = labels[0], lower = labels[1]
        let a = upper.runs[0], b = lower.runs[0], value = amount.runs[0]
        let size = max(a.fontSize, b.fontSize)
        let distance = b.rect.midY - a.rect.midY
        guard a.text.count <= 28, b.text.count <= 28,
              abs(a.rect.minX - b.rect.minX) <= size,
              max(a.rect.maxX, b.rect.maxX) + size < value.rect.minX,
              distance >= size * 0.85, distance <= size * 1.8,
              abs((a.rect.midY + b.rect.midY) * 0.5 - value.rect.midY) <= distance * 0.3
        else { return nil }
        func cjk(_ text: String) -> Bool {
            text.unicodeScalars.contains {
                (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value)
            }
        }
        let latin = cjk(a.text) ? b.text : a.text
        guard cjk(a.text) != cjk(b.text),
              latin.unicodeScalars.contains(where: { (65...90).contains($0.value) || (97...122).contains($0.value) })
        else { return nil }
        let last = rows[end - 1]
        // When two runs initially shared a band its midpoint was the
        // value's, not the upper label's. Reclaim any preceding white space
        // without crossing either adjacent block or a section boundary.
        let minimum = start == 0 ? 20 : rows[start - 1].top + rows[start - 1].height
        let natural = max(40, Int(max(distance + size * 1.15, 2 * size) * scale * 20))
        let center = Int((a.rect.midY + b.rect.midY) * scale * 10)
        let top = max(minimum, min(rows[start].top, center - natural / 2))
        let bandEnd = last.top + last.height
        var height = min(natural, bandEnd - top)
        let required = Int(max(2 * size, value.fontSize) * scale * 20)
        if height < required {
            // Use only trailing white space within the original centered block.
            // Both exact rows must accommodate Word's rounded half-point sizes.
            let limit = end == rows.count ? bottom : (stackedValues[end]?.top ?? rows[end].top)
            let newEnd = min(limit, center + (natural + 1) / 2, top + natural)
            let labelHeight = Int((size * scale * 2).rounded()) * 10
            let valueHeight = Int((value.fontSize * scale * 2).rounded()) * 10
            guard newEnd - top >= max(required, 2 * labelHeight, valueHeight) else { return nil }
            let unit = scale * 20
            let left = min(upper.left, lower.left)
            let extra = CGRect(x: CGFloat(left) / unit, y: CGFloat(bandEnd) / unit,
                               width: CGFloat(amount.right - left) / unit, height: CGFloat(newEnd - bandEnd) / unit)
            guard !artwork.contains(where: { $0.intersects(extra) }) else { return nil }
            height = newEnd - top
        }
        let split = (max(upper.right, lower.right) + amount.left) / 2
        guard split > 0, split < width else { return nil }
        return StackedValue(upper: upper, lower: lower, amount: amount, end: end, top: top, height: height, split: split)
    }

    /// Intersect the whitespace between columns across neighbouring rows.
    /// Amounts can have very different left edges but share the same right edge.
    /// A missing value leaves an empty cell instead of shifting later values.
    func table(at start: Int) -> (end: Int, edges: [Int]) {
        func gaps(_ row: Row) -> [ClosedRange<Int>] {
            zip(row.cells, row.cells.dropFirst()).map { $0.right...$1.left }
        }
        var spaces = gaps(rows[start])
        var end = start + 1
        while end < rows.count, rows[end].cells.count > 1 {
            let previous = rows[end - 1]
            // An amount can already share its upper caption's band. Keep both
            // captions together even when the preceding grid has the same columns.
            guard rows[end].top - previous.top <= previous.height * 3,
                  stackedValue(at: end) == nil else { break }
            // An empty cell leaves one wide gap covering *both* boundaries.
            // Intersect it with each separator, in either row order. Keep an
            // unmatched separator for a genuinely spanning heading.
            let next = gaps(rows[end])
            var common = [ClosedRange<Int>]()
            for gap in spaces {
                let before = common.count
                for other in next where gap.overlaps(other) {
                    common.append(gap.clamped(to: other))
                }
                if common.count == before { common.append(gap) }
            }
            for gap in next where !spaces.contains(where: { $0.overlaps(gap) }) {
                common.append(gap)
            }
            guard common.count < max(rows[end].cells.count, spaces.count + 1) else { break }
            spaces = common.sorted { $0.lowerBound < $1.lowerBound }
            end += 1
        }
        // Leading and trailing blanks have no internal gap on their outer
        // side. A long value can still narrow that separator. Never cut
        // through a cell that covers the entire gap, e.g. a group heading.
        for row in rows[start..<end] where row.cells.count <= spaces.count {
            guard let first = row.cells.first, let last = row.cells.last else { continue }
            for i in spaces.indices {
                let gap = spaces[i]
                if gap.contains(first.left), first.right > gap.upperBound {
                    spaces[i] = gap.lowerBound...first.left
                } else if gap.contains(last.right), last.left < gap.lowerBound {
                    spaces[i] = last.right...gap.upperBound
                }
            }
        }
        return (end, [0] + spaces.map { ($0.lowerBound + $0.upperBound) / 2 } + [width])
    }
}
