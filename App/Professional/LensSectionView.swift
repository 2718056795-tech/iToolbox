import SwiftUI

struct LensSectionView: View {
    let section: LensSection
    let trace: LensTrace
    let warnings: [String]
    let selected: Int?
    let selectedObject: Bool
    let selectedImage: Bool
    let plotHeight: CGFloat
    let select: (Int?) -> Void

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsFullRange = false
    @State private var showsOptions = false
    @State private var rayMode = LensRayMode.all
    @State private var transform = LensViewport.Transform()
    @GestureState private var pinch = Pinch()
    @GestureState private var drag: CGSize = .zero

    private struct Pinch {
        var scale: CGFloat = 1
        var anchor: UnitPoint = .center
    }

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
        VStack(alignment: .leading, spacing: 6) {
            header
            if section.profiles.isEmpty {
                Label(section.notice ?? "文件中没有可绘制的镜面数据。", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .accessibilityIdentifier("optics-section")
            } else {
                plot
                if section.notice != nil || trace.fans.isEmpty || !warnings.isEmpty {
                    Button {
                        showsOptions = true
                    } label: {
                        Label("查看读取说明", systemImage: "info.circle")
                            .font(.footnote).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.toolboxTint)
                    .accessibilityIdentifier("optics-notice")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 12)
        .panelSurface(radius: 20)
        .sheet(isPresented: $showsOptions) {
            LensRayOptions(trace: trace, mode: $rayMode,
                           notices: [section.notice].compactMap { $0 } + warnings)
        }
    }

    // Keep whole labels together. The layout has to fit both range titles,
    // including the hidden-rays icon, before sharing one line with the count.
    @ViewBuilder private var header: some View {
        if section.profiles.isEmpty {
            heading
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    actionRow
                }
                VStack(alignment: .leading, spacing: 2) {
                    heading
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        VStack(alignment: .leading, spacing: 4) { styledActions }
                    }
                }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 4) { styledActions }
            .fixedSize()
    }

    private var heading: some View {
        HStack(spacing: 6) {
            Text("2D 截面").font(.headline).accessibilityAddTraits(.isHeader)
            if !section.profiles.isEmpty {
                Text("\(section.elements.count) 片").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var styledActions: some View {
        Group { actionButtons }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.toolboxTint)
    }

    @ViewBuilder private var actionButtons: some View {
        if hasFullRange {
            Button {
                showsFullRange.toggle()
                transform = .init()
            } label: {
                ZStack {
                    Label("全范围", systemImage: "arrow.left.arrow.right")
                        .hidden().accessibilityHidden(true)
                    Label(showsFullRange ? "全范围" : "镜组", systemImage: "arrow.left.arrow.right")
                }
                .labelStyle(.titleAndIcon)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 78, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("取景范围")
            .accessibilityValue(showsFullRange ? "全范围" : "镜组")
            .accessibilityHint("点按切换到\(showsFullRange ? "镜组" : "全范围")。\(rangeHint)")
            .accessibilityIdentifier("optics-section-range")
        }
        if !trace.fans.isEmpty {
            Button {
                showsOptions = true
            } label: {
                HStack(spacing: 4) {
                    Text("光线")
                    ZStack {
                        Image(systemName: "eye.slash").hidden()
                        Image(systemName: rayMode == .hidden ? "eye.slash" : "chevron.down")
                    }
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Color.toolboxTint.opacity(rayMode == .hidden ? 0 : 0.12), in: .capsule)
                .frame(minWidth: 70, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("光线")
            .accessibilityValue(rayMode.description(for: trace))
            .accessibilityIdentifier("optics-rays")
        }
        Button {
            transform = transform.zoom > 1 ? .init() : .init(zoom: 2.5)
        } label: {
            Image(systemName: transform.zoom > 1 ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
                .font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(transform.zoom > 1 ? "恢复原始大小" : "放大截面")
        .accessibilityIdentifier("optics-zoom")
    }

    private var plot: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if let base = viewport(size: size, transform: transform) {
                let anchor = CGPoint(x: pinch.anchor.x * size.width, y: pinch.anchor.y * size.height)
                let current = base.changed(by: pinch.scale, at: anchor, drag: drag)
                let view = viewport(size: size, transform: current) ?? base
                let drawing = LensSectionDrawing(section: section, trace: trace, selected: selected,
                                                 selectedObject: selectedObject, selectedImage: selectedImage,
                                                 full: showsFullRange, rayMode: rayMode, differentiate: differentiate,
                                                 highContrast: contrast == .increased, view: view)
                Canvas { context, size in
                    drawing.draw(in: context, size: size)
                }
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture()
                        .updating($pinch) { value, current, _ in
                            current = Pinch(scale: value.magnification, anchor: value.startAnchor)
                        }
                        .onEnded { value in
                            let pivot = CGPoint(x: value.startAnchor.x * size.width, y: value.startAnchor.y * size.height)
                            transform = base.changed(by: value.magnification, at: pivot)
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in transform = base.changed(drag: value.translation) },
                    including: transform.zoom > 1 ? .all : .none
                )
                .simultaneousGesture(
                    SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                        .onEnded { tap in
                            switch tap {
                            case .first(let value):
                                transform = base.transform.zoom > 1 ? .init() : base.changed(by: 2.5, at: value.location)
                            case .second(let value):
                                let profiles = showsFullRange ? section.profiles : section.focusedProfiles
                                let hit = base.surface(at: value.location, in: profiles)
                                select(hit == selected ? nil : hit)
                            }
                        }
                )
            }
        }
        .frame(height: plotHeight)
        .background(Color.toolboxTint.opacity(0.045))
        .overlay(alignment: .top) {
            if let selected {
                Text("S\(selected)").font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.toolboxTint)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.regularMaterial, in: .capsule).padding(.top, 4)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.10))
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("2D 截面，\(section.elements.count) 片")
        .accessibilityValue(selected.map { "已选 S\($0)" } ?? "")
        .accessibilityHint("也可在下方镜头面表选中镜面。")
        .accessibilityIdentifier("optics-section")
    }

    private func viewport(size: CGSize, transform: LensViewport.Transform) -> LensViewport? {
        LensViewport(section: section, size: size, fullRange: showsFullRange,
                     transform: transform, objectHalfHeight: trace.objectHeight(at: section.objectVertex))
    }
}
