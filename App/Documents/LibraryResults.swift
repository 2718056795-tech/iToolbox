import SwiftUI

// Serialize the expensive reads independently of the repository's manifest writes.
// The calling SwiftUI task owns cancellation, including when a filter changes.
actor LibraryReader {
    static let shared = LibraryReader()

    func search(_ files: [LibraryFile], query: String, scope: LibrarySearch.Scope,
                progress: Progress) throws -> LibrarySearch.Report {
        try LibrarySearch.search(files, query: query, scope: scope, progress: progress)
    }

    func duplicates(_ files: [LibraryFile], progress: Progress) throws -> LibraryDuplicates.Report {
        try LibraryDuplicates.scan(files, progress: progress)
    }
}

@MainActor @Observable final class LibraryJob<Value: Sendable> {
    private(set) var progress = Progress(totalUnitCount: 1)
    private(set) var result: Value?
    private(set) var stopped = false
    private(set) var attempt = 0
    private(set) var failed = false

    func stop() {
        progress.cancel()
        stopped = true
    }

    func retry() { attempt += 1 }

    func run(count: Int, operation: (Progress) async throws -> Value) async {
        guard !Task.isCancelled else { return }
        progress.cancel()
        let current = Progress(totalUnitCount: Int64(max(count, 1)))
        progress = current
        result = nil
        stopped = false
        failed = false
        guard count > 0 else { return }
        do {
            let value = try await operation(current)
            guard current === progress, !current.isCancelled, !Task.isCancelled else { return }
            result = value
        } catch {
            guard current === progress, !Task.isCancelled else { return }
            stopped = true
            failed = !(error is CancellationError)
        }
    }
}

private struct LibraryProgress<Value: Sendable>: View {
    let job: LibraryJob<Value>
    let title: String

    var body: some View {
        HStack(spacing: 16) {
            if job.stopped {
                Text(job.failed ? tr("读取失败", "Read failed") : tr("已停止", "Stopped"))
                Spacer()
                Button(tr("重试", "Try Again")) { job.retry() }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                    ProgressView(job.progress)
                }
                Button(tr("停止", "Stop")) { job.stop() }
            }
        }
        .buttonStyle(.borderless)
    }
}

struct LibrarySearchResults: View {
    @Environment(DocumentLibrary.self) private var library
    let job: LibraryJob<LibrarySearch.Report>
    let scope: LibrarySearch.Scope
    let grid: Bool
    let recent: Bool

    var body: some View {
        Section {
            if let result = job.result {
                if result.skippedPages > 0 {
                    Label(tr("未检索完整。已跳过 \(result.skippedPages) 页 PDF，可能含遮挡、裁切、隐藏文字或无法安全读取。",
                             "Partial search. Skipped \(result.skippedPages) PDF pages that may be covered, cropped, hidden or unsafe to read."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if result.hits.isEmpty {
                    ContentUnavailableView(tr("没有匹配的副本", "No Matching Copies"), systemImage: "magnifyingglass")
                } else {
                    LibraryRows(hits: result.hits.compactMap { hit in
                        library.byID[hit.id].map { LibrarySearch.Hit(file: $0, match: hit.match) }
                    }, grid: grid, recent: recent)
                }
            } else {
                LibraryProgress(job: job, title: tr("正在搜索本地副本", "Searching local copies"))
            }
        } header: {
            if let result = job.result {
                Text(tr("匹配 \(result.hits.count) 份", "Matches · \(result.hits.count)"))
            }
        } footer: {
            if scope != .details {
                VStack(alignment: .leading, spacing: 6) {
                    if let result = job.result, result.unsupported + result.unreadable + result.noText > 0 {
                        Text(tr("未检索正文 · 格式不支持 \(result.unsupported) · 无文字层 \(result.noText) · 受限、超限或读取失败 \(result.unreadable)",
                                "Text skipped · unsupported \(result.unsupported) · no text layer \(result.noText) · restricted, over limit or unreadable \(result.unreadable)"))
                    }
                    Text(tr("仅搜索 PDF 可复制文字层（128 MB、\(PDFBook.limit) 页以内，不做 OCR）、TXT 和 Markdown（4 MB 以内）、DOCX 正文和表格（32 MB 以内）。非 PDF 提取文字上限 2 MB。",
                            "Searches copyable PDF text (up to 128 MB and \(PDFBook.limit) pages, no OCR), TXT and Markdown (4 MB), and DOCX body and tables (32 MB). Extracted text is limited to 2 MB for non-PDF files."))
                }
            }
        }
    }
}

struct LibraryDuplicateList: View {
    @Environment(DocumentLibrary.self) private var library
    @State private var job = LibraryJob<LibraryDuplicates.Report>()

    var body: some View {
        List {
            Section {
                if library.files.isEmpty {
                    ContentUnavailableView(tr("还没有副本", "No Local Copies"), systemImage: "folder")
                } else if let report = job.result {
                    HStack {
                        Text(tr("重复文件 \(report.groups.count) 组", "Duplicate groups · \(report.groups.count)"))
                            .font(.headline)
                        Spacer()
                        Button(tr("重新检查", "Scan Again")) { job.retry() }
                            .buttonStyle(.borderless)
                    }
                    if !report.skipped.isEmpty {
                        Text(tr("\(report.skipped.count) 份文件已更改或无法读取，已跳过。",
                                "Skipped \(report.skipped.count) changed or unreadable files."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    LibraryProgress(job: job, title: tr("正在比对文件", "Comparing files"))
                }
            } header: {
                Text(tr("全部本地副本 · \(library.files.count) 份", "All local copies · \(library.files.count)"))
            } footer: {
                Text(tr("按大小和摘要筛选，再逐块核对全部字节，文件名和格式不限。不会自动删除。可点按预览，左滑移除单份副本。",
                        "Files of any name or type are grouped by size and digest, then compared byte for byte. Nothing is deleted automatically. Tap to preview or swipe to remove a copy."))
            }
            if let report = job.result {
                ForEach(report.groups) { group in
                    Section {
                        LibraryRows(hits: group.files.compactMap { file in
                            library.byID[file.id].map { LibrarySearch.Hit(file: $0, match: .name) }
                        }, grid: false, recent: false, comparing: true)
                    } header: {
                        let size = ByteCountFormatter.string(fromByteCount: Int64(clamping: group.bytes), countStyle: .file)
                        Text(tr("\(group.files.count) 份相同文件 · 每份 \(size)", "\(group.files.count) identical copies · \(size) each"))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ToolboxBackdrop())
        .task(id: [library.fileRevision, job.attempt]) {
            let files = library.files
            await job.run(count: files.count) { progress in
                try await LibraryReader.shared.duplicates(files, progress: progress)
            }
        }
    }
}
