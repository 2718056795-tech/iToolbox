import SwiftUI

struct LensDataView: View {
    let document: OpticsDocument
    let filename: String
    @Binding var selected: Int?
    @Binding var group: LensDataGroup
    var chartSelection: Int? = nil
    var inlineWidth: CGFloat? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .subheadline) private var minimumColumnWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .subheadline) private var scaledRowHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var headerHeight: CGFloat = 28
    @State private var showDetails = false
    private let contentInset: CGFloat = 12

    static func anchor(for number: Int) -> String { "lens-data-row-\(number)" }

    private var columns: [LensDataColumn] { group.columns(isZemax: document.isZemax) }
    private var rowHeight: CGFloat { max(44, scaledRowHeight) }
    private var selectedFace: OpticsDocument.Surface? {
        guard let selected else { return nil }
        return document.surfaces.first { $0.number == selected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            grouping
            if let inlineWidth {
                table(width: max(0, inlineWidth - 2 * contentInset))
            } else {
                GeometryReader { geometry in
                    table(width: geometry.size.width, viewportHeight: geometry.size.height)
                }
            }
        }
        .padding(.horizontal, contentInset).padding(.vertical, 10)
        .panelSurface(radius: 20)
        .sheet(isPresented: $showDetails) {
            LensDataDetails(document: document, filename: filename, surface: selectedFace)
        }
    }

    @ViewBuilder private func table(width: CGFloat, viewportHeight: CGFloat? = nil) -> some View {
        let columnCount = CGFloat(columns.count + 1)
        let tableWidth = max(width, columnCount * minimumColumnWidth)
        let columnWidth = tableWidth / columnCount
        let content = VStack(spacing: 0) {
            tableHeader(columnWidth: columnWidth)
            if let viewportHeight {
                // At rest the viewport ends on a row boundary.
                let available = max(0, viewportHeight - headerHeight)
                let wholeRows = (available / rowHeight).rounded(.down)
                let height = wholeRows >= 1 ? wholeRows * rowHeight : available
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        tableRows(columnWidth: columnWidth).scrollTargetLayout()
                    }
                    .frame(height: height)
                    .defaultScrollAnchor(.topLeading)
                    .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                    .scrollTargetBehavior(.viewAligned)
                    .onChange(of: chartSelection) { _, number in
                        if let number { scroll.scrollTo(Self.anchor(for: number)) }
                    }
                    .accessibilityIdentifier("optics-table")
                }
            } else {
                tableRows(columnWidth: columnWidth)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("optics-table")
            }
        }
        .frame(width: tableWidth)

        if tableWidth > width {
            ScrollView(.horizontal) { content }
                .defaultScrollAnchor(.leading)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicatorsFlash(onAppear: true)
        } else {
            content
        }
    }

    private func tableRows(columnWidth: CGFloat) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(document.surfaces, id: \.number) { face in
                row(face, columnWidth: columnWidth)
                    .id(Self.anchor(for: face.number))
            }
        }
    }

    private var header: some View {
        let format = document.isZemax ? "Zemax" : "CODE V"
        let unit = document.unit.isEmpty ? "单位未指定" : document.unit
        let summary = "\(format) · \(document.surfaces.count) 个面 · \(unit)"
        let metadataLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 5))
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Lens Data").font(.headline).accessibilityAddTraits(.isHeader)
                metadataLayout {
                    Text(verbatim: filename).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        .truncationMode(.middle)
                    if !typeSize.isAccessibilitySize { Text("·").accessibilityHidden(true) }
                    Text("\(document.surfaces.count) 个面 · \(unit)")
                        .monospacedDigit().layoutPriority(1)
                }
                .font(.caption).foregroundStyle(Color.toolboxDetail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(filename)，\(summary)"))
                .accessibilityIdentifier("optics-summary")
            }
            Spacer(minLength: 0)
            Button {
                showDetails = true
            } label: {
                HStack(spacing: 5) {
                    if !typeSize.isAccessibilitySize {
                        if let selected {
                            Text("S\(selected) 详情").font(.subheadline.weight(.medium)).monospacedDigit()
                        } else {
                            Text(verbatim: format).font(.caption.weight(.medium)).foregroundStyle(Color.toolboxDetail)
                        }
                    }
                    Image(systemName: "info.circle").font(.body.weight(.medium))
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(Color.toolboxTint)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: selected.map { "S\($0) 面详情" } ?? "镜头信息"))
            .accessibilityHint("查看完整数值与单位")
            .accessibilityIdentifier("optics-details")
        }
    }

    private var grouping: some View {
        GlassTabs("显示列", selection: $group, options: LensDataGroup.allCases, title: { $0.rawValue })
            .accessibilityIdentifier("lens-data-group")
    }

    private func tableHeader(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            tableCell(width: columnWidth, height: headerHeight) { Text("面号") }
            ForEach(columns, id: \.self) { column in
                tableCell(width: columnWidth, height: headerHeight) { Text(column.title) }
            }
        }
        .font(.caption.weight(.semibold)).foregroundStyle(Color.toolboxDetail)
        .minimumScaleFactor(0.85)
        .overlay(alignment: .bottom) { separator }
        .accessibilityHidden(true)
    }

    private func row(_ face: OpticsDocument.Surface, columnWidth: CGFloat) -> some View {
        let active = face.number == selected
        let number = "S\(face.number)"
        let role: String? = face.isObject ? "物面" : face.isImage ? "像面" : face.stop ? "光阑" : nil
        let label = number + (role.map { "，" + $0 } ?? "")
        let value = columns.map { column in
            let raw = column.precise(face)
            return column.spokenTitle(isZemax: document.isZemax) + " " + (raw == "—" ? "未指定" : raw)
        }.joined(separator: "，")
        return Button {
            selected = active ? nil : face.number
        } label: {
            HStack(spacing: 0) {
                tableCell(width: columnWidth, height: rowHeight) {
                    VStack(spacing: 1) {
                        Text(verbatim: number)
                            .font(.footnote.weight(.semibold)).monospacedDigit()
                            .minimumScaleFactor(0.8).truncationMode(.middle)
                        if let role {
                            Text(role).font(.caption2)
                                .foregroundStyle(face.stop ? Color.toolboxTint : Color.toolboxDetail)
                        }
                    }
                    .foregroundStyle(face.stop ? Color.toolboxTint : Color.primary)
                }
                ForEach(columns, id: \.self) { column in
                    tableCell(width: columnWidth, height: rowHeight) {
                        cellValue(column, face: face)
                    }
                }
            }
            .background {
                if active { Color.toolboxTint.opacity(contrast == .increased ? 0.18 : 0.10) }
            }
            .overlay(alignment: .leading) {
                if active { Capsule().fill(Color.toolboxTint).frame(width: 2).padding(.vertical, 8) }
            }
            .overlay(alignment: .bottom) { separator }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint(active ? "再次点按取消选择" : "点按可在截面中定位")
        .accessibilityAction(named: Text("查看面详情")) {
            selected = face.number
            showDetails = true
        }
        .accessibilityIdentifier("optics-surface-\(face.number)")
    }

    private func tableCell<Content: View>(width: CGFloat, height: CGFloat,
                                         @ViewBuilder content: () -> Content) -> some View {
        content()
            .multilineTextAlignment(.center)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: width, height: height, alignment: .center)
    }

    private func cellValue(_ column: LensDataColumn, face: OpticsDocument.Surface) -> some View {
        let value = column.compact(face, digits: 7)
        return Group {
            if column.isNumeric && value != "—" {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: value).fixedSize()
                    Text(verbatim: column.compact(face, digits: 6)).fixedSize()
                    Text(verbatim: column.compact(face, digits: 5)).fixedSize()
                    Text(verbatim: column.compact(face, digits: 4)).fixedSize()
                    Text(verbatim: column.compact(face, digits: 3)).fixedSize()
                    Text(verbatim: column.compact(face, digits: 2)).fixedSize()
                    Text(verbatim: column.compact(face, digits: 1)).minimumScaleFactor(0.8)
                }
            } else {
                Text(verbatim: value).minimumScaleFactor(0.9).truncationMode(.middle)
            }
        }
        .font(.subheadline).monospacedDigit()
        .foregroundStyle(value == "—" ? Color.toolboxDetail : Color.primary)
    }

    private var separator: some View {
        Rectangle().fill(Color(uiColor: .separator)).opacity(contrast == .increased ? 1 : 0.46)
            .frame(height: 0.5).allowsHitTesting(false)
    }
}
