// Adapted from MiniWatts AdapterView, Copyright 2026 ZhaoHe Studio (Apache-2.0).
// Chinese, text-first presentation with separate contract, menu and reported
// power, redacted serial, no cell power or inference of brand from a profile.
import SwiftUI

struct AdapterView: View {
    let reading: PowerReading
    @Binding var note: String
    let connected: Bool
    let estimate: PathEstimate?
    let limitedRail: Bool
    let percent: Int?
    @State private var diagnosticOpen = false
    @State private var showSerial = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if connected {
                    Panel { summary }
                    Panel { handshake }
                    Panel { profiles }
                } else {
                    Panel {
                        Text("未检测到外部供电").font(.headline)
                        hint("接入充电器后，可以查看握手信息、端口公布的档位和手机实际输入。")
                    }
                }
                Panel { rails }
                if connected {
                    Panel { connection }
                    Panel {
                        Text("本次充电 · 手动备注").font(.headline)
                        TextField("输入便于区分的名称", text: $note)
                            .textFieldStyle(.roundedBorder).submitLabel(.done)
                            .autocorrectionDisabled()
                        hint("随本次记录保存在本机，不会更改识别结果。")
                    }
                }
                Panel { diagnostics }
            }
            .padding()
        }
        .onChange(of: reading.serial) { _, _ in showSerial = false }
        .onChange(of: phase) { _, _ in showSerial = false }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("充电头")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var summary: some View {
        Text("实际输入与上限").font(.headline)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(number(reading.watts)).font(.largeTitle.bold()).monospacedDigit()
                .foregroundStyle(reading.watts == nil ? Color.secondary : Color.green)
            Text("W").font(.headline).foregroundStyle(.secondary)
            Spacer()
            Text("手机端输入").font(.subheadline).foregroundStyle(.secondary)
        }
        field("本次协商上限", unit(reading.negotiatedWatts, "W"))
        field("端口最高公布档", unit(reading.advertisedWatts, "W"))
        field("适配器上报功率", unit(reading.reportedWatts, "W"))
        if !limitedRail, let input = reading.watts,
           let ceiling = reading.reportedWatts ?? reading.negotiatedWatts, ceiling > 0 {
            let ratio = input / ceiling
            let label = reading.reportedWatts == nil ? "占协商上限" : "占上报功率"
            field(label, unit(ratio * 100, "%", 0))
            ProgressView(value: min(1, ratio)).tint(.green)
            if ratio < 0.75 { hint(headroom) }
        } else if limitedRail {
            hint("该机型大功率充电时可能只读到部分输入。暂停估算利用率和线路电阻。")
        } else if reading.watts == nil {
            hint(reading.connection == "无线" ? "无线充电常缺少输入电流，无法计算实测功率。"
                 : "缺少可靠的输入电压或电流，无法计算实测功率。")
        }
        hint("上报功率只取系统的 Watts 字段。当前端口档位和协商上限均不能代表充电器整机额定总功率。")
    }

    private var headroom: String {
        let state = ProcessInfo.processInfo.thermalState
        if state == .serious || state == .critical { return "当前系统热压力较高，iOS 可能正在限制充电电流。" }
        if (percent ?? 0) > 80 { return "较高电量时手机通常会降低充电电流。" }
        if reading.connection == "无线" { return "无线输入还受线圈位置和温度影响。" }
        return "充电策略、端口共享和连接状态都可能影响实际输入。"
    }

    @ViewBuilder private var handshake: some View {
        Text("握手信息").font(.headline)
        if reading.identity == nil { Text("未识别品牌与型号").font(.subheadline).foregroundStyle(.secondary) }
        field("设备名称", reading.deviceName)
        field("厂商", reading.manufacturer)
        field("型号", reading.model)
        if let serial = reading.serial {
            HStack {
                Text("充电头序列号")
                Spacer()
                Button(showSerial ? "隐藏" : "查看") { showSerial.toggle() }
            }
            if showSerial { Text(verbatim: serial).monospaced().privacySensitive() }
        } else {
            field("充电头序列号", nil)
        }
        field("来源", reading.adapterSource)
        field("功率等级", reading.powerTier.map { String($0) })
        field("协商电压与电流", reading.contract.map(pair))
        field("连接方式", reading.connection)
        hint("信息来自本次握手。系统没有返回的字段以“—”表示。充电头序列号仅供本页临时查看，不保存到历史或报告。")
    }

    @ViewBuilder private var profiles: some View {
        HStack {
            Text("端口公布的档位").font(.headline)
            Spacer()
            Text("\(reading.profiles.count) 档").font(.subheadline).foregroundStyle(.secondary)
        }
        if reading.profiles.isEmpty {
            hint("没有读取到 USB PD 档位。无线或旧式充电器可能只提供协商上限。")
        } else {
            ForEach(Array(reading.profiles.enumerated()), id: \.offset) { entry in
                let profile = entry.element
                let active = profile.index != nil && profile == reading.selected
                VStack(alignment: .leading, spacing: 4) {
                    if active { Text("当前选中").font(.caption.bold()).foregroundStyle(.green) }
                    field(pair(profile), unit(profile.watts, "W"))
                }
                .padding(10)
                .background(Color.green.opacity(active ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        field("选中档位索引", reading.selected?.index.map { String($0) })
        hint("选中档位表示可提供的上限，手机实际协商的电流可能更低。")
    }

    @ViewBuilder private var rails: some View {
        Text("实时输入电源轨").font(.headline)
        rail("USB 有线输入", reading.usbVolts, reading.usbAmps)
        Divider()
        rail("无线输入", reading.wirelessVolts, reading.wirelessAmps)
        hint("同一路径的电压 × 电流。两路不会相加，缺失电流时不以协商值替代。")
    }

    private func rail(_ name: String, _ voltage: Double?, _ current: Double?) -> some View {
        let watts = voltage.flatMap { v in current.map { v * $0 } }.flatMap { (0...240).contains($0) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 4) {
            field(name, unit(watts, "W"))
            Text("\(number(voltage, 2)) V × \(number(current, 2)) A")
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private var connection: some View {
        Text("线材与连接").font(.headline)
        if reading.connection == "无线" {
            hint("无线供电无法通过手机输入端测量线材压降。")
        } else if !limitedRail, reading.connection == "有线", reading.watts != nil,
                  let contract = reading.contract, let volts = reading.volts,
                  let amps = reading.amps, amps >= 0.15 {
            let drop = contract.volts - volts
            let single = drop / amps * 1000
            let resistance = estimate?.milliohms ?? ((1...5000).contains(single) ? single : nil)
            field("路径电阻估算", unit(resistance, "mΩ", 0))
            field("相对协商电压的压降", unit(drop, "V", 2))
            field("路径损耗估算", unit(resistance.map { $0 * amps * amps / 1000 }, "W", 2))
            field("占协商电流", unit(100 * amps / contract.amps, "%", 0))
            if let estimate {
                hint("根据 \(estimate.sampleCount) 个样本拟合，电流跨度 \(number(estimate.currentSpread, 2)) A，拟合优度 \(number(estimate.fitQuality, 2))。")
            } else {
                hint("电流变化不足或样本较少时，按单次压降 ÷ 电流粗估。参考电压来自协商，压降过小或异常时无法可靠估算。")
            }
            if drop / contract.volts >= 0.05 && amps / contract.amps < 0.6 {
                hint("端口电压偏低，电流也明显低于协商值。可以在同一充电头、相近电量和温度下更换线材对比。")
            }
            hint("估算包含电源调节、两端接点和线材的共同影响。不能据此判断线材真伪。")
        } else {
            hint("需要可靠的有线输入读数、协商数据及至少 0.15 A 的电流。")
        }
    }

    private var diagnostics: some View {
        DisclosureGroup("来源与诊断", isExpanded: $diagnosticOpen) {
            VStack(alignment: .leading, spacing: 12) {
                field("握手数据接口", connected ? reading.source : nil)
                field("适配器接口", reading.hasAdapterAPI ? "已加载" : "不可用")
                field("输入与温度传感器", reading.hidServices.map { "发现 \($0) 个服务" })
                hint("Source 和 AdapterPowerTier 为系统上报的来源和等级。档位来自 UsbHvcMenu，选中项按 UsbHvcHvcIndex 匹配。协商上限仅用 Voltage 或 AdapterVoltage 与 Current 计算。")
                hint("IOHID 有线读取 VQ0u 与 IQ0u，无线读取 VQ1u 与 IQ1u。连接方式依据 IsWireless 或独立电源轨判断。沙盒可能限制这些私有接口。")
            }.padding(.top, 10)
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

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func number(_ value: Double?, _ digits: Int = 1) -> String {
        value?.formatted(.number.precision(.fractionLength(0...digits))) ?? "—"
    }

    private func unit(_ value: Double?, _ name: String, _ digits: Int = 1) -> String? {
        value.map { number($0, digits) + " " + name }
    }

    private func pair(_ profile: PowerProfile) -> String {
        "\(number(profile.volts, 3)) V × \(number(profile.amps, 3)) A"
    }
}
