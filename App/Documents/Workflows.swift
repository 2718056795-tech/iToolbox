import SwiftUI
import UniformTypeIdentifiers

extension DocumentTool {
    static let stepGroups: [(title: String, tools: [DocumentTool])] = [
        ("PDF 格式转换", [.compose, .png, .jpg, .long, .word, .extractText, .searchable]),
        ("页面与压缩", [.merge, .split, .pages, .crop, .compress]),
        ("排版与打印", DocumentTool.pageLayoutTools),
        ("文字与表格", [.ocr, .table, .barcodes]),
        ("扫描与证件", [.filter, .cards]),
        ("水印与签名", [.watermark, .redact, .ink]),
        ("文件管理", [.rename, .zip, .unzip])
    ]

    var output: UTType? {
        switch self {
        case .compose, .compress, .merge, .split, .searchable, .pages, .crop, .watermark, .sign, .redact,
             .insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven: return .pdf
        case .png, .long, .ink, .filter: return .png
        case .jpg: return .jpeg
        case .ocr, .extractText, .barcodes: return .plainText
        case .zip: return .zip
        case .word: return UTType(filenameExtension: "docx") ?? .data
        case .table: return .spreadsheet
        case .cards, .unzip, .store, .rename: return nil
        }
    }
    var terminal: Bool { [.pages, .table, .rename, .store, .cards].contains(self) }
}

