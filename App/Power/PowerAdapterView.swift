import SwiftUI

struct AdapterView: View {
    let reading: PowerReading
    @Binding var note: String
    let connected: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var iconSize = 40.0
    @State private var diagnosticOpen = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if connected {
                    card { summary }
                    card { profiles }
                    card { identity }
                } else {
                    ContentUnavailableView("未检测到外部供电", systemImage: "powerplug",
                                           description: Text("接入充电器后，会自动检查这次连接可读取的功率和档位。"))
                }
                card { diagnostics }
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("充电头")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder private var summary: some View {
        HStack(spacing: 14) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: reading.connection == "无线" ? "dot.radiowaves.left.and.right" : "powerplug.fill")
                    .font(.system(size: iconSize))
                    .foregroundStyle(.teal.gradient)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(reading.connection.map { $0 + "连接" } ?? "连接方式 —")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(reading.identity ?? "未识别品牌与型号")
                    .font(.title3.bold())
                if reading.identity == nil && !reading.profiles.isEmpty {
                    Text("已读取功率档位").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        Divider()
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                metrics
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 12) { metrics }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Text("最高档仅指本次连接中可读的端口档位，无法据此推算充电器的整机额定功率。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var metrics: some View {
        metric("实时输入", reading.watts, live: true)
        metric("协商上限", reading.negotiatedWatts)
        metric("最高公布档", reading.advertisedWatts)
    }

    private func metric(_ title: String, _ value: Double?, live: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(number(value))
                    .font(.title2.bold()).monospacedDigit()
                    .foregroundStyle(live ? Color.green : Color.primary)
                Text("W").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var profiles: some View {
        Label("端口公布的档位", systemImage: "bolt.fill").font(.headline)
        if reading.profiles.isEmpty {
            Text("—  没有读取到 USB PD 档位。无线或旧式充电器可能只提供协商上限。")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            ForEach(Array(reading.profiles.enumerated()), id: \.offset) { entry in
                let profile = entry.element
                let active = profile.index != nil && profile == reading.selected
                VStack(alignment: .leading, spacing: 4) {
                    if active {
                        Label("当前选中", systemImage: "checkmark.circle.fill")
                            .font(.caption.bold()).foregroundStyle(.green)
                    }
                    field(pair(profile), number(profile.watts) + " W")
                }
                .padding(10)
                .background(Color.green.opacity(active ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        Divider()
        field("协商电压与电流", reading.contract.map { pair($0) })
        field("选中档位索引", reading.selected?.index.map { String($0) })
        Text("档位来自 UsbHvcMenu，选中项按 UsbHvcHvcIndex 匹配。协商上限仅由系统返回的 Voltage 或 AdapterVoltage 与 Current 计算，可能低于选中档位。缺少协商字段时显示“—”。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var identity: some View {
        Label("设备信息", systemImage: "info.circle").font(.headline)
        field("设备名称", reading.deviceName)
        field("厂商", reading.manufacturer)
        field("型号", reading.model)
        Text("以上信息来自系统返回的充电头字段。缺少厂商或型号时，无法通过功率档位确认身份。")
            .font(.footnote).foregroundStyle(.secondary)
        Divider()
        Text("本次充电 · 手动备注").font(.headline)
        TextField("输入便于区分的名称", text: $note)
            .textFieldStyle(.roundedBorder).submitLabel(.done)
            .autocorrectionDisabled()
        Text("备注会随本次记录保存在本机，不会更改识别结果。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private var diagnostics: some View {
        DisclosureGroup(isExpanded: $diagnosticOpen) {
            VStack(alignment: .leading, spacing: 14) {
                field("充电头数据来源", connected ? reading.source : nil)
                field("适配器接口", reading.hasAdapterAPI ? "已加载" : "不可用")
                field("输入与温度传感器", reading.hidServices.map { "发现 \($0) 个服务" })
                if connected {
                    field("实测输入电压", reading.volts.map { number($0, digits: 3) + " V" })
                    field("实测输入电流", reading.amps.map { number($0, digits: 3) + " A" })
                }
                Text("输入读数来自 IOHID。有线使用 VQ0u 与 IQ0u，无线使用 VQ1u 与 IQ1u。连接方式依据 IsWireless 或独立供电路径的电压判断。")
                Text("“—”表示数据缺失或无效。沙盒可能限制私有接口，无线充电常缺少输入电流。不同机型可能只暴露部分输入路径，读数仅供参考。")
            }
            .font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
        } label: {
            Label("来源与诊断", systemImage: "waveform.path.ecg").font(.headline)
        }
    }

    private func field(_ title: String, _ value: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).fixedSize()
                Spacer(minLength: 10)
                Text(value ?? "—").fontWeight(.semibold).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(value ?? "—").fontWeight(.semibold)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func number(_ value: Double?, digits: Int = 1) -> String {
        value?.formatted(.number.precision(.fractionLength(0...digits))) ?? "—"
    }

    private func pair(_ profile: PowerProfile) -> String {
        "\(number(profile.volts, digits: 3)) V × \(number(profile.amps, digits: 3)) A"
    }
}
