import SwiftUI

struct LensDataView: View {
    let document: OpticsDocument
    let filename: String
    @Binding var selected: Int?

    @ScaledMetric(relativeTo: .footnote) private var columnScale: CGFloat = 1
    @Namespace private var viewport

    private enum Column: CaseIterable {
        case radius, thickness, glass, aperture, kind, conic, note

        var title: String {
            switch self {
            case .radius: "曲率半径"
            case .thickness: "厚度"
            case .glass: "材料"
            case .aperture: "半口径"
            case .kind: "面型"
            case .conic: "圆锥系数"
            case .note: "备注"
            }
        }

        var isNumeric: Bool {
            switch self {
            case .radius, .thickness, .aperture, .conic: true
            case .glass, .kind, .note: false
            }
        }

        var width: CGFloat {
            switch self {
            case .radius, .thickness, .aperture, .conic: 92
            case .glass: 100
            case .kind: 144
            case .note: 168
            }
        }

        func value(for face: OpticsDocument.Surface) -> String {
            switch self {
            case .radius: OpticsDocument.number(face.radius)
            case .thickness: OpticsDocument.number(face.thickness)
            case .glass: face.glass.isEmpty ? "—" : face.glass
            case .aperture: OpticsDocument.number(face.semiDiameter)
            case .kind: face.kind.isEmpty ? "—" : face.kind
            case .conic: OpticsDocument.number(face.conic)
            case .note: face.label.isEmpty ? "—" : face.label
            }
        }
    }

    private var faceWidth: CGFloat { 68 * columnScale }
    private var tableWidth: CGFloat {
        faceWidth + Column.allCases.reduce(0) { $0 + $1.width * columnScale }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lens Data").font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: document.title.isEmpty ? filename : document.title)
                    .font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                Text("\(document.isZemax ? "Zemax" : "CODE V") · \(document.surfaces.count) 个面 · \(document.unit.isEmpty ? "单位未指定" : document.unit)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityIdentifier("optics-summary")
            }
            .padding(.horizontal, 12)
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(document.surfaces, id: \.number) { face in
                            row(face)
                        }
                    } header: {
                        header
                    }
                }
                .frame(width: tableWidth)
            }
            .coordinateSpace(name: viewport)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.10))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 12)
        .panelSurface(radius: 20)
    }

    private var header: some View {
        columns(background: Color.toolboxWell, height: 36) { column in
            Text(column.title).font(.footnote.weight(.semibold))
        } face: {
            Text("面号").font(.footnote.weight(.semibold))
        }
        .accessibilityHidden(true)
    }

    private func row(_ surface: OpticsDocument.Surface) -> some View {
        let isSelected = selected == surface.number
        let background = Color(uiColor: .secondarySystemGroupedBackground)
        return Button {
            selected = isSelected ? nil : surface.number
        } label: {
            columns(background: background, tint: isSelected ? Color.toolboxTint.opacity(0.15) : .clear,
                    height: 44) { column in
                let value = column.value(for: surface)
                Text(verbatim: value)
                    .font(.footnote)
                    .lineLimit(column.isNumeric ? 1 : nil)
                    .minimumScaleFactor(column.isNumeric ? 0.72 : 1)
                    .monospacedDigit()
                    .foregroundStyle(value == "—" ? .secondary : .primary)
            } face: {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("S\(surface.number)").font(.footnote.weight(.semibold)).monospacedDigit()
                        if surface.isObject { Text("物面").font(.caption2) }
                        if surface.isImage { Text("像面").font(.caption2) }
                        if surface.stop { Text("光阑").font(.caption2).foregroundStyle(Color.toolboxTint) }
                    }
                    if isSelected {
                        Image(systemName: "checkmark").font(.caption.weight(.semibold))
                            .foregroundStyle(Color.toolboxTint)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: surface.name + (surface.isObject ? "，物面" : surface.isImage ? "，像面" : "")))
        .accessibilityValue(Text(verbatim: Column.allCases.map { $0.title + " " + $0.value(for: surface) }.joined(separator: "，")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActivationPoint(UnitPoint(x: 0.03, y: 0.5))
        .accessibilityIdentifier("optics-surface-\(surface.number)")
    }

    private func columns<Cell: View, Face: View>(
        background: Color, tint: Color = .clear, height: CGFloat,
        @ViewBuilder cell: @escaping (Column) -> Cell, @ViewBuilder face: @escaping () -> Face
    ) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: faceWidth)
            ForEach(Column.allCases, id: \.self) { column in
                cell(column)
                    .multilineTextAlignment(column.isNumeric ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .frame(width: column.width * columnScale, alignment: column.isNumeric ? .trailing : .leading)
            }
        }
        .frame(minHeight: height)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            background.overlay(tint)
        }
        .overlay(alignment: .leading) {
            GeometryReader { geometry in
                face()
                    .padding(.horizontal, 8)
                    .frame(width: faceWidth, height: geometry.size.height, alignment: .leading)
                    .background { background.overlay(tint) }
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                    }
                    .offset(x: max(0, -geometry.frame(in: .named(viewport)).minX))
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
    }
}
