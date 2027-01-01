import SwiftUI
import PhotosUI

struct ImageTextPanel: View {
    @ObservedObject var session: NotesSession
    let downloads: [DownloadedFile]
    @State private var photos = false
    @State private var picking: ImportRoute?
    @State private var grouped = true

    var body: some View {
        Panel {
            Label("提取图片文字", systemImage: "text.viewfinder").font(.headline)
            Text(downloads.isEmpty ? "按选择顺序逐张识别，可编辑、生成摘要或导出 TXT 和 Markdown。" : "下载图片按原帖顺序排列。可编辑、生成摘要或导出 TXT 和 Markdown。")
                .font(.subheadline).foregroundStyle(.secondary)
            Toggle("标出每张图片的序号", isOn: $grouped)
            if !downloads.isEmpty {
                primary("识别已下载的 \(downloads.count) 张图片", icon: "text.viewfinder") {
                    recognize(downloads.count) { index, _ in downloads[index].file.url }
                }
                .accessibilityIdentifier("ocr-downloads")
                Divider()
            }
            if downloads.isEmpty {
                primary("从相册选择", icon: "photo.on.rectangle") { photos = true }
                    .accessibilityIdentifier("ocr-photos")
            } else {
                Button("从相册选择") { photos = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            Button { picking = .files } label: {
                Label("从文件选择图片", systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityIdentifier("ocr-files")
            Divider()
            ImportAlternatives(format: .images, route: $picking, receive: receive)
        }
        .modifier(DocumentImport(route: $picking, format: .images, multiple: true,
                                 issue: $session.importIssue, receive: receive))
        .sheet(isPresented: $photos) {
            MediaPicker(mode: .toPDF, maximum: ImageTextBatch.limit) { results in
                photos = false
                recognize(results.count) { index, folder in
                    guard let file = try await MediaSources.photos([results[index]], job: .toPDF, in: folder).first else {
                        throw ImportFailure.unavailable
                    }
                    return file
                }
            }
            .ignoresSafeArea()
        }
        Label(tr("最多选 \(ImageTextBatch.limit) 个文件，每份 TIFF 最多 \(ImageTextBatch.limit) 页。动图请先转为静态图。文字在本机识别，请核对结果。下载 iCloud 原件需要网络。",
                 "Up to \(ImageTextBatch.limit) files and \(ImageTextBatch.limit) pages per TIFF. Convert animations to stills first. Check on-device OCR results. iCloud downloads require a connection."),
              systemImage: "lock")
            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
    }

    private func primary(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .toolboxProminent().buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private func receive(_ files: [ImportItem]) {
        recognize(files.count) { index, folder in
            try await files[index].copy(into: folder).url
        }
    }

    private func recognize(_ count: Int, load: @escaping (Int, URL) async throws -> URL) {
        guard count > 0 else { return }
        guard count <= ImageTextBatch.limit else {
            session.importIssue = "一次最多识别 \(ImageTextBatch.limit) 张图片，请分批选择。"
            return
        }
        let numbered = grouped && count > 1
        session.run("正在逐张识别…") { progress in
            var batch = ImageTextBatch()
            progress.totalUnitCount = Int64(count)
            for index in 0..<count {
                if Task.isCancelled { break }
                do {
                    let folder = try MediaFolder()
                    defer { withExtendedLifetime(folder) {} }
                    let url = try await load(index, folder.url)
                    let result = try await ImageTextBatch.recognize(url)
                    batch.record(result, number: index + 1, grouped: numbered)
                } catch {
                    if Task.isCancelled { break }
                    batch.fail(index + 1, error.localizedDescription)
                }
                progress.completedUnitCount = Int64(index + 1)
            }
            if !batch.text.isEmpty {
                session.draft = batch.text
                session.title = "图片文字"
            }
            session.imageIssues = batch.issues
            session.imageReport = (Task.isCancelled ? "已停止，" : "") + "已识别 \(batch.completed) / \(count) 张"
        }
    }
}
