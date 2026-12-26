import SwiftUI

enum LensDataGroup: String, CaseIterable {
    case prescription = "处方", aperture = "口径", shape = "面型"

    func columns(isZemax: Bool) -> [LensDataColumn] {
        switch self {
        case .prescription: return [.radius, .thickness, .glass]
        case .aperture: return isZemax ? [.declared, .clear, .mechanical] : [.clearCodeV, .mechanical]
        case .shape: return [.kind, .conic, .note]
        }
    }

    func weights(isZemax: Bool) -> [CGFloat] {
        switch self {
        case .prescription: return [0.36, 0.29, 0.35]
        case .aperture: return isZemax ? [0.34, 0.33, 0.33] : [0.5, 0.5]
        case .shape: return [0.38, 0.28, 0.34]
        }
    }
}

enum LensDataColumn: Hashable {
    case declared, clear, clearCodeV, mechanical, radius, thickness, glass, kind, conic, note

    var title: String {
        switch self {
        case .declared: return "原始半口径"
        case .clear: return "圆孔半径"
        case .clearCodeV: return "通光半径"
        case .mechanical: return "机械半径"
        case .radius: return "曲率半径"
        case .thickness: return "厚度"
        case .glass: return "材料"
        case .kind: return "面型"
        case .conic: return "圆锥系数"
        case .note: return "备注"
        }
    }

    func source(isZemax: Bool) -> String? {
        switch self {
        case .declared: return "DIAM"
        case .clear: return "CLAP / FLAP"
        case .clearCodeV: return "CIR / CIG"
        case .mechanical: return isZemax ? "MEMA" : "EDG"
        default: return nil
        }
    }

    func spokenTitle(isZemax: Bool) -> String {
        source(isZemax: isZemax).map { "\(title)（\($0)）" } ?? title
    }

    var alignment: Alignment {
        switch self {
        case .glass, .kind, .note: return .leading
        default: return .trailing
        }
    }

    private func string(_ face: OpticsDocument.Surface, numeric: (Double?) -> String) -> String {
        switch self {
        case .declared: return numeric(face.semiDiameter)
        case .clear, .clearCodeV:
            if face.hasUnsupportedAperture { return "未确定" }
            return numeric(self == .clear ? face.circularSemiDiameter : face.semiDiameter)
        case .mechanical: return numeric(face.mechanicalSemiDiameter)
        case .radius: return numeric(face.radius)
        case .thickness: return numeric(face.thickness)
        case .glass: return face.glass.isEmpty ? "—" : face.glass
        case .kind: return face.kind.isEmpty ? "—" : face.kind
        case .conic: return numeric(face.conic)
        case .note: return face.label.isEmpty ? "—" : face.label
        }
    }

    func precise(_ face: OpticsDocument.Surface) -> String { string(face, numeric: LensDataNumber.precise) }

    func compact(_ face: OpticsDocument.Surface, digits: Int) -> String {
        string(face) { LensDataNumber.compact($0, digits: digits) }
    }
}

struct LensDataDetails: View {
    let document: OpticsDocument
    let filename: String
    let surface: OpticsDocument.Surface?
    @Environment(\.dismiss) private var dismiss

    private var unit: String { document.unit.isEmpty ? "单位未指定" : document.unit }

    var body: some View {
        NavigationStack {
            List {
                if let surface {
                    ForEach(LensDataGroup.allCases, id: \.self) { group in
                        Section {
                            ForEach(group.columns(isZemax: document.isZemax), id: \.self) { column in
                                field(column.spokenTitle(isZemax: document.isZemax), column.precise(surface))
                            }
                        } header: {
                            Text(group == .shape ? group.rawValue : group.rawValue + " · " + unit)
                        } footer: {
                            if group == .aperture {
                                Text("各项均为半径。— 表示文件未声明，不能确定的孔径会单独标出。")
                            }
                        }
                    }
                    if !surface.evenAsphereCoefficients.isEmpty {
                        Section("偶次非球面系数") {
                            ForEach(surface.evenAsphereCoefficients.indices, id: \.self) { i in
                                field("r^\(2 * (i + 1))", LensDataNumber.precise(surface.evenAsphereCoefficients[i]))
                            }
                        }
                    }
                } else {
                    Section("文件") {
                        field("文件名", filename)
                        if !document.title.isEmpty && document.title != filename { field("镜头名", document.title) }
                        field("格式", document.isZemax ? "Zemax" : "CODE V")
                        field("单位", unit)
                        field("面数", String(document.surfaces.count))
                        if let stop = document.surfaces.first(where: \.stop) { field("光阑", "S\(stop.number)") }
                        if let wave = document.primaryWavelength { field("主波长", LensDataNumber.compact(wave, digits: 9) + " nm") }
                    }
                    Section("查看数值") {
                        Text("点选截面或表格中的镜面，再点右上角的面详情，可查看并拷贝完整数值。")
                        Text("面表使用紧凑数值。∞ 表示平面半径或无穷远距离，— 表示文件未指定。")
                        if document.isZemax {
                            Text("口径页分别列出 DIAM、CLAP 或 FLAP、MEMA。未指定圆孔时，截面会参考可用的原始半口径。")
                        }
                    }
                    .font(.subheadline)
                }
            }
            .toolboxList()
            .navigationTitle(surface.map { $0.name + " 详情" } ?? "镜头信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("optics-details-done")
                }
            }
        }
        .tint(Color.toolboxTint)
        .presentationDragIndicator(.visible)
    }

    private func field(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(verbatim: value).fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: value).fixedSize(horizontal: false, vertical: true)
            }
        }
        .monospacedDigit()
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
