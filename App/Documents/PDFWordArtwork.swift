import UIKit

/// Separate the editable PDF text from the artwork underneath it. All pixel
/// ranges are half-open and measured from the top left, like WordLine.rect.
enum PDFWordArtwork {
    static func compose(_ image: CGImage, points: CGSize, lines: [WordLine],
                        shapes: [WordShape] = []) throws -> WordPage {
        try Task.checkCancellation()
        let width = image.width, height = image.height
        guard points.width.isFinite, points.height.isFinite, points.width > 0, points.height > 0,
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 8_000_000 else { throw PDFProcessor.Failure.invalid }

        func original() throws -> WordPage {
            let graphic = WordGraphic(png: try PDFWordImages.png(image), rect: CGRect(origin: .zero, size: points))
            return WordPage(points: points, lines: [], graphics: [graphic])
        }
        guard (1...1024).contains(lines.count) else { return try original() }
        let bitmap = try Bitmap(image, points: points)
        // Measure ink on the original page. Clearing a dark band first turns
        // white lettering into blank paper, and the page then falls back to a picture.
        var edits = [(Box, Palette)]()
        var editable = [WordLine]()
        var protectedAmounts = [CGRect]()
        var protectedFragment: Int?
        var budget = width * height * 3
        for (index, line) in lines.enumerated() {
            try Task.checkCancellation()
            if let area = line.preservedInk {
                guard let originalArea = bitmap.box(area) else { return try original() }
                if protectedAmounts.last != originalArea.rect { protectedAmounts.append(originalArea.rect) }
                continue
            }
            // A lone decimal point covers only a few pixels. Sample the em box
            // above the baseline so the amount keeps the digits' ink.
            var sample = line.rect
            if sample.height < line.fontSize * 0.45, line.fontSize > 0 {
                let extra = line.fontSize - sample.height
                sample = CGRect(x: sample.minX, y: max(0, sample.minY - extra),
                                width: sample.width, height: line.fontSize)
            }
            guard let box = bitmap.box(sample) else { return try original() }
            budget -= box.x.count * box.y.count
            guard budget >= 0 else { return try original() }
            if index == protectedFragment {
                protectedAmounts.append(box.rect)
                protectedFragment = nextFragment(in: lines, after: index)
                continue
            }
            guard let paint = bitmap.palette(in: box) else { continue }
            // A fill can obscure just part of one otherwise readable PDF
            // text object. Do not restore the entire string from the parts
            // still visible on either side of a solid patch.
            if line.text.count >= 3, bitmap.hasFlatSpan(in: box, size: line.fontSize) { continue }
            // PDFKit sometimes shifts the first reported glyph right by a
            // character for each synthetic line break. Match the visible run,
            // including disconnected leading digits, before splitting pictures.
            // Full-width runs often abut outlined characters with no space
            // between them. Their em boxes already cover the glyphs. Crossing
            // even a narrow clear strip can erase the neighbouring artwork.
            let fullWidth = line.text.unicodeScalars.allSatisfy {
                $0.properties.isIdeographic || (0x3000...0x30ff).contains($0.value)
                    || (0xac00...0xd7af).contains($0.value) || (0xff01...0xff60).contains($0.value)
            }
            let recovered = fullWidth ? box : bitmap.coverage(box, paint: paint, line: line)
            // A connected minus can be absorbed by a separately typeset
            // currency or prevent recovery entirely. Inspect the gutter
            // before visiting its amount, but never erase the gutter.
            var probe = recovered ?? box
            let currency = isCurrency(line.text)
            var paired = false
            if let recovered, line.text.first?.isNumber == true {
                let prior = index > 0 && line.sharesBand(with: lines[index - 1]) ? lines[index - 1] : nil
                probe = bitmap.includingLeadingMark(recovered, line: line, paint: paint, after: prior)
            } else if currency, index + 1 < lines.count {
                let next = lines[index + 1]
                // Without an attributed font the size estimate is only 85%
                // of the reported bounds. Use the measured height as well.
                let unit = max(line.fontSize, next.fontSize, line.rect.height, next.rect.height)
                if next.looksLikeAmount, line.sharesBand(with: next),
                   next.rect.minX - line.rect.maxX <= 2 * unit,
                   let number = bitmap.box(next.rect) {
                    let end = max(probe.x.upperBound, number.x.lowerBound)
                    probe = Box(x: probe.x.lowerBound..<end, y: probe.y)
                    paired = true
                }
            }
            if (currency || line.text.contains(where: \.isNumber)),
               bitmap.hasUnexplainedSign(in: probe, line: line, paint: paint) {
                protectedAmounts.append(probe.rect)
                protectedFragment = paired ? index + 1 : nextFragment(in: lines, after: index)
                continue
            }
            guard let inkBox = recovered,
                  bitmap.hasVisibleEnding(line, in: box, recovered: inkBox, paint: paint,
                                          fullWidth: fullWidth) else { continue }
            edits.append((inkBox, paint))
            let left = min(line.rect.minX, CGFloat(inkBox.x.lowerBound) / bitmap.sx)
            let aligned = CGRect(x: left, y: line.rect.minY, width: line.rect.maxX - left, height: line.rect.height)
            editable.append(WordLine(text: line.text, rect: aligned, fontSize: line.fontSize,
                                     bold: line.bold, italic: line.italic, color: paint.ink.packedRGB))
        }
        // A hidden, stale or misaligned text layer must never be superimposed
        // on the original page. Analyze all runs before changing any pixels.
        guard WordPageAssembly.keepsEditableText(sampled: editable.count, total: lines.count) else {
            return try original()
        }
        for (box, paint) in edits {
            try Task.checkCancellation()
            if protectedAmounts.contains(where: { $0.intersects(box.rect) }) { return try original() }
            try bitmap.erase(box, paint: paint)
        }
        var vectors = [WordShape]()
        for shape in shapes {
            try Task.checkCancellation()
            if !protectedAmounts.isEmpty, let area = bitmap.box(shape.rect),
               protectedAmounts.contains(where: { $0.intersects(area.rect) }) { continue }
            if bitmap.removeVerifiedShape(shape) { vectors.append(shape) }
        }
        return WordPage(points: points, lines: editable, graphics: try bitmap.graphics(from: image), shapes: vectors)
    }

