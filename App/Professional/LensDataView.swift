import SwiftUI

/// Keep the surface axis stable while changing which three measurements we compare.
struct LensDataView: View {
    let document: OpticsDocument
    let filename: String
    @Binding var selected: Int?
    @Binding var group: LensDataGroup
    var chartSelection: Int? = nil
    var inlineWidth: CGFloat? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1
    @State private var showDetails = false
    private let contentInset: CGFloat = 12

    static func anchor(for number: Int) -> String { "lens-data-row-\(number)" }

    private var columns: [LensDataColumn] { group.columns(isZemax: document.isZemax) }
    private var selectedFace: OpticsDocument.Surface? {
        guard let selected else { return nil }
        return document.surfaces.first { $0.number == selected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            grouping
            if let inlineWidth {
                table(width: max(0, inlineWidth - 2 * contentInset), inline: true)
            } else {
                GeometryReader { geometry in
                    table(width: geometry.size.width, inline: false)
                }
            }
        }
        .padding(.horizontal, contentInset).padding(.vertical, 10)
        .panelSurface(radius: 20)
        .sheet(isPresented: $showDetails) {
            LensDataDetails(document: document, filename: filename, surface: selectedFace)
        }
    }

    private func table(width: CGFloat, inline: Bool) -> some View {
        let stacked = typeSize.isAccessibilitySize || width < 262 * scale
        let faceWidth = min(60 * scale, width * 0.18)
        let widths = group.weights(isZemax: document.isZemax).map { (width - faceWidth) * $0 }
        let rows = LazyVStack(spacing: 0) {
            ForEach(document.surfaces, id: \.number) { face in
                row(face, index: face.number, stacked: stacked, faceWidth: faceWidth, widths: widths)
                    .id(Self.anchor(for: face.number))
            }
        }
        return VStack(spacing: 0) {
            if !stacked {
                tableHeader(faceWidth: faceWidth, widths: widths)
            }
            if inline {
                rows.accessibilityElement(children: .contain).accessibilityIdentifier("optics-table")
            } else {
                ScrollViewReader { scroll in
                    ScrollView(.vertical) { rows }
                        .defaultScrollAnchor(.topLeading)
                        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                        .onChange(of: chartSelection) { _, number in
                            if let number { scroll.scrollTo(Self.anchor(for: number)) }
                        }
                        .accessibilityIdentifier("optics-table")
                }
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
                .font(.caption).foregroundStyle(.secondary)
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
                            Text(verbatim: format).font(.caption.weight(.medium)).foregroundStyle(.secondary)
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

    @ViewBuilder private var grouping: some View {
        let picker = Picker("显示列", selection: $group) {
            ForEach(LensDataGroup.allCases, id: \.self) { item in
                Text(item.rawValue).tag(item)
            }
        }
        if typeSize.isAccessibilitySize {
            LabeledContent("显示列") { picker.pickerStyle(.menu).labelsHidden() }
                .frame(minHeight: 44)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func tableHeader(faceWidth: CGFloat, widths: [CGFloat]) -> some View {
        HStack(spacing: 0) {
            Text("面号").padding(.leading, 8).frame(width: faceWidth, alignment: .leading)
            ForEach(columns.indices, id: \.self) { i in
                let column = columns[i]
                Text(column.title).padding(.horizontal, 5)
                    .frame(width: widths[i], alignment: column.alignment)
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { separator }
        .accessibilityHidden(true)
    }

    private func row(_ face: OpticsDocument.Surface, index: Int, stacked: Bool,
                     faceWidth: CGFloat, widths: [CGFloat]) -> some View {
        let active = face.number == selected
        let fields = columns
        let role = face.isObject ? "物面" : face.isImage ? "像面" : face.stop ? "光阑" : ""
        let label = "S\(face.number)" + (role.isEmpty ? "" : "，" + role)
        let value = fields.map { column in
            let raw = column.precise(face)
            return column.spokenTitle(isZemax: document.isZemax) + " " + (raw == "—" ? "未指定" : raw)
        }.joined(separator: "，")
        return Button {
            selected = active ? nil : face.number
        } label: {
            Group {
                if stacked {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(verbatim: label).font(.headline)
                            Spacer(minLength: 0)
                            if active { Image(systemName: "checkmark").foregroundStyle(Color.toolboxTint) }
                        }
                        ForEach(fields, id: \.self) { column in
                            let value = column.precise(face)
                            ViewThatFits(in: .horizontal) {
                                LabeledContent(column.title, value: value).fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(column.title)
                                    Text(verbatim: value).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                } else {
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: "S\(face.number)").font(.footnote.weight(.semibold))
                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            if !role.isEmpty { Text(role).font(.caption2) }
                        }
                        .foregroundStyle(active || face.stop ? Color.toolboxTint : Color.primary)
                        .padding(.leading, 8).frame(width: faceWidth, alignment: .leading)
                        ForEach(fields.indices, id: \.self) { i in
                            cell(fields[i], face: face, width: widths[i])
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.toolboxTint.opacity(contrast == .increased ? 0.22 : 0.13))
                } else if index % 2 == 1 {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(contrast == .increased ? 0.055 : 0.024))
                }
            }
            .overlay(alignment: .leading) {
                if active { Capsule().fill(Color.toolboxTint).frame(width: 3).padding(.vertical, 10) }
            }
            .overlay(alignment: .bottom) { if !active { separator } }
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

    private func cell(_ column: LensDataColumn, face: OpticsDocument.Surface, width: CGFloat) -> some View {
        let digits = width >= 88 * scale ? 7 : width >= 76 * scale ? 6 : 5
        let value = column.compact(face, digits: digits)
        return ViewThatFits(in: .horizontal) {
            Text(verbatim: value).fixedSize()
            if column.alignment == .trailing {
                Text(verbatim: column.compact(face, digits: 4)).fixedSize()
                Text(verbatim: column.compact(face, digits: 3)).minimumScaleFactor(0.68)
            } else {
                Text(verbatim: value).minimumScaleFactor(0.78).truncationMode(.middle)
            }
        }
            .font(.subheadline).monospacedDigit()
            .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
            .allowsTightening(true).lineLimit(1)
            .padding(.horizontal, 5)
            .frame(width: width, alignment: column.alignment)
    }

    private var separator: some View {
        Rectangle().fill(Color(uiColor: .separator)).opacity(contrast == .increased ? 1 : 0.46)
            .frame(height: 0.5).allowsHitTesting(false)
    }
}
