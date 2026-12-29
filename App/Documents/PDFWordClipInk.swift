import PDFKit

/// Extra evidence for mixed Word export when a font's text codes cannot
/// be matched to a cell clip. The caller checks permissions, page content,
/// text indices and the final output raster independently.
enum PDFWordClipInk {
    private static let scale: CGFloat = 4
    // Two 5 MiB RGBA buffers and one byte of ownership per pixel. The
    // second context is reused for the text-free rendering after memcmp.
    private static let bandPixels = 1_280 * 1_024

    /// A clipped graphic outside the text can make the control look different.
    /// Word may still use the *original* artwork when the pixels beneath every
    /// PDF glyph are identical. Never intersect unrotated PDF boxes with the
    /// top-left, rotated Word layout. Both comparisons require unshared ink.
    enum Comparison { case page, glyphs }

    static func verify(_ page: PDFPage, against probe: CGPDFPage, withoutText: CGPDFPage,
                       comparison: Comparison = .page) throws -> Bool {
        try Task.checkCancellation()
        guard let original = page.pageRef else { return false }
        let media = original.getBoxRect(.mediaBox)
        let box = original.getBoxRect(.cropBox)
        let angle = Int(original.rotationAngle)
        guard angle % 90 == 0, (page.rotation % 360 - angle % 360) % 360 == 0 else { return false }
        for other in [probe, withoutText] {
            guard other.rotationAngle == original.rotationAngle, other.getBoxRect(.mediaBox) == media,
                  other.getBoxRect(.cropBox) == box else { return false }
        }
        for rect in [media, box] {
            guard !rect.isEmpty, !rect.isInfinite, abs(rect.minX) <= 1_000_000, abs(rect.maxX) <= 1_000_000,
                  abs(rect.minY) <= 1_000_000, abs(rect.maxY) <= 1_000_000 else { return false }
        }
        let crop = box.intersection(media)
        guard !crop.isEmpty, crop.width <= 2_048, crop.height <= 2_048 else { return false }
        let width = Int(ceil(crop.width * scale)), height = Int(ceil(crop.height * scale))
        guard width > 0, height > 0, width * height <= 24_000_000,
              var glyphs = try boxes(page, crop: crop, width: width, height: height) else { return false }

        let rows = bandPixels / width
        for bottom in stride(from: 0, to: height, by: rows) {
            let top = min(bottom + rows, height)
            let same = try autoreleasepool {
                try Task.checkCancellation()
                let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                func buffer() -> CGContext? {
                    CGContext(data: nil, width: width, height: top - bottom, bitsPerComponent: 8,
                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format)
                }
                guard let a = buffer(), let b = buffer(), let x = a.data, let y = b.data else { return false }
                defer { withExtendedLifetime((a, b)) {} }
                func draw(_ ref: CGPDFPage, into context: CGContext) throws {
                    try Task.checkCancellation()
                    context.clear(CGRect(x: 0, y: 0, width: width, height: top - bottom))
                    context.saveGState()
                    // Integer translation on one unrotated, crop-relative
                    // pixel grid, including the last partial band.
                    context.translateBy(x: 0, y: -CGFloat(bottom))
                    context.scaleBy(x: scale, y: scale)
                    context.translateBy(x: -crop.minX, y: -crop.minY)
                    context.clip(to: crop)
                    context.drawPDFPage(ref)
                    context.restoreGState()
                    context.flush()
                    try Task.checkCancellation()
                }
                try draw(original, into: a)
                try draw(probe, into: b)
                let size = width * (top - bottom) * 4
                if comparison == .page {
                    guard memcmp(x, y, size) == 0 else { return false }
                } else {
                    let origBuf = UnsafeRawBufferPointer(start: x, count: size)
                    let probeBuf = UnsafeRawBufferPointer(start: y, count: size)
                    for index in glyphs.indices {
                        let glyph = glyphs[index]
                        if glyph.bottom >= top || glyph.top <= bottom { continue }
                        try Task.checkCancellation()
                        let bytes = (glyph.right - glyph.left) * 4
                        var diff = glyph.clipDiff
                        for row in max(bottom, glyph.bottom)..<min(top, glyph.top) {
                            let rowOffset = (top - 1 - row) * width
                            let start = (rowOffset + glyph.left) * 4
                            if memcmp(x.advanced(by: start), y.advanced(by: start), bytes) == 0 { continue }
                            for col in glyph.left..<glyph.right {
                                let p = (rowOffset + col) * 4
                                let alpha = Int(origBuf[p + 3]) - Int(probeBuf[p + 3])
                                for channel in p..<(p + 3) {
                                    let delta = Int(origBuf[channel]) - Int(probeBuf[channel]) - alpha
                                    if abs(delta) >= 24 {
                                        diff.add(x: col, y: row)
                                        break
                                    }
                                }
                            }
                        }
                        if diff.count > 0 && !((glyph.character.isLetter || glyph.character.isNumber)
                                               && diff.isThinFringe(maxThickness: 2)) {
                            return false
                        }
                        glyphs[index].clipDiff = diff
                    }
                }
                guard glyphs.contains(where: { $0.bottom < top && $0.top > bottom }) else { return true }
                try draw(withoutText, into: b)
                return try measure(&glyphs, width: width, bottom: bottom, top: top,
                                   original: UnsafeRawBufferPointer(start: x, count: size),
                                   paper: UnsafeRawBufferPointer(start: y, count: size))
            }
            if !same { return false }
        }
        try Task.checkCancellation()
        return true
    }

