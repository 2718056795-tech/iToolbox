import SwiftUI

enum HistoryText {
    static func watts(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.2f W", value)
    }

    static func energy(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.3f Wh", value)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds >= 0, let s = Int64(exactly: seconds.rounded(.down)) else { return "—" }
        return String(format: "%02lld:%02lld:%02lld", s / 3600, s % 3600 / 60, s % 60)
    }

    static func hasPowerMetrics(_ entry: ChargeEntry) -> Bool {
        entry.input.seconds.isFinite && entry.input.seconds > 0 && entry.input.mean?.isFinite == true
    }

    static func comparisonUnavailable(for entry: ChargeEntry, among records: [ChargeEntry]) -> String? {
        if !hasPowerMetrics(entry) { return "这条记录缺少有效输入功率，无法用于对比。" }
        if !records.contains(where: { $0.id != entry.id && hasPowerMetrics($0) }) {
            return "再完成一次有输入功率读数的监测，即可对比。"
        }
        return nil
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
                SessionOverview(entry: entry)
                Divider()
                NavigationLink {
                    SessionDetail(history: history, id: entry.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(Color.toolboxTint)
                            .accessibilityHidden(true)
                        Text("备注、事件与报告")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                ChargeArchive(history: history)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.toolboxTint)
                        .accessibilityHidden(true)
                    Text("充电历史与对比")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(history.entries.count)").font(.subheadline.weight(.medium)).monospacedDigit().fixedSize()
                        .foregroundStyle(Color.toolboxDetail)
                        .accessibilityLabel("\(history.entries.count) 条记录")
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            if let warning = history.storageWarning {
                Text(warning).foregroundStyle(Color.toolboxWarning).font(.footnote)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelSurface()
        #if DEBUG && targetEnvironment(simulator)
        .sheet(isPresented: $previewSample) { ReportPreview(entry: ReportSample.original) }
        #endif
    }
}

private struct SessionOverview: View {
    let entry: ChargeEntry
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ResponsiveRow {
            Label("本次监测", systemImage: "bolt.circle.fill")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text(HistoryText.clock(entry.duration))
                .font(.body.weight(.medium)).monospacedDigit()
                .accessibilityLabel("监测时长 " + HistoryText.clock(entry.duration))
        }
        if entry.input.peak != nil || HistoryText.hasPowerMetrics(entry) {
            let mean = HistoryText.watts(entry.input.mean)
            let peak = HistoryText.watts(entry.input.peak)
            let energy = HistoryText.energy(entry.input.wattHours)
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        metric("平均输入", mean, .leading)
                        Spacer(minLength: 8)
                        metric("峰值输入", peak, .center)
                        Spacer(minLength: 8)
                        metric("输入能量", energy, .trailing)
                    }
                }
                VStack(spacing: 8) {
                    LabeledContent("平均输入", value: mean)
                    LabeledContent("峰值输入", value: peak)
                    LabeledContent("输入能量", value: energy)
                }
                .monospacedDigit()
            }
            if HistoryText.clock(entry.input.seconds) != HistoryText.clock(entry.duration) {
                Text("有效功率时长 \(HistoryText.clock(entry.input.seconds))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Color.toolboxDetail)
            }
        } else {
            Text("暂无有效输入功率读数")
                .font(.subheadline).foregroundStyle(Color.toolboxDetail)
        }
    }

    private func metric(_ label: String, _ value: String, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(Color.toolboxDetail)
            Text(verbatim: value).font(.body.weight(.semibold)).monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct ChargeSummary: View {
    let entry: ChargeEntry

    var body: some View {
        Group {
            LabeledContent("监测时长", value: HistoryText.clock(entry.duration))
            LabeledContent("峰值输入功率", value: HistoryText.watts(entry.input.peak))
            LabeledContent("平均输入功率", value: HistoryText.watts(entry.input.mean))
            LabeledContent("手机端输入能量", value: HistoryText.energy(entry.input.wattHours))
            LabeledContent("有效功率时长", value: HistoryText.clock(entry.input.seconds))
        }
        .monospacedDigit()
    }
}

private struct ChargeArchive: View {
    @ObservedObject var history: ChargeHistory

    var body: some View {
        List {
            if let warning = history.storageWarning {
                Text(warning).font(.footnote).foregroundStyle(Color.toolboxWarning)
            }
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
                Text("最多保留最近 100 次本地监测。断开供电、切换充电头、进入后台或采样中断超过 3 秒后分段。两条记录都有有效功率时可对比，左滑可删除。")
            }
        }
        .toolboxList()
        .navigationTitle("充电历史")
    }
}

