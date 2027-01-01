import PDFKit
import SwiftUI

struct RedactionOptions: View {
    @Binding var step: DocumentStep
    let files: [URL]
    @State private var fileIndex = 0
    @State private var checkingNumbers = false

    private var inputIssue: String? {
        do {
            _ = try RedactionPlan.phrases(step.text)
            return nil
        } catch { return error.localizedDescription }
    }

    var body: some View {
        Section {
            if files.count == 1, let file = files.first {
                Button {
                    checkingNumbers = true
                } label: {
                    Label(tr("查找敏感号码", "Find sensitive numbers"), systemImage: "text.magnifyingglass")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("redact-suggest")
                .sheet(isPresented: $checkingNumbers) {
                    RedactionSelection(file: file, entered: $step.text).id(file)
                }
            }
            TextField(tr("每行一段要去掉的文字", "One phrase per line"), text: $step.text, axis: .vertical)
                .lineLimit(3...6)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .privacySensitive()
                .accessibilityIdentifier("pdf-redact-text")
            Text(tr("每行一条，最多 \(PDFRedaction.phrasesLimit) 条，每条最多 \(PDFRedaction.lengthLimit) 个字符。每份文件须全部命中，合计不超过 \(PDFRedaction.matchLimit) 处。",
                    "One phrase per line, up to \(PDFRedaction.phrasesLimit) phrases of \(PDFRedaction.lengthLimit) characters each. Each file must match every phrase, with at most \(PDFRedaction.matchLimit) hits."))
                .font(.footnote).foregroundStyle(.secondary)
            if files.isEmpty, let inputIssue { Text(inputIssue).foregroundStyle(Color.toolboxDanger) }
            Toggle(tr("手动框选一块区域", "Cover one manual area"), isOn: $step.redactManual)
            if files.count > 1 {
                Picker(tr("核对文件", "Review file"), selection: $fileIndex) {
                    ForEach(files.indices, id: \.self) { i in Text(files[i].lastPathComponent).tag(i) }
                }
                Text(tr("同一个框和页码将用于所有文件，请逐份核对。",
                        "The same box and page number apply to every file. Check each file.")).font(.footnote)
            }
            if let file = files.indices.contains(fileIndex) ? files[fileIndex] : files.first {
                RedactionPreview(step: $step, file: file).id(file)
            } else if step.redactManual {
                Stepper(tr("页码", "Page") + " \(step.page)", value: $step.page, in: 1...PDFBook.limit)
            }
            if step.redactManual {
                slider(tr("水平", "X"), $step.redactX, 0...0.98)
                slider(tr("垂直", "Y"), $step.redactY, 0...0.98)
                slider(tr("宽度", "Width"), $step.redactW, 0.02...1)
                slider(tr("高度", "Height"), $step.redactH, 0.02...1)
            }
        } header: {
            Text(tr("涂黑脱敏", "Redaction"))
        } footer: {
            Text(tr("仅导出各页可见区域。涂黑页变为图片。关键词按文字层定位，其他页用识字重建搜索文字。识字可能出错，请逐页核对后再分享。",
                    "Only visible page areas are exported. Marked pages become images. Keyword mode uses the text layer and rebuilds search text on other pages with OCR. Review every page before sharing."))
        }
        .onChange(of: files) { fileIndex = 0; checkingNumbers = false }
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name)
            Slider(value: value, in: range).accessibilityLabel(name)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit()
        }.frame(minHeight: 44)
    }
}

private struct RedactionPreview: View {
    @Binding var step: DocumentStep
    let file: URL
    @State private var plan: RedactionPlan?
    @State private var failure: String?
    @State private var page = 1
    @State private var original = false