    private static func boxes(_ page: PDFPage, crop: CGRect, width: Int, height: Int) throws -> [Glyph]? {
        let count = page.numberOfCharacters
        guard (1...32_000).contains(count), let text = page.string, text.utf16.count == count else { return nil }
        let indexing = WordGlyphBox.indexing(text, rotated: page.rotation % 180 != 0) {
            page.characterBounds(at: $0)
        }
        guard indexing != .ambiguous else { return nil }
        var glyphs = [Glyph]()
        var offset = 0, budget = min(3 * width * height, 36_000_000)
        for character in text {
            try Task.checkCancellation()
            if character.isNewline, indexing == .compact { continue }
            let length = character.utf16.count
            defer { offset += length }
            if character.isWhitespace { continue }
            guard length <= 64 else { return nil }
            var rect = CGRect.null
            for i in offset..<(offset + length) {
                let part = page.characterBounds(at: i)
                if part.isEmpty || part.isNull { continue }
                guard !part.isInfinite, part.minX >= crop.minX, part.maxX <= crop.maxX,
                      part.minY >= crop.minY, part.maxY <= crop.maxY else { return nil }
                rect = rect.union(part)
            }
            guard !rect.isEmpty, !rect.isNull else { return nil }
            let glyph = Glyph(left: Int(floor((rect.minX - crop.minX) * scale)),
                              right: Int(ceil((rect.maxX - crop.minX) * scale)),
                              bottom: Int(floor((rect.minY - crop.minY) * scale)),
                              top: Int(ceil((rect.maxY - crop.minY) * scale)),
                              character: character)
            guard glyph.left >= 0, glyph.right <= width, glyph.left < glyph.right,
                  glyph.bottom >= 0, glyph.top <= height, glyph.bottom < glyph.top else { return nil }
            budget -= glyph.area
            guard budget >= 0 else { return nil }
            glyphs.append(glyph)
        }
        return glyphs.isEmpty ? nil : glyphs
    }

    private struct Glyph {
        let left, right, bottom, top: Int
        let character: Character
        var ink = Ink()
        var clipDiff = Ink()
        var area: Int { (right - left) * (top - bottom) }
        var visible: Bool { ink.visible(for: character, width: right - left, height: top - bottom) }
        /// Tolerate at most a 2 px (0.5 pt at 4x scale) visible edge shave on
        /// letters and numbers when the glyph retains at least 2x as much
        /// untouched verified ink. Punctuation (e.g. decimal points) keeps zero tolerance.
        var clipDiffAcceptable: Bool {
            if clipDiff.count == 0 { return true }
            guard character.isLetter || character.isNumber else { return false }
            return clipDiff.isThinFringe(maxThickness: 2) && clipDiff.count * 2 <= ink.count
        }
    }

    // Accumulate unique, unshared pixels across all bands of one glyph.
    struct Ink {
        private var hits = 0
        private var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1

        var count: Int { hits }

        mutating func add(x: Int, y: Int) {
            hits += 1
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
        }

