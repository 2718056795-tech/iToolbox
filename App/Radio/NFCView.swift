import SwiftUI

#if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
import CoreNFC

struct NFCView: View {
    static var canRead: Bool {
        PermissionPurpose.has("NFCReaderUsageDescription") && NFCNDEFReaderSession.readingAvailable
    }
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var reader = TagReader()
    @State private var kind = TagContent.text
    @State private var input = ""
    @State private var preview: TagDraft?
    @State private var confirmed: TagDraft?
    @State private var readResult: TagReadResult?
    @FocusState private var editing: Bool

    var body: some View {
        Form {
            if let reason = reader.unavailable {
                Section {
                    Label("当前环境无法读写 NFC", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(reason).foregroundStyle(.secondary)
                    if reader.status == TagReader.uncertain {
                        Text(TagReader.uncertain)
                    }
                }
            } else {
                Section {
                    Button {
                        editing = false
                        reader.begin()
                    } label: {
                        Label("读取标签", systemImage: "wave.3.right.circle")
                    }
                    .disabled(reader.busy)
                } footer: {
                    Text("支持 NDEF 标签。读取的内容仅在本页展示，不会自动打开网址。")
                }
                if let status = reader.status {
                    Section("本次操作") {
                        if reader.busy {
                            ProgressView(status)
                        } else {
                            Label(status, systemImage: "info.circle")
                        }
                    }
                }
                if !reader.records.isEmpty {
                    Section("读取结果") {
                        ForEach(Array(reader.records.enumerated()), id: \.offset) { index, content in
                            let record = TagReadResult(id: index, content: content)
                            Button {
                                editing = false
                                readResult = record
                            } label: {
                                HStack(spacing: 12) {
                                    Text(verbatim: record.summary)
                                        .lineLimit(3)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .accessibilityHint("查看并复制完整内容")
                            .disabled(reader.busy)
                        }
                    }
                }
                Section {
                    GlassTabs("内容类型", selection: $kind, options: TagContent.allCases, title: { $0.rawValue })
                    TextField(kind == .text ? "输入待写入的文本" : "输入包含 https:// 或 http:// 的网址",
                              text: $input, axis: .vertical)
                        .lineLimit(2...8)
                        .keyboardType(kind == .web ? .URL : .default)
                        .textContentType(kind == .web ? .URL : nil)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editing)
                    let draft = TagDraft(kind: kind, input: input)
                    if !input.isEmpty, draft == nil {
                        Text(kind == .web ? "请填写完整的 HTTP 或 HTTPS 网址，不能含账号或密码。"
                             : "文本不能为空，UTF-8 长度最多 65,535 字节。")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        editing = false
                        preview = draft
                    } label: {
                        Label("预览写入内容", systemImage: "doc.text.magnifyingglass")
                    }
                    .disabled(draft == nil || reader.busy)
                } header: {
                    Text("写入标签")
                } footer: {
                    Text("请使用自己的可写标签。写入会覆盖原有的全部 NDEF 记录。")
                }
            }
        }
        .toolboxList()
        .navigationTitle("NFC 标签")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editing = false }
            }
        }
        .sheet(item: $preview, onDismiss: {
            if let confirmed {
                self.confirmed = nil
                guard scenePhase == .active else { return }
                reader.begin(write: confirmed.message)
            }
        }) { draft in
            NavigationStack {
                Form {
                    Section(draft.kind.rawValue) {
                        Text(verbatim: draft.content)
                            .textSelection(.enabled)
                        LabeledContent("NDEF 消息大小", value: "\(draft.message.length) 字节")
                            .monospacedDigit()
                    }
                    Section {
                        Text("确认后，请只将目标标签靠近手机。原有记录会被覆盖，无法撤销。")
                        Button("确认覆盖并写入", role: .destructive) {
                            confirmed = draft
                            preview = nil
                        }
                    }
                }
                .toolboxList()
                .navigationTitle("写入前确认")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { preview = nil }
                    }
                }
            }
        }
        .sheet(item: $readResult) { record in
            NavigationStack {
                ScrollView {
                    Text(verbatim: record.content)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .background(ToolboxBackdrop())
                .navigationTitle("记录 \(record.id + 1)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { readResult = nil }
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stopReading() }
        }
        .onDisappear { stopReading() }
    }

    private func stopReading() {
        // The preview may still be dismissing before a reader session exists.
        confirmed = nil
        reader.stop()
    }
}

