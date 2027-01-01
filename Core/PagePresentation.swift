import Foundation

/// One rendered page per slide. No source PDF, document properties, OCR,
/// hidden text, annotations, macros, or external relationships are attached.
enum PagePresentation {
    enum Aspect: String, Codable, CaseIterable, Sendable {
        case firstPage, wide, standard
    }

    struct Frame: Equatable {
        let width: Int
        let height: Int
        let x: Int
        let y: Int

        init(width: Int, height: Int, x: Int = 0, y: Int = 0) {
            self.width = width
            self.height = height
            self.x = x
            self.y = y
        }

        /// OOXML slide sizes use EMUs. The permitted range on each axis is
        /// 1 to 56 inches. Extremely narrow pages receive margins, never a crop.
        static func canvas(_ aspect: Aspect, width: Int, height: Int) throws -> Frame {
            try validate(width, height)
            switch aspect {
            case .wide: return Frame(width: 12_192_000, height: 6_858_000)
            case .standard: return Frame(width: 9_144_000, height: 6_858_000)
            case .firstPage:
                let side = max(width, height)
                func emu(_ length: Int) -> Int { max(914_400, (12_192_000 * length + side / 2) / side) }
                return Frame(width: emu(width), height: emu(height))
            }
        }

        private static func validate(_ w: Int, _ h: Int) throws {
            guard (1...16_384).contains(w), (1...16_384).contains(h) else { throw Issue.invalidPage }
        }

        func fit(width w: Int, height h: Int) throws -> Frame {
            try Self.validate(w, h)
            guard (914_400...51_206_400).contains(width), (914_400...51_206_400).contains(height) else {
                throw Issue.invalidPage
            }
            let wide = w * height >= h * width
            let cx = wide ? width : (height * w + h / 2) / h
            let cy = wide ? (width * h + w / 2) / w : height
            return Frame(width: cx, height: cy, x: (width - cx) / 2, y: (height - cy) / 2)
        }
    }

    /// ImageIO provides the pixel dimensions of the same raster it encoded.
    struct Page {
        let jpeg: Data
        let width: Int
        let height: Int
    }
    enum Issue: Error { case invalidPage, invalidCount, existingFile }

