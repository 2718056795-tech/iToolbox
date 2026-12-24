import SwiftUI

private struct OpticalExport: Identifiable {
    let folder: MediaFolder
    let id: URL
}

private extension OpticsDocument {
    static func load(_ file: ImportItem) async throws -> (String, Self) {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let copy = try await file.copy(into: folder.url)
        try Task.checkCancellation()
        let data = try Data(contentsOf: copy.url, options: .mappedIfSafe)
        return (copy.name, try read(data, extension: copy.url.pathExtension))
    }

    func export() async throws -> OpticalExport {
        let folder = try MediaFolder()
        let url = folder.url.appendingPathComponent("光学面表.csv")
        try csv().write(to: url, options: .atomic)
        return OpticalExport(folder: folder, id: url)
    }
}

struct OpticsView: View {
    @State private var document: OpticsDocument?
    @State private var filename = ""
    @State private var route: ImportRoute?
    @State private var format = ImportFormat.zemax
    @State private var selected: Int?
    @State private var source = false
    @State private var page = 0
    @State private var issue: String?
    @State private var export: OpticalExport?
    @State private var work: Task<Void, Never>?
    @State private var status = ""
    @State private var openedSample = false
    private var busy: Bool { work != nil }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 16) {
                    ImportNotice(message: $issue)
                    if let document {
                        summary(document)
                        Picker("显示内容", selection: $source) {
                            Text("面数据").tag(false)
                            Text("原文").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .id("optics-section")
                        if source {
                            original(document, scroll: scroll)
                        } else {
                            faces(document, scroll: scroll)
                        }
                    } else {
                        inputs
                    }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
                .disabled(busy)
            }
        }
        .background(ToolboxBackdrop())
        .navigationTitle("光学文件")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.toolboxTint)
        .toolbar {
            if document != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新选择") {
                        document = nil
                        filename = ""
                        issue = nil
                    }.disabled(busy)
                }
            }
        }
        .toolboxBottomBar(visible: busy || document != nil) {
            if busy {
                HStack {
                    ProgressView()
                    Text(status).font(.subheadline)
                    Spacer()
                    Button("取消") { work?.cancel() }.frame(minHeight: 44)
                }
            } else if let document {
                Button {
                    run("正在准备面表…") {
                        let file = try await document.export()
                        try Task.checkCancellation()
                        export = file
                    }
                } label: {
                    Label("导出面表 CSV", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .accessibilityIdentifier("optics-export")
            }
        }
        .modifier(DocumentImport(route: $route, format: format, multiple: false, issue: $issue, receive: receive))
        .sheet(item: $export) { item in MediaShare(files: [item.id]) }
        .onExitTool { work?.cancel() }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if !openedSample && ProcessInfo.processInfo.arguments.contains("-itb-optics-fixture") {
                openedSample = true
                do {
                    let folder = try MediaFolder()
                    defer { withExtendedLifetime(folder) {} }
                    let url = folder.url.appendingPathComponent("Coast.zmx")
                    try Self.sample.write(to: url, atomically: true, encoding: .utf16)
                    receive([ImportItem.picked(url, format: .zemax)])
                } catch { issue = error.localizedDescription }
            }
        }
        #endif
    }

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel {
                Label("镜头面表", systemImage: "scope").font(.headline)
                Picker("光学格式", selection: $format) {
                    Text("Zemax").tag(ImportFormat.zemax).accessibilityIdentifier("optics-zemax")
                    Text("CODE V").tag(ImportFormat.codeV).accessibilityIdentifier("optics-codev")
                }
                .pickerStyle(.segmented)
                .onChange(of: format) { issue = nil }
                Text(format == .zemax
                     ? "读取 Zemax 顺序模式处方，查看曲率半径、间距、材料和光阑。"
                     : "读取 CODE V 镜头处方，查看曲率半径、间距、材料和光阑。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    issue = nil
                    route = .files
                } label: {
                    Label(format == .zemax ? "选择 ZMX 文件" : "选择 SEQ 文件", systemImage: "folder")
                        .font(.body.weight(.semibold)).foregroundStyle(Color.black.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Color.toolboxGlow).controlSize(.large)
                .accessibilityIdentifier("optics-import")
                Divider()
                ImportAlternatives(format: format, route: $route, receive: receive)
            }
            Label("本机只读，支持 8 MiB 以内的 UTF-8 或 UTF-16 文本。请先将 ZOS、ZAR 或 LEN 文件导出为 ZMX 或 SEQ。", systemImage: "lock")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
        }
    }

    private func summary(_ doc: OpticsDocument) -> some View {
        Panel {
            Text(verbatim: doc.title.isEmpty ? filename : doc.title)
                .font(.headline).lineLimit(2).truncationMode(.middle)
            Text("\(doc.isZemax ? "Zemax" : "CODE V") · \(doc.surfaces.count) 个面 · \(doc.unit.isEmpty ? "单位未指定" : doc.unit)")
                .font(.subheadline).monospacedDigit().accessibilityIdentifier("optics-summary")
            if let wave = doc.primaryWavelength {
                LabeledContent("主波长", value: OpticsDocument.number(wave) + " nm").font(.subheadline)
            }
            if let diameter = doc.pupilDiameter {
                LabeledContent("入瞳直径", value: OpticsDocument.number(diameter) + " " + doc.unit).font(.subheadline)
            }
            ForEach(doc.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.footnote)
            }
            Text("仅提取静态字段，不执行宏、求解或光线追迹。特殊面型和多重结构请核对原文。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func faces(_ doc: OpticsDocument, scroll: ScrollViewProxy) -> some View {
        let maximum = doc.maxAperture
        return LazyVStack(alignment: .leading, spacing: 12) {
            Text(maximum > 0 ? "色条表示相对半口径。点面号查看详情，未提供的值显示为 —。" :
                    "点面号查看详情。∞ 表示无限大，未提供的值显示为 —。")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
            ForEach(doc.surfaces, id: \.number) { face in
                Panel {
                    surfaceButton(face, maximum: maximum)
                    if selected == face.number {
                        Divider()
                        details(face)
                        Button {
                            page = face.sourcePage
                            source = true
                            scroll.scrollTo("optics-section", anchor: .top)
                        } label: {
                            Label("查看所在原文页", systemImage: "doc.text").frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    private func surfaceButton(_ face: OpticsDocument.Surface, maximum: Double) -> some View {
        let material = face.glass.isEmpty ? "—" : face.glass
        let radius = OpticsDocument.number(face.radius)
        let depth = OpticsDocument.number(face.thickness)
        return Button {
            selected = selected == face.number ? nil : face.number
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(face.name).font(.headline)
                        .foregroundStyle(face.stop ? Color.toolboxTint : Color.primary)
                    Spacer()
                    Text(verbatim: material).font(.subheadline).lineLimit(2)
                    Image(systemName: selected == face.number ? "chevron.up" : "chevron.down")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("曲率半径 \(radius)  ·  间距 \(depth)")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                if let semi = face.semiDiameter, maximum > 0 {
                    ProgressView(value: semi, total: maximum).progressViewStyle(.linear)
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(face.name)
        .accessibilityValue("\(material)，曲率半径 \(radius)，间距 \(depth)，半口径 \(OpticsDocument.number(face.semiDiameter))")
        .accessibilityHint(selected == face.number ? "收起详情" : "展开详情")
        .accessibilityIdentifier("optics-surface-" + String(face.number))
    }

    private func details(_ face: OpticsDocument.Surface) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("面型", value: face.kind.isEmpty ? "—" : face.kind)
            LabeledContent("半口径", value: OpticsDocument.number(face.semiDiameter))
            LabeledContent("圆锥系数", value: OpticsDocument.number(face.conic))
            if !face.label.isEmpty { Text(verbatim: face.label) }
        }
        .font(.subheadline).monospacedDigit().textSelection(.enabled)
    }

    private func original(_ doc: OpticsDocument, scroll: ScrollViewProxy) -> some View {
        Panel {
            if doc.sourcePages.count > 1 {
                ResponsiveRow {
                    Button("上一页") { page -= 1; scroll.scrollTo("optics-section", anchor: .top) }
                        .disabled(page == 0).frame(minHeight: 44)
                    Spacer()
                    Text("\(page + 1) / \(doc.sourcePages.count)").font(.footnote).monospacedDigit()
                    Spacer()
                    Button("下一页") { page += 1; scroll.scrollTo("optics-section", anchor: .top) }
                        .disabled(page + 1 >= doc.sourcePages.count).frame(minHeight: 44)
                }
            }
            if doc.sourcePages.indices.contains(page) {
                Text(verbatim: doc.sourcePages[page]).font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("optics-source")
            }
        }
    }

    private func receive(_ files: [ImportItem]) {
        guard files.count == 1, let file = files.first else { issue = "请一次选择一个光学文件。"; return }
        run("正在读取镜头面表…") {
            let (name, result) = try await OpticsDocument.load(file)
            try Task.checkCancellation()
            filename = name
            selected = nil
            page = 0
            source = false
            document = result
        }
    }

    private func run(_ label: String, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        issue = nil
        status = label
        work = Task { @MainActor in
            defer { work = nil }
            do { try await action() }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static let sample = """
    VERS 240101
    MODE SEQ
    NAME Coast 50
    UNIT MM
    ENPD 20
    WAVM 1 0.5876 1
    PWAV 1
    SURF 0
      CURV 0
      DISZ INFINITY
    SURF 1
      TYPE STANDARD
      STOP
      CURV 0.01923076923076923
      DISZ 4
      GLAS N-BK7
      DIAM 12
    SURF 2
      TYPE STANDARD
      CURV -0.01923076923076923
      DISZ 49
      DIAM 12
    SURF 3
      CURV 0
      DISZ 0
    """
    #endif
}
