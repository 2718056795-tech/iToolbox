import SwiftUI

struct LensDataView: View {
    let document: OpticsDocument
    let filename: String
    @Binding var selected: Int?
    var chartSelection: Int? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var columnScale: CGFloat = 1
    @Namespace private var viewport
    @State private var showsMoreColumns = true

    private enum Column: CaseIterable {
        case declaredAperture, clearAperture, mechanicalAperture, radius, thickness, glass, kind, conic, note

        var title: String {
            switch self {
            case .declaredAperture: "原始半口径"
            case .clearAperture: "通光半径"
            case .mechanicalAperture: "机械半径"
            case .radius: "曲率半径"
            case .thickness: "厚度"
            case .glass: "材料"
            case .kind: "面型"
            case .conic: "圆锥系数"
            case .note: "备注"
            }
        }

        func source(isZemax: Bool) -> String? {
            switch self {
            case .declaredAperture: "DIAM"
            case .clearAperture: isZemax ? "CLAP / FLAP" : "CIR / CIG"
            case .mechanicalAperture: isZemax ? "MEMA" : "CIR / CIG EDG"
            default: nil
            }
        }

        func spokenTitle(isZemax: Bool) -> String {
            source(isZemax: isZemax).map { "\(title)（\($0)）" } ?? title
        }

        var isNumeric: Bool {
            switch self {
            case .glass, .kind, .note: false
            default: true
            }
        }

        var width: CGFloat {
            switch self {
            case .declaredAperture, .clearAperture, .mechanicalAperture: 86
            case .radius, .thickness, .conic: 96
            case .glass: 100
            case .kind: 144
            case .note: 168
            }
        }

        func value(for face: OpticsDocument.Surface, isZemax: Bool) -> String {
            switch self {
            case .declaredAperture: return OpticsDocument.number(face.semiDiameter)
            case .clearAperture:
                if face.hasUnsupportedAperture { return "未确定" }
                return OpticsDocument.number(isZemax ? face.circularSemiDiameter : face.semiDiameter)
            case .mechanicalAperture: return OpticsDocument.number(face.mechanicalSemiDiameter)
            case .radius: return OpticsDocument.number(face.radius)
            case .thickness: return OpticsDocument.number(face.thickness)
            case .glass: return face.glass.isEmpty ? "—" : face.glass
            case .kind: return face.kind.isEmpty ? "—" : face.kind
            case .conic: return OpticsDocument.number(face.conic)
            case .note: return face.label.isEmpty ? "—" : face.label
            }
        }
    }

    private var visibleColumns: [Column] {
        Column.allCases.filter { document.isZemax || $0 != .declaredAperture }
    }
    private var faceWidth: CGFloat { 64 * columnScale }
    private var tableWidth: CGFloat {
        faceWidth + visibleColumns.reduce(0) { $0 + $1.width * columnScale }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lens Data").font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: document.title.isEmpty ? filename : document.title)
                    .font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                ResponsiveRow {
                    Text("\(document.isZemax ? "Zemax" : "CODE V") · \(document.surfaces.count) 个面 · \(document.unit.isEmpty ? "单位未指定" : document.unit)")
                        .monospacedDigit().accessibilityIdentifier("optics-summary")
                    if showsMoreColumns {
                        Label("横向滚动查看更多", systemImage: "arrow.left.and.right")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            table
                .padding(.horizontal, 8)
        }
        .padding(.vertical, 12)
        .panelSurface(radius: 20)
    }

    private var table: some View {
        let width = tableWidth
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                // Header and rows share horizontal scrolling. Only rows scroll vertically.
                header
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(document.surfaces, id: \.number) { face in
                                row(face).id(face.number)
                            }
                        }
                    }
                    .defaultScrollAnchor(.top)
                    .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                    .onChange(of: chartSelection) { _, number in
                        if let number { scroll.scrollTo(number) }
                    }
                }
            }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .coordinateSpace(name: viewport)
        .defaultScrollAnchor(.topLeading)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: Bool.self) { $0.size.width < width } action: { showsMoreColumns = $0 }
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.10))
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        columns(background: Color.toolboxWell, height: 44) { column in
            VStack(alignment: column.isNumeric ? .trailing : .leading, spacing: 2) {
                Text(column.title).font(.footnote.weight(.semibold))
                if let source = column.source(isZemax: document.isZemax) {
                    Text(verbatim: source).font(.caption2).foregroundStyle(.secondary)
                }
            }
        } face: {
            Text("面号").font(.footnote.weight(.semibold))
        }
        .accessibilityHidden(true)
    }

    private func row(_ surface: OpticsDocument.Surface) -> some View {
        let isSelected = selected == surface.number
        let background = Color(uiColor: .secondarySystemGroupedBackground)
        let values = visibleColumns.map { column in
            let value = column.value(for: surface, isZemax: document.isZemax)
            return "\(column.spokenTitle(isZemax: document.isZemax)) \(value == "—" ? "未指定" : value)"
        }
        return Button {
            selected = isSelected ? nil : surface.number
        } label: {
            columns(background: background, tint: isSelected ? Color.toolboxTint.opacity(0.15) : .clear,
                    height: 44) { column in
                let value = column.value(for: surface, isZemax: document.isZemax)
                let compactNumber = column.isNumeric && !typeSize.isAccessibilitySize
                Text(verbatim: value)
                    .font(.footnote)
                    .lineLimit(compactNumber ? 1 : nil)
                    .minimumScaleFactor(compactNumber ? 0.78 : 1)
                    .monospacedDigit()
                    .foregroundStyle(value == "—" || value == "未确定" ? .secondary : .primary)
            } face: {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("S\(surface.number)").font(.footnote.weight(.semibold)).monospacedDigit()
                        if surface.isObject { Text("物面").font(.caption2) }
                        if surface.isImage { Text("像面").font(.caption2) }
                        if surface.stop { Text("光阑").font(.caption2).foregroundStyle(Color.toolboxTint) }
                    }
                    Image(systemName: "checkmark").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.toolboxTint)
                        .opacity(isSelected ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: surface.name + (surface.isObject ? "，物面" : surface.isImage ? "，像面" : "")))
        .accessibilityValue(Text(verbatim: values.joined(separator: "，")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActivationPoint(UnitPoint(x: 0.03, y: 0.5))
        .accessibilityIdentifier("optics-surface-\(surface.number)")
    }

    private func columns<Cell: View, Face: View>(
        background: Color, tint: Color = .clear, height: CGFloat,
        @ViewBuilder cell: @escaping (Column) -> Cell, @ViewBuilder face: @escaping () -> Face
    ) -> some View {
        let faceLabel = face()
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .frame(width: faceWidth, alignment: .leading)
        return HStack(spacing: 0) {
            faceLabel.hidden().accessibilityHidden(true)
            ForEach(visibleColumns, id: \.self) { column in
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
                faceLabel
                    .frame(height: geometry.size.height)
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
