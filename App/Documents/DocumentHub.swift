import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct DocumentHub: View {
    var history = false
    @Environment(\.scenePhase) private var phase
    @State private var library = DocumentLibrary()
    @State private var query = ""
    @State private var removing: DocumentRecord?
    @State private var clear = false
    @State private var grid = false
    @AppStorage("document.pinned") private var pinned = ""
    private var favorites: [DocumentTool] {
        pinned.split(separator: ",").compactMap { DocumentTool(rawValue: String($0)) }
    }
    private var matches: [DocumentTool] {
        DocumentTool.allCases.filter {
            query.isEmpty || ($0.info.0 + $0.info.1).localizedCaseInsensitiveContains(query)
        }
    }
    private var groups: [String] {
        matches.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    private var filtered: [DocumentRecord] {
        library.records.filter { record in
            query.isEmpty || record.names.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    var body: some View {
        @Bindable var library = library
        List {
            if history {
                if library.records.isEmpty {
                    ContentUnavailableView(
                        "还没有副本", systemImage: "folder",
                        description: Text("从文档工坊保存的结果会留在本机。"))
                } else if grid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 16) {
                        ForEach(filtered) { record in row(record) }
                    }
                } else {
                    ForEach(filtered) { record in
                        row(record).swipeActions {
                            Button("删除", role: .destructive) { removing = record }
                        }
                    }
                }
            } else {
                if query.isEmpty {
                    Section {
                        if VNDocumentCameraViewController.isSupported
                            && PermissionPurpose.has("NSCameraUsageDescription")
                        {
                            Button {
                                library.selection = DocumentLaunch(tool: .compose, scan: true)
                            } label: {
                                Label("扫描文稿", systemImage: "doc.viewfinder")
                            }
                        }
                        NavigationLink {
                            WorkflowShelf(library: library)
                        } label: {
                            Label("工作流", systemImage: "square.stack.3d.up")
                        }.accessibilityIdentifier("document-flows")
                        NavigationLink {
                            DocumentHub(history: true)
                        } label: {
                            Label("本地副本", systemImage: "folder")
                        }
                    }
                    if !favorites.isEmpty {
                        Section("常用") { ForEach(favorites) { toolRow($0) } }
                    }
                }
                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(matches.filter { $0.group == group }) { toolRow($0) }
                    }
                }
                if !filtered.isEmpty {
                    Section("最近保存") { ForEach(filtered.prefix(4)) { row($0) } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ToolboxBackdrop())
        .navigationTitle(history ? "本地副本" : "文档工坊")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: history ? "搜索文件" : "搜索工具和副本")
        .toolbar {
            if history {
                Button("导入", systemImage: "plus") { library.selection = DocumentLaunch(tool: .store) }
                Menu {
                    Button(grid ? "列表" : "网格", systemImage: grid ? "list.bullet" : "square.grid.2x2") { grid.toggle() }
                    Button("清除本地副本和签名", systemImage: "trash", role: .destructive) { clear = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $library.selection) { request in
            Composer(launch: request).environment(library)
        }
        .sheet(item: $library.viewing) { record in
            NavigationStack {
                ResultPreview(product: DocumentProduct(files: record.files), saved: record, name: "")
                    .toolbar { Button("完成") { library.viewing = nil } }
            }
        }
        .confirmationDialog(
            "永久移除本次处理的所有副本？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("删除副本", role: .destructive) { library.erase(item) }
        }
        .confirmationDialog("清除文档工坊的全部副本、处理记录和常用签名？此操作无法撤销。", isPresented: $clear, titleVisibility: .visible) {
            Button("全部清除", role: .destructive) { library.erase(nil) }
        }
        .problem($library.error)
        .task(id: phase) {
            guard phase == .active else { return }
            #if STANDALONE
                do { try await Repository.shared.receive() } catch { library.error = error.localizedDescription }
            #endif
            await library.reload()
        }
    }
    private func toolRow(_ tool: DocumentTool) -> some View {
        HStack {
            Button {
                library.selection = DocumentLaunch(tool: tool)
            } label: {
                Label {
                    Text(tool.name).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: tool.symbol).foregroundStyle(Color.toolboxTint)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("document-" + tool.rawValue)
            let active = favorites.contains(tool)
            Button {
                pinned = (active ? favorites.filter { $0 != tool } : favorites + [tool]).map(\.rawValue).joined(
                    separator: ",")
            } label: {
                Image(systemName: active ? "star.fill" : "star").foregroundStyle(
                    active ? Color.toolboxTint : Color.secondary
                )
                .frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel(active ? "取消常用" : "添加到常用")
        }
    }
    private func row(_ record: DocumentRecord) -> some View {
        Button {
            library.viewing = record
        } label: {
            HStack {
                if let first = record.files.first { Thumbnail(url: first) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.names.first ?? "").lineLimit(2).truncationMode(.middle)
                    Text(
                        (DocumentTool(rawValue: record.operation)?.name ?? "工作流") + " · "
                            + record.date.formatted(date: .numeric, time: .shortened)
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if record.names.count > 1 { Text("×\(record.names.count)") }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .contextMenu {
                ForEach(
                    DocumentTool.allCases.filter { tool in
                        tool != .store && record.files.allSatisfy { tool.accepts($0) }
                    }
                ) { tool in
                    Button(tool.name, systemImage: tool.symbol) {
                        library.selection = DocumentLaunch(tool: tool, files: record.files)
                    }
                }
                Button("删除副本", systemImage: "trash", role: .destructive) { removing = record }
            }
    }
}

extension DocumentTool {
    func accepts(_ file: URL) -> Bool {
        if types.contains(.data) { return true }
        guard let type = UTType(filenameExtension: file.pathExtension) else { return false }
        return types.contains { type.conforms(to: $0) }
    }
}