extension DocumentStep {
    /// Only check parameters that are independent of the selected input.
    /// Page counts and the actual fit of each title are checked by the engine.
    var recipeIssue: String? {
        switch tool {
        case .compress:
            if target <= 0 { return tr("请设置压缩大小。", "Choose a positive target size.") }
        case .watermark:
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return tr("请填写水印。", "Enter watermark text.")
            }
        case .rename:
            if (try? DocumentDisk.safe(text)) == nil { return tr("请填写有效的文件名前缀。", "Enter a valid filename prefix.") }
            if !(1...999_999).contains(sequenceStart) {
                return tr("请设置 1 至 999999 之间的起始序号。", "Choose a start number between 1 and 999999.")
            }
        case .runningTitle:
            do { _ = try PrintLayout.titles(layout) }
            catch let problem as PrintLayout.Issue { return problem.message }
            catch { return error.localizedDescription }
        case .redact:
            if !redactManual && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return tr("请输入要涂黑的文字，或选用手动框选。", "Enter text to redact or select a manual area.")
            }
        default: break
        }
        return nil
    }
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
            if let issue = step.recipeIssue { return issue }
        }
        return nil
    }
    var summary: String { steps.map { $0.tool.name }.joined(separator: " → ") }

    /// Kept only in the presenting editor, never serialized in a recipe.
    /// Previous outputs are protected by the same session as the input copies.
    struct Interruption: Identifiable, LocalizedError {
        let id = UUID()
        let recipe: Recipe
        let index: Int
        let inputs: [URL]
        let earlierMiss: Bool
        let reason: String
        var archiveTree: ArchiveEngine.Tree? = nil
        var pageSources: PageSources?
        var jobs = [DocumentJob]()
        // A thrown Swift error may be bridged and retained beyond its catch.
        // Until a session actually accepts the checkpoint it must only borrow
        // the writer's references. The error is not the owner of any folder.
        var borrowed = [DocumentJobScope.Scope]()

        mutating func retainInputs(from candidates: [DocumentJob]) {
            let owners = candidates + borrowed.compactMap(\.job)
            borrowed.removeAll()
            for job in owners where inputs.contains(where: job.contains) && !jobs.contains(where: { $0 === job }) {
                jobs.append(job)
            }
        }

        var step: DocumentStep { recipe.steps[index] }
        var errorDescription: String? {
            tr("第 \(index + 1) 步「\(step.tool.name)」未完成。", "Step \(index + 1) failed (\(step.tool.name)).")
                + " " + reason
        }

        func resume(_ replacement: DocumentStep, folder: URL, progress: Progress) async throws -> DocumentProduct {
            guard step.id == replacement.id, step.tool == replacement.tool else { throw DocumentIssue.invalid }
            var updated = recipe
            updated.steps[index] = replacement
            return try await updated.run(inputs, folder: folder, progress: progress, from: index,
                                         missed: earlierMiss, archiveTree: archiveTree,
                                         sources: pageSources, inputJobs: jobs)
        }
    }

    func run(_ input: [URL], folder: URL, progress: Progress) async throws -> DocumentProduct {
        try await run(input, folder: folder, progress: progress, from: 0, missed: false)
    }

    private func run(_ input: [URL], folder: URL, progress: Progress, from start: Int, missed: Bool,
                     archiveTree: ArchiveEngine.Tree? = nil, sources: PageSources? = nil,
                     inputJobs: [DocumentJob] = []) async throws -> DocumentProduct {
        if let failure { throw DocumentIssue(failure, "Invalid workflow") }
        guard !input.isEmpty, steps.indices.contains(start) else { throw DocumentIssue.invalid }
        try PDFProcessor.check(progress)
        var result = DocumentProduct(files: input, earlierMiss: missed,
                                     pageSources: sources ?? PageSources(originals: input))
        result.retainInputs(from: inputJobs)
        var stages = [URL]()
        var tree = archiveTree
        progress.totalUnitCount = Int64(steps.count)
        progress.completedUnitCount = Int64(start)
        for i in start..<steps.count {
            try PDFProcessor.check(progress)
            let step = steps[i]
            if step.tool == .rename || (step.tool == .compress && i > 0 && steps[i - 1].tool == .compose) {
                // Naming happens on publish. A composer immediately followed by
                // compression has already applied the requested byte limit.
                progress.completedUnitCount += 1
                continue
            }
            let stage = folder.appending(path: "stage-\(i)-\(UUID().uuidString)")
            let previous = result
            let previousTree = tree
            do {
                guard previous.files.allSatisfy({ step.tool.accepts($0) }) else { throw DocumentIssue.invalid }
                let out = try DocumentDisk.directory(stage)
                var configured = step
                if step.tool == .compose, i + 1 < steps.count, steps[i + 1].tool == .compress {
                    configured.target = steps[i + 1].target
                }
                let child = Progress(totalUnitCount: 1)
                progress.addChild(child, withPendingUnitCount: 1)
                // Only a direct ZIP round trip has a verified directory tree.
                // Other steps operate on files and must not inherit old paths.
                tree = nil
                if step.tool == .unzip, i + 1 < steps.count, steps[i + 1].tool == .zip {
                    let batch = try ArchiveEngine.extractBatch(previous.files, into: out, progress: child)
                    result = batch.product
                    tree = batch.tree
                } else if step.tool == .zip, i > 0, steps[i - 1].tool == .unzip {
                    guard let previousTree else { throw DocumentIssue.invalid }
                    let files = try ArchiveEngine.pack(previous.files, into: out, progress: child, tree: previousTree)
                    result = DocumentProduct(files: files)
                } else {
                    result = try await configured.run(previous.files, in: out, progress: child,
                                                      sources: previous.pageSources)
                }
                if previous.missed { result.earlierMiss = true }
                for file in result.files { try DocumentDisk.verify(file) }
                try PDFProcessor.check(progress)
                result.retainInputs(from: inputJobs)
                // Only retire stages made by this invocation, and only after
                // the next step has verified its files. A retry's inputs can
                // belong to an independently held checkpoint in this folder.
                stages.append(stage)
                let paths = result.referencedFiles
                stages.removeAll { candidate in
                    let directory = candidate.pathComponents
                    guard !paths.contains(where: { $0.pathComponents.starts(with: directory) }) else { return false }
                    DocumentDisk.clean(candidate)
                    return true
                }
                if child.completedUnitCount < child.totalUnitCount {
                    child.completedUnitCount = child.totalUnitCount
                }
            } catch {
                DocumentDisk.clean(stage)
                if error is CancellationError || progress.isCancelled || Task.isCancelled { throw CancellationError() }
                var failure = Interruption(recipe: self, index: i, inputs: previous.files, earlierMiss: previous.missed,
                                           reason: error.localizedDescription, archiveTree: previousTree,
                                           pageSources: previous.pageSources)
                failure.borrowed = previous.jobs.map(DocumentJobScope.Scope.init)
                throw failure
            }
        }
        try PDFProcessor.check(progress)
        progress.completedUnitCount = progress.totalUnitCount
        return result
    }
}

