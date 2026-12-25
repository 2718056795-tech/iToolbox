import Foundation

/// A read-only view of the literal, sequential prescription. No macro interpreter,
/// external catalogs, includes, solves, or configuration changes are evaluated.
struct OpticsDocument: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct Surface: Sendable {
        let number: Int
        var kind = ""
        var label = ""
        var radius: Double?
        var thickness: Double?
        var glass = ""
        var semiDiameter: Double?
        var conic: Double?
        var stop = false
        var isObject = false
        var isImage = false
        var hasUnsupportedAperture = false
        var changesCoordinates = false
        var hasUnsupportedShape = false

        var name: String { "S\(number)" + (stop ? " · 光阑" : "") }
    }

    let isZemax: Bool
    private(set) var title = ""
    private(set) var unit = ""
    private(set) var surfaces = [Surface]()
    private(set) var wavelengths = [Int: Double]()
    private(set) var primaryIndex: Int?
    private(set) var pupilDiameter: Double?
    private(set) var warnings = [String]()
    var primaryWavelength: Double? { primaryIndex.flatMap { wavelengths[$0] } }
    var maxAperture: Double { surfaces.compactMap(\.semiDiameter).max() ?? 0 }

    static func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value.isInfinite { return value < 0 ? "−∞" : "∞" }
        return String(format: "%.10g", value)
    }

    static func read(_ data: Data, extension ext: String) throws -> Self {
        guard ["zmx", "seq"].contains(ext.lowercased()) else {
            throw Failure("请选择 Zemax 文本 ZMX 或 CODE V 镜头 SEQ 文件。")
        }
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else {
            throw Failure("文件为空或超过 8 MiB，请另存为较小的镜头文本。")
        }
        try Task.checkCancellation()
        let text = try decode(data)
        var reader = Reader(document: Self(isZemax: ext.lowercased() == "zmx"))
        return try reader.parse(text)
    }

    private static func decode(_ data: Data) throws -> String {
        let bytes = Array(data.prefix(4))
        let encoding: String.Encoding
        let skip: Int
        if bytes.starts(with: [0xff, 0xfe]) { encoding = .utf16LittleEndian; skip = 2 }
        else if bytes.starts(with: [0xfe, 0xff]) { encoding = .utf16BigEndian; skip = 2 }
        else if bytes.count == 4, bytes[1] == 0, bytes[3] == 0 { encoding = .utf16LittleEndian; skip = 0 }
        else if bytes.count == 4, bytes[0] == 0, bytes[2] == 0 { encoding = .utf16BigEndian; skip = 0 }
        else { encoding = .utf8; skip = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0 }
        guard encoding == .utf8 || data.count.isMultiple(of: 2),
              let text = String(data: data.dropFirst(skip), encoding: encoding),
              !text.utf8.contains(where: { $0 < 32 && $0 != 9 && $0 != 10 && $0 != 13 }) else {
            throw Failure("无法读取二进制或此文本编码。请导出 UTF-8 或 UTF-16 的顺序镜头文件。")
        }
        return text
    }

    private struct Reader {
        var document: OpticsDocument
        var indices = [Int: Int]()
        var radiusMode: Bool?
        var warningSet = Set<String>()
        var fallbackApertures = [Int: Double]()
        var current: Int? { document.surfaces.indices.last }

        mutating func warn(_ message: String) {
            if warningSet.insert(message).inserted { document.warnings.append(message) }
        }

        mutating func parse(_ text: String) throws -> OpticsDocument {
            var rest = text[...]
            var joined = ""
            var lines = 0
            while !rest.isEmpty {
                try Task.checkCancellation()
                let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
                let line = rest[..<end]
                rest = rest[end...].dropFirst()
                lines += 1
                guard lines <= 250_000, line.utf8.count <= 32_768 else {
                    throw Failure("行数或单行长度过大，请拆分文件后再试。")
                }
                if document.isZemax {
                    let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
                    if !words.isEmpty { try zemax(words) }
                } else {
                    var part = line.trimmingCharacters(in: .whitespaces)
                    let continued = part.last == "&"
                    if continued { part.removeLast() }
                    joined += part + " "
                    guard joined.utf8.count <= 65_536 else { throw Failure("SEQ 命令过长，请检查续行符。") }
                    if continued { continue }
                    try commands(joined)
                    joined = ""
                }
            }
            if document.isZemax {
                if let object = indices[0] { document.surfaces[object].isObject = true }
                if let image = current, !document.surfaces[image].isObject {
                    document.surfaces[image].isImage = true
                }
            }
            for (index, aperture) in fallbackApertures where (document.surfaces[index].semiDiameter ?? 0) == 0 {
                document.surfaces[index].semiDiameter = aperture
            }
            if !joined.isEmpty { warn("末尾有未完成的续行。") }
            guard !document.surfaces.isEmpty,
                  document.surfaces.contains(where: { $0.radius != nil || $0.thickness != nil }) else {
                throw Failure(document.isZemax ? "未找到可读取的顺序面数据。请从 OpticStudio 导出顺序模式 ZMX。" :
                              "未找到可读取的镜头面表。请导出含 SO、S、SI 面数据的 CODE V 文本 SEQ。")
            }
            if document.unit.isEmpty { warn("文件未声明长度单位。") }
            if document.surfaces.contains(where: { $0.radius == nil || (!$0.isImage && $0.thickness == nil) }) {
                warn("有面缺少可读取的曲率或厚度，请核对原文。")
            }
            return document
        }

        mutating func addFace(_ n: Int) throws -> Int {
            guard n >= 0, n < 1_000_000, indices[n] == nil else {
                throw Failure("面号无效或重复。请每次只打开一份顺序镜头设计。")
            }
            let index = document.surfaces.count
            guard index < 4096 else { throw Failure("最多支持 4096 个面。") }
            indices[n] = index
            document.surfaces.append(Surface(number: n))
            return index
        }

        func value(_ token: String, allowInfinity: Bool = false) -> Double? {
            let normalized = token.uppercased().replacingOccurrences(of: "D", with: "E")
            if allowInfinity, ["INFINITY", "INF", "+INF", "+INFINITY"].contains(normalized) { return .infinity }
            if allowInfinity, ["-INF", "-INFINITY"].contains(normalized) { return -.infinity }
            guard let v = Double(normalized), v.isFinite else { return nil }
            return v
        }

        func radius(_ token: String, direct: Bool) -> Double? {
            guard let v = value(token, allowInfinity: direct) else { return nil }
            if v == 0 { return .infinity }
            if direct { return v }
            let result = 1 / v
            return result.isFinite ? result : nil
        }

        mutating func zemax(_ words: [String]) throws {
            let key = words[0].uppercased()
            let first = words.count > 1 ? words[1] : ""
            switch key {
            case "MODE":
                if first.uppercased() != "SEQ" { throw Failure("只支持顺序模式 ZMX，无法读取非顺序物体。") }
            case "NAME": document.title = words.dropFirst().joined(separator: " ")
            case "UNIT": document.unit = first.lowercased()
            case "ENPD": document.pupilDiameter = value(first)
            case "PWAV": document.primaryIndex = Int(first)
            case "WAVM":
                if words.count >= 3, let n = Int(first), (1...1024).contains(n), let microns = value(words[2]),
                   microns > 0, (microns * 1000).isFinite { document.wavelengths[n] = microns * 1000 }
            case "MNUM":
                if let num = Int(first), num > 1 { warn("多重结构仅显示基础面表。") }
            case "SURF":
                guard let n = Int(first) else { throw Failure("ZMX 中的 SURF 面号无效。") }
                _ = try addFace(n)
            default:
                guard let i = current else { return }
                switch key {
                case "TYPE":
                    document.surfaces[i].kind = first
                    if first.uppercased() == "COORDBRK" { document.surfaces[i].changesCoordinates = true }
                case "STOP": document.surfaces[i].stop = true
                case "COMM": document.surfaces[i].label = words.dropFirst().joined(separator: " ")
                case "CURV": document.surfaces[i].radius = radius(first, direct: false)
                case "DISZ": document.surfaces[i].thickness = value(first, allowInfinity: true)
                case "GLAS": document.surfaces[i].glass = first
                case "DIAM": document.surfaces[i].semiDiameter = value(first).flatMap { $0 >= 0 ? $0 : nil }
                case "MEMA":
                    if let aperture = value(first), aperture > 0 { fallbackApertures[i] = aperture }
                case "CLAP":
                    if words.count >= 3, value(first) == 0, let aperture = value(words[2]), aperture > 0 {
                        let nominal = document.surfaces[i].semiDiameter
                        document.surfaces[i].semiDiameter = min(nominal.flatMap { $0 > 0 ? $0 : nil } ?? aperture, aperture)
                    } else {
                        document.surfaces[i].hasUnsupportedAperture = true
                    }
                case "OBSC", "FLAP", "SQAP", "SQOB", "ELAP", "ELOB", "UDAP", "UDOB":
                    document.surfaces[i].hasUnsupportedAperture = true
                case "OBDC":
                    if words.dropFirst().contains(where: { value($0) != 0 }) {
                        document.surfaces[i].hasUnsupportedAperture = true
                    }
                case "SCBD", "SCBDX", "SCBDY", "SCBDZ", "SCBDR":
                    if words.dropFirst().contains(where: { value($0) != 0 }) {
                        document.surfaces[i].changesCoordinates = true
                    }
                case "CONI":
                    document.surfaces[i].conic = value(first)
                    if document.surfaces[i].conic == nil { document.surfaces[i].hasUnsupportedShape = true }
                default: break
                }
            }
        }

        /// Keep quoted labels intact even when they include a semicolon or '!'.
        mutating func commands(_ line: String) throws {
            var quote: Character?
            var words = [String]()
            var word = ""
            for char in line {
                if let mark = quote {
                    if char == mark { quote = nil } else { word.append(char) }
                } else if char == "'" || char == "\"" { quote = char }
                else if char == "!" { break }
                else if char == ";" || char.isWhitespace {
                    if !word.isEmpty { words.append(word); word = "" }
                    if char == ";" && !words.isEmpty { try codeV(words); words.removeAll() }
                } else { word.append(char) }
            }
            if quote != nil { warn("有未闭合的引号，已略过有关命令。"); return }
            if !word.isEmpty { words.append(word) }
            if !words.isEmpty { try codeV(words) }
        }

        mutating func codeV(_ words: [String]) throws {
            let key = words[0].uppercased()
            let first = words.count > 1 ? words[1] : ""
            let qualifier = first.uppercased()
            switch key {
            case "TIT", "TITLE": document.title = words.dropFirst().joined(separator: " ")
            case "RDM":
                switch qualifier {
                case "Y", "YES", "", "ON", "1": radiusMode = true
                case "N", "NO", "OFF", "0": radiusMode = false
                default: throw Failure("无法确定 SEQ 的 RDM 曲率模式。")
                }
            case "DIM":
                switch qualifier {
                case "M", "MM": document.unit = "mm"
                case "I", "IN": document.unit = "in"
                case "C", "CM": document.unit = "cm"
                default: document.unit = first
                }
            case "EPD": document.pupilDiameter = value(first)
            case "REF": document.primaryIndex = Int(first)
            case "WL":
                for (i, word) in words.dropFirst().prefix(1024).enumerated() { document.wavelengths[i + 1] = value(word) }
            case "ZOO", "ZOM", "ZMX": warn("变焦结构仅显示基础面表。")
            case "IF", "FOR", "WHI", "IN", "INCLUDE":
                warn("包含宏或外部引用，仅显示文件中的静态面数据。")
            case _ where ["S", "SO", "SI"].contains(key) || (key.hasPrefix("S") && Int(key.dropFirst()) != nil):
                guard words.count >= 3 else { throw Failure("SEQ 面记录不完整，缺少半径或厚度。") }
                if radiusMode == nil { warn("未声明 RDM，首列按曲率换算为半径。") }
                let number = Int(key.dropFirst()) ?? (key == "SO" ? 0 : (document.surfaces.last?.number ?? 0) + 1)
                let i = try addFace(number)
                document.surfaces[i].radius = radius(first, direct: radiusMode == true)
                document.surfaces[i].thickness = value(words[2], allowInfinity: true)
                if words.count > 3 { document.surfaces[i].glass = words[3] }
                if key == "SO" {
                    document.surfaces[i].kind = "物面"
                    document.surfaces[i].isObject = true
                }
                if key == "SI" {
                    document.surfaces[i].kind = "像面"
                    document.surfaces[i].isImage = true
                }
            case "STO", "STOP", "THI", "GLA", "CIR", "RDY", "CUY", "SLB", "SPH", "CON", "ASP", "K", "REX", "REY", "ELX", "ELY", "XDE", "YDE", "ZDE", "ADE", "BDE", "CDE",
                 "DAR", "BEN", "REV", "ADY", "ADX", "CYL", "DIF":
                var index = current
                var args = words.dropFirst()
                if key != "SLB" && ["SO", "SI", "SS"].contains(qualifier) {
                    switch qualifier {
                    case "SO": index = document.surfaces.lastIndex(where: \.isObject)
                    case "SI": index = document.surfaces.lastIndex(where: { $0.isImage })
                    default: index = document.surfaces.lastIndex(where: \.stop)
                    }
                    args = args.dropFirst()
                } else if qualifier.hasPrefix("S"), let n = Int(qualifier.dropFirst()), key != "SLB" {
                    index = indices[n]
                    args = args.dropFirst()
                } else if qualifier.hasPrefix("S"), qualifier.contains(".."), key != "SLB" {
                    warn("未展开指定多个面的命令，请核对原文。")
                    return
                }
                guard let i = index else { warn("有命令未匹配到对应面。"); return }
                if args.first?.uppercased().hasPrefix("Z") == true, key != "GLA", key != "SLB" {
                    warn("仅显示基础面表，未展开各变焦位置。")
                    return
                }
                let token = args.first ?? ""
                switch key {
                case "STO", "STOP": document.surfaces[i].stop = true
                case "THI": if let depth = value(token, allowInfinity: true) { document.surfaces[i].thickness = depth }
                case "GLA": if !token.isEmpty { document.surfaces[i].glass = token }
                case "RDY", "CUY": document.surfaces[i].radius = radius(token, direct: key == "RDY")
                case "SLB": document.surfaces[i].label = args.joined(separator: " ")
                case "SPH", "CON", "ASP": document.surfaces[i].kind = key
                case "K":
                    document.surfaces[i].conic = value(token)
                    if document.surfaces[i].conic == nil { document.surfaces[i].hasUnsupportedShape = true }
                case "REX", "REY", "ELX", "ELY", "ADY", "ADX":
                    document.surfaces[i].hasUnsupportedAperture = true
                case "XDE", "YDE", "ZDE", "ADE", "BDE", "CDE":
                    if value(token) != 0 { document.surfaces[i].changesCoordinates = true }
                case "DAR", "BEN", "REV": document.surfaces[i].changesCoordinates = true
                case "CYL", "DIF": document.surfaces[i].hasUnsupportedShape = true
                case "CIR":
                    switch token.uppercased() {
                    case "CLR":
                        if let argument = args.dropFirst().first, let aperture = value(argument), aperture > 0 {
                            document.surfaces[i].semiDiameter = aperture
                        }
                    case "EDG":
                        if let argument = args.dropFirst().first, let aperture = value(argument), aperture > 0 {
                            fallbackApertures[i] = aperture
                        }
                    case "OBS", "HOL":
                        document.surfaces[i].hasUnsupportedAperture = true
                    default:
                        if let aperture = value(token), aperture > 0 { document.surfaces[i].semiDiameter = aperture }
                    }
                default: break
                }
            default: break
            }
        }
    }
}
