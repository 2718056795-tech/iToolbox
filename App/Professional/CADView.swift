import SwiftUI

struct CADView: View {
    @StateObject private var scene = CADScene()
    @State private var route: ImportRoute?
    @State private var wireframe = false
    @State private var layers = false
    @State private var visibility = CADVisibility()
    @State private var transparent = true
    @State private var full = false
    @State private var parts = false
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var controlIconSize: CGFloat = 18

    var body: some View {
        Group {
            if let file = scene.file {
                VStack(spacing: 8) {
                    if scene.issue != nil { ImportNotice(message: $scene.issue) }
                    if scene.isCopying { progress }
                    GeometryReader { geo in
                        let height = full ? geo.size.height : min(geo.size.height, max(172, geo.size.height * 0.49))
                        VStack(spacing: 12) {
                            viewport(file)
                                .frame(height: height)
                            if !full, let detail = scene.details {
                                ScrollView {
                                    info(detail, file: file)
                                        .padding(.bottom, 20)
                                }
                                .scrollBounceBehavior(.basedOnSize)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        ImportNotice(message: $scene.issue)
                        if !scene.loading.isEmpty { progress } else { inputs }
                    }
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
                }
            }
        }
        .background(ToolboxBackdrop())
        .navigationTitle("3D 文件")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.toolboxTint)
        .loadedWorkspace(active: scene.file != nil, trashTitle: "清除当前模型",
                         trashIdentifier: "cad-trash",
                         back: { scene.reset() },
                         trash: { scene.reset() })
        .toolbar {
            if scene.details != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("更换文件") { route = .singleFile }
                        .disabled(scene.isCopying)
                }
            }
        }
        .modifier(DocumentImport(route: $route, format: .cad, multiple: false,
                                 issue: $scene.issue, receive: scene.open))
        .sheet(isPresented: $parts) { partList }
        .sheet(isPresented: $layers) {
            if let model = scene.details {
                CADLayers(model: model, visibility: $visibility, transparent: $transparent, wireframe: wireframe)
            }
        }
        .onChange(of: scene.file) {
            wireframe = false
            layers = false
            visibility.showAll()
            transparent = true
            full = false
            parts = false
            query = ""
        }
        .onChange(of: scene.details?.initialTransparency) { _, value in
            if let value { transparent = value }
        }
        .onChange(of: wireframe) { scene.send(.style, wireframe ? 1 : 0) }
        .onChange(of: visibility) { scene.setHidden(visibility.hidden) }
        .onChange(of: transparent) { scene.send(.transparent, transparent ? 1 : 0) }
        .onExitTool { if route == nil { scene.reset() } }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            let beam = arguments.contains("-itb-beam-fixture")
            if scene.file == nil, scene.loading.isEmpty,
               beam || arguments.contains("-itb-cad-fixture"),
               let sample = Bundle.main.url(forResource: beam ? "Beam" : "Mount", withExtension: "step") {
                scene.open([.picked(sample, format: .cad)])
            }
        }
        #endif
    }

    @ViewBuilder private var inputs: some View {
        Panel {
            Label("查看 3D 模型", systemImage: "cube").font(.headline)
            Text("打开 STEP、IGES、STL 或 OBJ，自由旋转并检查零件。STEP 中的独立光线和辅助曲线会随模型一起显示。")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { route = .singleFile } label: {
                Label("选择 3D 文件", systemImage: "doc")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 24)
            }
            .toolboxProminent().buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier("cad-open")
        }
        Label("本机只读，单个文件最多 24 MiB。请先解压，装配体需包含零件几何。不会读取外部引用或贴图。", systemImage: "lock")
            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
    }

    private var progress: some View {
        VStack(spacing: 12) {
            ProgressView(scene.loading)
            Button("取消") { scene.cancelLoading() }.frame(minHeight: 44)
        }
    }

    private func viewport(_ file: URL) -> some View {
        VStack(spacing: 0) {
            ZStack {
                CADViewport(scene: scene)
                    .id(file)
                    .accessibilityIdentifier("cad-canvas")
                if scene.details == nil { progress }
            }
            if scene.details != nil {
                Divider()
                viewportControls
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).panelSurface()
    }

    private var viewportControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                viewControls
                Spacer(minLength: 0)
                zoomControls
                Spacer(minLength: 0)
                expandControl
            }
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    viewControls
                    Spacer(minLength: 0)
                    expandControl
                }
                zoomControls
            }
        }
        .font(.system(size: min(controlIconSize, 28), weight: .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var viewControls: some View {
        HStack(spacing: 4) {
            control("复位", "arrow.counterclockwise") { scene.send(.view, 0) }
            Menu {
                Button("默认视角") { scene.send(.view, 0) }
                Button("正视图") { scene.send(.view, 1) }
                Button("后视图") { scene.send(.view, 5) }
                Button("左视图") { scene.send(.view, 4) }
                Button("右视图") { scene.send(.view, 3) }
                Button("俯视图") { scene.send(.view, 2) }
                Button("仰视图") { scene.send(.view, 6) }
            } label: {
                Label("视图方向", systemImage: "rotate.3d")
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            if let model = scene.details {
                if model.index >= 0 {
                    control("返回装配", "square.stack.3d.up") { scene.send(.part, -1) }
                        .accessibilityLabel("返回装配")
                        .accessibilityIdentifier("cad-all")
                } else if model.layerCount > 1 || (model.transparentParts > 0 && !wireframe) {
                    control("图层", visibility.hidden.isEmpty ? "square.3.layers.3d" : "eye.slash") {
                        layers = true
                    }
                    .accessibilityIdentifier("cad-layers")
                    .accessibilityValue(visibility.hidden.isEmpty ? "全部显示" : "已隐藏 \(visibility.hidden.count) 项")
                }
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            control("缩小", "minus.magnifyingglass") { scene.send(.zoom, -1) }
            control("放大", "plus.magnifyingglass") { scene.send(.zoom, 1) }
        }
    }

    private var expandControl: some View {
        control(full ? "收起" : "放大视窗",
                full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
            full.toggle()
        }
    }

    private func control(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private func info(_ model: CADScene.Details, file: URL) -> some View {
        let isCAD = !["stl", "obj"].contains(file.pathExtension.lowercased())
        let size = model.size.map { $0.formatted(.number.precision(.fractionLength(0...3))) }.joined(separator: " × ")
        return VStack(spacing: 12) {
            Panel {
                Text(verbatim: scene.filename).font(.headline).lineLimit(2).truncationMode(.middle)
                if model.names.count > 1 {
                    Button {
                        query = ""
                        parts = true
                    } label: {
                        HStack {
                            Label(model.index < 0 ? "全部零件（\(model.names.count)）" : model.names[model.index],
                                  systemImage: "square.stack.3d.up")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.bold())
                        }
                        .frame(minHeight: 44)
                    }.accessibilityIdentifier("cad-parts")
                        .accessibilityHint("打开零件列表")
                }
                if model.index < 0 && model.raySegments > 0 {
                    if model.layerCount > 1 {
                        CADLayerToggle(ids: model.rayIDs, total: model.layerCount, visibility: $visibility,
                                       label: Label("光线 · \(model.raySegments) 段", systemImage: "rays"))
                            .accessibilityIdentifier("cad-rays")
                    } else {
                        Label("光线 · \(model.raySegments) 段", systemImage: "rays")
                    }
                }
                if model.index < 0, !visibility.hidden.isEmpty {
                    HStack {
                        Text("已隐藏 \(visibility.hidden.count) 项").foregroundStyle(.secondary)
                        Spacer()
                        Button("全部显示") { visibility.showAll() }.frame(minHeight: 44)
                            .accessibilityIdentifier("cad-restore")
                    }
                    .font(.subheadline)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.hasSurfaces ? "外形尺寸 · X × Y × Z" : "曲线范围 · X × Y × Z")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(verbatim: size + (isCAD ? " mm" : ""))
                        .font(.title3.weight(.medium)).monospacedDigit().accessibilityIdentifier("cad-size")
                    if model.hasSurfaces {
                        Text("\(model.triangles) 个三角面\(model.fallback ? " · 软件预览" : "")")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.index < 0 && model.curveCount > 0 {
                        Text("辅助曲线 · \(model.curveCount) 条")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if model.hasSurfaces {
                    GlassTabs("显示方式", selection: $wireframe, options: [false, true],
                              title: { $0 ? "线框" : "实体" },
                              identifier: { $0 ? "cad-mode-wireframe" : "cad-mode-solid" })
                        .accessibilityIdentifier("cad-drawing-mode")
                }
                if model.limited {
                    Label("文件记录较多，未加载独立曲线和透明度。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if model.incompleteCurves || model.missingSurfaces {
                    Label(model.missingSurfaces ? "未能读取实体，仅显示已识别的曲线。" :
                          "部分辅助几何无法读取，仅显示已识别的部分。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                Text("单指旋转，双指缩放、平移或扭转。")
                    .font(.subheadline)
                if model.names.count > 1 || model.raySegments > 0 || model.hasSurfaces || model.layerCount > 1 {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            if model.names.count > 1 {
                                Text("轻点零件可单独查看，使用视窗工具栏中的「返回装配」恢复完整模型。")
                            }
                            if model.raySegments > 0 {
                                Text("光线来自文件，叠加在模型上显示。单独查看零件时隐藏光线和辅助曲线。")
                            }
                            if model.layerCount > 1 {
                                Text("在装配视图的「图层」中可分别显示或隐藏零件和独立曲线。")
                            }
                            if model.hasSurfaces {
                                Text(isCAD ? "外形尺寸仅计实体和曲面的网格包围盒，单位为毫米，仅供参考。" :
                                     "STL 和 OBJ 无统一单位，显示网格包围盒的原始数值。请向设计方确认比例。")
                            }
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                    } label: {
                        Text("操作说明").font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }

    private var partList: some View {
        NavigationStack {
            List {
                Button("查看装配") { scene.send(.part, -1); parts = false }
                    .accessibilityAddTraits(scene.details?.index == -1 ? .isSelected : [])
                if let model = scene.details {
                    let matches = model.names.indices.filter { query.isEmpty || model.names[$0].localizedCaseInsensitiveContains(query) }
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(matches, id: \.self) { i in
                        Button { scene.send(.part, i); parts = false } label: {
                            HStack {
                                Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit()
                                Text(verbatim: model.names[i])
                                Spacer()
                                if i == model.index { Image(systemName: "checkmark") }
                            }.frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("cad-part-\(i)")
                        .accessibilityAddTraits(i == model.index ? .isSelected : [])
                    }
                }
            }
            .toolboxList()
            .searchable(text: $query, prompt: "搜索零件")
            .navigationTitle("选择零件").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { parts = false } }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}
