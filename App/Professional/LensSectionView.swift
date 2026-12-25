import SwiftUI

struct LensSectionView: View {
    let section: LensSection
    let selected: Int?
    let selectedObject: Bool
    let selectedImage: Bool
    let plotHeight: CGFloat

    @State private var showsFullRange = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var translation: CGSize = .zero

    private var hasFullRange: Bool {
        section.hasProfilesOutsideFocus || section.objectIsOutsideFocus || section.imageIsOutsideFocus
    }

    private var rangeHint: String {
        let planes = [
            section.hasProfilesOutsideFocus ? "前置面" : nil,
            section.objectIsOutsideFocus ? "物面" : nil,
            section.imageIsOutsideFocus ? "像面" : nil
        ].compactMap { $0 }.joined(separator: "和")
        return "\(planes)超出镜组取景范围"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading
                    Spacer()
                    if let selected { selectionLabel(selected) }
                    if hasFullRange { rangeMenu }
                    if zoom > 1 { fitButton }
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    if let selected { selectionLabel(selected) }
                    if hasFullRange { rangeMenu }
                    if zoom > 1 { fitButton }
                }
            }
            if section.profiles.isEmpty {
                Label(section.notice ?? "文件中没有可绘制的镜面数据。", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .accessibilityIdentifier("optics-section")
            } else {
                plot
                if let notice = section.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .panelSurface(radius: 20)
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Text("2D 截面").font(.headline)
            if !section.profiles.isEmpty {
                Text("\(section.elements.count) 片").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func selectionLabel(_ number: Int) -> some View {
        Text("S\(number)").font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(Color.toolboxTint)
            .accessibilityHidden(true)
    }

    private var rangeMenu: some View {
        Menu {
            Button {
                setFullRange(false)
            } label: {
                if showsFullRange {
                    Text("镜组")
                } else {
                    Label("镜组", systemImage: "checkmark")
                }
            }
            .accessibilityIdentifier("optics-section-range-focus")
            Button {
                setFullRange(true)
            } label: {
                if showsFullRange {
                    Label("全范围", systemImage: "checkmark")
                } else {
                    Text("全范围")
                }
            }
            .accessibilityIdentifier("optics-section-range-full")
        } label: {
            Label(showsFullRange ? "全范围" : "镜组", systemImage: "chevron.down")
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.toolboxTint)
                .padding(.horizontal, 4)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("取景范围")
        .accessibilityValue(showsFullRange ? "全范围" : "镜组")
        .accessibilityHint(rangeHint)
        .accessibilityIdentifier("optics-section-range")
    }

    private func setFullRange(_ fullRange: Bool) {
        showsFullRange = fullRange
        zoom = 1
        pan = .zero
    }

    private var fitButton: some View {
        Button {
            setFullRange(false)
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.toolboxTint)
        .accessibilityLabel("恢复镜组视图")
    }

    private var plot: some View {
        Canvas { context, size in
            draw(context, size: size)
        }
        .frame(height: plotHeight)
        .background(Color.toolboxTint.opacity(0.05))
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.10))
                .allowsHitTesting(false)
        }
        .gesture(
            MagnifyGesture()
                .updating($magnification) { value, current, _ in current = value.magnification }
                .onEnded { value in
                    zoom = min(12, max(1, zoom * value.magnification))
                    if zoom == 1 { pan = .zero }
                }
        )
        .simultaneousGesture(
            DragGesture()
                .updating($translation) { value, current, _ in current = value.translation }
                .onEnded { value in
                    pan.width += value.translation.width
                    pan.height += value.translation.height
                },
            including: zoom > 1 ? .all : .none
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("2D 截面，\(section.elements.count) 片")
        .accessibilityValue(selected.map { "已选 S\($0)" } ?? "")
        .accessibilityIdentifier("optics-section")
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let maxZoom = min(12, max(1, zoom * magnification))
        let minX = showsFullRange ? section.fullMinX : section.minX
        let maxX = showsFullRange ? section.fullMaxX : section.maxX
        let span = max(maxX - minX, 0)
        let halfHeight = max(showsFullRange ? section.fullHalfHeight : section.halfHeight, 0)
        let extent = max(span, halfHeight)
        guard extent.isFinite, extent > 0, size.width > 32, size.height > 32 else { return }

        // Normalize optical units before converting to screen coordinates.
        let scale = min((size.width - 32) / max(span / extent, .leastNonzeroMagnitude),
                        (size.height - 32) / max(2 * (halfHeight / extent), .leastNonzeroMagnitude)) * maxZoom
        let centerX = size.width / 2 + pan.width + translation.width
        let axisY = size.height / 2 + pan.height + translation.height
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: centerX + ((x - minX) / extent - span / extent / 2) * scale,
                    y: axisY - y / extent * scale)
        }
        func path(_ points: [LensSection.Point], close: Bool = false) -> Path {
            var result = Path()
            guard let first = points.first else { return result }
            result.move(to: point(first.x, first.y))
            for next in points.dropFirst() { result.addLine(to: point(next.x, next.y)) }
            if close { result.closeSubpath() }
            return result
        }

        var axis = Path()
        axis.move(to: CGPoint(x: 8, y: axisY))
        axis.addLine(to: CGPoint(x: size.width - 8, y: axisY))
        context.stroke(axis, with: .color(.secondary.opacity(0.65)),
                       style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        if let vertex = section.objectVertex, showsFullRange || !section.objectIsOutsideFocus {
            drawMarker("物", at: point(vertex, 0), in: context, highlighted: selectedObject, above: true)
        }
        if let vertex = section.imageVertex, showsFullRange || !section.imageIsOutsideFocus {
            drawMarker("像", at: point(vertex, 0), in: context, highlighted: selectedImage, above: false)
        }
        let showsImageProfile = showsFullRange || !section.imageIsOutsideFocus
        let distantImageNumber = showsImageProfile ? nil : section.profiles.first(where: \.isImage)?.number
        for element in section.elements where element.back != distantImageNumber && element.front != distantImageNumber {
            let outline = path(element.outline, close: true)
            let highlighted = selected == element.front || selected == element.back
            context.fill(outline, with: .color(.toolboxTint.opacity(highlighted ? 0.28 : 0.15)))
            context.stroke(outline, with: .color(.toolboxTint.opacity(0.62)), lineWidth: 1)
        }

        let profiles = showsFullRange ? section.profiles : section.focusedProfiles
        for profile in profiles where profile.number != selected {
            drawProfile(profile, in: context, point: point, outline: path(profile.points), highlighted: false)
        }
        if let selected, let profile = profiles.first(where: { $0.number == selected }) {
            drawProfile(profile, in: context, point: point, outline: path(profile.points), highlighted: true)
        }
        if !showsFullRange, section.hasProfilesOutsideFocus, let selected,
           !profiles.contains(where: { $0.number == selected }),
           let profile = section.profiles.first(where: { $0.number == selected && !$0.isImage }) {
            drawDistantPlane("S\(selected)", onLeft: profile.vertex <= maxX, above: true, highlighted: true,
                             in: context, size: size)
        } else if !showsFullRange, section.objectIsOutsideFocus, let vertex = section.objectVertex {
            drawDistantPlane("物面", onLeft: vertex <= maxX, above: true, highlighted: selectedObject,
                             in: context, size: size)
        } else if !showsFullRange, section.hasProfilesOutsideFocus {
            drawDistantPlane("前置面", onLeft: true, above: true, highlighted: false, in: context, size: size)
        }
        if !showsFullRange, section.imageIsOutsideFocus, let vertex = section.imageVertex {
            drawDistantPlane("像面", onLeft: vertex < minX, above: false, highlighted: selectedImage,
                             in: context, size: size)
        }
    }

    private func drawDistantPlane(
        _ label: String, onLeft: Bool, above: Bool, highlighted: Bool, in context: GraphicsContext, size: CGSize
    ) {
        let color: Color = highlighted ? .toolboxTint : .secondary
        let text = onLeft ? "‹ \(label)" : "\(label) ›"
        context.draw(Text(verbatim: text).font(.caption2.weight(.semibold)).foregroundColor(color),
                     at: CGPoint(x: onLeft ? 8 : size.width - 8, y: above ? 10 : size.height - 10),
                     anchor: onLeft ? .leading : .trailing)
    }

    private func drawMarker(
        _ label: String, at point: CGPoint, in context: GraphicsContext, highlighted: Bool, above: Bool
    ) {
        let color: Color = highlighted ? .toolboxTint : .secondary
        let line = Path { path in
            path.move(to: CGPoint(x: point.x, y: point.y - 7))
            path.addLine(to: CGPoint(x: point.x, y: point.y + 7))
        }
        context.stroke(line, with: .color(color), lineWidth: highlighted ? 2.75 : 1.15)
        context.draw(Text(label).font(.caption2.weight(.semibold)).foregroundColor(color),
                     at: CGPoint(x: point.x, y: point.y + (above ? -15 : 15)))
    }

    private func drawProfile(
        _ profile: LensSection.Profile, in context: GraphicsContext,
        point: (Double, Double) -> CGPoint, outline: Path, highlighted: Bool
    ) {
        let tint: Color = highlighted ? .toolboxTint : .primary.opacity(0.68)
        context.stroke(outline, with: .color(tint), lineWidth: highlighted ? 2.75 : 1.15)
        if highlighted {
            let vertex = point(profile.vertex, 0)
            let mark = Path(ellipseIn: CGRect(x: vertex.x - 3, y: vertex.y - 3, width: 6, height: 6))
            context.fill(mark, with: .color(tint))
        }
        guard profile.stop, let bottom = profile.points.first, let top = profile.points.last else { return }
        let lower = point(profile.vertex, bottom.y)
        let upper = point(profile.vertex, top.y)
        var marks = Path()
        marks.move(to: CGPoint(x: upper.x, y: upper.y - 10))
        marks.addLine(to: upper)
        marks.move(to: CGPoint(x: lower.x, y: lower.y + 10))
        marks.addLine(to: lower)
        marks.move(to: CGPoint(x: upper.x - 4, y: upper.y))
        marks.addLine(to: CGPoint(x: upper.x + 4, y: upper.y))
        marks.move(to: CGPoint(x: lower.x - 4, y: lower.y))
        marks.addLine(to: CGPoint(x: lower.x + 4, y: lower.y))
        context.stroke(marks, with: .color(.toolboxTint),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}
