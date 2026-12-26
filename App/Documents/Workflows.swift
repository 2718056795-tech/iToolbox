import SwiftUI
import UniformTypeIdentifiers

extension DocumentTool {
    static let stepGroups: [(title: String, tools: [DocumentTool])] = [
        ("PDF 格式转换", [.compose, .png, .jpg, .long, .word, .extractText, .searchable]),
        ("页面与压缩", [.merge, .split, .pages, .crop, .compress]),
        ("文字与表格", [.ocr, .table]),
        ("扫描与证件", [.filter, .cards]),
        ("水印与签名", [.watermark, .redact, .ink]),
        ("文件管理", [.rename, .zip, .unzip])
    ]

    var output: UTType? {
        switch self {
        case .compose, .compress, .merge, .split, .searchable, .pages, .crop, .watermark, .sign, .redact: return .pdf
        case .png, .long, .ink, .filter: return .png
        case .jpg: return .jpeg
        case .ocr, .extractText: return .plainText
        case .zip: return .zip
        case .word: return UTType(filenameExtension: "docx") ?? .data
        case .table: return .spreadsheet
        case .cards, .unzip, .store, .rename: return nil
        }
    }
    var terminal: Bool { [.pages, .table, .rename, .store, .cards].contains(self) }
}

struct Recipe: Identifiable, Codable {
    var id = UUID()
    var name: String
    var steps: [DocumentStep]
    static let examples = [
        Recipe(
            name: "照片报名材料",
            steps: [
                .init(tool: .compose), .init(tool: .compress, target: 2_000_000), .init(tool: .rename, text: "报名材料"),
            ]),
        Recipe(name: "合并与水印", steps: [.init(tool: .merge), .init(tool: .watermark, text: "仅供审阅")]),
        Recipe(
            name: "可搜索扫描件",
            steps: [.init(tool: .filter, style: .enhance), .init(tool: .compose), .init(tool: .searchable)]),
        Recipe(name: "表格核对与导出", steps: [.init(tool: .table)]),
        Recipe(name: "证件正反面", steps: [.init(tool: .cards, text: "仅供本次办理使用")]),
        Recipe(name: "图片识字转 Word", steps: [.init(tool: .compose, paper: .fit), .init(tool: .word, wordMode: .ocr)]),
    ]
    var failure: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || steps.isEmpty { return "请命名并添加步骤。" }
        for (i, step) in steps.enumerated() {
            if i > 0 {
                let prior = steps[i - 1].tool
                let accepts = step.tool.types
                if prior.terminal
                    || !(prior.output.map { type in accepts.contains { type.conforms(to: $0) } }
                        ?? accepts.contains(.data))
                {
                    return "第 \(i+1) 步无法接收上一步的结果。"
                }
            }
            if step.tool == .compress && step.target <= 0 { return "请设置压缩大小。" }
            if step.tool == .watermark && step.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "请填写水印。"
            }
            if step.tool == .rename && (try? DocumentDisk.safe(step.text)) == nil { return "请填写有效的文件名前缀。" }
        }
        return nil
    }
    var summary: String { steps.map { $0.tool.name }.joined(separator: " → ") }

    func run(_ input: [URL], folder: URL, progress: Progress) async throws -> DocumentProduct {
        if let failure { throw DocumentIssue(failure, "Invalid workflow") }
        var result = DocumentProduct(files: input)
        for (i, step) in steps.enumerated() {
            try PDFProcessor.check(progress)
            if step.tool == .rename { continue }
            guard result.files.allSatisfy({ step.tool.accepts($0) }) else { throw DocumentIssue.invalid }
            let out = try DocumentDisk.directory(folder.appending(path: "stage-\(i)"))
            progress.completedUnitCount = 0
            let previous = result
            if step.tool == .compress, i > 0, steps[i - 1].tool == .compose {
                // The preceding composer already used this byte limit, preserving source quality.
                continue
            }
            var configured = step
            if step.tool == .compose, i + 1 < steps.count, steps[i + 1].tool == .compress {
                configured.target = steps[i + 1].target
            }
            result = try await configured.run(previous.files, in: out, progress: progress)
            if previous.missed && result.target == 0 { result.misses = 1 }
            for file in result.files { try DocumentDisk.verify(file) }
        }
        return result
    }
}

