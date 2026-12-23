import SwiftUI

struct ChargeComparison: View {
    let base: ChargeEntry
    let records: [ChargeEntry]
    @State private var mode = ChargeMatch.Mode.charger

    var body: some View {
        let matches = ChargeMatch.ranked(for: base, among: records, mode: mode)
        List {
            Picker("对比项目", selection: $mode) {
                ForEach(ChargeMatch.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Section("基准记录") { ChargeRow(entry: base) }
            Section {
                if matches.isEmpty {
                    Text("暂无符合条件的记录").foregroundStyle(.secondary)
                }
                ForEach(matches) { match in
                    NavigationLink {
                        PairDetail(base: base, match: match, mode: mode)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ChargeRow(entry: match.candidate)
                            Text(match.differences.isEmpty ? "条件接近" : match.differences.joined(separator: "、"))
                                .foregroundStyle(match.differences.isEmpty ? Color.green : Color.secondary)
                                .font(.caption)
                        }
                    }
                }
            } header: {
                Text("优先显示条件接近的记录")
            } footer: {
                VStack(alignment: .leading, spacing: 7) {
                    if mode == .cable {
                        Text("同一充电头请写相同备注或使用相同识别信息，另填写不同的线材备注。")
                    } else {
                        Text("选择不同型号或备注不同的充电头。若无法识别，请为两条记录分别填写充电头备注。尽量使用同一条线材。")
                    }
                    Text("两次都要有有效功率。建议各采样至少一分钟，时长相差不超过 20%，开始及结束时的电量相差不超过 5 个百分点、温度相差不超过 3 ℃，使用负载一致。")
                }
            }
        }
        .toolboxList()
        .navigationTitle("选取对比记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PairDetail: View {
    let base: ChargeEntry
    let match: ChargeMatch
    let mode: ChargeMatch.Mode
    @State private var sameUnit = false

    var body: some View {
        List {
            if mode == .cable {
                Section {
                    Toggle("确认两次使用同一只充电头", isOn: $sameUnit)
                } footer: {
                    Text("型号和手动备注无法区分同款的多个充电头。线材对比无法判断真伪。")
                }
            }
            if sameUnit || mode == .charger {
                if !match.differences.isEmpty {
                    Label(match.differences.joined(separator: "、"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                metrics(base, title: "基准")
                metrics(match.candidate, title: "对比")
                Text("波动为输入功率按有效时间加权的标准差，同等条件下数值越小表示采样期间越平稳。手机调节、使用负载及温度都会影响结果。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .toolboxList()
        .navigationTitle(mode.rawValue + "对比")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func metrics(_ entry: ChargeEntry, title: String) -> some View {
        let start = entry.initialBattery?.text ?? "—"
        let end = entry.finalBattery?.text ?? "—"
        let t1 = entry.initialTemperature.map { String(format: "%.1f ℃", $0) } ?? "—"
        let t2 = entry.finalTemperature.map { String(format: "%.1f ℃", $0) } ?? "—"
        return Section {
            Text(entry.title).font(.headline)
            LabeledContent("线材备注", value: entry.cable.isEmpty ? "—" : entry.cable)
            LabeledContent("平均功率", value: HistoryText.watts(entry.input.mean))
            LabeledContent("功率波动", value: HistoryText.watts(entry.input.deviation))
            LabeledContent("峰值功率", value: HistoryText.watts(entry.input.peak))
            LabeledContent("有效时长", value: HistoryText.clock(entry.input.seconds))
            LabeledContent(entry.delayedLevelStart == nil ? "电量" : "电量（首次读数起）",
                           value: entry.levelSourceChanged ? "来源不同，未比较" : "\(start) → \(end)")
            LabeledContent("电池温度", value: "\(t1) → \(t2)")
            LabeledContent("负载标注", value: entry.load.rawValue)
        } header: {
            Text(title + " · " + entry.start.formatted(date: .abbreviated, time: .standard))
        }
        .monospacedDigit()
    }
}