struct ChargeRow: View {
    let entry: ChargeEntry

    var body: some View {
        let date = Text(entry.start.formatted(date: .abbreviated, time: .shortened))
            .foregroundStyle(.secondary)
        let readings = Text("平均 \(HistoryText.watts(entry.input.mean)) · \(HistoryText.clock(entry.duration))")
            .monospacedDigit()
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.title).font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if !entry.cable.isEmpty {
                Text("线材 · \(entry.cable)").foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    date.fixedSize()
                    Spacer(minLength: 0)
                    readings.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    date
                    readings
                }
            }
            .font(.footnote)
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
                    if let warning = history.storageWarning {
                        Text(warning).font(.footnote).foregroundStyle(Color.toolboxWarning)
                    }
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
                        if let reason = HistoryText.comparisonUnavailable(for: entry, among: history.entries) {
                            Text(reason).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            NavigationLink("对比充电头与线材") {
                                ChargeComparison(base: entry, records: history.entries)
                            }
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
                                if event.kind == .powerDrop, let from = event.previous, let to = event.value {
                                    Text("\(HistoryText.watts(from)) → \(HistoryText.watts(to))")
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

struct AnnotationLimitView: View {
    let input: ChargeAnnotationInput

    private var message: String {
        let length = input.nearLimit ? "\(input.count)/\(input.limit) 个字符" : "最多 \(input.limit) 个字符"
        if input.field == .liveNote {
            return input.exceedsLimit
                ? "\(length)。只记录前 \(input.limit) 个字符，请缩短以保留尾号。"
                : "\(length)，超出部分不会记录。"
        }
        let name = input.field == .cable ? "线材备注" : "充电头备注"
        if input.exceedsLimit {
            return "\(name) \(length)。已超出 \(input.count - input.limit) 个字符，请缩短后再保存。"
        }
        return "\(name) \(length)"
    }

    var body: some View {
        Text(message)
            .font(.footnote).monospacedDigit()
            .foregroundStyle(input.exceedsLimit ? Color.toolboxWarning : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var history: ChargeHistory
    private let id: UUID
    @State private var note: String
    @State private var cable: String
    @State private var load: ChargeEntry.Load
    @State private var entryUnavailable = false

    init(history: ChargeHistory, entry: ChargeEntry) {
        self.history = history
        id = entry.id
        _note = State(initialValue: entry.note)
        _cable = State(initialValue: entry.cable)
        _load = State(initialValue: entry.load)
    }

    private var inputs: (note: ChargeAnnotationInput, cable: ChargeAnnotationInput) {
        (ChargeAnnotationInput(note, for: .note), ChargeAnnotationInput(cable, for: .cable))
    }

    var body: some View {
        let fields = inputs
        NavigationStack {
            Form {
                if let warning = history.storageWarning {
                    Text(warning).font(.footnote).foregroundStyle(Color.toolboxWarning)
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("充电头手动备注", text: $note)
                        AnnotationLimitView(input: fields.note)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("线材备注", text: $cable)
                        AnnotationLimitView(input: fields.cable)
                    }
                    Picker("使用负载", selection: $load) {
                        ForEach(ChargeEntry.Load.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } footer: {
                    Text("备注去掉首尾空白后计数和保存。同一充电头请使用相同的备注。负载由你按当时的使用情况标注。备注仅保存在设备上。")
                }
            }
            .toolboxList()
            .navigationTitle("编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .alert("记录已移除", isPresented: $entryUnavailable) {
                Button("关闭", role: .cancel) { dismiss() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let current = inputs
                        guard !current.note.exceedsLimit, !current.cable.exceedsLimit else { return }
                        let updated = history.annotate(id, note: current.note.text, cable: current.cable.text, load: load)
                        if updated { dismiss() }
                        else { entryUnavailable = true }
                    }
                    .disabled(fields.note.exceedsLimit || fields.cable.exceedsLimit)
                }
            }
        }
    }
}