private enum TagContent: String, CaseIterable {
    case text = "文本", web = "网址"
}

private struct TagReadResult: Identifiable {
    let id: Int
    let content: String

    var summary: String {
        let end = content.index(content.startIndex, offsetBy: 180, limitedBy: content.endIndex) ?? content.endIndex
        return end == content.endIndex ? content : String(content[..<end]) + "…"
    }
}

// The message is built before confirmation. The reader receives that exact message.
private struct TagDraft: Identifiable {
    let id = UUID()
    let kind: TagContent
    let content: String
    let message: NFCNDEFMessage

    init?(kind: TagContent, input: String) {
        guard input.utf8.count <= 65_535 else { return nil }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.kind = kind
        let record: NFCNDEFPayload
        switch kind {
        case .text:
            guard let payload = NFCNDEFPayload.wellKnownTypeTextPayload(string: input, locale: .current)
            else { return nil }
            record = payload
            content = input
        case .web:
            guard let parsed = URLComponents(string: trimmed),
                  let scheme = parsed.scheme?.lowercased(), ["https", "http"].contains(scheme),
                  let host = parsed.host, !host.isEmpty, parsed.user == nil, parsed.password == nil,
                  let url = parsed.url,
                  let payload = NFCNDEFPayload.wellKnownTypeURIPayload(url: url)
            else { return nil }
            record = payload
            content = url.absoluteString
        }
        message = NFCNDEFMessage(records: [record])
    }
}

private final class TagReader: NSObject, ObservableObject, NFCNDEFReaderSessionDelegate {
    // A signing entitlement cannot change within this process. Core NFC's
    // explicit security error is the only session result that latches here.
    private static var rejectedSigning = false
    private static let signingIssue = "缺少 NFC 签名权限。请使用具备 NFC 标签读取能力的描述文件重新签名。"

    @Published private(set) var busy = false
    @Published private(set) var status: String?
    @Published private(set) var records: [String] = []
    private var session: NFCNDEFReaderSession?
    private var pendingWrite: NFCNDEFMessage?
    private var exchange: TagExchange = .idle
    static let uncertain = "写入结果未知，请先重新读取标签核对，不要直接重复写入。"

    var unavailable: String? {
        if Self.rejectedSigning { return Self.signingIssue }
        guard PermissionPurpose.has("NFCReaderUsageDescription") else {
            return "应用或容器缺少 NFC 权限说明，请使用具备 NFC 权限的独立签名版。"
        }
        guard NFCNDEFReaderSession.readingAvailable else {
            return "此设备或当前签名无法使用 NFC。请在支持 NFC 的 iPhone 上，使用已授权读取标签的独立签名版。"
        }
        return nil
    }