struct WorkflowShelf: View {
    @State private var library = DocumentLibrary()
    @State private var store = WorkflowStore(
        file: URL.applicationSupportDirectory.appending(path: "DocumentWorkflows").appending(path: "Recipes.json"))
    @State private var draft: Recipe?
    @State private var error: String?
    @State private var removing: Recipe?
    var body: some View {
        @Bindable var library = library
        List {
            if let issue = store.issue {
                Section {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Button(tr("重新加载工作流", "Reload Workflows")) { store.reload() }
                }
            }
            if !store.recipes.isEmpty {
                Section("我的工作流") {
                    ForEach(store.recipes) { recipe in
                        entry(recipe).swipeActions {
                            if store.canWrite { Button("删除", role: .destructive) { removing = recipe } }
                        }
                    }
                }
            }
            Section("从模板开始") {
                ForEach(Recipe.examples) { recipe in entry(recipe) }
            }
            Section { DocumentIntentsHelp() }
        }
        .toolboxList()
        .navigationTitle("工作流")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $library.selection) { request in
            Composer(launch: request).environment(library)
        }
        .toolbar {
            Button("新建", systemImage: "plus") { draft = Recipe(name: "", steps: []) }
                .disabled(!store.canWrite)
        }
        .sheet(item: $draft) { recipe in
            RecipeEditor(recipe: recipe) { changed in
                try store.save(changed)
                draft = nil
            }
        }
        .alert(
            "删除这条工作流？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { item in
            Button("删除", role: .destructive) {
                do { try store.remove(item.id) }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear { if draft == nil && removing == nil { store.reload() } }
        .problem($error)
    }
    private func entry(_ item: Recipe) -> some View {
        let lead = item.steps.first?.tool
        let owner = lead.map { Tool.owner(of: $0) }
        return HStack(spacing: 14) {
            Button {
                var copy = item
                if !store.recipes.contains(where: { $0.id == item.id }) { copy.id = UUID() }
                draft = copy
            } label: {
                HStack(spacing: 14) {
                    CategoryIcon(symbol: lead?.symbol ?? "square.stack.3d.up",
                                 category: owner?.category ?? .slate)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(item.summary)
                            .font(.subheadline)
                            .foregroundStyle(Color.toolboxDetail)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canWrite)
            Button {
                if let tool = item.steps.first?.tool { library.selection = DocumentLaunch(tool: tool, recipe: item) }
            } label: {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.toolboxTint)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).accessibilityLabel("运行" + item.name)
        }
        .padding(.vertical, 2)
    }
}
struct RecipeEditor: View {
    @State var recipe: Recipe
    let save: (Recipe) throws -> Void
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("工作流名称", text: $recipe.name)
                Section {
                    ForEach($recipe.steps) { $step in
                        NavigationLink {
                            Form {
                                RecipeStepOptions(step: $step)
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
                    Button("保存") {
                        do { try save(recipe) }
                        catch { self.error = error.localizedDescription }
                    }.disabled(recipe.failure != nil)
                }
            }
            .problem($error)
        }
    }
}

struct RecipeStepOptions: View {
    @Binding var step: DocumentStep
    var files: [URL] = []

    var body: some View {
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
        ExtraOptions(step: $step, files: files)
    }
}

/// Changes made here apply to this run only. Closing leaves the selected
/// source files in place so a different file can be chosen instead.
struct WorkflowRecovery: View {
    let failure: Recipe.Interruption
    @State private var step: DocumentStep
    let resume: (DocumentStep) -> Void
    @Environment(\.dismiss) private var dismiss

    init(failure: Recipe.Interruption, resume: @escaping (DocumentStep) -> Void) {
        self.failure = failure
        _step = State(initialValue: failure.step)
        self.resume = resume
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: failure.reason)
                    Label(tr("已完成 \(failure.index) 步，本次重试沿用这些结果。",
                             "\(failure.index) steps complete. Retry reuses their outputs."),
                          systemImage: "arrow.clockwise")
                    .font(.footnote).foregroundStyle(.secondary)
                }
                RecipeStepOptions(step: $step, files: failure.inputs)
                if let issue = step.recipeIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
                Text(tr("调整仅用于本次运行。需要换文件时，请返回重新选择。",
                        "Changes apply to this run only. Go back to choose different files."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(tr("第 \(failure.index + 1) 步 · ", "Step \(failure.index + 1) · ") + step.tool.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("返回", "Back")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("重试", "Retry")) { resume(step) }.disabled(step.recipeIssue != nil)
                        .accessibilityIdentifier("workflow-retry")
                }
            }
        }
    }
}
