import PDFKit

/// Extra evidence for mixed Word export when a font's text codes cannot
/// be matched to a cell clip. The caller checks permissions, page content,
/// text indices and the final output raster independently.
enum PDFWordClipInk {
    private static let scale: CGFloat = 4
    // Two 5 MiB RGBA buffers and one byte of ownership per pixel. The
    // second context is reused for the text-free rendering after memcmp.
    private static let bandPixels = 1_280 * 1_024

    /// Keep a recovered line only when every character in its box paints ink
    /// that disappears after the text operators are suppressed. A rule or
    /// nearby letter cannot stand in for a clipped or invisible glyph.
    static func keepingVisible(_ lines: [WordLine], on page: PDFPage, unclipped: CGPDFPage,
                               withoutText: CGPDFPage) throws -> [WordLine] {
        try Task.checkCancellation()
        guard let original = page.pageRef else { return [] }
        let media = original.getBoxRect(.mediaBox)
        let crop = original.getBoxRect(.cropBox).intersection(media)
        guard !crop.isEmpty, crop.width <= 2_048, crop.height <= 2_048 else { return [] }
        for other in [unclipped, withoutText] {
            guard other.rotationAngle == original.rotationAngle,
                  other.getBoxRect(.mediaBox) == media,
                  other.getBoxRect(.cropBox) == original.getBoxRect(.cropBox) else { return [] }
        }
        let width = Int(ceil(crop.width * scale)), height = Int(ceil(crop.height * scale))
        guard width > 0, height > 0, width * height <= 24_000_000,
              let glyphs = try markedGlyphs(page, crop: crop, width: width, height: height) else { return [] }
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let painted = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let opened = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let paper = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let paintedData = painted.data, let openedData = opened.data, let paperData = paper.data else { return [] }
        defer { withExtendedLifetime((painted, opened, paper)) {} }
        func draw(_ ref: CGPDFPage, into context: CGContext) {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -crop.minX, y: -crop.minY)
            context.clip(to: crop)
            context.drawPDFPage(ref)
            context.restoreGState()
        }
        draw(original, into: painted)
        draw(unclipped, into: opened)
        draw(withoutText, into: paper)
        let count = width * height * 4
        let ink = UnsafeRawBufferPointer(start: paintedData, count: count)
        let open = UnsafeRawBufferPointer(start: openedData, count: count)
        let blank = UnsafeRawBufferPointer(start: paperData, count: count)
        var kept = [WordLine]()
        for line in lines {
            try Task.checkCancellation()
            let members = glyphs.filter { line.rect.insetBy(dx: -1, dy: -1).intersects($0.box) }
            guard !members.isEmpty, members.allSatisfy({ glyph in
                unchanged(glyph, width: width, height: height, original: ink, open: open)
                    && inkVisible(glyph, width: width, height: height, original: ink, paper: blank)
            }) else { continue }
            kept.append(line)
        }
        // A hidden or clipped glyph means the page still needs the strict
        // proof. Keep the rendered page rather than publishing the heading
        // beside text whose ink could not be authenticated.
        return kept.count == lines.count ? kept : []
    }

    private static func unchanged(_ glyph: Mark, width: Int, height: Int,
                                  original: UnsafeRawBufferPointer, open: UnsafeRawBufferPointer) -> Bool {
        for y in glyph.bottom..<glyph.top {
            let row = (height - 1 - y) * width
            for x in glyph.left..<glyph.right {
                let pixel = (row + x) * 4
                for channel in 0..<4 where original[pixel + channel] != open[pixel + channel] {
                    return false
                }
            }
        }
        return true
    }

    private struct Mark {
        let box: CGRect
        let left, right, bottom, top: Int
        let character: Character
    }

    private static func markedGlyphs(_ page: PDFPage, crop: CGRect, width: Int, height: Int) throws -> [Mark]? {
        let count = page.numberOfCharacters
        guard (1...32_000).contains(count), let text = page.string, text.utf16.count == count else { return nil }
        let indexing = WordGlyphBox.indexing(text, rotated: page.rotation % 180 != 0) {
            page.characterBounds(at: $0)
        }
        guard indexing != .ambiguous else { return nil }
        var marks = [Mark]()
        var offset = 0
        for character in text {
            if offset % 128 == 0 { try Task.checkCancellation() }
            if character.isNewline, indexing == .compact { continue }
            let length = character.utf16.count
            defer { offset += length }
            if character.isWhitespace { continue }
            var rect = CGRect.null
            for i in offset..<(offset + length) {
                let part = page.characterBounds(at: i)
                if !part.isEmpty { rect = rect.union(part.standardized) }
            }
            guard !rect.isEmpty else { continue }
            let clipped = rect.intersection(crop)
            guard !clipped.isEmpty else { continue }
            let mark = Mark(box: rect,
                            left: max(0, Int(floor((clipped.minX - crop.minX) * scale))),
                            right: min(width, Int(ceil((clipped.maxX - crop.minX) * scale))),
                            bottom: max(0, Int(floor((clipped.minY - crop.minY) * scale))),
                            top: min(height, Int(ceil((clipped.maxY - crop.minY) * scale))),
                            character: character)
            guard mark.left < mark.right, mark.bottom < mark.top else { continue }
            marks.append(mark)
        }
        return marks
    }

    private static func inkVisible(_ glyph: Mark, width: Int, height: Int,
                                   original: UnsafeRawBufferPointer, paper: UnsafeRawBufferPointer) -> Bool {
        var ink = Ink()
        for y in glyph.bottom..<glyph.top {
            let row = (height - 1 - y) * width
            for x in glyph.left..<glyph.right {
                let pixel = (row + x) * 4
                let alpha = Int(original[pixel + 3]) - Int(paper[pixel + 3])
                for channel in pixel..<(pixel + 3) {
                    let delta = Int(original[channel]) - Int(paper[channel]) - alpha
                    if abs(delta) >= 32 {
                        ink.add(x: x, y: y)
                        break
                    }
                }
            }
        }
        return ink.visible(for: glyph.character, width: glyph.right - glyph.left, height: glyph.top - glyph.bottom)
    }

    static func verify(_ page: PDFPage, against probe: CGPDFPage, withoutText: CGPDFPage) throws -> Bool {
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
                guard memcmp(x, y, size) == 0 else { return false }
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
        var area: Int { (right - left) * (top - bottom) }
        var visible: Bool { ink.visible(for: character, width: right - left, height: top - bottom) }
    }

    // Accumulate unique, unshared pixels across all bands of one glyph.
    struct Ink {
        private var hits = 0
        private var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1

        mutating func add(x: Int, y: Int) {
            hits += 1
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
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

    private static func measure(_ glyphs: inout [Glyph], width: Int, bottom: Int, top: Int,
                                original: UnsafeRawBufferPointer, paper: UnsafeRawBufferPointer) throws -> Bool {
        // Two overlapping boxes may not both claim the same ink, including
        // at a fractional boundary shared by a digit and its decimal point.
        var owners = [UInt8](repeating: 0, count: width * (top - bottom))
        for glyph in glyphs where glyph.bottom < top && glyph.top > bottom {
            try Task.checkCancellation()
            for y in max(glyph.bottom, bottom)..<min(glyph.top, top) {
                let row = (top - 1 - y) * width
                for i in (row + glyph.left)..<(row + glyph.right) {
                    owners[i] = owners[i] == 0 ? 1 : 2
                }
            }
        }
        for index in glyphs.indices {
            var glyph = glyphs[index]
            if glyph.bottom >= top || glyph.top <= bottom { continue }
            try Task.checkCancellation()
            for y in max(glyph.bottom, bottom)..<min(glyph.top, top) {
                let row = (top - 1 - y) * width
                for x in glyph.left..<glyph.right where owners[row + x] == 1 {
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
            if glyph.top <= top && !glyph.visible { return false }
            glyphs[index] = glyph
        }
        return true
    }
}
