import SwiftUI

struct NoteMindMapPanel: View {
    @ObservedObject var session: NotesSession
    let dismissKeyboard: () -> Void
    let revealGraph: () -> Void
    @State private var expanded = false
    @State private var source = ""
    @State private var map: NoteMindMap?
    @State private var page = 0
    @State private var folded = Set<Int>()
    @State private var editing: NoteMindMap.Node?
    @State private var modified = false
    @State private var replace = false

    var body: some View {
        Panel {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if let map {
                        contents(map, diagram: map.diagram(page: page, folded: folded))
                    } else if !session.busy {
                        Text("按当前笔记的标题、列表和时间轴生成，原文保持不变。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("生成思维导图", action: build).frame(minHeight: 44)
                            .disabled(session.draft.isEmpty)
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("思维导图", systemImage: "arrow.triangle.branch")
                    .font(.headline).frame(minHeight: 44)
                    .accessibilityIdentifier("notes-mind-map")
            }
        }
        .onChange(of: expanded) {
            guard expanded else { return }
            dismissKeyboard()
            if map == nil && !session.draft.isEmpty { build() }
        }
        .sheet(item: $editing) { node in
            MindMapEditor(node: node) { title in
                try map?.rename(node.id, to: title)
                modified = true
                editing = nil
            }
        }
        .confirmationDialog("重新生成会替换导图中修改过的文字。笔记原文会保留。", isPresented: $replace,
                            titleVisibility: .visible) {
            Button("替换导图", role: .destructive, action: build)
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder private func contents(_ map: NoteMindMap, diagram: NoteMindMap.Diagram) -> some View {
        if session.draft != source {
            Label("笔记已改动，下方仍是之前的导图。", systemImage: "exclamationmark.circle")
                .font(.subheadline)
        }
        ResponsiveRow {
            Text("\(map.nodes.count) 个节点").monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if modified || session.draft != source {
                Button("重新生成") {
                    if modified { replace = true }
                    else { build() }
                }
                .disabled(session.draft.isEmpty)
                .frame(minHeight: 44)
            }
            if !folded.isEmpty {
                Button("全部展开") { folded.removeAll(); page = 0 }
                    .frame(minHeight: 44)
            }
        }
        .font(.subheadline.weight(.medium))
        Text("左右滑动查看分支，点箭头收起或展开。点节点可查看全文和修改文字，笔记原文不变。")
            .font(.footnote).foregroundStyle(.secondary)
        ScrollView(.horizontal) {
            MindMapGraph(map: map, diagram: diagram, folded: folded, edit: { editing = $0 }, toggle: { id in
                if !folded.insert(id).inserted { folded.remove(id) }
                page = map.diagram(page: diagram.page, folded: folded).page
            })
            .padding(.vertical, 12)
        }
        .scrollIndicators(.visible)
        .privacySensitive()
        // The disclosure is the last panel below a scrollable text editor.
        // Reveal the graph after it has a layout, not while the note loads.
        .task {
            await Task.yield()
            if !Task.isCancelled { revealGraph() }
        }
        if diagram.pageCount > 1 {
            ResponsiveRow {
                Button("上一页") { page = diagram.page - 1 }.disabled(diagram.page == 0)
                    .frame(minHeight: 44)
                Spacer()
                Text("\(diagram.page + 1) / \(diagram.pageCount)").monospacedDigit()
                    .accessibilityLabel("第 \(diagram.page + 1) 页，共 \(diagram.pageCount) 页")
                Spacer()
                Button("下一页") { page = diagram.page + 1 }.disabled(diagram.page + 1 >= diagram.pageCount)
                    .frame(minHeight: 44)
            }
            .font(.subheadline)
        }
        Divider()
        Text("OPML 保留全部节点，可导入支持该格式的导图软件。图片只含当前页，长文字会缩略。离开笔记前请先导出。")
            .font(.footnote).foregroundStyle(.secondary)
        Button { share(map, diagram: diagram, image: false) } label: {
            Label("导出完整 OPML", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .accessibilityIdentifier("mind-map-opml")
        Button { share(map, diagram: diagram, image: true) } label: {
            Label("导出本页 PNG", systemImage: "photo")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("mind-map-image")
    }

    private func build() {
        dismissKeyboard()
        let text = session.draft
        let title = session.title
        session.run("正在整理导图…") { _ in
            let next = try await NoteMindMap.make(text, title: title)
            try Task.checkCancellation()
            source = text
            map = next
            modified = false
            page = 0
            folded.removeAll()
        }
    }

    private func share(_ map: NoteMindMap, diagram: NoteMindMap.Diagram, image: Bool) {
        dismissKeyboard()
        session.run("正在导出导图…") { _ in
            let folder = try MediaFolder()
            let file: URL
            if image {
                let view = MindMapGraph(map: map, diagram: diagram, folded: folded)
                    .padding(24)
                    .background(Color.toolboxCanvas)
                    .environment(\.colorScheme, .light)
                    .environment(\.dynamicTypeSize, .large)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let data = renderer.uiImage?.pngData(), !data.isEmpty else {
                    throw MediaFailure("导图图片生成失败，请先收起部分分支。")
                }
                file = folder.url.appendingPathComponent("思维导图_\(diagram.page + 1).png")
                try data.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
                guard try Data(contentsOf: file) == data else { throw ImportFailure.writing }
            } else {
                file = try await map.export(into: folder.url)
            }
            try Task.checkCancellation()
            session.share = NoteExport(folder: folder, url: file)
        }
    }
}

/// Use the same geometry for the interactive map and its image. PNG contains
/// text and vector strokes only, with no native button snapshots.
private struct MindMapGraph: View {
    let map: NoteMindMap
    let diagram: NoteMindMap.Diagram
    let folded: Set<Int>
    let edit: ((NoteMindMap.Node) -> Void)?
    let toggle: ((Int) -> Void)?
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 140
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 68
    private var cardWidth: CGFloat { max(132, width) }
    private var cardHeight: CGFloat { max(60, height) }
    private let gap: CGFloat = 32
    private let spacing: CGFloat = 16

    init(map: NoteMindMap, diagram: NoteMindMap.Diagram, folded: Set<Int>,
         edit: ((NoteMindMap.Node) -> Void)? = nil, toggle: ((Int) -> Void)? = nil) {
        self.map = map
        self.diagram = diagram
        self.folded = folded
        self.edit = edit
        self.toggle = toggle
    }

    private func center(_ block: NoteMindMap.Diagram.Block) -> CGPoint {
        CGPoint(x: CGFloat(block.column) * (cardWidth + gap) + cardWidth / 2,
                y: CGFloat(block.row) * (cardHeight + spacing) + cardHeight / 2)
    }

    private func accent(_ block: NoteMindMap.Diagram.Block) -> Color {
        switch block.branch {
        case 1: return .blue
        case 2: return .orange
        case 3: return .indigo
        default: return .toolboxTint
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(diagram.blocks) { block in
                if let parent = diagram.blocks.first(where: { $0.id == block.parent }) {
                    Path { path in
                        let from = center(parent)
                        let to = center(block)
                        let mid = (from.x + to.x) / 2
                        path.move(to: CGPoint(x: from.x + cardWidth / 2, y: from.y))
                        path.addCurve(to: CGPoint(x: to.x - cardWidth / 2, y: to.y),
                                      control1: CGPoint(x: mid, y: from.y), control2: CGPoint(x: mid, y: to.y))
                    }
                    .stroke(accent(block).opacity(0.65), lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                card(block, node: map.nodes[block.id])
                    .position(center(block))
            }
        }
        .frame(width: CGFloat(diagram.columns) * (cardWidth + gap) - gap,
               height: CGFloat(diagram.rows) * (cardHeight + spacing) - spacing)
        .padding(.horizontal, 2)
    }

    private func card(_ block: NoteMindMap.Diagram.Block, node: NoteMindMap.Node) -> some View {
        let root = node.id == 0
        let tint = accent(block)
        let label = Text(verbatim: String(node.title.prefix(144)))
            .font(.subheadline.weight(root ? .semibold : .medium)).lineLimit(3)
            .multilineTextAlignment(.leading)
            .padding(.leading, 12).padding(.trailing, node.children.isEmpty || edit == nil ? 12 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 0) {
            if let edit {
                Button { edit(node) } label: { label }
                    .accessibilityIdentifier("mind-map-node-\(node.id)")
                    .accessibilityLabel(Text(verbatim: node.title))
                    .accessibilityHint("查看或编辑节点")
            } else {
                label
            }
            if let toggle, !node.children.isEmpty {
                let closed = folded.contains(node.id)
                Button { toggle(node.id) } label: {
                    Image(systemName: closed ? "chevron.right" : "chevron.down")
                        .font(.caption.bold())
                        .frame(width: 44, height: cardHeight)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("mind-map-toggle-\(node.id)")
                .accessibilityLabel(closed ? "展开分支" : "收起分支")
                .accessibilityValue("\(node.children.count) 个子节点")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(root ? Color.white : Color.primary)
        .frame(width: cardWidth, height: cardHeight)
        .background(root ? Color.toolboxAction : tint.opacity(0.10), in: shape)
        .overlay { shape.strokeBorder(tint.opacity(0.38), lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct MindMapEditor: View {
    let node: NoteMindMap.Node
    let save: (String) throws -> Void
    @State private var title: String
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    init(node: NoteMindMap.Node, save: @escaping (String) throws -> Void) {
        self.node = node
        self.save = save
        _title = State(initialValue: node.title)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $title)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .panelSurface()
                    .privacySensitive()
                    .accessibilityIdentifier("mind-map-editor")
                Text(issue ?? "仅修改导图中的节点，原笔记会保留。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
            .background(ToolboxBackdrop())
            .navigationTitle(node.id == 0 ? "编辑中心主题" : "编辑节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        do { try save(title) }
                        catch { issue = error.localizedDescription }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("mind-map-done")
                }
            }
        }
        .tint(Color.toolboxTint)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(title != node.title)
    }
}
