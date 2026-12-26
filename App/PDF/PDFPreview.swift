import SwiftUI
import UIKit

struct PDFPreview: View {
    let leaf: PDFLeaf
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var failure: String?
    @State private var showingFileName = false

    var body: some View {
        NavigationStack {
            ZStack {
                ToolboxBackdrop()
                if let image {
                    ZoomablePDFPage(image: image)
                        .id(leaf)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .privacySensitive()
                } else if let failure {
                    ContentUnavailableView("无法预览", systemImage: "doc.badge.ellipsis",
                                           description: Text(failure))
                } else {
                    ProgressView("正在渲染页面…").tint(Color.toolboxTint)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Button { showingFileName = true } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: leaf.name)
                            .font(.subheadline).lineLimit(2).truncationMode(.middle)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(leaf.name)
                .accessibilityHint("查看并拷贝完整文件名")
                .privacySensitive()
                .padding(.horizontal, 16)
            }
            .navigationTitle("第 \(leaf.index + 1) 页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showingFileName) {
                NavigationStack {
                    ScrollView {
                        Text(verbatim: leaf.name)
                            .font(.body).textSelection(.enabled).privacySensitive()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .navigationTitle("文件名")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showingFileName = false }
                        }
                    }
                }
            }
        }
        .tint(Color.toolboxTint)
        .task(id: leaf) {
            image = nil
            failure = nil
            do {
                let rendered = try await PDFPageRenderer.preview.render(leaf)
                try Task.checkCancellation()
                image = rendered
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
        }
    }
}

private struct ZoomablePDFPage: UIViewRepresentable {
    let image: CGImage

    func makeUIView(context: Context) -> PageScrollView {
        PageScrollView(image: image)
    }

    func updateUIView(_ view: PageScrollView, context: Context) {}
}

private final class PageScrollView: UIScrollView, UIScrollViewDelegate {
    private let page: UIImageView
    private var viewport = CGSize.zero

    init(image: CGImage) {
        page = UIImageView(image: UIImage(cgImage: image))
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        addSubview(page)
        contentSize = page.bounds.size
        let gesture = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        gesture.numberOfTapsRequired = 2
        addGestureRecognizer(gesture)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty, bounds.size != viewport else { return }
        viewport = bounds.size
        let fit = min(viewport.width / page.bounds.width, viewport.height / page.bounds.height)
        minimumZoomScale = fit
        maximumZoomScale = fit * 6
        zoomScale = fit
        centerPage()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { page }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPage() }

    private func centerPage() {
        let x = max(0, (bounds.width - page.frame.width) / 2)
        let y = max(0, (bounds.height - page.frame.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
        let animate = !UIAccessibility.isReduceMotionEnabled
        if zoomScale > minimumZoomScale * 1.01 {
            setZoomScale(minimumZoomScale, animated: animate)
        } else {
            let target = minimumZoomScale * 2.5
            let point = gesture.location(in: page)
            let width = bounds.width / target
            let height = bounds.height / target
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2,
                            width: width, height: height), animated: animate)
        }
    }
}