    func begin(write message: NFCNDEFMessage? = nil) {
        guard session == nil, unavailable == nil else { return }
        let reader = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: false)
        reader.alertMessage = message == nil ? "将 iPhone 顶部靠近标签以读取。" : "将 iPhone 顶部靠近目标标签以写入。"
        session = reader
        pendingWrite = message
        exchange = .waiting
        busy = true
        records = []
        status = "等待标签…"
        reader.begin()
    }

    func stop() {
        guard let active = session else { return }
        status = exchange.uncertainIfInterrupted ? Self.uncertain : "已取消。"
        reset()
        active.invalidate()
    }

    private func reset() {
        exchange = .idle
        pendingWrite = nil
        session = nil
        busy = false
    }

    private func finish(_ result: String, failed: Bool = false) {
        guard let active = session else { return }
        status = result
        // Detach before invalidating so a cancellation callback from this
        // session cannot replace an already confirmed result.
        reset()
        if failed {
            active.invalidate(errorMessage: result)
        } else {
            active.alertMessage = result
            active.invalidate()
        }
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        guard self.session === session else { return }
        // Preserve signing diagnostics even if the write was interrupted.
        let code = (error as? NFCReaderError)?.code
        if code == .readerErrorSecurityViolation { Self.rejectedSigning = true }
        if exchange.uncertainIfInterrupted {
            status = Self.uncertain
            reset()
            return
        }
        switch code {
        case .readerSessionInvalidationErrorUserCanceled: status = "已取消。"
        case .readerSessionInvalidationErrorSessionTimeout: status = "扫描超时，请重试。"
        case .readerSessionInvalidationErrorSystemIsBusy: status = "NFC 正忙，请稍后再试。"
        case .readerErrorSecurityViolation: status = Self.signingIssue
        case .readerErrorRadioDisabled: status = "系统 NFC 功能暂不可用。"
        default:
            status = "NFC 会话中断，请检查设备和签名是否允许读取 NFC 标签。错误码 \((error as NSError).code)。"
        }
        reset()
    }

    // This protocol callback is required even when the tag callback below is implemented.
    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        guard self.session === session, exchange.claimTag() else { return }
        guard pendingWrite == nil, messages.count == 1, let message = messages.first else {
            finish("无法确认单个目标标签，未写入。", failed: true)
            return
        }
        records = message.records.map(Self.describe)
        finish("读取完成，消息大小 \(message.length) 字节。")
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [NFCNDEFTag]) {
        guard self.session === session, exchange.claimTag() else { return }
        guard tags.count == 1, let tag = tags.first else {
            finish("请只靠近一张标签，然后重试。", failed: true)
            return
        }
        session.connect(to: tag) { [weak self] error in
            guard let self, self.session === session, self.exchange == .connecting else { return }
            guard error == nil else {
                self.finish("无法连接，请将手机顶部靠近标签后重试。", failed: true)
                return
            }
            tag.queryNDEFStatus { [weak self] state, capacity, error in
                guard let self, self.session === session, self.exchange == .connecting else { return }
                guard error == nil, state == .readOnly || state == .readWrite else {
                    self.finish("无法获取 NDEF 状态，请检查标签是否兼容。", failed: true)
                    return
                }
                if let message = self.pendingWrite {
                    guard state == .readWrite else {
                        self.finish("此标签为只读，未写入。", failed: true)
                        return
                    }
                    guard message.length <= capacity else {
                        self.finish("需要 \(message.length) 字节，标签容量仅 \(capacity) 字节。", failed: true)
                        return
                    }
                    self.write(message, to: tag, in: session)
                } else {
                    let access = state == .readOnly ? "只读" : "可读写"
                    self.read(tag, in: session, info: "\(access) · 容量 \(capacity) 字节")
                }
            }
        }
    }

    private func read(_ tag: NFCNDEFTag, in session: NFCNDEFReaderSession, info: String) {
        tag.readNDEF { [weak self] message, error in
            guard let self, self.session === session else { return }
            if (error as? NFCReaderError)?.code == .ndefReaderSessionErrorZeroLengthMessage {
                self.finish("\(info) · 空标签")
            } else if error == nil, let message {
                self.records = message.records.map(Self.describe)
                self.finish("\(info) · \(message.records.count) 条记录，共 \(message.length) 字节")
            } else {
                self.finish("\(info) · 读取内容失败，请保持贴近后重试。", failed: true)
            }
        }
    }

    private func write(_ message: NFCNDEFMessage, to tag: NFCNDEFTag, in session: NFCNDEFReaderSession) {
        guard exchange.submitWrite() else { return }
        status = "正在写入，请保持贴近…"
        tag.writeNDEF(message) { [weak self] error in
            guard let self, self.session === session else { return }
            if error == nil {
                self.finish("写入完成，共 \(message.length) 字节。")
            } else {
                self.finish(Self.uncertain, failed: true)
            }
        }
    }

    private static func describe(_ record: NFCNDEFPayload) -> String {
        if let text = record.wellKnownTypeTextPayload().0 { return "文本\n\(text)" }
        if let url = record.wellKnownTypeURIPayload() { return "网址\n\(url.absoluteString)" }
        let type = String(data: record.type, encoding: .utf8) ?? ""
        return "其他记录 · TNF \(record.typeNameFormat.rawValue) · \(record.payload.count) 字节"
            + (type.isEmpty ? "" : "\n类型 \(type)")
    }
}

#endif
