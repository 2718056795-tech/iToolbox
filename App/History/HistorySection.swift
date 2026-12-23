import SwiftUI

enum HistoryText {
    static func watts(_ value: Double?) -> String {
        value.map { String(format: "%.2f W", $0) } ?? "—"
    }

    static func energy(_ value: Double?) -> String {
        value.map { String(format: "%.3f Wh", $0) } ?? "—"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%02d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
    }

    static func gain(_ points: Int?) -> String {
        points.map { ($0 > 0 ? "+" : "") + String($0) + " 个百分点" } ?? "—"
    }

    static func span(_ start: Date, _ end: Date) -> String {
        let dateStyle: Date.FormatStyle.DateStyle = Calendar.current.isDate(start, inSameDayAs: end) ? .omitted : .abbreviated
        return start.formatted(date: .abbreviated, time: .standard) + " 至 " + end.formatted(date: dateStyle, time: .standard)
    }
}

struct HistorySection: View {
    @ObservedObject var history: ChargeHistory
    #if DEBUG && targetEnvironment(simulator)
    @State private var previewSample = ReportSample.requested
    #endif

    var body: some View {
        if let entry = history.current {
            Panel {
                Label("本次监测", systemImage: "bolt.circle.fill").font(.headline)
                ChargeSummary(entry: entry)
                Divider()
                NavigationLink {
                    SessionDetail(history: history, id: entry.id)
                } label: {
                    HStack {
                        Label("备注、事件与报告", systemImage: "doc.text")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }
            }
        } else if let discharge = history.discharge {
            DischargePanel(interval: discharge)
        } else {
            Panel {
                Label("供电状态暂不可读", systemImage: "bolt.slash")
                Text("读取到连接状态后自动开始监测。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        Panel {
            NavigationLink {
                ChargeArchive(history: history)
            } label: {
                HStack {
                    Label("充电历史与对比", systemImage: "clock.arrow.circlepath").font(.headline)
                    Spacer()
                    Text("\(history.entries.count)").monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
            if let warning = history.storageWarning {
                Text(warning).foregroundStyle(.orange).font(.footnote)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .sheet(isPresented: $previewSample) { ReportPreview(entry: ReportSample.original) }
        #endif
    }
}

struct ChargeSummary: View {
    let entry: ChargeEntry

    var body: some View {
        Group {
            LabeledContent("监测时长", value: HistoryText.clock(entry.duration))
            LabeledContent("电量变化", value: HistoryText.gain(entry.gain))
            LabeledContent("峰值输入功率", value: HistoryText.watts(entry.input.peak))
            LabeledContent("平均输入功率", value: HistoryText.watts(entry.input.mean))
            LabeledContent("手机端输入能量", value: HistoryText.energy(entry.input.wattHours))
            LabeledContent("有效功率时长", value: HistoryText.clock(entry.input.seconds))
        }
        .monospacedDigit()
    }
}

private struct DischargePanel: View {
    let interval: DischargeInterval
    @AppStorage("history.capacityWh") private var capacity = ""
    @State private var editing = false
    @State private var draft = ""

    private func parse(_ value: String) -> Double? {
        guard let wh = Double(value.replacingOccurrences(of: ",", with: ".")),
              wh > 0, wh <= 100 else { return nil }
        return wh
    }

    var body: some View {
        Panel {
            Label("平均放电功率估算", systemImage: "battery.25percent").font(.headline)
            Text(HistoryText.watts(interval.estimatedWatts(capacityWh: parse(capacity) ?? 0)))
                .font(.title.bold()).monospacedDigit()
            if let start = interval.start, let end = interval.end {
                Text(HistoryText.span(start, end)).font(.footnote)
                LabeledContent("电量下降", value: "\(interval.points) 个百分点")
            }
            Button {
                draft = capacity
                editing = true
            } label: {
                Label(capacity.isEmpty ? "填写电池额定能量" : "额定能量 \(capacity) Wh", systemImage: "pencil")
            }
            .alert("电池额定能量", isPresented: $editing) {
                TextField("单位 Wh", text: $draft).keyboardType(.decimalPad)
                Button("保存") { capacity = draft }.disabled(!draft.isEmpty && parse(draft) == nil)
                Button("取消", role: .cancel) {}
            } message: {
                Text("按电池标示输入 Wh，留空可清除。不要填写 mAh 或充电器功率。")
            }
            Text("额定能量 × 电量下降比例 ÷ 采样小时数。请连续前台采样至少 5 分钟，且电量下降至少 2 个百分点。电量取整与电池老化会影响估算。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct ChargeArchive: View {
    @ObservedObject var history: ChargeHistory

    var body: some View {
        List {
            Section {
                if history.entries.isEmpty {
                    ContentUnavailableView("暂无历史", systemImage: "bolt.circle",
                                           description: Text("连接充电器并保持应用在前台，监测结束后可在这里查看记录。"))
                }
                ForEach(history.entries) { entry in
                    NavigationLink {
                        SessionDetail(history: history, id: entry.id)
                    } label: {
                        ChargeRow(entry: entry)
                    }
                }
                .onDelete { history.remove($0) }
            } footer: {
                Text("仅保留最近 100 次本地监测。断开供电、切换充电头、进入后台或采样中断超过 3 秒后分段。选择一条记录可对比，左滑可删除。")
            }
        }
        .toolboxList()
        .navigationTitle("充电历史")
    }
}

struct ChargeRow: View {
    let entry: ChargeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.title).font(.headline)
            if !entry.cable.isEmpty { Text("线材 · \(entry.cable)") }
            Text(entry.start.formatted(date: .abbreviated, time: .standard))
            Text("平均 \(HistoryText.watts(entry.input.mean)) · \(HistoryText.clock(entry.duration))")
                .monospacedDigit()
        }
        .font(.subheadline)
        .padding(.vertical, 3)
    }
}

private struct SessionDetail: View {
    @ObservedObject var history: ChargeHistory
    let id: UUID
    @State private var editing = false
    @State private var report: ChargeEntry?

    private var entry: ChargeEntry? {
        if let current = history.current, current.id == id { return current }
        return history.entries.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let entry {
                List {
                    Section {
                        Text(entry.identity ?? "未识别品牌与型号")
                        if !entry.note.isEmpty { LabeledContent("手动备注", value: entry.note) }
                        LabeledContent("线材备注", value: entry.cable.isEmpty ? "—" : entry.cable)
                        LabeledContent("使用负载", value: entry.load.rawValue)
                        Button("编辑备注与使用条件") { editing = true }
                    } header: {
                        Text(HistoryText.span(entry.start, entry.end))
                    }
                    Section {
                        ChargeSummary(entry: entry)
                    } footer: {
                        Text("平均值按有效时间加权。只对相邻的有效手机端输入读数积分。未获取或有效时间不足时显示 —。")
                    }
                    Section {
                        NavigationLink("对比充电头与线材") {
                            ChargeComparison(base: entry, records: history.entries)
                        }
                        Button { report = entry } label: {
                            Label("预览与分享报告", systemImage: "square.and.arrow.up")
                        }
                    }
                    Section {
                        if entry.events.isEmpty { Text("暂无事件").foregroundStyle(.secondary) }
                        ForEach(entry.events.reversed()) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.kind.rawValue).fontWeight(.medium)
                                if let from = event.previous, let to = event.value {
                                    Text(event.kind == .levelDrop
                                         ? "\(Int(from))% → \(Int(to))%"
                                         : "\(HistoryText.watts(from)) → \(HistoryText.watts(to))")
                                }
                                Text(event.time.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("监测事件 · \(entry.eventCount)")
                    } footer: {
                        Text("列出最近 100 条。相邻有效读数降幅至少一半且下降至少 4 W 记为骤降。正常拔线和系统调节也可能产生事件。")
                    }
                }
                .sheet(isPresented: $editing) {
                    SessionEditor(history: history, entry: entry)
                }
                .sheet(item: $report) { snapshot in
                    ReportPreview(entry: snapshot)
                }
            } else {
                ContentUnavailableView("记录已移除", systemImage: "clock.arrow.circlepath")
            }
        }
        .toolboxList()
        .navigationTitle("监测详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var history: ChargeHistory
    private let id: UUID
    @State private var note: String
    @State private var cable: String
    @State private var load: ChargeEntry.Load

    init(history: ChargeHistory, entry: ChargeEntry) {
        self.history = history
        id = entry.id
        _note = State(initialValue: entry.note)
        _cable = State(initialValue: entry.cable)
        _load = State(initialValue: entry.load)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("充电头手动备注", text: $note)
                    TextField("线材备注", text: $cable)
                    Picker("使用负载", selection: $load) {
                        ForEach(ChargeEntry.Load.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    Text("同一充电头请使用相同的备注。负载由你按当时的使用情况标注。备注仅保存在设备上。")
                }
            }
            .toolboxList()
            .navigationTitle("编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        history.annotate(id, note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                                         cable: cable.trimmingCharacters(in: .whitespacesAndNewlines), load: load)
                        dismiss()
                    }
                }
            }
        }
    }
}