    /// PDFKit can split "49.81" into "49", "." and "81". A protected
    /// amount must not leave a positive fraction in the editable layer.
    private static func nextFragment(in lines: [WordLine], after index: Int) -> Int? {
        guard index + 1 < lines.count else { return nil }
        let current = lines[index], next = lines[index + 1]
        guard let first = next.text.first, WordAmount.continues(current.text, first),
              next.text.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }),
              current.sharesBand(with: next),
              next.rect.minX - current.rect.maxX < WordAmount.columnGap(current, next) else { return nil }
        return index + 1
    }

    private static func isCurrency(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespaces)
        if token.unicodeScalars.count == 1 {
            return token.unicodeScalars.first?.properties.generalCategory == .currencySymbol
        }
        return token.utf8.count == 3 && token.utf8.allSatisfy { (65...90).contains($0) }
            && Locale.Currency(token).isISOCurrency
    }

    private struct Box {
        let x: Range<Int>
        let y: Range<Int>

        var rect: CGRect {
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count)
        }
    }

    private struct Palette {
        let paper: Pixel
        let ink: Pixel
    }

    private typealias Pixel = SIMD4<UInt8>

    private struct Bitmap {
        let context: CGContext
        let pixels: UnsafeMutableBufferPointer<Pixel>
        let width: Int
        let height: Int
        let sx: CGFloat
        let sy: CGFloat

        init(_ image: CGImage, points: CGSize) throws {
            width = image.width
            height = image.height
            sx = CGFloat(width) / points.width
            sy = CGFloat(height) / points.height
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard sx.isFinite, sy.isFinite,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: format),
                  let data = context.data else { throw PDFProcessor.Failure.write }
            self.context = context
            // Drawing CGImage directly into a Quartz bitmap preserves its
            // scanline order. The first RGBA row is the displayed top row.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            pixels = UnsafeMutableBufferPointer(start: data.bindMemory(to: Pixel.self, capacity: width * height),
                                                count: width * height)
        }

        func box(_ rect: CGRect) -> Box? {
            guard !rect.isEmpty, rect.minX >= 0, rect.minY >= 0,
                  rect.maxX * sx <= CGFloat(width) + 0.01,
                  rect.maxY * sy <= CGFloat(height) + 0.01 else { return nil }
            let left = Int(floor(rect.minX * sx)), top = Int(floor(rect.minY * sy))
            let right = min(width, Int(ceil(rect.maxX * sx))), bottom = min(height, Int(ceil(rect.maxY * sy)))
            guard left < right, top < bottom else { return nil }
            return Box(x: left..<right, y: top..<bottom)
        }

        /// A single covered digit is much narrower than the long gaps checked
        /// by hasFlatSpan. Require both paper and ink within the last advance.
        /// A failed check leaves the entire run in the original artwork.
        func hasVisibleEnding(_ line: WordLine, in box: Box, recovered: Box,
                              paint: Palette, fullWidth: Bool) -> Bool {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let count = text.count
            guard count > 1, let last = text.last else { return true }
            let mean = CGFloat(box.x.count) / CGFloat(count)
            let em = line.fontSize * sx
            guard em.isFinite, em > 0 else { return false }
            // Cap the estimate for proportional fonts. A wide predecessor
            // must not supply the contrast missing from a narrow last digit.
            let narrow = "Iiljtfr!|:;.,'".contains(last)
            let cap: CGFloat = narrow ? 0.28 : 0.56
            let advance = min(mean, em * (fullWidth ? 1 : cap))
            let span = Int(ceil(advance * 0.8))
            guard span >= 2 else { return false }
            let trim = last.isPunctuation ? 0 : box.y.count / 6
            let rows = (box.y.lowerBound + trim)..<(box.y.upperBound - trim)
            // A mask that only covers the glyph can leave the ascender and
            // descender margins clear. Check for solid ink across its body.
            let body = (box.y.lowerBound + box.y.count / 3)..<(box.y.upperBound - box.y.count / 4)
            let contrast = paint.ink.distance(to: paint.paper)
            func visible(endingAt end: Int) -> Bool? {
                var paper = false, ink = false
                var solidColumns = 0
                for x in (end - span)..<end {
                    var solid = true
                    for y in rows {
                        let delta = pixels[y * width + x].distance(to: paint.paper)
                        if delta * 4 <= contrast { paper = true }
                        if delta * 2 >= contrast { ink = true }
                        if body.contains(y), delta * 4 < contrast * 3 { solid = false }
                    }
                    // A mask can leave narrow side bearings uncovered. A
                    // genuine full-height stem still occupies only a fraction
                    // of the advance, even when the box hugs the cap height.
                    solidColumns = solid ? solidColumns + 1 : 0
                    if solidColumns * 3 >= span * 2, CGFloat(solidColumns) >= em * 0.2 { return false }
                }
                return ink ? paper : nil
            }
            if let result = visible(endingAt: box.x.upperBound) { return result }
            // A displaced PDFKit box leaves blank paper on the right even
            // when the entire word is present. Use only the displacement
            // actually recovered on the left, never search into the next run.
            let shift = box.x.lowerBound - recovered.x.lowerBound
            return shift > 0 && CGFloat(shift) <= mean && visible(endingAt: box.x.upperBound - shift) == true
        }

        func hasFlatSpan(in box: Box, size: CGFloat) -> Bool {
            let em = size * sx
            guard em.isFinite, em > 0, em <= CGFloat(width) else { return false }
            let threshold = max(8, Int(ceil(em * 1.55)))
            guard box.x.count >= threshold, box.y.count >= 6 else { return false }
            let trim = box.y.count / 6
            let rows = (box.y.lowerBound + trim)..<(box.y.upperBound - trim)
            var span = 0
            var last: Pixel?
            for x in box.x {
                let color = pixels[rows.lowerBound * width + x]
                guard rows.allSatisfy({ pixels[$0 * width + x].distance(to: color) <= 2 }) else {
                    span = 0
                    last = nil
                    continue
                }
                span = color == last ? span + 1 : 1
                if span >= threshold { return true }
                last = color
            }
            return false
        }

        /// A flat fill and one ink produce a narrow range of antialias blends.
        /// Leave textured or multicolor runs entirely in the artwork.
        func palette(in box: Box) -> Palette? {
            var samples = [Pixel]()
            var rim = [Pixel]()
            let dx = (box.x.count + 127) / 128, dy = (box.y.count + 47) / 48
            let xs = stride(from: box.x.lowerBound, to: box.x.upperBound, by: dx)
            let ys = stride(from: box.y.lowerBound, to: box.y.upperBound, by: dy)
            for y in ys {
                for x in xs { samples.append(pixels[y * width + x]) }
                for x in [box.x.lowerBound - 1, box.x.upperBound] where (0..<width).contains(x) {
                    rim.append(pixels[y * width + x])
                }
            }
            for y in [box.y.lowerBound - 1, box.y.upperBound] where (0..<height).contains(y) {
                for x in xs { rim.append(pixels[y * width + x]) }
            }
            // A tight, bold glyph may contain more ink than background.
            // Prefer a consistent surrounding color if it also occurs inside.
            let outside = mode(rim, minimum: (rim.count * 2 + 2) / 3)
            let background = outside.flatMap { color in samples.contains(color) ? color : nil }
            guard let paper = background ?? mode(samples, minimum: 1) else { return nil }

            // Use the strong end of the contrast distribution, ignoring
            // isolated outliers and the softened edges of glyphs.
            var histogram = [Int](repeating: 0, count: 256)
            var colors = [Pixel](repeating: paper, count: 256)
            var marks = 0
            for pixel in samples {
                let delta = pixel.distance(to: paper)
                if delta <= 10 { continue }
                marks += 1
                histogram[delta] += 1
                colors[delta] = pixel
            }
            guard marks >= max(2, samples.count / 200),
                  marks * 100 <= samples.count * (background == nil ? 65 : 80) else { return nil }
            var contrast = 255, tail = marks / 20
            while contrast > 0, tail >= histogram[contrast] {
                tail -= histogram[contrast]
                contrast -= 1
            }
            guard contrast >= 24 else { return nil }
            let ink = colors[contrast]
            var mixed = 0, solid = 0
            for pixel in samples {
                let delta = pixel.distance(to: paper)
                if delta <= 10 { continue }
                if pixel.distance(to: ink) <= 18 {
                    solid += 1
                } else if !pixel.isBlend(paper, ink, fraction: delta, scale: contrast) {
                    mixed += 1
                }
            }
            // Thin CJK strokes may have fewer than one solid pixel in
            // five. Only relax for high-contrast, single-colour small type.
            let fine = contrast >= 128 && mixed == 0 && box.y.count <= 48
            guard mixed * 12 <= marks, solid * (fine ? 10 : 5) >= marks else { return nil }
            return Palette(paper: paper, ink: ink)
        }

        func mode(_ values: [Pixel], minimum: Int) -> Pixel? {
            var counts = [Pixel: Int]()
            var best = minimum - 1
            var result: Pixel?
            for pixel in values {
                let count = counts[pixel, default: 0] + 1
                counts[pixel] = count
                if count > best {
                    best = count
                    result = pixel
                }
            }
            return result
        }

        /// A narrow strip of paper can separate a drawn sign from the first
        /// digit. Inspect only the nearest whole mark, never a clipped arrow
        /// shaft, another text fragment or a rule extending into the gutter.
        func includingLeadingMark(_ box: Box, line: WordLine, paint: Palette, after prior: WordLine?) -> Box {
            let em = min(CGFloat(width), max(1, line.fontSize * sx))
            let threshold = max(24, paint.ink.distance(to: paint.paper) / 3)
            let start = box.x.lowerBound
            var left = start, right = start
            var top = box.y.upperBound, bottom = box.y.lowerBound
            while left > 0 {
                let x = left - 1
                var ink = false
                for y in box.y where pixels[y * width + x].distance(to: paint.paper) >= threshold {
                    top = min(top, y)
                    bottom = max(bottom, y + 1)
                    ink = true
                }
                if !ink {
                    if right > left { break }
                    guard CGFloat(start - x) <= 0.4 * em else { return box }
                    right = x
                } else if CGFloat(right - x) > 0.95 * em { return box }
                left = x
            }
            let w = right - left, h = bottom - top
            guard h > 0, CGFloat(left) > (prior?.rect.maxX ?? 0) * sx,
                  CGFloat(h) <= 0.18 * em || abs(w - h) <= max(w, h) / 4 else { return box }
            return Box(x: left..<box.x.upperBound, y: box.y)
        }

        /// Count signs on the original pixels. Compare each pass separately
        /// with the text layer, so a typeset sign is never counted twice.
        func hasUnexplainedSign(in box: Box, line: WordLine, paint: Palette) -> Bool {
            let minus = line.text.filter { "-‐‑‒–—−﹣－一".contains($0) }.count
            let plus = line.text.filter { "+＋﹢".contains($0) }.count
            let em = min(CGFloat(width), max(1, line.fontSize * sx))
            let contrast = paint.ink.distance(to: paint.paper)

            func extraStroke(compact: Bool) -> Bool {
                // A plus can have two separate arms in the short-stroke pass.
                var dashes = minus + (compact ? 2 * plus : 0)
                var crosses = plus
                let threshold = compact ? max(24, contrast / 3) : (contrast + 1) / 2
                var first = 0, top = 0, bottom = 0
                func unclaimed(before x: Int) -> Bool {
                    let w = x - first, h = bottom - top
                    let mid = (top + bottom) / 2 - box.y.lowerBound
                    guard h > 0, CGFloat(w) >= (compact ? 0.22 : 0.15) * em, CGFloat(w) <= 0.95 * em,
                          mid * 5 >= box.y.count, mid * 5 <= 4 * box.y.count else { return false }
                    if w >= 2 * h {
                        dashes -= 1
                        return dashes < 0
                    }
                    // A drawn plus has two crossing stems and clear corners.
                    // Exclude full-height figures and small punctuation.
                    guard !compact, min(w, h) >= 5, abs(w - h) <= max(w, h) / 4,
                          CGFloat(h) >= 0.25 * em, CGFloat(h) <= 0.65 * em else { return false }
                    func marked(_ dx: Int, _ dy: Int) -> Bool {
                        pixels[(top + dy) * width + first + dx].distance(to: paint.paper) >= threshold
                    }
                    for dx in [w / 6, w - 1 - w / 6] {
                        guard marked(dx, h / 2) else { return false }
                        for dy in [h / 6, h - 1 - h / 6] {
                            guard !marked(dx, dy), marked(w / 2, dy) else { return false }
                        }
                    }
                    crosses -= 1
                    return crosses < 0
                }
                var active = false
                for x in box.x {
                    var lo = box.y.upperBound, hi = box.y.lowerBound
                    for y in box.y where pixels[y * width + x].distance(to: paint.paper) >= threshold {
                        lo = min(lo, y)
                        hi = y + 1
                    }
                    // A touching digit can join the sign's projection.
                    // Recheck only thin, level strokes near the midline.
                    // Descender space and pixel rounding can place a minus
                    // above 40% of the reported character height.
                    let mid = (lo + hi) / 2 - box.y.lowerBound
                    let ink = hi > lo && (!compact || (CGFloat(hi - lo) <= 0.18 * em
                        && mid * 3 >= box.y.count && mid * 10 <= 7 * box.y.count))
                    if active && (!ink || (compact && (abs(lo - top) > 2 || abs(hi - bottom) > 2))) {
                        if unclaimed(before: x) { return true }
                        active = false
                    }
                    if ink {
                        if !active { first = x; top = lo; bottom = hi; active = true }
                        top = min(top, lo)
                        bottom = max(bottom, hi)
                    }
                }
                return active && unclaimed(before: box.x.upperBound)
            }
            return extraStroke(compact: false) || extraStroke(compact: true)
        }

        /// Count separate projections of strong ink. Antialiasing alone can
        /// bridge two letters. Once the run is accounted for, an isolated
        /// mark beyond its bounds cannot be claimed as another character.
        func inkGroups(_ box: Box, paint: Palette) -> Int {
            let contrast = paint.ink.distance(to: paint.paper)
            var count = 0
            var previous = false
            for x in box.x {
                let ink = box.y.contains { y in
                    pixels[y * width + x].distance(to: paint.paper) * 2 >= contrast
                }
                if ink && !previous { count += 1 }
                previous = ink
            }
            return count
        }

        /// Recover missing glyphs from the leading side first. Never take
        /// part of a detached graphic, or retype a run joined to artwork
        /// that cannot be separated from its ink.
        func coverage(_ box: Box, paint: Palette, line: WordLine) -> Box? {
            let em = min(CGFloat(width), max(CGFloat(box.y.count), line.fontSize * sx))
            let characters = line.text.count
            let limit = min(width, Int(ceil(em * min(8, CGFloat(characters)))))
            let strokeLimit = Int(ceil(em))
            let gap = min(width, max(2, Int(ceil(em * 0.38))))
            let contrast = paint.ink.distance(to: paint.paper)
            var remaining: Int?
            func extend(_ start: Int, step: Int) -> Int? {
                var last = start
                var accepted = start
                var connected = box.y.contains { pixels[$0 * width + start].distance(to: paint.paper) > 4 }
                var span = 0
                var top = box.y.upperBound, bottom = box.y.lowerBound
                // Check the island's full extent even if it ends at the
                // page edge. A sloping shaft can cross many scanlines.
                func isLongStroke() -> Bool {
                    span * 2 >= strokeLimit && span >= 2 * (bottom - top)
                }
                var x = start + step
                while x >= 0 && x < width && abs(x - last) <= gap {
                    var marks = 0
                    for y in box.y {
                        let p = pixels[y * width + x]
                        let delta = p.distance(to: paint.paper)
                        if delta <= 4 { continue }
                        guard abs(x - start) <= limit,
                              p.isBlend(paint.paper, paint.ink, fraction: delta, scale: contrast) else {
                            return connected && span > 0 ? nil : accepted
                        }
                        top = min(top, y)
                        bottom = max(bottom, y + 1)
                        marks += 1
                    }
                    // PDFKit can give the exact cap height. The stems of
                    // I, T and 1 then fill *every* scanline, just like a
                    // rule. Only stop at a rule extending past the run.
                    if marks * 10 >= box.y.count * 9,
                       box.y.lowerBound >= 2, box.y.upperBound + 1 < height,
                       pixels[(box.y.lowerBound - 2) * width + x].distance(to: paint.paper) > 4,
                       pixels[(box.y.upperBound + 1) * width + x].distance(to: paint.paper) > 4 {
                        break
                    }
                    if marks > 0 {
                        if span == 0 && !connected {
                            if remaining == nil {
                                let glyphs = line.text.lazy.filter { !$0.isWhitespace }.count
                                remaining = glyphs - inkGroups(box, paint: paint)
                            }
                            guard let available = remaining, available > 0 else { return accepted }
                            remaining = available - 1
                        }
                        span += 1
                        if span > strokeLimit { return connected ? nil : accepted }
                        last = x
                    } else {
                        if isLongStroke() { return connected ? nil : accepted }
                        accepted = last
                        connected = false
                        span = 0
                        top = box.y.upperBound
                        bottom = box.y.lowerBound
                        if abs(x - start) >= limit { break }
                    }
                    x += step
                }
                if isLongStroke() { return connected ? nil : accepted }
                return last
            }
            guard let left = extend(box.x.lowerBound, step: -1),
                  let right = extend(box.x.upperBound - 1, step: 1) else { return nil }
            return Box(x: left..<(right + 1), y: box.y)
        }

        /// Only replace uniform, visible fills. A stroke-only rectangle may
        /// surround a photo or a signature: keep its interior and the stroke
        /// in the raster instead of clearing the entire bounding rectangle.
        func removeVerifiedShape(_ shape: WordShape) -> Bool {
            guard shape.stroke == nil, let color = shape.fill,
                  let region = box(shape.rect), region.x.count * region.y.count <= 2_000_000 else { return false }
            let ink = Pixel(UInt8((color >> 16) & 255), UInt8((color >> 8) & 255), UInt8(color & 255), 255)
            let paper = Pixel(repeating: 255)
            let contrast = ink.distance(to: paper)
            guard contrast > 8 else { return false }
            // Only fractional boundary pixels may be antialiased. Even a
            // one-pixel white seam inside a logo must survive conversion.
            let left = Int(ceil(shape.rect.minX * sx)), right = Int(floor(shape.rect.maxX * sx))
            let top = Int(ceil(shape.rect.minY * sy)), bottom = Int(floor(shape.rect.maxY * sy))
            var matches = 0
            for y in region.y {
                for x in region.x {
                    let pixel = pixels[y * width + x]
                    if pixel.distance(to: ink) <= 8 {
                        matches += 1
                    } else {
                        guard x < left || x >= right || y < top || y >= bottom,
                              pixel.isBlend(paper, ink, fraction: pixel.distance(to: paper),
                                            scale: contrast) else { return false }
                    }
                }
            }
            let interior = max(0, right - left) * max(0, bottom - top)
            let solidEnough = matches * 10 >= region.x.count * region.y.count * 8
                || (interior > 0 && matches >= interior)
            guard solidEnough else { return false }
            for y in region.y {
                for x in region.x { pixels[y * width + x] = paper }
            }
            return true
        }

        /// Grow only through ink touching an edge. Stop at a clear scanline
        /// or a continuous rule so padding can't eat the next row or column.
        func erase(_ box: Box, paint: Palette) throws {
            let pad = min(4, max(1, box.y.count / 10))
            func extent(_ range: Range<Int>, across: Range<Int>, limit: Int,
                        step: Int, crossStep: Int) -> Range<Int> {
                func continues(_ i: Int) -> Bool {
                    var marked = 0
                    for j in across {
                        if pixels[i * step + j * crossStep].distance(to: paint.paper) > 4 {
                            marked += 1
                        }
                    }
                    return marked > 0 && marked * 10 < across.count * 9
                }
                var lo = range.lowerBound, hi = range.upperBound
                while lo > max(0, range.lowerBound - pad), continues(lo), continues(lo - 1) { lo -= 1 }
                while hi < min(limit, range.upperBound + pad), continues(hi - 1), continues(hi) { hi += 1 }
                return lo..<hi
            }
            let xs = extent(box.x, across: box.y, limit: width, step: 1, crossStep: width)
            let ys = extent(box.y, across: box.x, limit: height, step: width, crossStep: 1)

            // PDF character bounds can reach into a table border. Preserve
            // uniform strokes that run right through the box on either axis.
            func rule(at start: Int, step: Int, across: Range<Int>, limit: Int) -> Bool {
                guard across.lowerBound >= 2, across.upperBound + 2 <= limit else { return false }
                let color = pixels[start + (across.lowerBound - 2) * step]
                guard color.distance(to: paint.paper) > 4,
                      pixels[start + (across.upperBound + 1) * step].distance(to: color) <= 4 else { return false }
                return across.allSatisfy { pixels[start + $0 * step].distance(to: color) <= 4 }
            }
            let columns = xs.filter { !rule(at: $0, step: width, across: ys, limit: height) }
            for y in ys {
                if y % 64 == 0 { try Task.checkCancellation() }
                if rule(at: y * width, step: 1, across: xs, limit: width) { continue }
                for x in columns { pixels[y * width + x] = paint.paper }
            }
        }

        func graphics(from image: CGImage) throws -> [WordGraphic] {
            var regions = [Box]()
            var splits = 127
            try partition(Box(x: 0..<width, y: 0..<height), depth: 0, splits: &splits, into: &regions)
            guard !regions.isEmpty else { return [] }
            defer { withExtendedLifetime(context) {} }
            return try regions.map { region in
                let data = try PDFWordImages.crop(image, rect: region.rect, edited: pixels)
                let rect = CGRect(x: CGFloat(region.x.lowerBound) / sx, y: CGFloat(region.y.lowerBound) / sy,
                                  width: CGFloat(region.x.count) / sx, height: CGFloat(region.y.count) / sy)
                return WordGraphic(png: data, rect: rect)
            }
        }

        // Split on whitespace bands first, then gutters inside each band.
        // Re-project after each cut to separate staggered photos and logos.
        // At the budget limit keep the remaining artwork together, intact.
        func partition(_ box: Box, depth: Int, splits: inout Int, into result: inout [Box]) throws {
            var rows = [Bool](repeating: false, count: box.y.count)
            var columns = [Bool](repeating: false, count: box.x.count)
            for y in box.y {
                if y % 64 == 0 { try Task.checkCancellation() }
                for x in box.x {
                    let pixel = pixels[y * width + x]
                    if min(pixel.x, pixel.y, pixel.z) < 250 {
                        rows[y - box.y.lowerBound] = true
                        columns[x - box.x.lowerBound] = true
                    }
                }
            }
            // Keep stacked parts of a logo together across small internal gaps.
            let bandGap = max(2, Int(ceil(min(CGFloat(height), sy * 4.5))))
            let bands = spans(rows, offset: box.y.lowerBound, gap: bandGap)
            let gutters = spans(columns, offset: box.x.lowerBound, gap: max(3, Int(ceil(min(12, sx * 3)))))
            guard let top = bands.first?.lowerBound, let bottom = bands.last?.upperBound,
                  let left = gutters.first?.lowerBound, let right = gutters.last?.upperBound else { return }
            let xs = left..<right, ys = top..<bottom
            let parts = bands.count > 1 ? bands.map { Box(x: xs, y: $0) } : gutters.map { Box(x: $0, y: ys) }
            guard depth < 6, parts.count > 1, parts.count - 1 <= splits else {
                result.append(Box(x: xs, y: ys))
                return
            }
            splits -= parts.count - 1
            for part in parts { try partition(part, depth: depth + 1, splits: &splits, into: &result) }
        }

        func spans(_ projection: [Bool], offset: Int, gap: Int) -> [Range<Int>] {
            var result = [Range<Int>]()
            var start = -1, end = -1
            for i in projection.indices where projection[i] {
                if start >= 0 && i - end >= gap {
                    result.append((offset + start)..<(offset + end))
                    start = -1
                }
                if start < 0 { start = i }
                end = i + 1
            }
            if start >= 0 { result.append((offset + start)..<(offset + end)) }
            return result
        }
    }
}

private extension SIMD4 where Scalar == UInt8 {
    var packedRGB: UInt32 { UInt32(x) << 16 | UInt32(y) << 8 | UInt32(z) }

    func distance(to other: Self) -> Int {
        Swift.max(abs(Int(x) - Int(other.x)), abs(Int(y) - Int(other.y)), abs(Int(z) - Int(other.z)))
    }

    func isBlend(_ paper: Self, _ ink: Self, fraction: Int, scale: Int) -> Bool {
        for i in 0..<3 {
            let difference = (Int(self[i]) - Int(paper[i])) * scale
            let expected = (Int(ink[i]) - Int(paper[i])) * fraction
            if abs(difference - expected) > 24 * scale { return false }
        }
        return true
    }
}
