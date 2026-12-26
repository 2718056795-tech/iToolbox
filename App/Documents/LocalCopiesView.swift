import SwiftUI
import UniformTypeIdentifiers

struct LocalCopiesView: View {
    @Environment(\.scenePhase) private var phase
    @State private var library = DocumentLibrary()
    @State private var query = ""
    @State private var removing: DocumentRecord?
    @State private var clear = false
    @State private var grid = false
    private var filtered: [DocumentRecord] {
        library.records.filter { record in
            query.isEmpty || record.names.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    var body: some View {
        @Bindable var library = library
        List {
            if query.isEmpty {
                Section {
                    ForEach([DocumentTool.rename, .zip, .unzip]) { tool in
                        Button {
                            library.selection = DocumentLaunch(tool: tool)
                        } label: {
                            Label(tool.name, systemImage: tool.symbol)
                        }.accessibilityIdentifier("document-" + tool.rawValue)
                    }
                }
            }
            if library.records.isEmpty {
                ContentUnavailableView("还没有副本", systemImage: "folder",
                    description: Text("点右上角导入，或在处理后选择保存副本。"))
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                Section("处理记录") {
                    if grid {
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
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ToolboxBackdrop())
        .navigationTitle("本地副本")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索文件")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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
        .confirmationDialog("清除全部本地副本、处理记录和常用签名？此操作无法撤销。", isPresented: $clear, titleVisibility: .visible) {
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
