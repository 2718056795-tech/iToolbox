import SwiftUI

struct ChargeComparison: View {
    let base: ChargeEntry
    let records: [ChargeEntry]
    @State private var mode = ChargeMatch.Mode.charger
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let matches = ChargeMatch.ranked(for: base, among: records.filter(HistoryText.hasPowerMetrics), mode: mode)
        List {
            if typeSize.isAccessibilitySize {
                modePicker.pickerStyle(.menu)
            } else {
                modePicker.pickerStyle(.segmented)
            }
            Section("基准记录") { ChargeRow(entry: base) }
            Section {
                if matches.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("暂无符合条件的记录").font(.headline)
                        Text(emptyDescription).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(matches) { match in
                    NavigationLink {
                        PairDetail(base: base, match: match, mode: mode)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ChargeRow(entry: match.candidate)
                            Text(match.differences.isEmpty ? "条件接近" : match.differences.joined(separator: "、"))
                                .foregroundStyle(match.differences.isEmpty ? Color.toolboxTint : Color.secondary)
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
                    Text("两次都要测得输入功率。建议每次有效采样至少一分钟，时长之差不超过较长一次的五分之一。保持使用负载一致，开始和结束时的温差均不超过 3 ℃。")
                }
            }
        }
        .toolboxList()
        .navigationTitle("选取对比记录")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var modePicker: some View {
        Picker("对比项目", selection: $mode) {
            ForEach(ChargeMatch.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var emptyDescription: String {
        if let reason = HistoryText.comparisonUnavailable(for: base, among: records) { return reason }
        return mode == .cable ? "请核对两个记录的充电头和线材备注。" : "请选择不同的充电头，或为两条记录填写不同的充电头备注。"
    }
}

private struct PairDetail: View {
    let base: ChargeEntry
    let match: ChargeMatch
    let mode: ChargeMatch.Mode
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var minimumTableWidth: CGFloat = 260
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 68
    @State private var sameUnit = false

    var body: some View {
        List {
            if mode == .cable {
                Section {
                    Toggle("确认两次使用同一只充电头", isOn: $sameUnit)
                } footer: {
                    Text("确认后显示对比结果。型号和手动备注无法区分同款的多个充电头。线材对比无法判断真伪。")
                }
            }
            if sameUnit || mode == .charger {
                if !match.differences.isEmpty {
                    Label(match.differences.joined(separator: "、"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Section("记录条件") { comparisonTable(conditions) }
                Section {
                    comparisonTable(measurements)
                } header: {
                    Text("监测数据")
                } footer: {
                    Text("波动为输入功率按有效时间加权的标准差，同等条件下数值越小表示采样期间越平稳。手机调节、使用负载及温度都会影响结果。")
                }
            }
        }
        .toolboxList()
        .navigationTitle(mode.rawValue + "对比")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var conditions: [Metric] {
        [metric("充电头") { $0.title },
         metric("记录时间") { $0.start.formatted(date: .abbreviated, time: .standard) },
         metric("线材备注") { $0.cable.isEmpty ? "—" : $0.cable },
         metric("负载标注") { $0.load.rawValue }]
    }

    private var measurements: [Metric] {
        [metric("平均功率") { HistoryText.watts($0.input.mean) },
         metric("功率波动") { HistoryText.watts($0.input.deviation) },
         metric("峰值功率") { HistoryText.watts($0.input.peak) },
         metric("有效时长") { HistoryText.clock($0.input.seconds) },
         metric("电池温度") { entry in
             let start = entry.initialTemperature.map { String(format: "%.1f ℃", $0) } ?? "—"
             let end = entry.finalTemperature.map { String(format: "%.1f ℃", $0) } ?? "—"
             return "\(start) → \(end)"
         }]
    }

    private struct Metric: Identifiable {
        let title: String
        let baseline: String
        let comparison: String
        var id: String { title }
    }

    private func metric(_ title: String, value: (ChargeEntry) -> String) -> Metric {
        Metric(title: title, baseline: value(base), comparison: value(match.candidate))
    }

    @ViewBuilder private func comparisonTable(_ rows: [Metric]) -> some View {
        if typeSize.isAccessibilitySize {
            stackedRows(rows)
        } else {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 10) {
                    columns("项目", "基准", "对比")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    ForEach(rows) { row in
                        Divider()
                        columns(row.title, row.baseline, row.comparison)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(row.title))
                            .accessibilityValue(Text("基准 \(row.baseline)，对比 \(row.comparison)"))
                    }
                }
                .frame(minWidth: minimumTableWidth, idealWidth: minimumTableWidth, maxWidth: .infinity)
                stackedRows(rows)
            }
        }
    }

    private func columns(_ title: String, _ baseline: String, _ comparison: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).frame(width: labelWidth, alignment: .leading)
            Text(baseline).frame(maxWidth: .infinity, alignment: .leading)
            Text(comparison).frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .monospacedDigit()
    }

    private func stackedRows(_ rows: [Metric]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.title).font(.headline).accessibilityAddTraits(.isHeader)
                    stackedValue("基准", row.baseline)
                    stackedValue("对比", row.comparison)
                }
            }
        }
        .monospacedDigit()
    }

    private func stackedValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