        func isThinFringe(maxThickness: Int) -> Bool {
            hits == 0 || (maxY - minY + 1) <= maxThickness || (maxX - minX + 1) <= maxThickness
        }

        func visible(for character: Character, width: Int, height: Int) -> Bool {
            guard hits >= 4, maxX > minX, maxY > minY else { return false }
            let span = max(maxX - minX, maxY - minY) + 1
            let side = max(width, height)
            let area = width * height
            // Multilingual line boxes can be four times the x-height.
            // Keep the same minimum coverage for letters and numbers.
            if character.isLetter || character.isNumber { return hits * 40 >= area && span * 4 >= side }
            // A dot can have a full-width advance. Only Unicode Po gets
            // this allowance, excluding dashes, math and currency symbols.
            if character.unicodeScalars.count == 1,
               character.unicodeScalars.first?.properties.generalCategory == .otherPunctuation {
                return hits * 400 >= area && span * 20 >= side
            }
            return hits * 125 >= area && span * 16 >= side
        }
    }

    /// Distinguish stacked lines with tall CJK ascenders (< 50% vertical box
    /// overlap) from same-line or duplicate overlays (>= 50% vertical overlap).
    /// Returns true if `first` should uniquely own row `y`, false if `second`
    /// should uniquely own it, or nil if the overlap must remain contested.
    private static func resolveVerticalOwner(first a: Glyph, second b: Glyph, y: Int) -> Bool? {
        let overlap = min(a.top, b.top) - max(a.bottom, b.bottom)
        let minHeight = min(a.top - a.bottom, b.top - b.bottom)
        guard overlap > 0, overlap * 2 < minHeight else { return nil }
        let ha = a.top - a.bottom
        let hb = b.top - b.bottom
        // Compare normalized distance from visual ink center (bottom + 0.40 * height).
        let da = abs((y - a.bottom) * 10 - ha * 4) * hb
        let db = abs((y - b.bottom) * 10 - hb * 4) * ha
        if da == db { return nil }
        return da < db
    }

    private static func measure(_ glyphs: inout [Glyph], width: Int, bottom: Int, top: Int,
                                original: UnsafeRawBufferPointer, paper: UnsafeRawBufferPointer) throws -> Bool {
        // Every pixel may belong to at most one glyph (-1 unclaimed, -2 contested).
        // Same-line overlaps stay strictly contested; slight vertical line-box
        // headroom overlaps between stacked rows are resolved uniquely by row center.
        var owner = [Int32](repeating: -1, count: width * (top - bottom))
        for index in glyphs.indices {
            let glyph = glyphs[index]
            if glyph.bottom >= top || glyph.top <= bottom { continue }
            try Task.checkCancellation()
            let id = Int32(index)
            for y in max(glyph.bottom, bottom)..<min(glyph.top, top) {
                let row = (top - 1 - y) * width
                for i in (row + glyph.left)..<(row + glyph.right) {
                    let current = owner[i]
                    if current == -1 {
                        owner[i] = id
                    } else if current >= 0 {
                        if let keepCurrent = resolveVerticalOwner(first: glyphs[Int(current)],
                                                                  second: glyph, y: y) {
                            if !keepCurrent { owner[i] = id }
                        } else {
                            owner[i] = -2
                        }
                    }
                }
            }
        }
        for index in glyphs.indices {
            var glyph = glyphs[index]
            if glyph.bottom >= top || glyph.top <= bottom { continue }
            try Task.checkCancellation()
            let id = Int32(index)
            for y in max(glyph.bottom, bottom)..<min(glyph.top, top) {
                let row = (top - 1 - y) * width
                for x in glyph.left..<glyph.right where owner[row + x] == id {
                    let pixel = (row + x) * 4
                    // Premultiplied RGBA over white = channel + 255 - alpha.
                    // White on transparency therefore contributes nothing.
                    let alpha = Int(original[pixel + 3]) - Int(paper[pixel + 3])
                    for channel in pixel..<(pixel + 3) {
                        let delta = Int(original[channel]) - Int(paper[channel]) - alpha
                        if abs(delta) >= 32 {
                            glyph.ink.add(x: x, y: y)
                            break
                        }
                    }
                }
            }
            if glyph.top <= top && (!glyph.visible || !glyph.clipDiffAcceptable) { return false }
            glyphs[index] = glyph
        }
        return true
    }
}
