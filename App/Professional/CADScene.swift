import SwiftUI
import WebKit

/// No network, no navigation, no native file URLs exposed to model content.
/// Only this bundled viewport and its adjacent scripts are readable by WebKit.
@MainActor
final class CADScene: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct Details {
        var names: [String]
        var index: Int
        var size: [Double]
        var triangles: Int
        var fallback: Bool
    }
    @Published var issue: String?
    @Published private(set) var file: URL?
    @Published private(set) var loading = ""
    @Published private(set) var details: Details?
    @Published private var copyRequest: UUID?
    private(set) var filename = ""
    private var folder: MediaFolder?
    private var copyTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private weak var web: WKWebView?

    var isCopying: Bool { copyRequest != nil }

    func open(_ items: [ImportItem]) {
        guard !isCopying else { return }
        guard items.count == 1, let first = items.first else {
            issue = "一次请选择一个 3D 文件。"
            return
        }
        let request = UUID()
        copyRequest = request
        issue = nil
        loading = "正在读取文件…"
        copyTask = Task {
            defer {
                if copyRequest == request {
                    copyRequest = nil
                    copyTask = nil
                }
            }
            do {
                let directory = try MediaFolder()
                let copy = try await first.copy(into: directory.url)
                try ImportFormat.cad.validate(copy.url)
                try Task.checkCancellation()
                guard copyRequest == request else { return }
                clearViewport()
                folder = directory
                filename = copy.name
                loading = "正在解析模型…"
                file = copy.url
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    if !Task.isCancelled { self?.fail("模型解析超时。请简化模型或单独导出零件。") }
                }
            } catch {
                if !Task.isCancelled, copyRequest == request {
                    loading = ""
                    issue = error.localizedDescription
                }
            }
        }
    }

    func cancelLoading() {
        if isCopying {
            cancelCopy()
            loading = ""
        } else {
            reset()
        }
    }

    func reset() {
        cancelCopy()
        clearViewport()
        loading = ""
        issue = nil
    }

    private func cancelCopy() {
        copyTask?.cancel()
        copyTask = nil
        copyRequest = nil
    }

    private func clearViewport() {
        work?.cancel()
        work = nil
        timeout?.cancel()
        timeout = nil
        let previous = web
        web = nil
        previous?.stopLoading()
        details = nil
        file = nil
        folder = nil
    }

    private func fail(_ message: String) {
        clearViewport()
        guard !isCopying else { return }
        loading = ""
        issue = message
    }

    func attach(_ view: WKWebView) {
        web = view
        guard let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "CADKit") else {
            Task { fail("找不到本地 3D 组件，请重新导入完整安装包。") }
            return
        }
        view.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, url.isFileURL, url.lastPathComponent == "index.html",
              navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard web === webView, let file else { return }
        work = Task {
            do {
                let ext = file.pathExtension.lowercased()
                try ImportFormat.cad.validate(file)
                if !["stl", "obj"].contains(ext) {
                    guard let wasm = Bundle.main.url(forResource: "occt-import-js", withExtension: "wasm",
                                                     subdirectory: "CADKit") else { throw ImportFailure.unavailable }
                    try await send(wasm, key: "wasm", into: webView)
                }
                try await send(file, key: "model", into: webView)
                try Task.checkCancellation()
                _ = try await webView.callAsyncJavaScript("void window.cad.start(ext)", arguments: ["ext": ext],
                                                         in: nil, contentWorld: .page)
            } catch {
                if !Task.isCancelled, web === webView { fail("无法载入本机 3D 组件。请尝试较小的文件或重启应用。") }
            }
        }
    }

    private func send(_ url: URL, key: String, into view: WKWebView) async throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty, data.count <= 24 * 1024 * 1024 else { throw ImportFailure.unavailable }
        let block = 512 * 1024
        for offset in stride(from: 0, to: data.count, by: block) {
            try Task.checkCancellation()
            let chunk = data[offset..<min(offset + block, data.count)].base64EncodedString()
            let args: [String: Any] = ["key": key, "count": data.count, "offset": offset, "chunk": chunk]
            _ = try await view.callAsyncJavaScript("window.cad.chunk(key,count,offset,chunk)", arguments: args,
                                                   in: nil, contentWorld: .page)
        }
    }

    enum Command: String { case zoom, part, style, view }

    func send(_ command: Command, _ value: Int) {
        guard let view = web, details != nil else { return }
        view.evaluateJavaScript("window.cad.command('\(command.rawValue)',\(value))", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web, message.webView === web, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        if event == "error" {
            fail(body["message"] as? String ?? "模型无法解析。")
            return
        }
        guard let names = body["names"] as? [String] ?? details?.names, !names.isEmpty,
              let index = body["index"] as? Int, index == -1 || names.indices.contains(index),
              let size = body["size"] as? [Double], size.count == 3, size.allSatisfy({ $0.isFinite && $0 >= 0 }),
              let count = body["triangles"] as? Int, count > 0 else { fail("模型数据不完整。"); return }
        timeout?.cancel()
        if !isCopying { loading = "" }
        details = Details(names: names, index: index, size: size, triangles: count,
                          fallback: body["fallback"] as? Bool ?? details?.fallback ?? false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if web === webView { fail("系统已回收图形资源，请重新打开模型或单独导出零件。") }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if web === webView { fail("3D 视图加载失败，请重新选择。") }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if web === webView { fail("本机 3D 组件未能启动。") }
    }
}

struct CADViewport: UIViewRepresentable {
    let scene: CADScene

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(scene, name: "cad")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = scene
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        scene.attach(view)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "cad")
        view.stopLoading()
    }
}