struct WorkflowShelf: View {
    @State private var library = DocumentLibrary()
    @State private var saved = [Recipe]()
    @State private var draft: Recipe?
    @State private var error: String?
    @State private var removing: Recipe?
    private var file: URL {
        URL.applicationSupportDirectory.appending(path: "DocumentWorkflows").appending(path: "Recipes.json")
    }
    var body: some View {
        @Bindable var library = library
        List {
            if !saved.isEmpty {
                Section("我的工作流") {
                    ForEach(saved) { recipe in
                        entry(recipe).swipeActions { Button("删除", role: .destructive) { removing = recipe } }
                    }
                }
            }
            Section("从模板开始") {
                ForEach(Recipe.examples) { recipe in entry(recipe) }
            }
        }
        .navigationTitle("工作流")
        .sheet(item: $library.selection) { request in
            Composer(launch: request).environment(library)
        }
        .toolbar {
            Button("新建", systemImage: "plus") { draft = Recipe(name: "", steps: []) }
        }
        .sheet(item: $draft) { recipe in
            RecipeEditor(recipe: recipe) { changed in
                var next = saved
                if let i = next.firstIndex(where: { $0.id == changed.id }) {
                    next[i] = changed
                } else {
                    next.append(changed)
                }
                persist(next)
                draft = nil
            }
        }
        .confirmationDialog(
            "删除这条工作流？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("删除", role: .destructive) { persist(saved.filter { $0.id != item.id }) }
        }
        .onAppear {
            do {
                if DocumentDisk.fm.fileExists(atPath: file.path) {
                    saved = try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: file))
                }
            } catch { self.error = error.localizedDescription }
        }.problem($error)
    }
    private func persist(_ list: [Recipe]) {
        do {
            _ = try DocumentDisk.directory(URL.applicationSupportDirectory.appending(path: "DocumentWorkflows"))
            let data = try JSONEncoder().encode(list)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            saved = list
        } catch { self.error = error.localizedDescription }
    }
    private func entry(_ item: Recipe) -> some View {
        HStack {
            Button {
                var copy = item
                if !saved.contains(where: { $0.id == item.id }) { copy.id = UUID() }
                draft = copy
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).font(.headline)
                    Text(item.summary).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            Button {
                if let tool = item.steps.first?.tool { library.selection = DocumentLaunch(tool: tool, recipe: item) }
            } label: {
                Image(systemName: "play.circle.fill").font(.title).frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless).accessibilityLabel("运行" + item.name)
        }
    }
}
struct RecipeEditor: View {
    @State var recipe: Recipe
    let save: (Recipe) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("工作流名称", text: $recipe.name)
                Section {
                    ForEach($recipe.steps) { $step in
                        NavigationLink {
                            Form {
                                LabeledContent("输出", value: step.tool.output?.localizedDescription ?? "取决于内容")
                                if step.tool == .compose {
                                    Picker("纸张", selection: $step.paper) {
                                        ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
                                    }
                                    if step.paper != .fit { Toggle("横向", isOn: $step.horizontal) }
                                }
                                if step.tool == .compress {
                                    TextField("目标字节数", value: $step.target, format: .number).keyboardType(.numberPad)
                                    Text("单位为字节，1 MB = 1,000,000 字节。").font(.caption)
                                }
                                if step.tool == .rename { TextField("前缀", text: $step.text) }
                                ExtraOptions(step: $step)
                            }.navigationTitle(step.tool.name)
                        } label: {
                            Label(step.tool.name, systemImage: step.tool.symbol)
                        }
                    }
                    .onMove { recipe.steps.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { recipe.steps.remove(atOffsets: $0) }
                } header: {
                    HStack {
                        Text("处理步骤")
                        Spacer()
                        EditButton()
                    }
                }
                Menu {
                    ForEach(DocumentTool.stepGroups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.tools) { tool in
                                Button(tool.name, systemImage: tool.symbol) {
                                    recipe.steps.append(
                                        DocumentStep(
                                            tool: tool, target: tool == .compress ? 2_000_000 : 0,
                                            style: tool == .filter ? .enhance : .original,
                                            wordMode: tool == .word ? .mixed : nil))
                                }
                            }
                        }
                    }
                } label: {
                    Label("添加步骤", systemImage: "plus.circle")
                }
                if let message = recipe.failure {
                    Text(message).foregroundStyle(.secondary)
                } else {
                    Label("完成后预览、命名与分享", systemImage: "square.and.arrow.up").font(.footnote)
                }
            }
            .navigationTitle("编辑工作流")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save(recipe) }.disabled(recipe.failure != nil)
                }
            }
        }
    }
}