    static func write(to url: URL, count: Int, aspect: Aspect = .firstPage,
                      check: () throws -> Void = {}, render: (Int) throws -> Page) throws {
        try Task.checkCancellation()
        try check()
        guard (1...500).contains(count) else { throw Issue.invalidCount }
        guard url.isFileURL, url.pathExtension.lowercased() == "pptx", !FileManager.default.fileExists(atPath: url.path)
        else { throw Issue.existingFile }
        let pending = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        // Apply protection before the first page or row is staged, including
        // incomplete and cancelled exports. A rename keeps the file attributes.
        #if os(iOS)
        try Data().write(to: pending, options: [.withoutOverwriting, .completeFileProtection])
        #else
        try Data().write(to: pending, options: .withoutOverwriting)
        #endif
        defer { try? FileManager.default.removeItem(at: pending) }
        let file = try FileHandle(forWritingTo: pending)
        do {
            var zip = OfficeArchive(file: file)
            var canvas: Frame?
            for index in 0..<count {
                try Task.checkCancellation()
                try check()
                let image = try render(index)
                guard image.jpeg.starts(with: [0xff, 0xd8, 0xff]),
                      image.jpeg.suffix(2).elementsEqual([0xff, 0xd9]) else { throw Issue.invalidPage }
                if canvas == nil {
                    canvas = try Frame.canvas(aspect, width: image.width, height: image.height)
                }
                guard let canvas else { throw Issue.invalidPage }
                let rect = try canvas.fit(width: image.width, height: image.height)
                let number = index + 1
                try check()
                try zip.add("ppt/media/image\(number).jpg", image.jpeg)
                try zip.add("ppt/slides/slide\(number).xml", slide(number, rect))
                try zip.add("ppt/slides/_rels/slide\(number).xml.rels", relationships([
                    ("slideLayout", "../slideLayouts/slideLayout1.xml"), ("image", "../media/image\(number).jpg")
                ]))
            }
            guard let canvas else { throw Issue.invalidCount }
            try check()
            try package(&zip, count: count, canvas: canvas)
            try zip.finish()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        try check()
        try Task.checkCancellation()
        // A concurrent export may have claimed the name. moveItem refuses to overwrite it.
        try FileManager.default.moveItem(at: pending, to: url)
    }

    private static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let pml = "http://schemas.openxmlformats.org/presentationml/2006/main"
    private static let dml = "http://schemas.openxmlformats.org/drawingml/2006/main"
    private static let content = "application/vnd.openxmlformats-officedocument.presentationml"
    private static let namespaces = "xmlns:p=\"\(pml)\" xmlns:a=\"\(dml)\" xmlns:r=\"\(rel)\""
    private static let group = """
        <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
        <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
        """

    private static func relationships(_ refs: [(String, String)]) -> String {
        let list = refs.enumerated().map { i, entry in
            "<Relationship Id=\"rId\(i + 1)\" Type=\"\(rel)/\(entry.0)\" Target=\"\(entry.1)\"/>"
        }.joined()
        return "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(list)</Relationships>"
    }

    private static func slide(_ n: Int, _ r: Frame) -> String {
        """
        <p:sld \(namespaces)>
        <p:cSld><p:spTree>\(group)
        <p:pic><p:nvPicPr><p:cNvPr id="2" name="Page \(n)"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>
        <p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
        <p:spPr><a:xfrm><a:off x="\(r.x)" y="\(r.y)"/><a:ext cx="\(r.width)" cy="\(r.height)"/></a:xfrm>
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld>
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
        """
    }

    private static func package(_ zip: inout OfficeArchive, count: Int, canvas: Frame) throws {
        let slides = 1...count
        let parts = slides.map { "<Override PartName=\"/ppt/slides/slide\($0).xml\" ContentType=\"\(content).slide+xml\"/>" }.joined()
        try zip.add("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/>
        <Override PartName="/ppt/presentation.xml" ContentType="\(content).presentation.main+xml"/>
        <Override PartName="/ppt/presProps.xml" ContentType="\(content).presProps+xml"/>
        <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="\(content).slideMaster+xml"/>
        <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="\(content).slideLayout+xml"/>
        <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>
        \(parts)</Types>
        """)
        try zip.add("_rels/.rels", relationships([("officeDocument","ppt/presentation.xml")]))
        let links = [("slideMaster","slideMasters/slideMaster1.xml"), ("presProps","presProps.xml")]
            + slides.map { ("slide", "slides/slide\($0).xml") }
        try zip.add("ppt/_rels/presentation.xml.rels", relationships(links))
        let ids = slides.map { "<p:sldId id=\"\($0 + 255)\" r:id=\"rId\($0 + 2)\"/>" }.joined()
        try zip.add("ppt/presentation.xml", """
        <p:presentation \(namespaces) autoCompressPictures="0">
        <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
        <p:sldIdLst>\(ids)</p:sldIdLst>
        <p:sldSz cx="\(canvas.width)" cy="\(canvas.height)" type="custom"/>
        <p:notesSz cx="6858000" cy="9144000"/></p:presentation>
        """)
        try zip.add("ppt/presProps.xml", "<p:presentationPr \(namespaces)/>")
        try zip.add("ppt/slideMasters/slideMaster1.xml", """
        <p:sldMaster \(namespaces)><p:cSld>
        <p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
        <p:spTree>\(group)</p:spTree></p:cSld>
        <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3"
            accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
        <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
        </p:sldMaster>
        """)
        try zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", relationships([
            ("slideLayout","../slideLayouts/slideLayout1.xml"), ("theme","../theme/theme1.xml")
        ]))
        try zip.add("ppt/slideLayouts/slideLayout1.xml", """
        <p:sldLayout \(namespaces) type="blank" preserve="1">
        <p:cSld name="Blank"><p:spTree>\(group)</p:spTree></p:cSld>
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """)
        try zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", relationships([("slideMaster","../slideMasters/slideMaster1.xml")]))
        try zip.add("ppt/theme/theme1.xml", theme)
    }

    private static let theme: String = {
        let colors = [("dk1","000000"), ("lt1","FFFFFF"), ("dk2","27313B"), ("lt2","F3F5F7"),
                      ("accent1","2166A0"), ("accent2","318265"), ("accent3","B86232"), ("accent4","855292"),
                      ("accent5","376C7C"), ("accent6","A94450"), ("hlink","154FBF"), ("folHlink","674394")]
        let scheme = colors.map { "<a:\($0.0)><a:srgbClr val=\"\($0.1)\"/></a:\($0.0)>" }.joined()
        let fonts = "<a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>"
        let solid = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let fills = String(repeating: solid, count: 3)
        let lines = [6350,12700,19050].map { "<a:ln w=\"\($0)\">\(solid)<a:prstDash val=\"solid\"/></a:ln>" }.joined()
        let effects = String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3)
        return """
        <a:theme xmlns:a="\(dml)" name="Paper"><a:themeElements>
        <a:clrScheme name="Paper">\(scheme)</a:clrScheme>
        <a:fontScheme name="Paper"><a:majorFont>\(fonts)</a:majorFont><a:minorFont>\(fonts)</a:minorFont></a:fontScheme>
        <a:fmtScheme name="Paper"><a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst>
        <a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst></a:fmtScheme>
        </a:themeElements></a:theme>
        """
    }()
}