    private var issue: String? {
        guard let plan else { return failure }
        do {
            _ = try plan.validatedMarks(step)
            return nil
        } catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let plan {
                ForEach(plan.hits.indices, id: \.self) { i in
                    let hit = plan.hits[i]
                    LabeledContent(hit.phrase, value: "\(hit.count)").privacySensitive()
                        .foregroundStyle(hit.count == 0 ? Color.toolboxDanger : Color.primary)
                }
                if !plan.unsearchable.isEmpty && plan.hits.isEmpty {
                    Text(tr("无文字层，请手动核对页码", "No text layer. Review pages manually")
                         + " " + plan.unsearchable.map(String.init).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Stepper(tr("预览", "Preview") + " \(page) / \(plan.layouts.count)", value: $page,
                        in: 1...plan.layouts.count)
                if step.redactManual {
                    Button(tr("在本页框选", "Use this page") + " · " + tr("当前第 \(step.page) 页", "Box on page \(step.page)")) {
                        step.page = page
                        original = false
                    }.buttonStyle(.borderless)
                    Text(tr("在预览上拖动即可重新框选并替换原区域。", "Drag on the preview to replace the manual box."))
                        .font(.footnote)
                }
                Toggle(tr("查看原页", "Show original"), isOn: $original)
                if plan.layouts.indices.contains(page - 1) {
                    RedactionCanvas(step: $step, file: file, page: page, plan: plan, original: original)
                        .id(page)
                }
            } else if failure == nil {
                ProgressView()
            }
            if let issue { Text(issue).font(.footnote).foregroundStyle(Color.toolboxDanger) }
        }
        .task(id: step.text) {
            plan = nil
            failure = nil
            let text = step.text
            do {
                _ = try RedactionPlan.phrases(text)
                try await Task.sleep(for: .milliseconds(280))
                let result = try await Self.load(file, text: text)
                try Task.checkCancellation()
                plan = result
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    nonisolated private static func load(_ file: URL, text: String) async throws -> RedactionPlan {
        _ = try PDFProcessor.inspect(file, name: file.lastPathComponent)
        guard let doc = PDFDocument(url: file) else { throw DocumentIssue.invalid }
        return try RedactionPlan(doc, text: text, progress: Progress(totalUnitCount: 1))
    }
}

private struct RedactionCanvas: View {
    @Binding var step: DocumentStep
    let file: URL
    let page: Int
    let plan: RedactionPlan
    let original: Bool
    @State private var image: UIImage?
    @State private var failure: String?
    @GestureState private var drag: CGRect? = nil

    var body: some View {
        let size = plan.layouts[page - 1].pixels.size
        Group {
            if let image {
                Image(uiImage: image).resizable()
                    .aspectRatio(size.width / size.height, contentMode: .fit)
                    .overlay {
                        GeometryReader { geo in
                            if !original {
                                let scale = geo.size.width / size.width
                                ForEach(plan.marks[page - 1].indices, id: \.self) { i in
                                    box(plan.marks[page - 1][i], scale: scale)
                                }
                                if let drag {
                                    box(drag, scale: 1).opacity(0.7)
                                } else if step.page == page, let rect = try? plan.manualBox(step) {
                                    box(rect, scale: scale)
                                }
                            }
                            if step.redactManual && !original {
                                Color.clear.contentShape(Rectangle())
                                    .gesture(selection(in: geo.size))
                            }
                        }
                    }
                    .accessibilityIdentifier("pdf-redact-preview")
            } else if let failure {
                Text(failure).foregroundStyle(Color.toolboxDanger)
            } else { ProgressView() }
        }
        .task {
            do {
                let result = try await Self.render(file, page: page)
                if !Task.isCancelled { image = result }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private func box(_ rect: CGRect, scale: CGFloat) -> some View {
        Rectangle().fill(.black).frame(width: rect.width * scale, height: rect.height * scale)
            .position(x: rect.midX * scale, y: rect.midY * scale)
    }

    private func selection(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2).updating($drag) { value, current, _ in
            let a = value.startLocation, b = value.location
            current = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                .intersection(CGRect(origin: .zero, size: size))
        }.onEnded { value in
            guard size.width > 0, size.height > 0 else { return }
            let a = value.startLocation, b = value.location
            let x = max(0, min(0.98, min(a.x, b.x) / size.width))
            let y = max(0, min(0.98, min(a.y, b.y) / size.height))
            step.page = page
            step.redactX = x
            step.redactY = y
            step.redactW = min(1 - x, max(0.02, max(a.x, b.x) / size.width - x))
            step.redactH = min(1 - y, max(0.02, max(a.y, b.y) / size.height - y))
        }
    }

    nonisolated private static func render(_ file: URL, page: Int) async throws -> UIImage {
        guard let pdf = CGPDFDocument(file as CFURL), let ref = pdf.page(at: page),
              let cg = PDFRaster.png.render(ref) else { throw DocumentIssue.invalid }
        return UIImage(cgImage: cg)
    }
}
